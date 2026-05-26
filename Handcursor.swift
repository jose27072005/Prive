// HandGestureKit.swift
// ─────────────────────────────────────────────────────────────────────────────
// Cross-platform hand gesture control — iOS (portrait + landscape) + macOS.
//
// iOS:  Shows a coloured cursor dot on the UIWindow.
//       Taps, long-presses, and scrolls are fired on views under the cursor.
// macOS: Moves the system mouse via CGEvent.
//        Requires Accessibility permission (prompted automatically).
//
// Info.plist / entitlements required:
//   NSCameraUsageDescription  (both platforms)
//   com.apple.security.automation.apple-events  (macOS, for CGEvent mouse)
// ─────────────────────────────────────────────────────────────────────────────

import Foundation
@preconcurrency import AVFoundation
import Vision
import CoreGraphics
import Combine
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif
#if canImport(AppKit)
import AppKit
#endif

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Gesture enum
// ─────────────────────────────────────────────────────────────────────────────

public enum GKGesture: String, Equatable {
    case none       = "—"
    case move       = "🖐  Open Hand"
    case leftClick  = "🤏  Left Click"
    case rightClick = "✌️  Right Click"
    case hold       = "✊  Hold & Drag"
    case scrolling  = "☝️  Scroll"
}

public struct GKGestureResult {
    public var gesture:    GKGesture
    public var anchor:     CGPoint
    public var tipRelY:    CGFloat
    public var tipRelX:    CGFloat
    public var avgConf:    Float
    public var validCount: Int
    public var landmarks:  [CGPoint?]
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Skeleton Tables
// ─────────────────────────────────────────────────────────────────────────────

public enum GKSkeleton {

    nonisolated public static let jointNames: [VNHumanHandPoseObservation.JointName] = [
        .wrist,
        .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip
    ]

    nonisolated public static let edges: [(Int, Int)] = [
        (0,1),(1,2),(2,3),(3,4),
        (0,5),(5,6),(6,7),(7,8),
        (0,9),(9,10),(10,11),(11,12),
        (0,13),(13,14),(14,15),(15,16),
        (0,17),(17,18),(18,19),(19,20),
        (5,9),(9,13),(13,17)
    ]

    nonisolated public static let tipIndices: Set<Int> = [4, 8, 12, 16, 20]
    nonisolated public static let mcpIndices: Set<Int> = [1, 5, 9, 13, 17]

