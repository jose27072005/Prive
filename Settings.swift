// Settings.swift
// iOS only — integrates HandGestureKit.swift types.
// Call GKCursorOverlay.shared.install(in: window) once at app launch.

import SwiftUI
import AVFoundation
import Combine
import LocalAuthentication



// MARK: - Accounts List View

struct AccountsListView: View {
    @ObservedObject var authViewModel: AuthViewModel
    @ObservedObject var voiceManager:  VoiceAssistantManager
    @Environment(\.dismiss) var dismiss
    @State private var showingAddAccount = false
    @State private var selectedAccount: AppUser?

    var body: some View {
        NavigationView {
            List {
                if let cu = authViewModel.currentUser {
                    Section(header: Text("Current Account")) {
                        AccountRow(account: cu, isCurrent: true, onSelect: {})
                    }
                }

                let others = authViewModel.availableAccounts.filter {
                    $0.id != authViewModel.currentUser?.id
                }
                if !others.isEmpty {
                    Section(header: Text("Other Accounts")) {
                        ForEach(others) { acc in
                            Button {
                                HapticHelper.triggerHaptic(style: .light)
                                selectedAccount = acc
                            } label: {
                                AccountRow(account: acc, isCurrent: false, onSelect: {})
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Section {
                    Button {
                        HapticHelper.triggerHaptic(style: .light)
                        showingAddAccount = true
                    } label: {
                        HStack {
                            Image(systemName: "person.badge.plus").foregroundColor(.blue)
                            Text("Add Another Account").foregroundColor(.blue)
                            Spacer()
                            if authViewModel.availableAccounts.count >= 3 {
                                Text("Max 3").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    .disabled(authViewModel.availableAccounts.count >= 3)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Switch Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(isPresented: $showingAddAccount) {
                AddAccountView(authViewModel: authViewModel)
            }
            .onChange(of: selectedAccount) { _, newValue in
                guard let acc = newValue, acc.id != authViewModel.currentUser?.id else {
                    selectedAccount = nil; return
                }
                if voiceManager.isVoiceModeActive { voiceManager.deactivateVoiceMode() }
                authViewModel.switchAccount(to: acc)
                selectedAccount = nil
                dismiss()
            }
        }
    }
}

// MARK: - Settings View

struct SettingsView: View {
    @ObservedObject var authViewModel: AuthViewModel
    @StateObject private var voiceManager = VoiceAssistantManager.shared
    @ObservedObject private var gestureManager = HandGestureManager.shared

    @State private var showingAbout            = false
    @State private var showingAddAccount       = false
    @State private var showingSignOutAlert     = false
    @State private var showingAccountsList     = false
    @State private var showingPIVIChat         = false
    @State private var showingGesturePractice  = false
    @State private var selectedAccount: AppUser?

    @AppStorage("isBiometricEnabled")   private var isBiometricEnabled   = false
    @AppStorage("isHandGestureEnabled") private var isHandGestureEnabled  = false
    @AppStorage("isHandFunModeEnabled") private var isHandFunModeEnabled  = false

    @State private var showingBiometricAlert = false
    @State private var biometricAlertMessage = ""

    @Environment(\.dismiss) var dismiss

    var body: some View {
        List {
            currentAccountSection
            accountsSection
            biometricSection
            handGestureSection
            piviSection
            settingsSection
            helpSection
            legalSection
            signOutSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.large)
        .overlay(alignment: .top) {
            if let n = voiceManager.currentNotification {
                VoiceNotificationView(notification: n) {
                    voiceManager.dismissNotification()
                }
                .zIndex(1)
            }
        }
        .alert("Biometric Authentication", isPresented: $showingBiometricAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(biometricAlertMessage)
        }
        .alert("Sign Out", isPresented: $showingSignOutAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Sign Out", role: .destructive) {
                if voiceManager.isVoiceModeActive { voiceManager.deactivateVoiceMode() }
                HandGestureManager.shared.setEnabled(false)
                isHandGestureEnabled = false
                authViewModel.signOut()
                dismiss()
            }
        } message: {
            Text("Are you sure you want to sign out?")
        }
        .sheet(isPresented: $showingAbout)        { AboutView() }
        .sheet(isPresented: $showingAddAccount)   { AddAccountView(authViewModel: authViewModel) }
        .sheet(isPresented: $showingAccountsList) {
            AccountsListView(authViewModel: authViewModel, voiceManager: voiceManager)
        }
        .sheet(isPresented: $showingPIVIChat)     { NavigationView { PIVIChatView() } }
        .fullScreenCover(isPresented: $showingGesturePractice) {
            GesturePracticeView()
        }
        .onChange(of: selectedAccount) { _, newValue in
            guard let acc = newValue else { return }
            if acc.id != authViewModel.currentUser?.id {
                if voiceManager.isVoiceModeActive { voiceManager.deactivateVoiceMode() }
                authViewModel.switchAccount(to: acc)
            }
            selectedAccount = nil
        }
        .onAppear {
            if let ph = authViewModel.currentUser?.phoneNumber {
                authViewModel.loadAvailableAccounts(for: ph)
            }
            voiceManager.authViewModel = authViewModel
            if isHandGestureEnabled != HandGestureManager.shared.isEnabled {
                HandGestureManager.shared.setEnabled(isHandGestureEnabled)
            }
        }
    }

    // MARK: - Current account section
    private var currentAccountSection: some View {
        Section(header: Text("Current Account")) {
            if let cu = authViewModel.currentUser {
                HStack(spacing: 15) {
                    Circle()
                        .fill(Color.green.opacity(0.18))
                        .frame(width: 50, height: 50)
                        .overlay(
                            Text(String((cu.username ?? cu.phoneNumber).prefix(1).uppercased()))
                                .font(.title3).fontWeight(.bold).foregroundColor(.green)
                        )
                    VStack(alignment: .leading, spacing: 4) {
                        if let un = cu.username {
                            Text("@\(un)").font(.headline).fontWeight(.semibold)
                        } else {
                            Text("No username").font(.headline)
                        }
                        Text(cu.phoneNumber).font(.caption).foregroundColor(.secondary)
                        Text("Signed in").font(.caption2).foregroundColor(.green)
                    }
                }
                .padding(.vertical, 8)
            }
        }
    }

    // MARK: - Accounts section
    private var accountsSection: some View {
        Section(header: Text("Accounts")) {
            Button {
                HapticHelper.triggerHaptic(style: .light)
                showingAccountsList = true
            } label: {
                HStack {
                    iconBox("arrow.triangle.2.circlepath", color: .blue)
                    Text("Switch Account").foregroundColor(.primary)
                    Spacer()
                    Text("\(authViewModel.availableAccounts.count)/3")
                        .font(.caption).foregroundColor(.secondary)
                    chevron
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            if authViewModel.availableAccounts.count < 3 {
                Button {
                    HapticHelper.triggerHaptic(style: .light)
                    showingAddAccount = true
                } label: {
                    HStack {
                        iconBox("person.badge.plus", color: .green)
                        Text("Add Another Account").foregroundColor(.primary)
                        Spacer()
                        chevron
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Hand gesture section
    private var handGestureSection: some View {
        Section(header: Text("Hand Gesture Control")) {
            
            Toggle(isOn: $isHandGestureEnabled) {
                HStack {
                    iconBox("hand.raised.fill", color: isHandGestureEnabled ? .green : .gray)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hand Gesture Control")
                        Text(isHandGestureEnabled
                             ? "Active — cursor visible on screen"
                             : "Off — tap to enable")
                            .font(.caption)
                            .foregroundColor(isHandGestureEnabled ? .green : .secondary)
                    }
                }
            }
            .onChange(of: isHandGestureEnabled) { _, enabled in
                HapticHelper.triggerHaptic(style: .light)
                HandGestureManager.shared.setEnabled(enabled)
                if !enabled {
                    isHandFunModeEnabled = false
                }
            }

            if isHandGestureEnabled {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(gestureManager.currentGesture != .none
                                  ? Color.green.opacity(0.15)
                                  : Color.gray.opacity(0.10))
                            .frame(width: 38, height: 38)
                        Image(systemName: gestureManager.currentGesture != .none
                              ? "hand.raised.fill"
                              : "hand.raised.slash")
                            .font(.system(size: 16))
                            .foregroundColor(gestureManager.currentGesture != .none ? .green : .gray)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(gestureManager.currentGesture != .none
                             ? gestureManager.currentGesture.rawValue
                             : "No hand detected")
                            .font(.caption).fontWeight(.medium)
                            .foregroundColor(gestureManager.currentGesture != .none
                                             ? .primary : .secondary)
                        Text(gestureManager.currentGesture != .none
                             ? String(format: "Confidence: %.0f%%", gestureManager.confidence * 100)
                             : "Show your hand to the front camera")
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer()
                    cursorColorDot
                }
                .padding(.vertical, 4)

                Toggle(isOn: $isHandFunModeEnabled) {
                    HStack {
                        iconBox("party.popper.fill",
                                color: isHandFunModeEnabled ? .purple : .gray)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Fun Mode")
                            Text(isHandFunModeEnabled
                                 ? "Two-hand emoji effects ON"
                                 : "Off")
                                .font(.caption)
                                .foregroundColor(isHandFunModeEnabled ? .purple : .secondary)
                        }
                    }
                }
                .onChange(of: isHandFunModeEnabled) { _, _ in
                    HapticHelper.triggerHaptic(style: .light)
                }

                Button {
                    HapticHelper.triggerHaptic(style: .medium)
                    showingGesturePractice = true
                } label: {
                    HStack {
                        iconBox("figure.martial.arts", color: .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Practice Gestures").foregroundColor(.primary)
                            Text("Learn and test each gesture")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        chevron
                    }
                    .padding(.vertical, 4)
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Gesture Reference")
                        .font(.caption2).fontWeight(.semibold)
                        .foregroundColor(.secondary)
                        .padding(.bottom, 2)
                    legendRow("🖐",  "Open Hand",   "Move cursor",      .green)
                    legendRow("🤏",  "Pinch",       "Tap / Left click", .blue)
                    legendRow("✌️",  "Peace sign",  "Long press",       .orange)
                    legendRow("✊",  "Fist",         "Hold & drag",      .red)
                    legendRow("☝️",  "Point up/dn", "Scroll",           .cyan)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 4)

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.caption).foregroundColor(.blue)
                    Text("The coloured dot cursor is visible on screen while hand gesture control is active. Use Open Hand (🖐) to move it. Point finger up/down to scroll smoothly.")
                        .font(.caption).foregroundColor(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var cursorColorDot: some View {
        let col: Color
        switch gestureManager.currentGesture {
        case .move:       col = .green
        case .leftClick:  col = .blue
        case .rightClick: col = .orange
        case .hold:       col = .red
        case .scrolling:  col = .cyan
        default:          col = .gray
        }
        return Circle()
            .fill(col)
            .frame(width: 13, height: 13)
            .overlay(Circle().stroke(Color.white.opacity(0.22), lineWidth: 1))
            .shadow(color: col.opacity(0.5), radius: 3)
    }

    private func legendRow(_ emoji: String, _ label: String, _ action: String, _ col: Color) -> some View {
        HStack(spacing: 10) {
            Text(emoji).font(.system(size: 15)).frame(width: 24)
            Text(label).font(.caption).frame(width: 90, alignment: .leading)
            Text("→").font(.caption2).foregroundColor(.secondary)
            Text(action).font(.caption).foregroundColor(col)
        }
    }

    // MARK: - PIVI section
    private var piviSection: some View {
        Section(header: Text("PIVI Assistant")) {
            Toggle(isOn: $voiceManager.isVoiceModeActive) {
                HStack {
                    iconBox("waveform.circle.fill", color: .purple)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Voice Mode")
                        Text(voiceManager.isVoiceModeActive
                             ? "Active — say something!"
                             : "Off")
                            .font(.caption)
                            .foregroundColor(voiceManager.isVoiceModeActive ? .green : .secondary)
                    }
                }
            }
            .onChange(of: voiceManager.isVoiceModeActive) { _, v in
                v ? voiceManager.activateVoiceMode() : voiceManager.deactivateVoiceMode()
            }

            if voiceManager.isVoiceModeActive {
                Toggle(isOn: $voiceManager.isSpeakModeActive) {
                    HStack {
                        iconBox("speaker.wave.2.circle.fill", color: .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Voice Feedback")
                            Text(voiceManager.isSpeakModeActive ? "On — PIVI will speak" : "Off")
                                .font(.caption).foregroundColor(.secondary)
                        }
                    }
                }

                HStack {
                    ZStack {
                        Circle()
                            .fill(voiceManager.isListening
                                  ? Color.green.opacity(0.20)
                                  : Color.gray.opacity(0.12))
                            .frame(width: 32, height: 32)
                        Image(systemName: voiceManager.isListening ? "waveform" : "mic.slash")
                            .font(.system(size: 14))
                            .foregroundColor(voiceManager.isListening ? .green : .gray)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(voiceManager.isListening ? "Listening..." : "Mic off")
                            .font(.caption).fontWeight(.medium)
                            .foregroundColor(voiceManager.isListening ? .green : .secondary)
                        if !voiceManager.lastTranscript.isEmpty {
                            Text("\"\(voiceManager.lastTranscript)\"")
                                .font(.caption2).foregroundColor(.secondary).lineLimit(1)
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 4)
            }

            Button {
                HapticHelper.triggerHaptic(style: .light)
                showingPIVIChat = true
            } label: {
                HStack {
                    iconBox("message.circle.fill", color: .blue)
                    Text("Chat with PIVI").foregroundColor(.primary)
                    Spacer()
                    chevron
                }
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Biometric section
    private var biometricSection: some View {
        Section(header: Text("Security")) {
            Toggle(isOn: $isBiometricEnabled) {
                HStack {
                    iconBox(biometricIcon, color: biometricColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(biometricType)
                        Text(isBiometricEnabled
                             ? "Enabled — requires authentication"
                             : "Disabled")
                            .font(.caption)
                            .foregroundColor(isBiometricEnabled ? .green : .secondary)
                    }
                }
            }
            .onChange(of: isBiometricEnabled) { _, v in
                guard v else { return }
                authenticateForBiometric { ok in
                    if !ok {
                        isBiometricEnabled = false
                        biometricAlertMessage = "Biometric authentication failed."
                        showingBiometricAlert = true
                    }
                }
            }
            if isBiometricEnabled {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle").font(.caption).foregroundColor(.blue)
                    Text("App will require \(biometricType.lowercased()) when opened.")
                        .font(.caption).foregroundColor(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
    }

    // MARK: - Other sections
    private var settingsSection: some View {
        Section(header: Text("Settings")) {
            SettingsRow(icon: "bell.fill",    color: .red,    title: "Notifications")
            SettingsRow(icon: "lock.fill",    color: .blue,   title: "Privacy")
            SettingsRow(icon: "network",      color: .orange, title: "Data Usage")
            SettingsRow(icon: "message.fill", color: .green,  title: "Chat Settings")
        }
    }

    private var helpSection: some View {
        Section(header: Text("Help & About")) {
            Button {
                HapticHelper.triggerHaptic(style: .light)
                showingAbout = true
            } label: {
                SettingsRow(icon: "info.circle.fill", color: .blue, title: "About Prive")
            }
            .buttonStyle(.plain)
            SettingsRow(icon: "questionmark.circle.fill", color: .gray,   title: "Help Center")
            SettingsRow(icon: "envelope.fill",            color: .purple, title: "Contact Us")
        }
    }

    private var legalSection: some View {
        Section(header: Text("Legal")) {
            Button {
                if let u = URL(string: "https://www.priveapp.com/privacy") {
                    UIApplication.shared.open(u)
                }
            } label: {
                SettingsRow(icon: "shield.fill", color: .green, title: "Privacy Policy")
            }
            .buttonStyle(.plain)
            Button {
                if let u = URL(string: "https://www.priveapp.com/terms") {
                    UIApplication.shared.open(u)
                }
            } label: {
                SettingsRow(icon: "doc.text.fill", color: .blue, title: "Terms of Service")
            }
            .buttonStyle(.plain)
        }
    }

    private var signOutSection: some View {
        Section {
            Button(role: .destructive) {
                HapticHelper.triggerHaptic(style: .medium)
                showingSignOutAlert = true
            } label: {
                HStack {
                    Spacer()
                    Text("Sign Out").fontWeight(.semibold)
                    Spacer()
                }
            }
        }
    }

    // MARK: - Biometric helpers
    private var biometricType: String {
        let ctx = LAContext(); var e: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &e) else {
            return "Biometric"
        }
        switch ctx.biometryType {
        case .faceID:  return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default:       return "Biometric"
        }
    }
    
    private var biometricIcon: String {
        let ctx = LAContext(); var e: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &e) else {
            return "lock.shield"
        }
        switch ctx.biometryType {
        case .faceID:  return "faceid"
        case .touchID: return "touchid"
        case .opticID: return "opticid"
        default:       return "lock.shield"
        }
    }
    
    private var biometricColor: Color {
        let ctx = LAContext(); var e: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &e) else {
            return .gray
        }
        switch ctx.biometryType {
        case .faceID:  return .green
        case .touchID: return .red
        case .opticID: return .blue
        default:       return .gray
        }
    }
    
    private func authenticateForBiometric(completion: @escaping (Bool) -> Void) {
        let ctx = LAContext(); var e: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &e) else {
            biometricAlertMessage = "\(biometricType) not available on this device."
            showingBiometricAlert = true
            completion(false)
            return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                           localizedReason: "Enable biometric authentication for Prive") { ok, _ in
            DispatchQueue.main.async { completion(ok) }
        }
    }

    // MARK: - UI helpers
    private func iconBox(_ name: String, color: Color) -> some View {
        Image(systemName: name)
            .foregroundColor(.white)
            .frame(width: 28, height: 28)
            .background(color)
            .cornerRadius(6)
    }
    
    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.caption)
            .foregroundColor(.gray)
    }
}

// MARK: - Reusable helper views

struct SettingsRow: View {
    let icon: String
    let color: Color
    let title: String
    
    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(.white)
                .frame(width: 28, height: 28)
                .background(color)
                .cornerRadius(6)
            Text(title).foregroundColor(.primary)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundColor(.gray)
        }
        .padding(.vertical, 4)
    }
}

struct FeatureRow: View {
    let icon: String
    let text: String
    
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundColor(.green)
                .frame(width: 20)
            Text(text).font(.body)
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

struct InfoRow: View {
    let title: String
    let value: String
    
    var body: some View {
        HStack {
            Text(title)
                .font(.body)
                .foregroundColor(.secondary)
                .frame(width: 80, alignment: .leading)
            Text(value).font(.body)
            Spacer()
        }
    }
}

struct AccountRow: View {
    let account: AppUser
    let isCurrent: Bool
    let onSelect: () -> Void
    
    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.green.opacity(0.18))
                .frame(width: 40, height: 40)
                .overlay(
                    Text(String((account.username ?? account.phoneNumber).prefix(1).uppercased()))
                        .font(.headline)
                        .fontWeight(.bold)
                        .foregroundColor(.green)
                )
            VStack(alignment: .leading, spacing: 2) {
                if let un = account.username {
                    Text("@\(un)")
                        .font(.subheadline)
                        .fontWeight(.medium)
                } else {
                    Text("No username")
                        .font(.subheadline)
                }
                Text(account.phoneNumber)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            if isCurrent {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundColor(.green)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - About View

struct AboutView: View {
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 30) {
                    VStack(spacing: 15) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 80))
                            .foregroundColor(.green)
                            .padding()
                            .background(Circle().fill(Color.green.opacity(0.10)))
                        Text("Prive")
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                        Text("Version 1.0.0")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 20)

                    VStack(alignment: .leading, spacing: 15) {
                        Text("About Prive")
                            .font(.title2)
                            .fontWeight(.bold)
                        Text("Secure private messaging app.")
                            .font(.body)
                            .foregroundColor(.secondary)
                        Text("Features:")
                            .font(.headline)
                        VStack(alignment: .leading, spacing: 8) {
                            FeatureRow(icon: "lock.fill", text: "End-to-end encryption")
                            FeatureRow(icon: "eye.slash.fill", text: "No tracking")
                            FeatureRow(icon: "faceid", text: "Biometric authentication")
                            FeatureRow(icon: "waveform.circle.fill", text: "PIVI assistant")
                            FeatureRow(icon: "hand.raised.fill", text: "Hand gesture control")
                        }
                    }
                    .padding(.horizontal)

                    VStack(alignment: .leading, spacing: 15) {
                        Text("Developer")
                            .font(.title2)
                            .fontWeight(.bold)
                        VStack(alignment: .leading, spacing: 10) {
                            InfoRow(title: "Team", value: "Prive")
                            InfoRow(title: "Email", value: "support@priveapp.com")
                        }
                    }
                    .padding(.horizontal)

                    Text("© 2024 Prive. All rights reserved.")
                        .font(.caption)
                        .foregroundColor(.gray)
                        .padding(.top, 20)
                        .padding(.bottom, 40)
                }
            }
            .navigationTitle("About")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Add Account View

struct AddAccountView: View {
    @ObservedObject var authViewModel: AuthViewModel
    @Environment(\.dismiss) var dismiss

    var body: some View {
        NavigationView {
            VStack(spacing: 30) {
                VStack(spacing: 20) {
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 60))
                        .foregroundColor(.blue)
                        .padding()
                        .background(Circle().fill(Color.blue.opacity(0.10)))
                    Text("Add Another Account")
                        .font(.title2)
                        .fontWeight(.bold)
                    Text("Create a new account on this device")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .padding(.top, 50)

                VStack(alignment: .leading, spacing: 15) {
                    Text("You have \(authViewModel.availableAccounts.count)/3 accounts")
                        .font(.body)
                    Text("Maximum 3 accounts allowed per phone number.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 30)

                Spacer()

                VStack(spacing: 15) {
                    Button {
                        HapticHelper.triggerHaptic(style: .light)
                        authViewModel.signOut()
                        authViewModel.clearVerificationState()
                        dismiss()
                    } label: {
                        Text("Create New Account")
                            .font(.system(.body, design: .rounded))
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(15)
                    }

                    Button {
                        HapticHelper.triggerHaptic(style: .light)
                        dismiss()
                    } label: {
                        Text("Cancel")
                            .font(.system(.body, design: .rounded))
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color(.systemGray6))
                            .foregroundColor(.blue)
                            .cornerRadius(15)
                    }
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 50)
            }
            .navigationTitle("Add Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Preview

struct SettingsView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationView {
            SettingsView(authViewModel: AuthViewModel())
        }
    }
}