    nonisolated public static let fingerRGB: [(CGFloat, CGFloat, CGFloat)] = [
        (1.0, 0.84, 0.0),   // thumb  — yellow
        (0.2, 0.8,  0.2),   // index  — green
        (0.2, 0.8,  1.0),   // middle — cyan
        (1.0, 0.6,  0.1),   // ring   — orange
        (1.0, 0.4,  0.7)    // pinky  — pink
    ]
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Landmark Extraction
// ─────────────────────────────────────────────────────────────────────────────

public nonisolated func gkBuildLandmarks(
    from obs: VNHumanHandPoseObservation
) -> [CGPoint?] {
    guard let pts = try? obs.recognizedPoints(.all) else { return [] }
    return GKSkeleton.jointNames.map { n -> CGPoint? in
        guard let p = pts[n], p.confidence > 0.15 else { return nil }
        return p.location
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Gesture Classification
// ─────────────────────────────────────────────────────────────────────────────

public nonisolated func gkClassify(landmarks lm: [CGPoint?]) -> GKGestureResult? {

    guard lm.count == 21 else { return nil }
    func pt(_ i: Int) -> CGPoint? { lm[i] }
    guard let W = pt(0), let iMCP = pt(5) else { return nil }

    let palm = hypot(iMCP.x - W.x, iMCP.y - W.y)
    guard palm > 0.001 else { return nil }

    var valid = 0
    for p in lm { if p != nil { valid += 1 } }

    // ── Tip contact (index+thumb → left click) ────────────────────────────
    func contact(_ a: CGPoint?, _ b: CGPoint?, thresh: CGFloat) -> Bool {
        guard let a = a, let b = b else { return false }
        return hypot(a.x - b.x, a.y - b.y) / palm < thresh
    }
    let pinch = contact(pt(8), pt(4), thresh: 0.40)

    // ── Finger extension ──────────────────────────────────────────────────
    func ext(mcp mi: Int, pip pi: Int, tip ti: Int) -> Bool {
        guard let m = pt(mi), let p = pt(pi), let t = pt(ti) else { return false }
        let axX = m.x - W.x, axY = m.y - W.y
        let axL = hypot(axX, axY)
        guard axL > 0.001 else { return false }
        let ux = axX / axL, uy = axY / axL
        let proj = ((t.x - m.x) * ux + (t.y - m.y) * uy) / axL
        let v1x = p.x - m.x, v1y = p.y - m.y
        let v2x = t.x - p.x, v2y = t.y - p.y
        let d1 = hypot(v1x, v1y), d2 = hypot(v2x, v2y)
        if d1 > 0.001 && d2 > 0.001 {
            let dot  = (v1x * v2x + v1y * v2y) / (d1 * d2)
            let bend = acos(max(-1, min(1, dot))) * 180 / CGFloat.pi
            if bend > 55 { return false }
        }
        return proj > 0.20
    }

    let iE = ext(mcp: 5,  pip: 6,  tip: 8)
    let mE = ext(mcp: 9,  pip: 10, tip: 12)
    let rE = ext(mcp: 13, pip: 14, tip: 16)
    let pE = ext(mcp: 17, pip: 18, tip: 20)

    // ── Pointing check ────────────────────────────────────────────────────
    let indexPointing: Bool = {
        guard let tip = pt(8), let pip = pt(6), let mcp = pt(5) else { return false }
        let a = hypot(pip.x - mcp.x, pip.y - mcp.y)
        let b = hypot(tip.x - pip.x, tip.y - pip.y)
        let c = hypot(tip.x - mcp.x, tip.y - mcp.y)
        let len = a + b
        return len > 0.001 && c / len > 0.75
    }()

    // ── Peace sign (right click) ──────────────────────────────────────────
    let peaceSign = iE && mE && !rE && !pE

    // ── Offsets for scroll ────────────────────────────────────────────────
    let tipRelY = ((pt(8)?.y ?? 0) - (pt(5)?.y ?? 0)) / palm
    let tipRelX = ((pt(8)?.x ?? 0) - (pt(5)?.x ?? 0)) / palm

    let anchor = CGPoint(x: (W.x + iMCP.x) / 2, y: (W.y + iMCP.y) / 2)

    // ── Classify ──────────────────────────────────────────────────────────
    let g: GKGesture
    if pinch {
        g = .leftClick
    } else if peaceSign {
        g = .rightClick
    } else if indexPointing && !mE && !rE && !pE {
        g = .scrolling
    } else if !indexPointing && !mE && !rE && !pE {
        g = .hold
    } else if iE && mE && rE && pE {
        g = .move
    } else {
        g = .none
    }

    return GKGestureResult(
        gesture:    g,
        anchor:     anchor,
        tipRelY:    tipRelY,
        tipRelX:    tipRelX,
        avgConf:    Float(valid) / 21.0,
        validCount: valid,
        landmarks:  lm
    )
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - HandGestureManager (MainActor observable singleton)
// ─────────────────────────────────────────────────────────────────────────────

@MainActor
public final class HandGestureManager: ObservableObject {
    public static let shared = HandGestureManager()

    @Published public var isEnabled:      Bool       = false
    @Published public var currentGesture: GKGesture  = .none
    @Published public var confidence:     Float      = 0
    @Published public var anchorPoint:    CGPoint    = .zero
    @Published public var tipRelY:        CGFloat    = 0
    @Published public var tipRelX:        CGFloat    = 0
    @Published public var landmarkPoints: [CGPoint?] = []
    @Published public var videoFrameSize: CGSize     = .init(width: 1280, height: 720)

    private let engine = GKCameraEngine()

    private init() {
        engine.onFrame = { [weak self] g, c, a, tRelY, tRelX, lm, fs in
            Task { @MainActor [weak self] in
                guard let s = self else { return }
                s.currentGesture = g
                s.confidence     = c
                s.anchorPoint    = a
                s.tipRelY        = tRelY
                s.tipRelX        = tRelX
                s.landmarkPoints = lm
                s.videoFrameSize = fs
            }
        }
    }

    public func setEnabled(_ on: Bool) {
        isEnabled = on
        if on {
            engine.start()
        } else {
            engine.stop()
            currentGesture = .none
            landmarkPoints = []
            confidence = 0
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Camera engine (background, nonisolated delegate)
// ─────────────────────────────────────────────────────────────────────────────

final class GKCameraEngine: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {

    var onFrame: ((GKGesture, Float, CGPoint, CGFloat, CGFloat, [CGPoint?], CGSize) -> Void)?

    private var session: AVCaptureSession?
    private let queue = DispatchQueue(label: "gk.cam", qos: .userInteractive)

    func start() { queue.async { self._start() } }
    func stop()  { queue.async { self.session?.stopRunning() } }

    private func _start() {
        if let s = session { if !s.isRunning { s.startRunning() }; return }
        let s = AVCaptureSession()
        s.sessionPreset = .vga640x480
        guard
            let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
            let inp = try? AVCaptureDeviceInput(device: dev),
            s.canAddInput(inp)
        else { return }
        s.addInput(inp)
        let out = AVCaptureVideoDataOutput()
        out.setSampleBufferDelegate(self, queue: queue)
        out.alwaysDiscardsLateVideoFrames = true
        guard s.canAddOutput(out) else { return }
        s.addOutput(out)
        out.connection(with: .video)?.isVideoMirrored = false
        session = s
        s.startRunning()
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sb: CMSampleBuffer,
                       from c: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        let bW = CGFloat(CVPixelBufferGetWidth(pb))
        let bH = CGFloat(CVPixelBufferGetHeight(pb))

        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 1
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        guard (try? handler.perform([req])) != nil, let obs = req.results?.first else {
            onFrame?(.none, 0, .zero, 0, 0, [], CGSize(width: bW, height: bH))
            return
        }
        let lm  = gkBuildLandmarks(from: obs)
        let res = gkClassify(landmarks: lm)
        onFrame?(
            res?.gesture    ?? .none,
            res?.avgConf    ?? 0,
            res?.anchor     ?? .zero,
            res?.tipRelY    ?? 0,
            res?.tipRelX    ?? 0,
            res?.landmarks  ?? [],
            CGSize(width: bW, height: bH)
        )
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Shared skeleton renderer (CGContext, safe from draw())
// ─────────────────────────────────────────────────────────────────────────────

public struct GKSkeletonRenderer {

    public static func visionToView(
        _ vp: CGPoint, videoSize vs: CGSize, viewBounds vw: CGRect, isPortrait: Bool
    ) -> CGPoint {
        let fill = aspectFillRect(vs: vs, vw: vw.size, isPortrait: isPortrait)
        return CGPoint(
            x: fill.minX + (1.0 - vp.x) * fill.width,
            y: fill.minY + (1.0 - vp.y) * fill.height
        )
    }

    public static func aspectFillRect(vs: CGSize, vw: CGSize, isPortrait: Bool) -> CGRect {
        guard vs.width > 0, vs.height > 0 else { return CGRect(origin: .zero, size: vw) }
        let srcW: CGFloat = isPortrait ? vs.height : vs.width
        let srcH: CGFloat = isPortrait ? vs.width  : vs.height
        let scale = max(vw.width / srcW, vw.height / srcH)
        let sw = srcW * scale, sh = srcH * scale
        return CGRect(x: (vw.width - sw) / 2, y: (vw.height - sh) / 2, width: sw, height: sh)
    }

    public static func draw(
        ctx: CGContext,
        landmarks: [CGPoint?],
        gesture: GKGesture,
        videoSize: CGSize,
        viewBounds: CGRect,
        isPortrait: Bool
    ) {
        guard !landmarks.isEmpty else { return }
        let pts = landmarks.map { $0.map {
            visionToView($0, videoSize: videoSize, viewBounds: viewBounds, isPortrait: isPortrait)
        }}
        drawEdges(ctx: ctx, pts: pts)
        drawJoints(ctx: ctx, pts: pts)
        drawBadge(ctx: ctx, gesture: gesture, bounds: viewBounds)
    }

    private static func fingerForEdge(_ ei: Int) -> Int {
        switch ei {
        case  0...3:  return 0
        case  4...8:  return 1
        case  9...13: return 2
        case 14...18: return 3
        case 19...23: return 4
        default:      return -1
        }
    }
    private static func fingerForJoint(_ i: Int) -> Int {
        switch i {
        case  1...4:  return 0
        case  5...8:  return 1
        case  9...12: return 2
        case 13...16: return 3
        case 17...20: return 4
        default:      return -1
        }
    }
    private static func fingerCGColor(_ fi: Int, alpha: CGFloat = 1) -> CGColor {
        guard fi >= 0, fi < GKSkeleton.fingerRGB.count else {
            return CGColor(red: 1, green: 1, blue: 1, alpha: alpha * 0.9)
        }
        let c = GKSkeleton.fingerRGB[fi]
        return CGColor(red: c.0, green: c.1, blue: c.2, alpha: alpha)
    }

    private static func drawEdges(ctx: CGContext, pts: [CGPoint?]) {
        for (ei, (a, b)) in GKSkeleton.edges.enumerated() {
            guard a < pts.count, b < pts.count,
                  let p1 = pts[a], let p2 = pts[b] else { continue }
            let fi = fingerForEdge(ei)
            ctx.setStrokeColor(fi >= 0
                ? fingerCGColor(fi, alpha: 0.85)
                : CGColor(red: 1, green: 1, blue: 1, alpha: 0.30))
            ctx.setLineWidth(ei >= 24 ? 1.5 : 2.5)
            ctx.setLineCap(.round)
            ctx.move(to: p1); ctx.addLine(to: p2); ctx.strokePath()
        }
    }

    private static func drawJoints(ctx: CGContext, pts: [CGPoint?]) {
        for (i, maybePt) in pts.enumerated() {
            guard let p = maybePt else { continue }
            let isTip = GKSkeleton.tipIndices.contains(i)
            let isMCP = GKSkeleton.mcpIndices.contains(i)
            let r: CGFloat = i == 0 ? 5 : isTip ? 5.5 : isMCP ? 4 : 3
            let fi = fingerForJoint(i)
            ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: CGRect(x: p.x-r-1, y: p.y-r-1, width: (r+1)*2, height: (r+1)*2))
            ctx.setFillColor(fingerCGColor(fi, alpha: 0.95))
            ctx.fillEllipse(in: CGRect(x: p.x-r, y: p.y-r, width: r*2, height: r*2))
            if isTip {
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.65))
                ctx.setLineWidth(1.2)
                ctx.strokeEllipse(in: CGRect(x: p.x-r, y: p.y-r, width: r*2, height: r*2))
            }
        }
    }

    private static func drawBadge(ctx: CGContext, gesture: GKGesture, bounds: CGRect) {
        guard gesture != .none else { return }
        let txt  = gesture.rawValue
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 13, nil)
        let attrs = [kCTFontAttributeName: font,
                     kCTForegroundColorAttributeName: CGColor(red: 1, green: 1, blue: 1, alpha: 1)] as CFDictionary
        let line = CTLineCreateWithAttributedString(
            CFAttributedStringCreate(nil, txt as CFString, attrs)!)
        let tw   = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let pad: CGFloat = 10; let sw = tw + pad * 2; let sh: CGFloat = 26
        let bx = bounds.width - sw - 10; let by = bounds.height - sh - 10
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.55))
        ctx.addPath(CGPath(roundedRect: CGRect(x: bx, y: by, width: sw, height: sh),
                           cornerWidth: 8, cornerHeight: 8, transform: nil))
        ctx.fillPath()
        ctx.saveGState(); ctx.textMatrix = .identity
#if os(macOS)
        ctx.translateBy(x: bx + pad, y: by + 6)
#else
        ctx.translateBy(x: bx + pad, y: by + 6 + 13); ctx.scaleBy(x: 1, y: -1)
#endif
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: - Practice card model
// ─────────────────────────────────────────────────────────────────────────────

public struct GKPracticeCard: Identifiable, Equatable {
    public let id: String
    public let gesture: GKGesture
    public let emoji: String
    public let title: String
    public let subtitle: String
    public let steps: [String]
    public let color: Color

    public static let all: [GKPracticeCard] = [
        .init(id: "move",   gesture: .move,       emoji: "🖐",  title: "Open Hand",
              subtitle: "Move cursor",
              steps: ["Spread all 4 fingers wide",
                      "Keep palm facing the camera",
                      "Move hand — cursor follows"],
              color: .green),
        .init(id: "lc",     gesture: .leftClick,  emoji: "🤏", title: "Left Click",
              subtitle: "Pinch index + thumb",
              steps: ["Bring index fingertip to thumb tip",
                      "Fires once on contact",
                      "Release and pinch again to repeat"],
              color: .blue),
        .init(id: "rc",     gesture: .rightClick, emoji: "✌️", title: "Right Click",
              subtitle: "Peace / V sign",
              steps: ["Extend index and middle fingers",
                      "Curl ring and pinky down",
                      "Keep thumb tucked to side"],
              color: .orange),
        .init(id: "hold",   gesture: .hold,       emoji: "✊", title: "Hold & Drag",
              subtitle: "Fist",
              steps: ["Curl all 4 fingers into a fist",
                      "Move fist to drag the item",
                      "Open hand to release"],
              color: .red),
        .init(id: "scroll", gesture: .scrolling,  emoji: "☝️", title: "Scroll",
              subtitle: "Point finger",
              steps: ["Extend only your index finger",
                      "Point up → scroll up",
                      "Point down → scroll down",
                      "Point left / right for horizontal scroll"],
              color: .cyan),
    ]
}

// ═════════════════════════════════════════════════════════════════════════════
// MARK: - iOS ONLY
// ═════════════════════════════════════════════════════════════════════════════

#if os(iOS)

// ─────────────────────────────────────────────────────────────────────────────
// MARK: iOS helpers
// ─────────────────────────────────────────────────────────────────────────────

private extension UIView {
    func firstAncestor<T: UIView>(ofType: T.Type) -> T? {
        var v: UIView? = self
        while v != nil { if let t = v as? T { return t }; v = v?.superview }
        return nil
    }
}

func gkCurrentlyPortrait() -> Bool {
    if #available(iOS 16, *) {
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first {
            if #available(iOS 26, *) {
                let o = scene.effectiveGeometry.interfaceOrientation
                return o == .portrait || o == .portraitUpsideDown
            } else {
                let o = scene.interfaceOrientation
                return o == .portrait || o == .portraitUpsideDown
            }
        }
    }
    let o = UIDevice.current.orientation
    return o == .portrait || o == .portraitUpsideDown || !o.isLandscape
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: iOS: Skeleton draw view
// ─────────────────────────────────────────────────────────────────────────────

public final class GKSkeletonView: UIView {
    public var landmarks:  [CGPoint?] = [] { didSet { setNeedsDisplay() } }
    public var gesture:    GKGesture  = .none { didSet { setNeedsDisplay() } }
    public var videoSize:  CGSize     = .init(width: 1280, height: 720)
    public var isPortrait: Bool       = true

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }

    public override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), !landmarks.isEmpty else { return }
        GKSkeletonRenderer.draw(ctx: ctx, landmarks: landmarks, gesture: gesture,
                                videoSize: videoSize, viewBounds: bounds, isPortrait: isPortrait)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: iOS: Window-level cursor overlay
// ─────────────────────────────────────────────────────────────────────────────

public final class GKCursorOverlay {
    public static let shared = GKCursorOverlay()
    private init() {}

    private weak var win: UIWindow?
    private var dot: CALayer?
    private var subs = Set<AnyCancellable>()

    // Smoothing
    private var smooth    = CGPoint.zero
    private let kSmooth:  CGFloat = 0.30

    // Debounce
    private var lC = 0, rC = 0, fC = 0
    private var lastL = Date.distantPast, lastR = Date.distantPast
    private var dragging = false
    
    // Scroll smoothing
    private var scrollVelocityY: CGFloat = 0
    private var scrollVelocityX: CGFloat = 0
    private let scrollSmoothFactor: CGFloat = 0.15
    private var lastScrollTime = Date()

    // ── Install on UIWindow ───────────────────────────────────────────────
    public func install(in window: UIWindow) {
        guard dot == nil else { return }
        win = window
        let sz: CGFloat = 36
        let d = CALayer()
        d.bounds          = CGRect(x: 0, y: 0, width: sz, height: sz)
        d.cornerRadius    = sz / 2
        d.borderWidth     = 2.5
        d.borderColor     = UIColor.white.cgColor
        d.backgroundColor = UIColor.systemGreen.withAlphaComponent(0.72).cgColor
        d.shadowColor     = UIColor.black.cgColor
        d.shadowOpacity   = 0.50
        d.shadowRadius    = 6
        d.shadowOffset    = .zero
        d.isHidden        = true
        d.zPosition       = 9999
        d.position        = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        window.layer.addSublayer(d)
        dot = d

        HandGestureManager.shared.$isEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in
                self?.dot?.isHidden = !on
                if !on { self?.reset() }
            }.store(in: &subs)

        Publishers.CombineLatest4(
            HandGestureManager.shared.$currentGesture,
            HandGestureManager.shared.$anchorPoint,
            HandGestureManager.shared.$tipRelY,
            HandGestureManager.shared.$tipRelX
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] g, a, tRelY, tRelX in
            self?.tick(g: g, a: a, tipRelY: tRelY, tipRelX: tRelX)
        }
        .store(in: &subs)
    }

    private func reset() {
        smooth = .zero
        lC = 0; rC = 0; fC = 0
        dragging = false
        scrollVelocityY = 0
        scrollVelocityX = 0
    }

    // ── Per-frame tick ────────────────────────────────────────────────────
    private func tick(g: GKGesture, a: CGPoint, tipRelY: CGFloat, tipRelX: CGFloat) {
        guard let win = win, HandGestureManager.shared.isEnabled else { return }
        let ws = win.bounds.size
        let isPortrait = gkCurrentlyPortrait()

        let wx: CGFloat
        let wy: CGFloat

        if isPortrait {
            let rawX = max(0, min(1, (a.y - 0.15) / 0.70))
            let rawY = max(0, min(1, (a.x - 0.10) / 0.80))
            wx = 1.0 - rawX
            wy = rawY
        } else {
            let rawX = max(0, min(1, (a.x - 0.15) / 0.70))
            let rawY = max(0, min(1, (a.y - 0.10) / 0.80))
            wx = 1.0 - rawX
            wy = rawY
        }

        let tx = wx * ws.width
        let ty = wy * ws.height

        smooth = CGPoint(
            x: smooth.x + (tx - smooth.x) * kSmooth,
            y: smooth.y + (ty - smooth.y) * kSmooth
        )

        let margin: CGFloat = 22
        let cp = CGPoint(
            x: max(margin, min(ws.width  - margin, smooth.x)),
            y: max(margin, min(ws.height - margin, smooth.y))
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot?.position = cp

        let col: UIColor
        switch g {
        case .move, .none: col = .systemGreen
        case .leftClick:   col = .systemBlue
        case .rightClick:  col = .systemOrange
        case .hold:        col = .systemRed
        case .scrolling:   col = .systemCyan
        }

        dot?.backgroundColor = col.withAlphaComponent(0.72).cgColor
        CATransaction.commit()

        switch g {
        case .move, .none:
            lC = 0; rC = 0; fC = max(0, fC - 2)
            if dragging { endDrag() }
            scrollVelocityY = 0
            scrollVelocityX = 0

        case .leftClick:
            lC = min(lC + 1, 60)
            if lC == 5 {
                let now = Date()
                if now.timeIntervalSince(lastL) > 0.50 {
                    lastL = now; doTap(at: cp, in: win)
                }
            }
            rC = 0

        case .rightClick:
            rC = min(rC + 1, 60)
            if rC == 5 {
                let now = Date()
                if now.timeIntervalSince(lastR) > 0.65 {
                    lastR = now; rC = 0; doLongPress(at: cp, in: win)
                }
            }
            lC = 0

        case .hold:
            fC = min(fC + 1, 120); lC = 0; rC = 0
            if !dragging && fC >= 6 { startDrag() }

        case .scrolling:
            lC = 0; rC = 0
            
            let now = Date()
            let dt = min(0.1, now.timeIntervalSince(lastScrollTime))
            lastScrollTime = now

            let deadZone: CGFloat = 0.25
            let maxSpeed: CGFloat = 25.0
            
            // Vertical scroll with smooth acceleration
            if abs(tipRelY) > deadZone {
                let direction: CGFloat = tipRelY > 0 ? 1 : -1
                let intensity = (abs(tipRelY) - deadZone) / (0.8 - deadZone)
                let targetVelocity = direction * intensity * maxSpeed
                scrollVelocityY = scrollVelocityY + (targetVelocity - scrollVelocityY) * (dt * 8)
            } else {
                scrollVelocityY = scrollVelocityY * 0.92
            }
            
            // Horizontal scroll with smooth acceleration
            if abs(tipRelX) > deadZone {
                let direction: CGFloat = tipRelX > 0 ? -1 : 1  // Inverted for natural feel
                let intensity = (abs(tipRelX) - deadZone) / (0.8 - deadZone)
                let targetVelocity = direction * intensity * maxSpeed
                scrollVelocityX = scrollVelocityX + (targetVelocity - scrollVelocityX) * (dt * 8)
            } else {
                scrollVelocityX = scrollVelocityX * 0.92
            }
            
            // Apply scroll if velocity is significant
            if abs(scrollVelocityY) > 0.5 || abs(scrollVelocityX) > 0.5 {
                let dy = scrollVelocityY * dt * 60
                let dx = scrollVelocityX * dt * 60
                doScroll(at: cp, in: win, dy: dy, dx: dx)
            }
        }

        if g != .leftClick  { lC = 0 }
        if g != .rightClick { rC = 0 }
        if g != .hold       { fC = max(0, fC - 2) }
    }
    
    // ── Actions ───────────────────────────────────────────────────────────

    private func doTap(at pt: CGPoint, in win: UIWindow) {
        guard let hit = win.hitTest(pt, with: nil) else { return }
        guard !(hit.layer === dot) else { return }

        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = 1.0; anim.toValue = 1.35
        anim.duration = 0.10; anim.autoreverses = true
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot?.add(anim, forKey: "tap")

        // UIControl / UIButton
        if let ctrl = hit as? UIControl {
            ctrl.sendActions(for: .touchUpInside)
            HapticHelper.triggerHaptic(style: .light)
            return
        }
        var v: UIView? = hit
        while v != nil {
            if let b = v as? UIButton {
                b.sendActions(for: .touchUpInside)
                HapticHelper.triggerHaptic(style: .light)
                return
            }
            v = v?.superview
        }

        // UITableViewCell
        if let cell = hit.firstAncestor(ofType: UITableViewCell.self),
           let tv   = cell.firstAncestor(ofType: UITableView.self),
           let ip   = tv.indexPath(for: cell) {
            tv.delegate?.tableView?(tv, didSelectRowAt: ip)
            HapticHelper.triggerHaptic(style: .light)
            return
        }

        // UICollectionViewCell
        if let cell = hit.firstAncestor(ofType: UICollectionViewCell.self),
           let cv   = cell.firstAncestor(ofType: UICollectionView.self),
           let ip   = cv.indexPath(for: cell) {
            cv.delegate?.collectionView?(cv, didSelectItemAt: ip)
            HapticHelper.triggerHaptic(style: .light)
            return
        }

        // UISwitch
        if let sw = hit as? UISwitch {
            sw.setOn(!sw.isOn, animated: true)
            sw.sendActions(for: .valueChanged)
            HapticHelper.triggerHaptic(style: .light)
            return
        }
        
        // Toggle (SwiftUI via UIViewRepresentable)
        // Toggle (SwiftUI via UIViewRepresentable)
        if NSStringFromClass(type(of: hit)).contains("SwiftUI") {
            // Try to find and toggle UISwitch within SwiftUI host
            for subview in hit.subviews {
                if let sw = subview as? UISwitch {
                    sw.setOn(!sw.isOn, animated: true)
                    sw.sendActions(for: .valueChanged)
                    HapticHelper.triggerHaptic(style: .light)
                    return
                }
            }
        }
    }

    private func doLongPress(at pt: CGPoint, in win: UIWindow) {
        guard let hit = win.hitTest(pt, with: nil) else { return }
        HapticHelper.triggerHaptic(style: .medium)
        var v: UIView? = hit
        while v != nil {
            for gr in v?.gestureRecognizers ?? [] {
                if let lp = gr as? UILongPressGestureRecognizer {
                    lp.state = .began
                    return
                }
            }
            v = v?.superview
        }
    }

    private func startDrag() {
        dragging = true
        HapticHelper.triggerHaptic(style: .rigid)
        let a = CABasicAnimation(keyPath: "transform.scale")
        a.toValue = 1.20; a.duration = 0.15
        a.fillMode = .forwards; a.isRemovedOnCompletion = false
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot?.add(a, forKey: "drag")
    }

    private func endDrag() {
        dragging = false
        dot?.removeAnimation(forKey: "drag")
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot?.transform = CATransform3DIdentity
        CATransaction.commit()
    }

    private func doScroll(at pt: CGPoint, in win: UIWindow, dy: CGFloat = 0, dx: CGFloat = 0) {
        guard let hit = win.hitTest(pt, with: nil) else { return }
        var v: UIView? = hit
        while v != nil {
            if let sv = v as? UIScrollView, sv.isScrollEnabled {
                var offset = sv.contentOffset
                let oldOffset = offset
                
                if dy != 0 && sv.contentSize.height > sv.bounds.height {
                    let maxY = max(0, sv.contentSize.height - sv.bounds.height + sv.contentInset.bottom)
                    offset.y = max(-sv.contentInset.top, min(maxY, offset.y + dy))
                }
                if dx != 0 && sv.contentSize.width > sv.bounds.width {
                    let maxX = max(0, sv.contentSize.width - sv.bounds.width + sv.contentInset.right)
                    offset.x = max(-sv.contentInset.left, min(maxX, offset.x + dx))
                }
                
                if offset != oldOffset {
                    // Smooth animation for scroll
                    UIView.animate(withDuration: 0.016, delay: 0, options: [.allowUserInteraction, .curveLinear]) {
                        sv.setContentOffset(offset, animated: false)
                    }
                }
                return
            }
            v = v?.superview
        }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: iOS: Camera preview representable
// ─────────────────────────────────────────────────────────────────────────────

public struct GKCameraPreview: UIViewRepresentable {
    public let session: AVCaptureSession
    public init(session: AVCaptureSession) { self.session = session }

    public func makeUIView(context: Context) -> _GKPreviewView {
        let v = _GKPreviewView()
        v.layer.session = session
        v.layer.videoGravity = .resizeAspectFill
        v.layer.connection?.automaticallyAdjustsVideoMirroring = false
        v.layer.connection?.isVideoMirrored = true
        return v
    }
    public func updateUIView(_ v: _GKPreviewView, context: Context) {
        DispatchQueue.main.async { v.layer.frame = v.bounds }
    }
}

public final class _GKPreviewView: UIView {
    public override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    public override var layer: AVCaptureVideoPreviewLayer { super.layer as! AVCaptureVideoPreviewLayer }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: iOS: Skeleton overlay representable
// ─────────────────────────────────────────────────────────────────────────────

public struct GKSkeletonOverlay: UIViewRepresentable {
    public let landmarks:  [CGPoint?]
    public let gesture:    GKGesture
    public let videoSize:  CGSize
    public let isPortrait: Bool

    public init(landmarks: [CGPoint?], gesture: GKGesture, videoSize: CGSize, isPortrait: Bool) {
        self.landmarks  = landmarks
        self.gesture    = gesture
        self.videoSize  = videoSize
        self.isPortrait = isPortrait
    }
    public func makeUIView(context: Context) -> GKSkeletonView { GKSkeletonView() }
    public func updateUIView(_ v: GKSkeletonView, context: Context) {
        v.videoSize  = videoSize
        v.isPortrait = isPortrait
        v.gesture    = gesture
        v.landmarks  = landmarks
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: iOS: Practice VM
// ─────────────────────────────────────────────────────────────────────────────

@MainActor
public final class GKPracticeVM: ObservableObject {
    @Published public var currentGesture: GKGesture  = .none
    @Published public var confidence:     Float      = 0
    @Published public var landmarks:      [CGPoint?] = []
    @Published public var videoSize:      CGSize     = .init(width: 1280, height: 720)
    @Published public var fpsText:        String     = "— fps"
    @Published public var isPortrait:     Bool       = true
    @Published public var cursorPosition: CGPoint    = .zero
    @Published public var scrollOffset:   CGFloat    = 0

    public let session = AVCaptureSession()
    private var core: _GKPracticeCore?

    public init() {}

    public func start() {
        let c = _GKPracticeCore(session: session)
        core = c
        Task { [weak self] in
            await c.setCallbacks(onResult: { [weak self] g, conf, lm, fs, anchor, tipY, tipX in
                Task { @MainActor [weak self] in
                    guard let s = self else { return }
                    s.currentGesture = g
                    s.confidence     = conf
                    s.landmarks      = lm
                    s.videoSize      = fs
                    s.cursorPosition = anchor
                    s.scrollOffset   = tipY
                }
            }, onFPS: { [weak self] t in
                Task { @MainActor [weak self] in self?.fpsText = t }
            })
        }
        Task.detached { await c.start() }
    }

    public func stop() {
        let c = core; core = nil
        Task.detached { await c?.stop() }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: iOS: Practice core actor
// ─────────────────────────────────────────────────────────────────────────────

actor _GKPracticeCore: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {

    private var onResult: ((GKGesture, Float, [CGPoint?], CGSize, CGPoint, CGFloat, CGFloat) -> Void)?
    private var onFPS:    ((String) -> Void)?

    func setCallbacks(
        onResult: ((GKGesture, Float, [CGPoint?], CGSize, CGPoint, CGFloat, CGFloat) -> Void)?,
        onFPS: ((String) -> Void)?
    ) {
        self.onResult = onResult
        self.onFPS = onFPS
    }

    private func emitResult(_ g: GKGesture, _ conf: Float, _ lm: [CGPoint?], _ size: CGSize,
                            _ anchor: CGPoint, _ tipY: CGFloat, _ tipX: CGFloat) {
        onResult?(g, conf, lm, size, anchor, tipY, tipX)
    }

    private func emitFPS(_ text: String) {
        onFPS?(text)
    }

    private let session: AVCaptureSession
    private let vOut  = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "gk.practice", qos: .userInteractive)
    private var fCnt  = 0
    private var fTime = Date()

    init(session: AVCaptureSession) { self.session = session }

    func start() {
        let s = session; let o = vOut; let q = queue
        let delegate = self
        q.async {
            guard !s.isRunning else { return }
            s.beginConfiguration()
            s.sessionPreset = .hd1280x720
            for inp in s.inputs  { s.removeInput(inp) }
            for out in s.outputs { s.removeOutput(out) }
            guard
                let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                let inp = try? AVCaptureDeviceInput(device: dev),
                s.canAddInput(inp)
            else { s.commitConfiguration(); return }
            s.addInput(inp)
            o.setSampleBufferDelegate(delegate, queue: q)
            o.alwaysDiscardsLateVideoFrames = true
            guard s.canAddOutput(o) else { s.commitConfiguration(); return }
            s.addOutput(o)
            o.connection(with: .video)?.isVideoMirrored = false
            s.commitConfiguration()
            s.startRunning()
        }
    }

    func stop() {
        session.stopRunning()
    }

    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let bW = CGFloat(CVPixelBufferGetWidth(pb))
        let bH = CGFloat(CVPixelBufferGetHeight(pb))

        let req = VNDetectHumanHandPoseRequest()
        req.maximumHandCount = 1
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        guard (try? handler.perform([req])) != nil, let obs = req.results?.first else {
            Task { [weak self] in
                await self?.emitResult(.none, 0, [], CGSize(width: bW, height: bH),
                                       .zero, 0, 0)
                await self?._tickFPS()
            }
            return
        }

        let lm = gkBuildLandmarks(from: obs)
        let mirrored = lm.map { $0.map { CGPoint(x: 1.0 - $0.x, y: $0.y) } }

        Task { [weak self] in
            if let res = gkClassify(landmarks: lm) {
                await self?.emitResult(res.gesture, res.avgConf, mirrored,
                                       CGSize(width: bW, height: bH),
                                       res.anchor, res.tipRelY, res.tipRelX)
            } else {
                await self?.emitResult(.none, 0, [], CGSize(width: bW, height: bH),
                                       .zero, 0, 0)
            }
            await self?._tickFPS()
        }
    }

    private func _tickFPS() {
        fCnt += 1
        let now = Date()
        guard now.timeIntervalSince(fTime) >= 1 else { return }
        let t = String(format: "%.0f fps", Double(fCnt) / now.timeIntervalSince(fTime))
        fCnt = 0; fTime = now
        emitFPS(t)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: iOS: Practice SwiftUI view
// ─────────────────────────────────────────────────────────────────────────────

public struct GesturePracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm = GKPracticeVM()
    @State private var selected: GKPracticeCard? = nil
    @State private var demoScrollOffset: CGFloat = 0

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let portrait = geo.size.height > geo.size.width
            ZStack {
                Color.black.ignoresSafeArea()
                if portrait {
                    portraitBody(geo: geo)
                } else {
                    landscapeBody(geo: geo)
                }
            }
            .onAppear {
                vm.isPortrait = portrait
                vm.start()
            }
            .onDisappear { vm.stop() }
            .onChange(of: geo.size) { _, _ in
                vm.isPortrait = geo.size.height > geo.size.width
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private func portraitBody(geo: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            topBar
            cameraPane(portrait: true)
            cardSection
            Spacer(minLength: 8)
        }
    }

    private func landscapeBody(geo: GeometryProxy) -> some View {
        HStack(spacing: 0) {
            cameraPane(portrait: false)
                .frame(width: geo.size.width * 0.56)
            VStack(spacing: 0) {
                topBar
                cardSection
                Spacer(minLength: 8)
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundColor(.white.opacity(0.7))
            }
            Spacer()
            VStack(spacing: 2) {
                Text("Practice Gestures")
                    .font(.headline).foregroundColor(.white)
                Text("Point front camera at your hand")
                    .font(.caption2).foregroundColor(.white.opacity(0.45))
            }
            Spacer()
            Text(vm.fpsText)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.white.opacity(0.3))
                .frame(width: 48, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private func cameraPane(portrait: Bool) -> some View {
        GeometryReader { _ in
            ZStack {
                GKCameraPreview(session: vm.session)
                    .clipped()
                    .cornerRadius(16)

                GKSkeletonOverlay(
                    landmarks:  vm.landmarks,
                    gesture:    vm.currentGesture,
                    videoSize:  vm.videoSize,
                    isPortrait: portrait
                )
                .cornerRadius(16)
                .allowsHitTesting(false)

                // Demo cursor dot
                if !vm.landmarks.isEmpty {
                    Circle()
                        .fill(cursorColor)
                        .frame(width: 24, height: 24)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .position(x: vm.cursorPosition.x * (portrait ? 300 : 400),
                                  y: vm.cursorPosition.y * (portrait ? 400 : 300))
                        .opacity(0.7)
                }

                if vm.landmarks.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "hand.raised.slash")
                            .font(.system(size: 32))
                            .foregroundColor(.white.opacity(0.3))
                        Text("No hand detected")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.3))
                    }
                }

                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        gestureBadge.padding(12)
                    }
                }
            }
        }
        .aspectRatio(portrait ? 3.0/4.0 : 4.0/3.0, contentMode: .fit)
        .padding(10)
    }
    
    private var cursorColor: Color {
        switch vm.currentGesture {
        case .move:       return .green
        case .leftClick:  return .blue
        case .rightClick: return .orange
        case .hold:       return .red
        case .scrolling:  return .cyan
        default:          return .gray
        }
    }

    private var gestureBadge: some View {
        Group {
            if vm.currentGesture != .none {
                let matched = selected.map { vm.currentGesture == $0.gesture } ?? false
                HStack(spacing: 5) {
                    Circle()
                        .fill(matched ? Color.green : Color.white.opacity(0.25))
                        .frame(width: 7, height: 7)
                    Text(vm.currentGesture.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                    Text(String(format: "%.0f%%", vm.confidence * 100))
                        .font(.system(size: 9))
                        .foregroundColor(.white.opacity(0.55))
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(matched ? Color.green.opacity(0.82) : Color.black.opacity(0.60))
                        .overlay(Capsule().stroke(
                            matched ? Color.green : Color.white.opacity(0.12), lineWidth: 1))
                )
            }
        }
    }

    private var cardSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tap a card to practice")
                    .font(.subheadline).fontWeight(.semibold).foregroundColor(.white)
                Spacer()
                if selected != nil {
                    Button("Clear") { withAnimation { selected = nil } }
                        .font(.caption).foregroundColor(.orange)
                }
            }
            .padding(.horizontal, 14)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(GKPracticeCard.all) { card in
                        cardChip(
                            card: card,
                            isSelected: selected?.id == card.id,
                            isDetected: vm.currentGesture == card.gesture
                        )
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }

            if let card = selected {
                instructionBox(card: card)
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            
            // Demo scroll area
            if vm.currentGesture == .scrolling || selected?.gesture == .scrolling {
                scrollDemoArea
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
            }
        }
        .animation(.spring(duration: 0.28), value: selected?.id)
        .padding(.top, 8)
    }
    
    private var scrollDemoArea: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Scroll Demo")
                .font(.caption).fontWeight(.semibold).foregroundColor(.white.opacity(0.6))
            
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 12) {
                    ForEach(0..<20) { i in
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.cyan.opacity(0.3))
                            .frame(width: 60, height: 60)
                            .overlay(Text("\(i)").foregroundColor(.white))
                    }
                }
                .padding(8)
            }
            .frame(height: 80)
            .background(Color.white.opacity(0.05))
            .cornerRadius(10)
            
            Text(vm.currentGesture == .scrolling ? "Scroll active: \(String(format: "%.2f", vm.scrollOffset))" : "Use point gesture to scroll")
                .font(.caption2).foregroundColor(.white.opacity(0.4))
        }
    }

    private func cardChip(card: GKPracticeCard, isSelected: Bool, isDetected: Bool) -> some View {
        Button {
            withAnimation(.spring(duration: 0.22)) {
                selected = (isSelected ? nil : card)
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(isDetected ? card.color.opacity(0.25) : Color.white.opacity(0.07))
                        .frame(width: 50, height: 50)
                        .overlay(
                            Circle().stroke(
                                isDetected ? card.color : (isSelected ? card.color.opacity(0.5) : Color.clear),
                                lineWidth: isDetected ? 2.5 : 1.5
                            )
                        )
                    Text(card.emoji).font(.system(size: 24))
                }
                Text(card.title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(isSelected ? card.color : .white.opacity(0.85))
                    .multilineTextAlignment(.center)
                Text(card.subtitle)
                    .font(.system(size: 8))
                    .foregroundColor(.white.opacity(0.4))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(width: 76)
            .padding(.vertical, 10).padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isSelected ? card.color.opacity(0.13) : Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .stroke(isSelected ? card.color.opacity(0.40) : Color.clear, lineWidth: 1.5)
                    )
            )
        }
        .buttonStyle(.plain)
        .scaleEffect(isDetected ? 1.06 : 1.0)
        .animation(.spring(duration: 0.18), value: isDetected)
    }

    private func instructionBox(card: GKPracticeCard) -> some View {
        let isDetected = vm.currentGesture == card.gesture
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(card.emoji).font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title)
                        .font(.subheadline).fontWeight(.bold).foregroundColor(.white)
                    Text(card.subtitle)
                        .font(.caption2).foregroundColor(.white.opacity(0.5))
                }
                Spacer()
                if isDetected {
                    Label("Detected!", systemImage: "checkmark.circle.fill")
                        .font(.caption).fontWeight(.semibold).foregroundColor(.green)
                        .transition(.scale.combined(with: .opacity))
                }
            }

            Divider().background(Color.white.opacity(0.08))

            ForEach(Array(card.steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .top, spacing: 6) {
                    Text("\(i + 1).")
                        .font(.caption2).foregroundColor(card.color).frame(width: 16)
                    Text(step)
                        .font(.caption2).foregroundColor(.white.opacity(0.80))
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.white.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(isDetected ? card.color.opacity(0.5) : Color.white.opacity(0.09),
                                lineWidth: 1)
                )
        )
        .animation(.spring(duration: 0.22), value: isDetected)
    }
}

#endif // os(iOS)

// ═════════════════════════════════════════════════════════════════════════════
// MARK: - macOS ONLY
// ═════════════════════════════════════════════════════════════════════════════

#if os(macOS)

// ─────────────────────────────────────────────────────────────────────────────
// MARK: macOS: Skeleton draw view
// ─────────────────────────────────────────────────────────────────────────────

public final class GKSkeletonView: NSView {
    public var landmarks: [CGPoint?] = [] { didSet { needsDisplay = true } }
    public var gesture:   GKGesture  = .none { didSet { needsDisplay = true } }
    public var videoSize: CGSize     = .init(width: 1280, height: 720)

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }
    required init?(coder: NSCoder) { fatalError() }

    public override func draw(_ rect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, !landmarks.isEmpty else { return }
        GKSkeletonRenderer.draw(ctx: ctx, landmarks: landmarks, gesture: gesture,
                                videoSize: videoSize, viewBounds: bounds, isPortrait: false)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: macOS: Virtual cursor overlay (instead of system cursor)
// ─────────────────────────────────────────────────────────────────────────────

public final class GKMacCursorController {
    public static let shared = GKMacCursorController()
    private init() {}

    private var subs     = Set<AnyCancellable>()
    private var active   = false
    private var smooth   = CGPoint.zero
    private let kSmooth: CGFloat = 0.30
    private var lC = 0, rC = 0, fC = 0
    private var lastL  = Date.distantPast, lastR = Date.distantPast
    private var dragging = false
    
    // Scroll smoothing
    private var scrollVelocityY: CGFloat = 0
    private var scrollVelocityX: CGFloat = 0
    private var lastScrollTime = Date()
    
    // Virtual cursor window
    private var cursorWindow: NSWindow?
    private var cursorDot: NSView?

    public func activate() {
        guard !active else { return }
        active = true
        
        // Create virtual cursor window
        createCursorWindow()
        
        Publishers.CombineLatest4(
            HandGestureManager.shared.$currentGesture,
            HandGestureManager.shared.$anchorPoint,
            HandGestureManager.shared.$tipRelY,
            HandGestureManager.shared.$tipRelX
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] g, a, tRelY, tRelX in
            self?.tick(g: g, a: a, tipRelY: tRelY, tipRelX: tRelX)
        }
        .store(in: &subs)
    }

    public func deactivate() {
        active = false
        subs.removeAll()
        if dragging { endDrag() }
        cursorWindow?.close()
        cursorWindow = nil
        cursorDot = nil
    }
    
    private func createCursorWindow() {
        guard let screen = NSScreen.main else { return }
        let size = NSSize(width: 36, height: 36)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .screenSaver
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary]
        
        let dot = NSView(frame: NSRect(origin: .zero, size: size))
        dot.wantsLayer = true
        dot.layer?.cornerRadius = size.width / 2
        dot.layer?.borderWidth = 2.5
        dot.layer?.borderColor = NSColor.white.cgColor
        dot.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.72).cgColor
        dot.layer?.shadowColor = NSColor.black.cgColor
        dot.layer?.shadowOpacity = 0.5
        dot.layer?.shadowRadius = 6
        dot.layer?.shadowOffset = .zero
        
        window.contentView = dot
        window.setFrameOrigin(NSPoint(x: screen.frame.midX - 18, y: screen.frame.midY - 18))
        window.orderFront(nil)
        
        cursorWindow = window
        cursorDot = dot
    }

    private func tick(g: GKGesture, a: CGPoint, tipRelY: CGFloat, tipRelX: CGFloat) {
        guard active, HandGestureManager.shared.isEnabled else { return }
        guard let scr = NSScreen.main, let window = cursorWindow else { return }
        let sw = scr.frame.width, sh = scr.frame.height

        // Map coordinates
        let mx = max(0, min(1, ((1.0 - a.x) - 0.15) / 0.70))
        let my = max(0, min(1, (a.y - 0.10) / 0.80))

        let tx = mx * sw
        let ty = my * sh

        smooth = CGPoint(
            x: smooth.x + (tx - smooth.x) * kSmooth,
            y: smooth.y + (ty - smooth.y) * kSmooth
        )
        let cp = CGPoint(x: max(0, min(sw, smooth.x)), y: max(0, min(sh, smooth.y)))

        // Update cursor position
        window.setFrameOrigin(NSPoint(x: cp.x - 18, y: cp.y - 18))
        
        // Update cursor color
        let col: NSColor
        switch g {
        case .move, .none: col = .systemGreen
        case .leftClick:   col = .systemBlue
        case .rightClick:  col = .systemOrange
        case .hold:        col = .systemRed
        case .scrolling:   col = .systemCyan
        }
        cursorDot?.layer?.backgroundColor = col.withAlphaComponent(0.72).cgColor

        switch g {
        case .move, .none:
            lC = 0; rC = 0; fC = max(0, fC - 2)
            if dragging { endDrag() }
            scrollVelocityY = 0
            scrollVelocityX = 0

        case .leftClick:
            lC = min(lC + 1, 60)
            if lC == 5 {
                let now = Date()
                if now.timeIntervalSince(lastL) > 0.50 {
                    lastL = now
                    simulateClick(at: cp)
                }
            }
            rC = 0

        case .rightClick:
            rC = min(rC + 1, 60)
            if rC == 5 {
                let now = Date()
                if now.timeIntervalSince(lastR) > 0.65 {
                    lastR = now; rC = 0
                    simulateRightClick(at: cp)
                }
            }
            lC = 0

        case .hold:
            fC = min(fC + 1, 120); lC = 0; rC = 0
            if !dragging && fC >= 6 { startDrag() }

        case .scrolling:
            lC = 0; rC = 0
            
            let now = Date()
            let dt = min(0.1, now.timeIntervalSince(lastScrollTime))
            lastScrollTime = now

            let deadZone: CGFloat = 0.25
            let maxSpeed: CGFloat = 25.0
            
            if abs(tipRelY) > deadZone {
                let direction: CGFloat = tipRelY > 0 ? 1 : -1
                let intensity = (abs(tipRelY) - deadZone) / (0.8 - deadZone)
                let targetVelocity = direction * intensity * maxSpeed
                scrollVelocityY = scrollVelocityY + (targetVelocity - scrollVelocityY) * (dt * 8)
            } else {
                scrollVelocityY = scrollVelocityY * 0.92
            }
            
            if abs(tipRelX) > deadZone {
                let direction: CGFloat = tipRelX > 0 ? -1 : 1
                let intensity = (abs(tipRelX) - deadZone) / (0.8 - deadZone)
                let targetVelocity = direction * intensity * maxSpeed
                scrollVelocityX = scrollVelocityX + (targetVelocity - scrollVelocityX) * (dt * 8)
            } else {
                scrollVelocityX = scrollVelocityX * 0.92
            }
            
            if abs(scrollVelocityY) > 0.5 || abs(scrollVelocityX) > 0.5 {
                let dy = scrollVelocityY * dt * 60
                let dx = scrollVelocityX * dt * 60
                simulateScroll(dy: dy, dx: dx)
            }
        }

        if g != .leftClick  { lC = 0 }
        if g != .rightClick { rC = 0 }
        if g != .hold       { fC = max(0, fC - 2) }
    }
    
    private func simulateClick(at pos: CGPoint) {
        animateCursorTap()
        
        // Post mouse events
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(mouseEventSource: src, mouseType: .leftMouseDown,
                                  mouseCursorPosition: pos, mouseButton: .left),
              let up = CGEvent(mouseEventSource: src, mouseType: .leftMouseUp,
                                mouseCursorPosition: pos, mouseButton: .left) else { return }
        down.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            up.post(tap: .cghidEventTap)
        }
    }
    
    private func simulateRightClick(at pos: CGPoint) {
        animateCursorTap()
        let src = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(mouseEventSource: src, mouseType: .rightMouseDown,
                                  mouseCursorPosition: pos, mouseButton: .right),
              let up = CGEvent(mouseEventSource: src, mouseType: .rightMouseUp,
                                mouseCursorPosition: pos, mouseButton: .right) else { return }
        down.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            up.post(tap: .cghidEventTap)
        }
    }
    
    private func simulateScroll(dy: CGFloat, dx: CGFloat) {
        let src = CGEventSource(stateID: .hidSystemState)
        if dy != 0 {
            CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1,
                    wheel1: Int32(dy), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        }
        if dx != 0 {
            CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2,
                    wheel1: 0, wheel2: Int32(dx), wheel3: 0)?.post(tap: .cghidEventTap)
        }
    }
    
    private func animateCursorTap() {
        guard let layer = cursorDot?.layer else { return }
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.fromValue = 1.0
        anim.toValue = 1.35
        anim.duration = 0.10
        anim.autoreverses = true
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "tap")
    }
    
    private func startDrag() {
        dragging = true
        guard let layer = cursorDot?.layer else { return }
        let anim = CABasicAnimation(keyPath: "transform.scale")
        anim.toValue = 1.20
        anim.duration = 0.15
        anim.fillMode = .forwards
        anim.isRemovedOnCompletion = false
        anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(anim, forKey: "drag")
        
        // Post mouse down for drag
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: src, mouseType: .leftMouseDown,
                mouseCursorPosition: smooth, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    
    private func endDrag() {
        dragging = false
        cursorDot?.layer?.removeAnimation(forKey: "drag")
        
        // Post mouse up
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: src, mouseType: .leftMouseUp,
                mouseCursorPosition: smooth, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: macOS: Camera preview NSView + SwiftUI wrapper
// ─────────────────────────────────────────────────────────────────────────────

public final class GKPreviewNSView: NSView {
    private let pl = AVCaptureVideoPreviewLayer()
    public var session: AVCaptureSession? { get { pl.session } set { pl.session = newValue } }
    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        pl.videoGravity = .resizeAspectFill
        pl.connection?.automaticallyAdjustsVideoMirroring = false
        pl.connection?.isVideoMirrored = true
        layer?.addSublayer(pl)
    }
    required init?(coder: NSCoder) { fatalError() }
    public override func layout() { super.layout(); pl.frame = bounds }
}

public struct GKCameraPreview: NSViewRepresentable {
    public let session: AVCaptureSession
    public init(session: AVCaptureSession) { self.session = session }
    public func makeNSView(context: Context) -> GKPreviewNSView {
        let v = GKPreviewNSView(); v.session = session; return v
    }
    public func updateNSView(_ v: GKPreviewNSView, context: Context) {}
}

public struct GKSkeletonOverlay: NSViewRepresentable {
    public let landmarks: [CGPoint?]
    public let gesture:   GKGesture
    public let videoSize: CGSize
    public init(landmarks: [CGPoint?], gesture: GKGesture, videoSize: CGSize) {
        self.landmarks = landmarks; self.gesture = gesture; self.videoSize = videoSize
    }
    public func makeNSView(context: Context) -> GKSkeletonView { GKSkeletonView() }
    public func updateNSView(_ v: GKSkeletonView, context: Context) {
        v.videoSize = videoSize; v.gesture = gesture; v.landmarks = landmarks
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: macOS: Practice VM
// ─────────────────────────────────────────────────────────────────────────────

@MainActor
public final class GKPracticeVM: ObservableObject {
    @Published public var currentGesture: GKGesture  = .none
    @Published public var confidence:     Float      = 0
    @Published public var landmarks:      [CGPoint?] = []
    @Published public var videoSize:      CGSize     = .init(width: 1280, height: 720)
    @Published public var fpsText:        String     = "— fps"
    @Published public var cursorPosition: CGPoint    = .zero
    @Published public var scrollOffset:   CGFloat    = 0

    public let session = AVCaptureSession()
    private var core: _GKPracticeCore?

    public init() {}

    public func start() {
        let c = _GKPracticeCore(session: session)
        core = c
        Task { [weak self] in
            await c.setCallbacks(onResult: { [weak self] g, conf, lm, fs, anchor, tipY, tipX in
                Task { @MainActor [weak self] in
                    guard let s = self else { return }
                    s.currentGesture = g
                    s.confidence     = conf
                    s.landmarks      = lm
                    s.videoSize      = fs
                    s.cursorPosition = anchor
                    s.scrollOffset   = tipY
                }
            }, onFPS: { [weak self] t in
                Task { @MainActor [weak self] in self?.fpsText = t }
            })
        }
        Task.detached { await c.start() }
    }

    public func stop() {
        let c = core; core = nil
        Task.detached { await c?.stop() }
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: macOS: Practice core actor
// ─────────────────────────────────────────────────────────────────────────────

actor _GKPracticeCore: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {

    private var onResult: ((GKGesture, Float, [CGPoint?], CGSize, CGPoint, CGFloat, CGFloat) -> Void)?
    private var onFPS:    ((String) -> Void)?

    func setCallbacks(
        onResult: ((GKGesture, Float, [CGPoint?], CGSize, CGPoint, CGFloat, CGFloat) -> Void)?,
        onFPS: ((String) -> Void)?
    ) {
        self.onResult = onResult
        self.onFPS = onFPS
    }

    private func emitResult(_ g: GKGesture, _ conf: Float, _ lm: [CGPoint?], _ size: CGSize,
                            _ anchor: CGPoint, _ tipY: CGFloat, _ tipX: CGFloat) {
        onResult?(g, conf, lm, size, anchor, tipY, tipX)
    }

    private func emitFPS(_ text: String) {
        onFPS?(text)
    }

    private let session: AVCaptureSession
    private let vOut  = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "gk.mac.practice", qos: .userInteractive)
    private var fCnt  = 0
    private var fTime = Date()

    init(session: AVCaptureSession) { self.session = session }

    func start() {
        let s = session; let o = vOut; let q = queue; let delegate = self
        q.async {
            guard !s.isRunning else { return }
            s.beginConfiguration()
            s.sessionPreset = .hd1280x720
            for inp in s.inputs  { s.removeInput(inp) }
            for out in s.outputs { s.removeOutput(out) }
            guard
                let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                let inp = try? AVCaptureDeviceInput(device: dev),
                s.canAddInput(inp)
            else { s.commitConfiguration(); return }
            s.addInput(inp)
            o.setSampleBufferDelegate(delegate, queue: q)
            o.alwaysDiscardsLateVideoFrames = true
            guard s.canAddOutput(o) else { s.commitConfiguration(); return }
            s.addOutput(o)
            o.connection(with: .video)?.isVideoMirrored = false
            s.commitConfiguration()
            s.startRunning()
        }
    }

    func stop() { session.stopRunning() }

    nonisolated func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let bW = CGFloat(CVPixelBufferGetWidth(pb))
        let bH = CGFloat(CVPixelBufferGetHeight(pb))

        let req = VNDetectHumanHandPoseRequest(); req.maximumHandCount = 1
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        guard (try? handler.perform([req])) != nil, let obs = req.results?.first else {
            Task { [weak self] in
                await self?.emitResult(.none, 0, [], CGSize(width: bW, height: bH),
                                       .zero, 0, 0)
                await self?._tickFPS()
            }
            return
        }

        let lm = gkBuildLandmarks(from: obs)
        let mirrored = lm.map { $0.map { CGPoint(x: 1.0 - $0.x, y: $0.y) } }

        Task { [weak self] in
            if let res = gkClassify(landmarks: lm) {
                await self?.emitResult(res.gesture, res.avgConf, mirrored,
                                       CGSize(width: bW, height: bH),
                                       res.anchor, res.tipRelY, res.tipRelX)
            } else {
                await self?.emitResult(.none, 0, [], CGSize(width: bW, height: bH),
                                       .zero, 0, 0)
            }
            await self?._tickFPS()
        }
    }

    private func _tickFPS() {
        fCnt += 1
        let now = Date()
        guard now.timeIntervalSince(fTime) >= 1 else { return }
        let t = String(format: "%.0f fps", Double(fCnt) / now.timeIntervalSince(fTime))
        fCnt = 0; fTime = now
        emitFPS(t)
    }
}

// ─────────────────────────────────────────────────────────────────────────────
// MARK: macOS: Practice SwiftUI view
// ─────────────────────────────────────────────────────────────────────────────

public struct GesturePracticeView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm  = GKPracticeVM()
    @State private var sel: GKPracticeCard? = nil

    public init() {}

    public var body: some View {
        HStack(spacing: 0) {
            ZStack {
                GKCameraPreview(session: vm.session)
                    .cornerRadius(12).clipped()
                GKSkeletonOverlay(landmarks: vm.landmarks, gesture: vm.currentGesture,
                                  videoSize: vm.videoSize)
                    .cornerRadius(12).allowsHitTesting(false)
                
                // Virtual cursor dot
                if !vm.landmarks.isEmpty {
                    Circle()
                        .fill(cursorColor)
                        .frame(width: 24, height: 24)
                        .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        .position(x: vm.cursorPosition.x * 440,
                                  y: vm.cursorPosition.y * 330)
                        .opacity(0.7)
                }
                
                if vm.landmarks.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "hand.raised.slash")
                            .font(.system(size: 32)).foregroundColor(.white.opacity(0.3))
                        Text("No hand detected")
                            .font(.callout).foregroundColor(.white.opacity(0.3))
                    }
                }
                VStack { Spacer(); HStack { Spacer(); macBadge.padding(12) } }
            }
            .frame(width: 440, height: 330).padding(12)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Practice Gestures").font(.headline)
                    Spacer()
                    Text(vm.fpsText)
                        .font(.system(size: 11, design: .monospaced)).foregroundColor(.secondary)
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                    }.buttonStyle(.plain).padding(.leading, 6)
                }
                .padding([.horizontal, .top], 14).padding(.bottom, 8)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 6) {
                        ForEach(GKPracticeCard.all) { card in
                            macRow(card: card,
                                   isSelected: sel?.id == card.id,
                                   isDetected: vm.currentGesture == card.gesture)
                        }
                        if let card = sel {
                            macInstr(card: card).padding(.top, 4)
                        }
                        
                        if vm.currentGesture == .scrolling || sel?.gesture == .scrolling {
                            macScrollDemo.padding(.top, 8)
                        }
                    }.padding(.horizontal, 10)
                }
                Spacer(minLength: 10)
            }
            .frame(width: 240)
            .background(Color(NSColor.windowBackgroundColor))
        }
        .background(Color.black)
        .onAppear  { vm.start() }
        .onDisappear { vm.stop() }
    }
    
    private var cursorColor: Color {
        switch vm.currentGesture {
        case .move:       return .green
        case .leftClick:  return .blue
        case .rightClick: return .orange
        case .hold:       return .red
        case .scrolling:  return .cyan
        default:          return .gray
        }
    }

    private var macBadge: some View {
        Group {
            if vm.currentGesture != .none {
                let m = sel.map { vm.currentGesture == $0.gesture } ?? false
                HStack(spacing: 5) {
                    Circle().fill(m ? Color.green : Color.white.opacity(0.2)).frame(width: 6, height: 6)
                    Text(vm.currentGesture.rawValue)
                        .font(.system(size: 12, weight: .semibold)).foregroundColor(.white)
                    Text(String(format: "%.0f%%", vm.confidence * 100))
                        .font(.system(size: 10)).foregroundColor(.white.opacity(0.5))
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(m ? Color.green.opacity(0.82) : Color.black.opacity(0.58)))
            }
        }
    }

    private func macRow(card: GKPracticeCard, isSelected: Bool, isDetected: Bool) -> some View {
        Button { withAnimation { sel = isSelected ? nil : card } } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(isDetected ? card.color.opacity(0.20) : Color.secondary.opacity(0.10))
                        .frame(width: 36, height: 36)
                        .overlay(Circle().stroke(isDetected ? card.color : Color.clear, lineWidth: 2))
                    Text(card.emoji).font(.system(size: 18))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title).font(.system(size: 13, weight: .semibold))
                    Text(card.subtitle).font(.system(size: 11)).foregroundColor(.secondary)
                }
                Spacer()
                if isDetected {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                }
            }
            .padding(.vertical, 7).padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 10)
                .fill(isSelected ? card.color.opacity(0.12) : Color.clear))
        }
        .buttonStyle(.plain)
        .animation(.spring(duration: 0.18), value: isDetected)
    }

    private func macInstr(card: GKPracticeCard) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How to: \(card.title)")
                .font(.caption).fontWeight(.semibold).foregroundColor(.secondary)
            ForEach(Array(card.steps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .top, spacing: 4) {
                    Text("\(i + 1).").font(.caption2).foregroundColor(card.color).frame(width: 14)
                    Text(step).font(.caption2).foregroundColor(.primary)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(card.color.opacity(0.08))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .stroke(card.color.opacity(0.25), lineWidth: 1))
        )
    }
    
    private var macScrollDemo: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Scroll Demo")
                .font(.caption).fontWeight(.semibold).foregroundColor(.secondary)
            
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 8) {
                    ForEach(0..<15) { i in
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.cyan.opacity(0.3))
                            .frame(width: 50, height: 50)
                            .overlay(Text("\(i)").foregroundColor(.white))
                    }
                }
                .padding(6)
            }
            .frame(height: 70)
            .background(Color.secondary.opacity(0.1))
            .cornerRadius(8)
            
            Text(vm.currentGesture == .scrolling ? "Scroll: \(String(format: "%.2f", vm.scrollOffset))" : "Use point gesture")
                .font(.caption2).foregroundColor(.secondary)
        }
    }
}

#endif // os(macOS)
