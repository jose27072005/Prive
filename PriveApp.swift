// PriveApp.swift
import SwiftUI
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore
import Combine
import LocalAuthentication
import AVFoundation

// MARK: - App Delegate
class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        FirebaseApp.configure()
        print("🔥 Firebase configured successfully")
        return true
    }
}

@main
struct PriveApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var authViewModel = AuthViewModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("isBiometricEnabled") private var isBiometricEnabled = false
    @State private var showBiometricLock = false
    @State private var biometricError: String?
    
    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                    .environmentObject(authViewModel)
                    .onAppear {
                        authViewModel.clearVerificationOnRestart()
                        print("App started - auth state: \(authViewModel.isAuthenticated ? "Logged in" : "Not logged in")")
                        printAvailableVoices()
                        
                        // MARK: - GKCursorOverlay Integration
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                            if let window = UIApplication.shared
                                .connectedScenes
                                .compactMap({ $0 as? UIWindowScene })
                                .first?.windows
                                .first(where: { $0.isKeyWindow }) {
                                GKCursorOverlay.shared.install(in: window)
                                print("🎯 GKCursorOverlay installed successfully")
                            } else {
                                print("⚠️ Could not find key window for GKCursorOverlay")
                            }
                        }
                    }
                    .onChange(of: scenePhase) { oldPhase, newPhase in
                        handleScenePhaseChange(newPhase)
                    }
                    .blur(radius: showBiometricLock ? 10 : 0)
                    .disabled(showBiometricLock)
                
                // Biometric Lock Overlay
                if showBiometricLock {
                    biometricLockView
                }
            }
            .onChange(of: authViewModel.isAuthenticated) { oldValue, newValue in
                if newValue && isBiometricEnabled {
                    // User just logged in, show biometric lock immediately
                    showBiometricLock = true
                    authenticateUser()
                }
            }
        }
    }
    
    // MARK: - Biometric Lock View
    private var biometricLockView: some View {
        ZStack {
            // Semi-transparent background
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .transition(.opacity)
            
            // Lock content
            VStack(spacing: 25) {
                // Lock Icon
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.2))
                        .frame(width: 100, height: 100)
                    
                    Image(systemName: biometricIcon)
                        .font(.system(size: 50))
                        .foregroundColor(biometricColor)
                }
                
                // Title
                Text("Authentication Required")
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundColor(.white)
                
                // Message
                Text("Unlock with \(biometricType) to access Prive")
                    .font(.body)
                    .foregroundColor(.white.opacity(0.8))
                
                if let error = biometricError {
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                
                // Buttons
                VStack(spacing: 12) {
                    Button(action: {
                        authenticateUser()
                    }) {
                        HStack {
                            Image(systemName: biometricIcon)
                            Text("Try Again")
                        }
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }
                    
                    Button(action: {
                        // Sign out when user cancels biometric
                        withAnimation {
                            showBiometricLock = false
                        }
                        authViewModel.signOut()
                    }) {
                        Text("Sign Out")
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.white.opacity(0.2))
                            .foregroundColor(.white)
                            .cornerRadius(12)
                    }
                }
                .padding(.horizontal, 40)
                .padding(.top, 20)
            }
            .padding(30)
            .background(
                RoundedRectangle(cornerRadius: 25)
                    .fill(Color(.systemGray6).opacity(0.95))
            )
            .padding(.horizontal, 30)
        }
        .onAppear {
            // Automatically trigger authentication when view appears
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                authenticateUser()
            }
        }
        
    }
    
    func printAvailableVoices() {
        AVSpeechSynthesisVoice.speechVoices().forEach { voice in
            print("Name: \(voice.name)")
            print("Identifier: \(voice.identifier)")
            print("Language: \(voice.language)")
            print("Quality: \(voice.quality.rawValue)")
            print("-----------")
        }
    }
    
    // MARK: - Biometric Properties
    private var biometricType: String {
        let context = LAContext()
        var error: NSError?
        
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            switch context.biometryType {
            case .faceID:
                return "Face ID"
            case .touchID:
                return "Touch ID"
            case .opticID:
                return "Optic ID"
            case .none:
                return "Biometric"
            @unknown default:
                return "Biometric"
            }
        }
        return "Biometric"
    }
    
    private var biometricIcon: String {
        let context = LAContext()
        var error: NSError?
        
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            switch context.biometryType {
            case .faceID:
                return "faceid"
            case .touchID:
                return "touchid"
            case .opticID:
                return "opticid"
            case .none:
                return "lock.shield"
            @unknown default:
                return "lock.shield"
            }
        }
        return "lock.shield"
    }
    
    private var biometricColor: Color {
        let context = LAContext()
        var error: NSError?
        
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            switch context.biometryType {
            case .faceID:
                return .green
            case .touchID:
                return .red
            case .opticID:
                return .blue
            case .none:
                return .gray
            @unknown default:
                return .gray
            }
        }
        return .gray
    }
    
    // MARK: - Biometric Authentication
    private func authenticateUser() {
        guard isBiometricEnabled && authViewModel.isAuthenticated else {
            withAnimation {
                showBiometricLock = false
            }
            return
        }
        
        let context = LAContext()
        var error: NSError?
        
        // Check if biometric authentication is available
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            let reason = "Authenticate to access Prive securely"
            
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, authenticationError in
                DispatchQueue.main.async {
                    if success {
                        // Successfully authenticated
                        withAnimation(.easeInOut(duration: 0.3)) {
                            self.showBiometricLock = false
                            self.biometricError = nil
                        }
                    } else {
                        // Authentication failed
                        if let error = authenticationError as? LAError {
                            switch error.code {
                            case .userCancel:
                                // User cancelled - keep lock screen
                                self.biometricError = "Authentication cancelled. Tap 'Try Again' to retry."
                            case .userFallback:
                                // User tapped fallback (usually "Enter Password")
                                self.biometricError = "Please use biometric authentication"
                            case .authenticationFailed:
                                self.biometricError = "Authentication failed. Please try again."
                            case .systemCancel:
                                self.biometricError = "System cancelled authentication"
                            case .passcodeNotSet:
                                self.biometricError = "Passcode is not set on this device"
                                // Disable biometric since passcode isn't set
                                self.isBiometricEnabled = false
                            default:
                                self.biometricError = error.localizedDescription
                            }
                        } else {
                            self.biometricError = authenticationError?.localizedDescription ?? "Authentication failed"
                        }
                    }
                }
            }
        } else {
            // Biometric authentication not available
            if let error = error {
                DispatchQueue.main.async {
                    self.biometricError = "\(self.biometricType) is not available: \(error.localizedDescription)"
                    
                    // If biometric is not available, disable it
                    if self.isBiometricEnabled {
                        self.isBiometricEnabled = false
                    }
                    
                    // Hide lock after showing error
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        withAnimation {
                            self.showBiometricLock = false
                        }
                    }
                }
            } else {
                withAnimation {
                    showBiometricLock = false
                }
            }
        }
    }
    
    // MARK: - Scene Phase Handling
    private func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .background:
            // App is going to background
            print("📱 App moving to background")
            
            // Clear OTP verification state if not authenticated
            if !authViewModel.isAuthenticated && !authViewModel.verificationID.isEmpty {
                print("⚠️ Clearing verification state")
                authViewModel.clearVerificationState()
            }
            
            // Hide biometric lock when going to background
            withAnimation {
                showBiometricLock = false
            }
            
        case .inactive:
            // App is inactive
            print("📱 App becoming inactive")
            
            if !authViewModel.isAuthenticated && !authViewModel.verificationID.isEmpty {
                print("⚠️ Clearing verification state")
                authViewModel.clearVerificationState()
            }
            
        case .active:
            // App became active again
            print("📱 App became active")
            
            // Check if biometric authentication is needed
            if authViewModel.isAuthenticated && isBiometricEnabled {
                // Small delay to ensure smooth transition
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation {
                        showBiometricLock = true
                        biometricError = nil
                        authenticateUser()
                    }
                }
            }
            
        @unknown default:
            break
        }
    }
}

// ... rest of your existing code (Models, ChatManager, UserSearchManager, etc.) ...
// MARK: - Models
struct Country: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let code: String
    let dialCode: String
    let flag: String
}

struct AppUser: Identifiable, Hashable, Codable {
    let id: String  // This is the Firestore document ID (unique for each account)
    var username: String?
    let phoneNumber: String
    let createdAt: Date
    var lastSeen: Date
    var nickname: String?
    var isPinned: Bool = false
    var linkedAuthUid: String? // This links accounts to the same phone number
    
    var displayName: String {
        return username ?? phoneNumber
    }
    
    var searchableContent: String {
        return "\(username ?? "") \(phoneNumber)"
    }
}

struct Chat: Identifiable, Hashable {
    let id: String
    let userId: String
    var username: String?
    let phoneNumber: String
    var lastMessage: String
    var time: String
    var unreadCount: Int
    var timestamp: Date
    var isPinned: Bool = false
    var customNickname: String?
    var isArchived: Bool = false
    var linkedAuthUid: String?
    
    // Add this field
    var lastMessageSenderId: String?
    
    var displayName: String {
        return customNickname ?? username ?? phoneNumber
    }
    
    // Helper to check if this is a new chat
    var isNewChat: Bool {
        return lastMessage.isEmpty || lastMessage == "Say hello! 👋"
    }
    
    // Add this computed property
    var lastMessageSentByCurrentUser: Bool {
        // This will be computed based on current user context
        // We'll handle this in the view using the current user ID
        return false // Placeholder
    }
}
// MARK: - User Registration State
enum UserRegistrationState {
    case newUser
    case existingUser(accounts: [AppUser]) // Returns all linked accounts
    case needsConfirmation(user: AppUser)
    case createNewAccount(existingAccounts: [AppUser]) // For creating additional accounts
}

// MARK: - Haptic Helper
struct HapticHelper {
    static func triggerHaptic(style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.impactOccurred()
    }
    
    static func triggerNotificationHaptic(type: UINotificationFeedbackGenerator.FeedbackType) {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(type)
    }
}

// MARK: - Chat Manager (Updated for auto-chat creation)
class ChatManager: ObservableObject {
    @Published var chats: [Chat] = []
    @Published var pinnedChats: [Chat] = []
    @Published var regularChats: [Chat] = []
    @Published var archivedChats: [Chat] = []
    @Published var isLoading = false
    
    private let db = Firestore.firestore()
    private var currentLinkedAuthUid: String?
    private var chatsListener: ListenerRegistration?
    private var incomingMessagesListener: ListenerRegistration?
    private var userListener: ListenerRegistration?
    private var allMessagesListener: ListenerRegistration?
    
    func setup(currentLinkedAuthUid: String) {
        self.currentLinkedAuthUid = currentLinkedAuthUid
        print("🔧 Setting up ChatManager for user: \(currentLinkedAuthUid)")
        loadChats()
        setupChatsListener()
        setupIncomingMessagesListener()
        setupUserListener()
        setupAllMessagesListener()
    }
    
    func createOrGetChatId(with otherUserId: String) -> String {
        guard let currentLinkedAuthUid = currentLinkedAuthUid else {
            return UUID().uuidString
        }
        
        // Create consistent chat ID
        let sortedIds = [currentLinkedAuthUid, otherUserId].sorted()
        let chatId = sortedIds.joined(separator: "_")
        
        // If chat doesn't exist in our local list, create it in Firestore
        if !chats.contains(where: { $0.userId == otherUserId }) {
            createChatDocumentIfNeeded(chatId: chatId, otherUserId: otherUserId)
        }
        
        return chatId
    }

    private func createChatDocumentIfNeeded(chatId: String, otherUserId: String) {
        guard let currentLinkedAuthUid = currentLinkedAuthUid else { return }
        
        let chatRef = db.collection("chats").document(chatId)
        
        // Check if chat document already exists
        chatRef.getDocument { [weak self] snapshot, error in
            guard self != nil else { return }
            
            if let error = error {
                print("❌ Error checking chat document: \(error.localizedDescription)")
                return
            }
            
            // Create chat document if it doesn't exist
            if snapshot?.exists != true {
                let chatData: [String: Any] = [
                    "id": chatId,
                    "participants": [currentLinkedAuthUid, otherUserId],
                    "createdAt": Timestamp(date: Date()),
                    "updatedAt": Timestamp(date: Date()),
                    "lastMessage": "",
                    "lastMessageTimestamp": Timestamp(date: Date()),
                    "lastMessageSenderId": "",
                    "linkedAuthUid": currentLinkedAuthUid
                ]
                
                chatRef.setData(chatData) { error in
                    if let error = error {
                        print("❌ Error creating chat document: \(error.localizedDescription)")
                    } else {
                        print("✅ Chat document created: \(chatId)")
                    }
                }
            } else {
                print("✅ Chat document already exists: \(chatId)")
            }
        }
    }
    
    private func createChatDocument(chatId: String, otherUserId: String) {
        guard let currentLinkedAuthUid = currentLinkedAuthUid else { return }
        
        let chatData: [String: Any] = [
            "id": chatId,
            "participants": [currentLinkedAuthUid, otherUserId],
            "createdAt": Timestamp(date: Date()),
            "updatedAt": Timestamp(date: Date()),
            "lastMessage": "",
            "lastMessageTimestamp": Timestamp(date: Date()),
            "lastMessageSenderId": "",
            "linkedAuthUid": currentLinkedAuthUid
        ]
        
        db.collection("chats").document(chatId).setData(chatData) { error in
            if let error = error {
                print("❌ Error creating chat document: \(error.localizedDescription)")
            } else {
                print("✅ Chat document created: \(chatId)")
            }
        }
    }
    
    // In ChatManager — REPLACE setupAllMessagesListener entirely
    private func setupAllMessagesListener() {
        guard let currentLinkedAuthUid = currentLinkedAuthUid else { return }

        print("🔍 Setting up all messages listener for: \(currentLinkedAuthUid)")

        allMessagesListener?.remove()

        // ✅ Listen to ALL messages where current user is receiver
        allMessagesListener = db.collectionGroup("messages")
            .whereField("receiverId", isEqualTo: currentLinkedAuthUid)
            .addSnapshotListener { [weak self] snapshot, error in
                guard let self = self else { return }

                if let error = error {
                    print("❌ Error listening to messages: \(error.localizedDescription)")
                    return
                }

                guard let snapshot = snapshot else { return }

                for change in snapshot.documentChanges {
                    switch change.type {
                    case .added:
                        self.handleNewMessageAdded(document: change.document)
                    case .modified:
                        let data = change.document.data()
                        // ✅ Only handle read status changes
                        if let isRead = data["isRead"] as? Bool, isRead,
                           let senderId = data["senderId"] as? String,
                           senderId != currentLinkedAuthUid {
                            if let chatId = change.document.reference.parent.parent?.documentID,
                               let index = self.chats.firstIndex(where: { $0.id == chatId }) {
                                DispatchQueue.main.async {
                                    self.chats[index].unreadCount = 0
                                    self.updateChatLists()
                                }
                            }
                        }
                    case .removed:
                        break
                    }
                }
            }
    }
    // In ChatManager — REPLACE handleNewMessageAdded entirely
    private func handleNewMessageAdded(document: QueryDocumentSnapshot) {
        guard let currentLinkedAuthUid = currentLinkedAuthUid else { return }

        let data = document.data()

        guard let senderId   = data["senderId"]   as? String,
              let receiverId = data["receiverId"] as? String,
              let messageText = data["text"]      as? String else {
            print("⚠️ Invalid message data")
            return
        }

        // ✅ Only process messages sent TO current user
        guard receiverId == currentLinkedAuthUid else { return }

        // ✅ Skip messages sent BY current user
        guard senderId != currentLinkedAuthUid else {
            print("⚠️ Skipping own message")
            return
        }

        guard let chatId = document.reference.parent.parent?.documentID else { return }

        let isRead    = data["isRead"]    as? Bool      ?? false
        let timestamp = (data["timestamp"] as? Timestamp)?.dateValue() ?? Date()

        print("📩 New message from: \(senderId), text: \(messageText)")

        DispatchQueue.main.async {
            // ✅ Check if chat exists by chatId first, then by userId
            if let existingIndex = self.chats.firstIndex(where: { $0.id == chatId }) {
                // ✅ Update existing chat
                self.chats[existingIndex].lastMessage         = messageText
                self.chats[existingIndex].timestamp           = timestamp
                self.chats[existingIndex].time                = self.formatTime(
                    from: data["timestamp"] as? Timestamp
                )
                self.chats[existingIndex].lastMessageSenderId = senderId

                // ✅ Only increment unread for received messages
                if !isRead {
                    self.chats[existingIndex].unreadCount += 1
                    print("🔴 Unread incremented for chat: \(chatId)")
                }

                // Move to top
                let updated = self.chats.remove(at: existingIndex)
                self.chats.insert(updated, at: 0)
                self.updateChatLists()

                // Persist to Firestore
                self.updateChatInFirestore(self.chats[0])

            } else {
                // ✅ Chat not found locally — fetch sender info and create it
                self.fetchSenderAndCreateChat(
                    chatId:      chatId,
                    senderId:    senderId,
                    messageText: messageText,
                    messageData: data,
                    timestamp:   timestamp,
                    isRead:      isRead
                )
            }
        }
    }
    // In ChatManager — ADD this new method
    private func fetchSenderAndCreateChat(
        chatId:      String,
        senderId:    String,
        messageText: String,
        messageData: [String: Any],
        timestamp:   Date,
        isRead:      Bool
    ) {
        db.collection("users1").document(senderId).getDocument { [weak self] snapshot, error in
            guard let self = self else { return }

            let data        = snapshot?.data()
            let username    = data?["username"]    as? String
            let phoneNumber = data?["phoneNumber"] as? String ?? senderId

            DispatchQueue.main.async {
                // ✅ Double check it wasn't added while we were fetching
                if self.chats.contains(where: { $0.id == chatId }) {
                    // Already exists now — just update it
                    if let index = self.chats.firstIndex(where: { $0.id == chatId }) {
                        self.chats[index].lastMessage         = messageText
                        self.chats[index].timestamp           = timestamp
                        self.chats[index].lastMessageSenderId = senderId
                        if !isRead {
                            self.chats[index].unreadCount += 1
                        }
                        self.updateChatLists()
                    }
                    return
                }

                // ✅ Create new chat entry for received message
                let newChat = Chat(
                    id:                  chatId,
                    userId:              senderId,
                    username:            username,
                    phoneNumber:         phoneNumber,
                    lastMessage:         messageText,
                    time:                self.formatTime(from: messageData["timestamp"] as? Timestamp),
                    unreadCount:         isRead ? 0 : 1,
                    timestamp:           timestamp,
                    isPinned:            false,
                    linkedAuthUid:       self.currentLinkedAuthUid,
                    lastMessageSenderId: senderId   // ✅ sender is the other person
                )

                self.chats.insert(newChat, at: 0)
                self.chats.sort { $0.timestamp > $1.timestamp }
                self.updateChatLists()
                self.saveChatToFirestore(newChat)
                self.addChatToUserList(chat: newChat)

                print("✅ New chat created for received message from: \(username ?? senderId)")

                // ✅ Haptic + notification
                HapticHelper.triggerNotificationHaptic(type: .success)
                NotificationCenter.default.post(
                    name: NSNotification.Name("NewChatCreated"),
                    object: nil,
                    userInfo: ["chat": newChat]
                )
            }
        }
    }
    private func handleMessageModified(messageData: [String: Any]) {
        guard let currentLinkedAuthUid = currentLinkedAuthUid,
              let senderId = messageData["senderId"] as? String else {
            return
        }
        
        // If message was marked as read and sender is not current user, update chat
        let isRead = messageData["isRead"] as? Bool ?? false
        if isRead, senderId != currentLinkedAuthUid,
           let existingChat = chats.first(where: { $0.userId == senderId }) {
            // Update the chat without incrementing unread count
            updateChatWithNewMessage(
                chat: existingChat,
                messageText: messageData["text"] as? String ?? "Updated message",
                messageData: messageData
            )
        }
    }
    
    // NEW: Create or fetch chat when receiving a new message from an unknown user
    private func createOrFetchChatForNewMessage(chatId: String, senderId: String, messageData: [String: Any]) {
        print("📩 New message from unknown user: \(senderId)")
        
        // First, check if we already have a chat with this user ID
        if let existingChat = chats.first(where: { $0.userId == senderId }) {
            print("📱 Actually found existing chat in second check")
            // Update existing chat with new message
            self.updateChatWithNewMessage(
                chat: existingChat,
                messageText: messageData["text"] as? String ?? "New message",
                messageData: messageData
            )
            return
        }
        
        // Check if sender exists in users1 collection
        let userDocRef = db.collection("users1").document(senderId)
        
        userDocRef.getDocument { [weak self] snapshot, error in
            guard let self = self else { return }
            
            DispatchQueue.main.async {
                let username: String?
                let phoneNumber: String
                
                if let error = error {
                    print("❌ Error fetching sender info: \(error.localizedDescription)")
                    // Use default values if we can't fetch user info
                    username = nil
                    phoneNumber = senderId // Use sender ID as fallback
                } else if let document = snapshot, document.exists,
                          let userData = document.data() {
                    // User exists, get their info
                    username = userData["username"] as? String
                    phoneNumber = userData["phoneNumber"] as? String ?? senderId
                } else {
                    // User doesn't exist in users1 collection
                    print("⚠️ Sender not found in users1 collection: \(senderId)")
                    username = nil
                    phoneNumber = senderId
                }
                
                let messageText = messageData["text"] as? String ?? "New message"
                let timestamp = (messageData["timestamp"] as? Timestamp)?.dateValue() ?? Date()
                let isRead = messageData["isRead"] as? Bool ?? false
                let senderIdFromMessage = messageData["senderId"] as? String ?? senderId
                
                // Create chat ID if needed
                let finalChatId = self.createOrGetChatId(with: senderId)
                
                // Create new chat WITH sender ID
                let newChat = Chat(
                    id: finalChatId,
                    userId: senderId,
                    username: username,
                    phoneNumber: phoneNumber,
                    lastMessage: messageText,
                    time: self.formatTime(from: messageData["timestamp"] as? Timestamp),
                    unreadCount: isRead ? 0 : 1,
                    timestamp: timestamp,
                    isPinned: false,
                    linkedAuthUid: self.currentLinkedAuthUid,
                    lastMessageSenderId: senderIdFromMessage
                )
                
                // Add chat to list
                self.addChat(newChat)
                
                print("✅ New chat created with: \(newChat.displayName), sender: \(senderIdFromMessage)")
                
                // Show notification
                NotificationCenter.default.post(
                    name: NSNotification.Name("NewChatCreated"),
                    object: nil,
                    userInfo: ["chat": newChat]
                )
                
                // Trigger haptic feedback
                HapticHelper.triggerNotificationHaptic(type: .success)
            }
        }
    }
    
    // NEW: Update existing chat with new message
    private func updateChatWithNewMessage(chat: Chat, messageText: String, messageData: [String: Any]) {
        let timestamp = (messageData["timestamp"] as? Timestamp)?.dateValue() ?? Date()
        let isRead = messageData["isRead"] as? Bool ?? false
        let senderId = messageData["senderId"] as? String ?? ""
        
        guard let currentLinkedAuthUid = currentLinkedAuthUid else { return }
        
        if let index = chats.firstIndex(where: { $0.id == chat.id }) {
            print("🔄 Updating chat at index \(index): \(chat.displayName)")
            print("   New message from: \(senderId), Text: \(messageText)")
            print("   Current user: \(currentLinkedAuthUid)")
            
            // Update chat properties
            chats[index].lastMessage = messageText
            chats[index].timestamp = timestamp
            chats[index].time = formatTime(from: messageData["timestamp"] as? Timestamp)
            chats[index].lastMessageSenderId = senderId
            
            // Only increment unread count if:
            // 1. Message was received (not sent by current user)
            // 2. Message is not read
            if senderId != currentLinkedAuthUid && !isRead {
                chats[index].unreadCount += 1
                print("   🔴 Incremented unread count. New count: \(chats[index].unreadCount)")
            } else {
                print("   🟢 No unread increment needed")
            }
            
            // Move to top based on timestamp
            let updatedChat = chats.remove(at: index)
            chats.insert(updatedChat, at: 0)
            
            // Sort all chats by timestamp (most recent first)
            chats.sort { $0.timestamp > $1.timestamp }
            
            // Update UI lists
            updateChatLists()
            
            // Update in Firestore
            updateChatInFirestore(chats.first(where: { $0.id == chat.id }) ?? updatedChat)
            
            print("✅ Updated chat: \(chat.displayName), Last message: \(messageText)")
        }
    }
    
    private func setupChatsListener() {
        guard let linkedAuthUid = currentLinkedAuthUid else { return }
        
        chatsListener?.remove()
        
        let query = db.collection("users").document(linkedAuthUid).collection("chats")
            .whereField("linkedAuthUid", isEqualTo: linkedAuthUid)
            .order(by: "lastMessageTimestamp", descending: true)
        
        chatsListener = query.addSnapshotListener { [weak self] snapshot, error in
            guard let self = self else { return }
            
            if let error = error {
                print("❌ Error listening to chats: \(error.localizedDescription)")
                return
            }
            
            guard let documents = snapshot?.documents else {
                print("📭 No chats found")
                self.chats = []
                self.updateChatLists()
                return
            }
            
            let loadedChats = documents.compactMap { document -> Chat? in
                let data = document.data()
                return self.parseChat(from: data, chatId: document.documentID)
            }
            
            DispatchQueue.main.async {
                print("📊 Loaded \(loadedChats.count) chats from Firestore")
                self.chats = loadedChats.sorted { $0.timestamp > $1.timestamp }
                self.updateChatLists()
                
                // Debug: Print loaded chats
                for chat in self.chats {
                    print("   💬 \(chat.displayName): \(chat.lastMessage) (Sender: \(chat.lastMessageSenderId ?? "nil"))")
                }
            }
        }
    }
    
    private func parseChat(from data: [String: Any], chatId: String) -> Chat? {
        guard let userId = data["userId"] as? String,
              let phoneNumber = data["phoneNumber"] as? String else {
            return nil
        }
        
        let nickname = data["customNickname"] as? String
        let trimmedNickname = nickname?.trimmingCharacters(in: .whitespacesAndNewlines)
        
        let timestampDate = (data["lastMessageTimestamp"] as? Timestamp)?.dateValue() ?? Date()
        
        return Chat(
            id: chatId,
            userId: userId,
            username: data["username"] as? String,
            phoneNumber: phoneNumber,
            lastMessage: data["lastMessage"] as? String ?? "",
            time: self.formatTime(from: data["lastMessageTimestamp"] as? Timestamp),
            unreadCount: data["unreadCount"] as? Int ?? 0,
            timestamp: timestampDate,
            isPinned: data["isPinned"] as? Bool ?? false,
            customNickname: trimmedNickname?.isEmpty ?? true ? nil : trimmedNickname,
            isArchived: data["isArchived"] as? Bool ?? false,
            linkedAuthUid: data["linkedAuthUid"] as? String,
            lastMessageSenderId: data["lastMessageSenderId"] as? String
        )
    }
    
    private func formatTime(from timestamp: Timestamp?) -> String {
        guard let timestamp = timestamp else { return "Now" }
        let date = timestamp.dateValue()
        
        let formatter = DateFormatter()
        if Calendar.current.isDateInToday(date) {
            formatter.dateFormat = "HH:mm"
            return formatter.string(from: date)
        } else if Calendar.current.isDateInYesterday(date) {
            return "Yesterday"
        } else {
            formatter.dateFormat = "dd/MM"
            return formatter.string(from: date)
        }
    }
    
    private func loadChats() {
        guard let linkedAuthUid = currentLinkedAuthUid else { return }
        
        isLoading = true
        
        let query = db.collection("users").document(linkedAuthUid).collection("chats")
            .whereField("linkedAuthUid", isEqualTo: linkedAuthUid)
            .order(by: "lastMessageTimestamp", descending: true)
        
        query.getDocuments { [weak self] snapshot, error in
            guard let self = self else { return }
            
            DispatchQueue.main.async {
                self.isLoading = false
                
                if let error = error {
                    print("❌ Error loading chats: \(error.localizedDescription)")
                    return
                }
                
                guard let documents = snapshot?.documents else {
                    print("📭 No chats found")
                    self.chats = []
                    self.updateChatLists()
                    return
                }
                
                let loadedChats = documents.compactMap { document -> Chat? in
                    let data = document.data()
                    return self.parseChat(from: data, chatId: document.documentID)
                }
                
                self.chats = loadedChats.sorted { $0.timestamp > $1.timestamp }
                self.updateChatLists()
                print("✅ Loaded \(loadedChats.count) chats from Firestore")
            }
        }
    }
    
    private func saveChatToFirestore(_ chat: Chat) {
        guard let linkedAuthUid = currentLinkedAuthUid else { return }
        
        var chatData: [String: Any] = [
            "id": chat.id,
            "userId": chat.userId,
            "phoneNumber": chat.phoneNumber,
            "lastMessage": chat.lastMessage,
            "lastMessageSenderId": chat.lastMessageSenderId ?? "",
            "lastMessageTimestamp": Timestamp(date: chat.timestamp),
            "unreadCount": chat.unreadCount,
            "isPinned": chat.isPinned,
            "isArchived": chat.isArchived,
            "linkedAuthUid": linkedAuthUid,
            "createdAt": Timestamp(date: Date()),
            "updatedAt": Timestamp(date: Date())
        ]
        
        if let username = chat.username {
            chatData["username"] = username
        }
        
        if let nickname = chat.customNickname, !nickname.isEmpty {
            chatData["customNickname"] = nickname
        }
        
        db.collection("users").document(linkedAuthUid).collection("chats").document(chat.id)
            .setData(chatData) { error in
                if let error = error {
                    print("❌ Error saving chat: \(error.localizedDescription)")
                } else {
                    print("✅ Chat saved to Firestore: \(chat.displayName)")
                }
            }
    }
    
    // In ChatManager — REPLACE setupIncomingMessagesListener entirely
    private func setupIncomingMessagesListener() {
        // ✅ This is now handled entirely by setupAllMessagesListener
        // Remove this listener to avoid double processing
        incomingMessagesListener?.remove()
        incomingMessagesListener = nil
        print("ℹ️ incomingMessagesListener disabled — handled by allMessagesListener")
    }
    private func setupUserListener() {
        guard let currentLinkedAuthUid = currentLinkedAuthUid else { return }
        
        userListener = db.collection("users").document(currentLinkedAuthUid).collection("chats")
            .whereField("linkedAuthUid", isEqualTo: currentLinkedAuthUid)
            .addSnapshotListener { [weak self] snapshot, error in
                guard let self = self else { return }
                
                if let error = error {
                    print("❌ Error listening to user chats: \(error.localizedDescription)")
                    return
                }
                
                guard let documents = snapshot?.documents else { return }
                
                self.updateChatsFromUserList(documents: documents)
            }
    }
    
    private func updateChatsFromUserList(documents: [QueryDocumentSnapshot]) {
        var updatedChats: [Chat] = []
        
        for document in documents {
            let data = document.data()
            if let chat = self.parseChat(from: data, chatId: document.documentID) {
                updatedChats.append(chat)
            }
        }
        
        updatedChats.sort { $0.timestamp > $1.timestamp }
        
        var mergedChats: [Chat] = []
        
        for updatedChat in updatedChats {
            if let existingIndex = self.chats.firstIndex(where: { $0.id == updatedChat.id }) {
                var mergedChat = updatedChat
                mergedChat.isPinned = self.chats[existingIndex].isPinned
                mergedChat.customNickname = self.chats[existingIndex].customNickname
                mergedChat.isArchived = self.chats[existingIndex].isArchived
                mergedChats.append(mergedChat)
            } else {
                mergedChats.append(updatedChat)
            }
        }
        
        DispatchQueue.main.async {
            self.chats = mergedChats
            self.updateChatLists()
        }
    }
    
    private func addChatToUserList(chat: Chat) {
        guard let linkedAuthUid = currentLinkedAuthUid else { return }
        
        var chatData: [String: Any] = [
            "id": chat.id,
            "userId": chat.userId,
            "phoneNumber": chat.phoneNumber,
            "lastMessage": chat.lastMessage,
            "lastMessageSenderId": chat.lastMessageSenderId ?? "",
            "lastMessageTimestamp": Timestamp(date: chat.timestamp),
            "unreadCount": chat.unreadCount,
            "isPinned": chat.isPinned,
            "isArchived": chat.isArchived,
            "linkedAuthUid": linkedAuthUid,
            "createdAt": Timestamp(date: Date()),
            "updatedAt": Timestamp(date: Date())
        ]
        
        if let username = chat.username {
            chatData["username"] = username
        }
        
        if let nickname = chat.customNickname, !nickname.isEmpty {
            chatData["customNickname"] = nickname
        }
        
        db.collection("users").document(linkedAuthUid).collection("chats").document(chat.id)
            .setData(chatData) { error in
                if let error = error {
                    print("❌ Error adding chat to user list: \(error.localizedDescription)")
                } else {
                    print("✅ Chat added to user's list: \(chat.displayName)")
                }
            }
    }
    
    private func updateChatInFirestore(_ chat: Chat) {
        guard let linkedAuthUid = currentLinkedAuthUid else { return }
        
        var updateData: [String: Any] = [
            "lastMessage": chat.lastMessage,
            "lastMessageSenderId": chat.lastMessageSenderId ?? "",
            "lastMessageTimestamp": Timestamp(date: chat.timestamp),
            "unreadCount": chat.unreadCount,
            "isPinned": chat.isPinned,
            "isArchived": chat.isArchived,
            "linkedAuthUid": linkedAuthUid,
            "updatedAt": Timestamp(date: Date())
        ]
        
        if let nickname = chat.customNickname, !nickname.isEmpty {
            updateData["customNickname"] = nickname
        } else {
            updateData["customNickname"] = NSNull()
        }
        
        db.collection("users").document(linkedAuthUid).collection("chats").document(chat.id)
            .updateData(updateData) { error in
                if let error = error {
                    print("❌ Error updating chat: \(error.localizedDescription)")
                } else {
                    print("✅ Chat updated in Firestore: \(chat.displayName)")
                }
            }
    }
    
    private func deleteChatFromFirestore(_ chatId: String) {
        guard let linkedAuthUid = currentLinkedAuthUid else { return }
        
        db.collection("users").document(linkedAuthUid).collection("chats").document(chatId)
            .delete { error in
                if let error = error {
                    print("❌ Error deleting chat: \(error.localizedDescription)")
                } else {
                    print("✅ Chat deleted from Firestore: \(chatId)")
                }
            }
    }
    
    func addChat(_ chat: Chat) {
        DispatchQueue.main.async {
            // Check if chat already exists
            if let existingIndex = self.chats.firstIndex(where: { $0.id == chat.id }) {
                print("📱 Updating existing chat: \(chat.displayName)")
                // Update existing chat
                self.chats[existingIndex] = chat
                // Move to top based on timestamp
                let updatedChat = self.chats.remove(at: existingIndex)
                self.chats.insert(updatedChat, at: 0)
            } else {
                print("📱 Adding new chat: \(chat.displayName)")
                // Add new chat at the top
                self.chats.insert(chat, at: 0)
            }
            
            // Sort chats by timestamp (most recent first)
            self.chats.sort { $0.timestamp > $1.timestamp }
            
            // Update UI lists
            self.updateChatLists()
            
            // Save to Firestore
            self.saveChatToFirestore(chat)
            
            // Also add to user's chat list
            self.addChatToUserList(chat: chat)
        }
    }
    
    func deleteChat(_ chatId: String) {
        if let index = chats.firstIndex(where: { $0.id == chatId }) {
            let chat = chats[index]
            chats.remove(at: index)
            updateChatLists()
            deleteChatFromFirestore(chatId)
            print("✅ Chat deleted: \(chat.displayName)")
        }
    }
    
    func togglePin(_ chatId: String) {
        if let index = chats.firstIndex(where: { $0.id == chatId }) {
            chats[index].isPinned.toggle()
            updateChatLists()
            updateChatInFirestore(chats[index])
            print("✅ Chat \(chats[index].isPinned ? "pinned" : "unpinned"): \(chats[index].displayName)")
        }
    }
    
    func updateNickname(for chatId: String, nickname: String?) {
        if let index = chats.firstIndex(where: { $0.id == chatId }) {
            let trimmedNickname = nickname?.trimmingCharacters(in: .whitespacesAndNewlines)
            
            if chats[index].customNickname != trimmedNickname {
                chats[index].customNickname = trimmedNickname
                
                if trimmedNickname?.isEmpty ?? true {
                    chats[index].customNickname = nil
                }
                
                updateChatLists()
                updateChatInFirestore(chats[index])
                print("✅ Nickname updated for: \(chats[index].displayName) -> \(trimmedNickname ?? "nil")")
            }
        }
    }
    
    func markAsRead(_ chatId: String) {
        if let index = chats.firstIndex(where: { $0.id == chatId }) {
            // Only mark as read if there are unread messages
            if chats[index].unreadCount > 0 {
                chats[index].unreadCount = 0
                updateChatLists()
                updateChatInFirestore(chats[index])
                print("✅ Chat marked as read: \(chats[index].displayName)")
            }
        }
    }
    
    func markAsUnread(_ chatId: String) {
        if let index = chats.firstIndex(where: { $0.id == chatId }) {
            chats[index].unreadCount += 1
            updateChatLists()
            updateChatInFirestore(chats[index])
            print("✅ Chat marked as unread: \(chats[index].displayName)")
        }
    }
    
    func archiveChat(_ chatId: String) {
        if let index = chats.firstIndex(where: { $0.id == chatId }) {
            chats[index].isArchived = true
            updateChatLists()
            updateChatInFirestore(chats[index])
            print("✅ Chat archived: \(chats[index].displayName)")
        }
    }
    
    func unarchiveChat(_ chatId: String) {
        if let index = chats.firstIndex(where: { $0.id == chatId }) {
            chats[index].isArchived = false
            updateChatLists()
            updateChatInFirestore(chats[index])
            print("✅ Chat unarchived: \(chats[index].displayName)")
        }
    }
    
    func updateLastMessage(for chatId: String, message: String, senderId: String? = nil) {
        if let index = chats.firstIndex(where: { $0.id == chatId }) {
            chats[index].lastMessage = message
            chats[index].timestamp = Date()
            chats[index].time = "Now"
            chats[index].lastMessageSenderId = senderId
            
            // Only increment unread count if message was received (not sent by current user)
            if let currentLinkedAuthUid = currentLinkedAuthUid,
               let senderId = senderId,
               senderId != currentLinkedAuthUid {
                chats[index].unreadCount += 1
                print("🔴 Incremented unread for message from: \(senderId)")
            } else {
                print("🟢 Message from self, no unread increment")
            }
            
            // Move to top based on timestamp
            let chat = chats.remove(at: index)
            chats.insert(chat, at: 0)
            
            // Sort by timestamp
            chats.sort { $0.timestamp > $1.timestamp }
            
            updateChatLists()
            updateChatInFirestore(chats[0])
            print("✅ Last message updated for: \(chats[0].displayName), sender: \(senderId ?? "nil")")
        }
    }
    
    private func updateChatLists() {
        let sortedChats = chats.sorted { $0.timestamp > $1.timestamp }
        
        pinnedChats = sortedChats.filter { $0.isPinned && !$0.isArchived }
        regularChats = sortedChats.filter { !$0.isPinned && !$0.isArchived }
        archivedChats = sortedChats.filter { $0.isArchived }
        
        print("📊 Updated chat lists: \(regularChats.count) regular, \(pinnedChats.count) pinned, \(archivedChats.count) archived")
    }
    
    func debugChatStatus() {
        print("\n🔍 CHAT MANAGER DEBUG INFO")
        print("Current linked auth UID: \(currentLinkedAuthUid ?? "nil")")
        print("Total chats: \(chats.count)")
        
        for (index, chat) in chats.enumerated() {
            print("\nChat #\(index + 1):")
            print("  Display Name: \(chat.displayName)")
            print("  Last Message: \(chat.lastMessage)")
            print("  Last Message Sender ID: \(chat.lastMessageSenderId ?? "nil")")
            print("  Unread Count: \(chat.unreadCount)")
            print("  Timestamp: \(chat.timestamp)")
        }
        print("\n")
    }
    
    deinit {
        print("🗑️ ChatManager deinitialized")
        chatsListener?.remove()
        userListener?.remove()
        incomingMessagesListener?.remove()
        allMessagesListener?.remove()
    }
}
// MARK: - User Search Manager (Updated for multi-account)
@MainActor
class UserSearchManager: ObservableObject {
    @Published var searchResults: [AppUser] = []
    @Published var isLoading = false
    @Published var errorMessage: String = ""
    
    private let db = Firestore.firestore()
    private var currentLinkedAuthUid: String?
    
    func setup(currentLinkedAuthUid: String) {
        self.currentLinkedAuthUid = currentLinkedAuthUid
    }
    
    func searchUsers(query: String) {
        guard !query.isEmpty else {
            searchResults = []
            return
        }
        
        isLoading = true
        errorMessage = ""
        
        let cleanQuery = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
        
        Task {
            await performSearch(query: cleanQuery)
        }
    }
    
    private func performSearch(query: String) async {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let numericQuery = normalizedQuery.filter { $0.isNumber }
        
        var allUsers: [AppUser] = []
        
        do {
            if !normalizedQuery.isEmpty {
                let phoneQuery = db.collection("users1")
                    .whereField("phoneNumber", isGreaterThanOrEqualTo: normalizedQuery)
                    .whereField("phoneNumber", isLessThanOrEqualTo: normalizedQuery + "\u{f8ff}")
                    .limit(to: 10)
                
                let phoneSnapshot = try await phoneQuery.getDocuments()
                allUsers.append(contentsOf: parseUsers(from: phoneSnapshot.documents))
            }
            
            if !numericQuery.isEmpty && numericQuery != normalizedQuery {
                let numericPhoneQuery = db.collection("users1")
                    .whereField("phoneNumber", isGreaterThanOrEqualTo: numericQuery)
                    .whereField("phoneNumber", isLessThanOrEqualTo: numericQuery + "\u{f8ff}")
                    .limit(to: 10)
                
                let numericPhoneSnapshot = try await numericPhoneQuery.getDocuments()
                allUsers.append(contentsOf: parseUsers(from: numericPhoneSnapshot.documents))
            }
            
            if !normalizedQuery.isEmpty {
                let usernameQuery = db.collection("users1")
                    .whereField("username_lowercase", isGreaterThanOrEqualTo: normalizedQuery.lowercased())
                    .whereField("username_lowercase", isLessThanOrEqualTo: normalizedQuery.lowercased() + "\u{f8ff}")
                    .limit(to: 10)
                
                let usernameSnapshot = try await usernameQuery.getDocuments()
                allUsers.append(contentsOf: parseUsers(from: usernameSnapshot.documents))
            }
            
            processSearchResults(allUsers)
            
        } catch {
            print("Error searching users: \(error.localizedDescription)")
            await MainActor.run {
                errorMessage = "Search failed: \(error.localizedDescription)"
                isLoading = false
            }
        }
    }
    
    private func parseUsers(from documents: [QueryDocumentSnapshot]) -> [AppUser] {
        return documents.compactMap { document in
            let data = document.data()
            return AppUser(
                id: document.documentID,
                username: data["username"] as? String,
                phoneNumber: data["phoneNumber"] as? String ?? "",
                createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date(),
                lastSeen: (data["lastSeen"] as? Timestamp)?.dateValue() ?? Date(),
                linkedAuthUid: data["linkedAuthUid"] as? String
            )
        }
    }
    
    @MainActor
    private func processSearchResults(_ users: [AppUser]) {
        var uniqueDict: [String: AppUser] = [:]
        
        for user in users {
            if user.linkedAuthUid != currentLinkedAuthUid {
                uniqueDict[user.id] = user
            }
        }
        
        let uniqueUsers = uniqueDict.values.sorted { user1, user2 in
            let name1 = user1.username ?? user1.phoneNumber
            let name2 = user2.username ?? user2.phoneNumber
            return name1.localizedCaseInsensitiveCompare(name2) == .orderedAscending
        }
        
        self.searchResults = uniqueUsers
        self.isLoading = false
    }
    
    func clearSearch() {
        searchResults = []
    }
}


// MARK: - Main Content View
struct ContentView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @State private var showLoading = true
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some View {
        NavigationStack {
            Group {
                if showLoading {
                    VStack {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 60))
                            .foregroundColor(.green)
                            .padding()
                        
                        ProgressView()
                            .scaleEffect(1.5)
                            .padding(.top)
                        
                        Text("Loading your messages...")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.top, 5)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground))
                    
                } else if authViewModel.isAuthenticated {
                    HomeView(authViewModel: authViewModel)
                    
                } else if authViewModel.showExistingUserConfirmation {
                    ExistingUserConfirmationView(authViewModel: authViewModel)
                    
                } else if !authViewModel.verificationID.isEmpty {
                    OTPVerificationView(authViewModel: authViewModel)
                    
                } else if case .newUser = authViewModel.registrationState {
                    UsernameRegistrationView(authViewModel: authViewModel, isAdditionalAccount: false)
                    
                } else if case .createNewAccount(let existingAccounts) = authViewModel.registrationState {
                    UsernameRegistrationView(authViewModel: authViewModel, isAdditionalAccount: true, existingAccounts: existingAccounts)
                    
                } else {
                    PhoneLoginView()
                }
            }
            .animation(.easeInOut(duration: 0.3), value: authViewModel.isAuthenticated)
            .animation(.easeInOut(duration: 0.3), value: authViewModel.registrationState != nil)
            .animation(.easeInOut(duration: 0.3), value: authViewModel.verificationID.isEmpty)
            .animation(.easeInOut(duration: 0.3), value: authViewModel.showExistingUserConfirmation)
            .animation(.easeInOut(duration: 0.3), value: showLoading)
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            handleScenePhaseChange(newPhase)
        }
        .onAppear {
            print("ContentView appeared - isAuthenticated: \(authViewModel.isAuthenticated)")
            
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if showLoading && !authViewModel.isAuthenticated && authViewModel.verificationID.isEmpty {
                    print("⚠️ Loading timeout - forcing login screen")
                    withAnimation {
                        showLoading = false
                    }
                }
            }
            
            if authViewModel.isAuthenticated {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation {
                        showLoading = false
                    }
                }
            } else if !authViewModel.isLoading {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    withAnimation {
                        showLoading = false
                    }
                }
            }
        }
        .onChange(of: authViewModel.isAuthenticated) { oldValue, newValue in
            if newValue {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation {
                        showLoading = false
                    }
                }
            }
        }
        .onChange(of: authViewModel.isLoading) { oldValue, newValue in
            if !newValue && !authViewModel.isAuthenticated {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    withAnimation {
                        showLoading = false
                    }
                }
            }
        }
    }
    
    private func handleScenePhaseChange(_ phase: ScenePhase) {
        switch phase {
        case .background, .inactive:
            if !authViewModel.isAuthenticated && !authViewModel.verificationID.isEmpty {
                print("⚠️ App state changed to \(phase) - clearing verification state")
                DispatchQueue.main.async {
                    authViewModel.clearVerificationState()
                    showLoading = false
                }
            }
        case .active:
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                if showLoading && !authViewModel.isAuthenticated && !authViewModel.isLoading {
                    print("⚠️ App active but stuck in loading - forcing login screen")
                    withAnimation {
                        showLoading = false
                    }
                }
            }
        @unknown default:
            break
        }
    }
}


// MARK: - Home View (Updated)
struct HomeView: View {
    @ObservedObject var authViewModel: AuthViewModel
    @StateObject private var chatManager = ChatManager()
    @StateObject private var searchManager = UserSearchManager()
    @State private var selectedTab = 0
    @State private var previousTab = 0
    @State private var searchText = ""
    @State private var showSearchSuggestions = false
    @State private var selectedChat: Chat?
    @State private var path = NavigationPath()
    @State private var showNicknameSheet = false
    @State private var selectedChatForNickname: Chat?
    @StateObject private var voiceManager = VoiceAssistantManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack(alignment: .top) {
            TabView(selection: $selectedTab) {

                // MARK: Chats Tab
                NavigationStack(path: $path) {
                    ChatsView(
                        authViewModel: authViewModel,
                        chatManager: chatManager,
                        searchManager: searchManager,
                        searchText: $searchText,
                        showSearchSuggestions: $showSearchSuggestions,
                        selectedChat: $selectedChat,
                        showNicknameSheet: $showNicknameSheet,
                        selectedChatForNickname: $selectedChatForNickname
                    )
                    .navigationTitle("Chats")
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Text("Prive")
                                .font(.title2)
                                .fontWeight(.bold)
                                .foregroundColor(.green)
                        }
                        ToolbarItem(placement: .navigationBarTrailing) {
                            HStack(spacing: 20) {
                                Button(action: {
                                    HapticHelper.triggerHaptic(style: .light)
                                    print("Camera tapped")
                                }) {
                                    Image(systemName: "camera")
                                }
                                Button(action: {
                                    HapticHelper.triggerHaptic(style: .light)
                                    print("New chat tapped")
                                }) {
                                    Image(systemName: "square.and.pencil")
                                }
                            }
                        }
                    }
                    .navigationDestination(for: Chat.self) { chat in
                        ChatScreen(
                            chat: chat,
                            chatManager: chatManager,
                            authViewModel: authViewModel
                        )
                    }
                    .sheet(isPresented: $showNicknameSheet) {
                        if let chat = selectedChatForNickname {
                            NicknameSheetView(
                                chat: chat,
                                chatManager: chatManager
                            )
                        }
                    }
                }
                .tabItem {
                    Label("Chats", systemImage: selectedTab == 0 ? "message.fill" : "message")
                }
                .tag(0)
                .onAppear {
                    if let linkedAuthUid = authViewModel.currentUser?.linkedAuthUid {
                        chatManager.setup(currentLinkedAuthUid: linkedAuthUid)
                        searchManager.setup(currentLinkedAuthUid: linkedAuthUid)
                    }
                }

                // MARK: Updates Tab
                NavigationStack {
                    UpdatesView()
                        .navigationTitle("Updates")
                }
                .tabItem {
                    Label("Updates", systemImage: selectedTab == 1 ? "network" : "network")
                }
                .tag(1)

                // MARK: Communities Tab
                NavigationStack {
                    CommunitiesView()
                        .navigationTitle("Communities")
                }
                .tabItem {
                    Label("Groups", systemImage: selectedTab == 2 ? "person.3.fill" : "person.3")
                }
                .tag(2)

                // MARK: Calls Tab
                NavigationStack {
                    CallsView()
                        .navigationTitle("Calls")
                }
                .tabItem {
                    Label("Calls", systemImage: selectedTab == 3 ? "phone.fill" : "phone")
                }
                .tag(3)

                // MARK: Settings Tab
                NavigationStack {
                    SettingsView(authViewModel: authViewModel)
                        .navigationTitle("Settings")
                }
                .tabItem {
                    Label("Settings", systemImage: selectedTab == 4 ? "gear" : "gear")
                }
                .tag(4)
            }
            .accentColor(.green)
            .onChange(of: selectedTab) { oldValue, newValue in
                if newValue != previousTab {
                    HapticHelper.triggerHaptic(style: .soft)
                    previousTab = newValue
                }
            }
            .piviVoiceBridge(
                chatManager: chatManager,
                authViewModel: authViewModel,
                selectedTab: $selectedTab
            ) { chat in
                selectedTab = 0
                path.append(chat)
            }
            .onAppear {
                if let linkedAuthUid = authViewModel.currentUser?.linkedAuthUid,
                   chatManager.chats.isEmpty {
                    chatManager.setup(currentLinkedAuthUid: linkedAuthUid)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                guard let currentUserId = authViewModel.currentUser?.id else { return }
                let db = Firestore.firestore()

                switch phase {
                case .active:
                    // ✅ Mark online when app comes to foreground
                    db.collection("users1").document(currentUserId).updateData([
                        "isOnline": true,
                        "lastSeen": Timestamp(date: Date())
                    ]) { error in
                        if let error = error {
                            print("❌ Error marking online: \(error.localizedDescription)")
                        } else {
                            print("✅ Marked online")
                        }
                    }
                case .background, .inactive:
                    // ✅ Mark offline when app backgrounds
                    db.collection("users1").document(currentUserId).updateData([
                        "isOnline":  false,
                        "lastSeen":  Timestamp(date: Date())
                    ]) { error in
                        if let error = error {
                            print("❌ Error marking offline: \(error.localizedDescription)")
                        } else {
                            print("✅ Marked offline")
                        }
                    }
                @unknown default:
                    break
                }
            }

            // ✅ Global PIVI banner — single source, floats above ALL tabs
            if let notification = voiceManager.currentNotification {
                VoiceNotificationView(notification: notification) {
                    voiceManager.dismissNotification()
                }
                .zIndex(999)
                .animation(
                    .spring(response: 0.4, dampingFraction: 0.75),
                    value: notification.id
                )
            }
        }
    }
}
// MARK: - Chats View (Updated)
struct ChatsView: View {
    @ObservedObject var authViewModel: AuthViewModel
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var searchManager: UserSearchManager
    @Binding var searchText: String
    @Binding var showSearchSuggestions: Bool
    @Binding var selectedChat: Chat?
    @Binding var showNicknameSheet: Bool
    @Binding var selectedChatForNickname: Chat?
    @State private var showNewChatSheet = false
    @State private var showArchived = false
    @State private var newMessageCount = 0
    @State private var showDebugAlert = false
    
    var body: some View {
        VStack(spacing: 0) {
            // Add "Prive" centered at the top
            VStack(spacing: 5) {
                Spacer()
                    .frame(height: 5)
                
                // Account indicator
                HStack {
                    if let currentUser = authViewModel.currentUser, let username = currentUser.username {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color.green.opacity(0.2))
                                .frame(width: 30, height: 30)
                                .overlay(
                                    Text(String(username.prefix(1).uppercased()))
                                        .font(.caption)
                                        .fontWeight(.bold)
                                        .foregroundColor(.green)
                                )
                            
                            Text("@\(username)")
                                .font(.caption)
                                .fontWeight(.medium)
                                .foregroundColor(.secondary)
                        }
                    }
                    
                    Spacer()
                    
                    
                }
                .padding(.horizontal)
                .padding(.bottom, 5)
                
                Text("Prive")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundColor(.primary)
                    .padding(.bottom, 5)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 5)
            .padding(.bottom, 5)
            .background(Color(.systemBackground))
            
            // New message notification badge
            if newMessageCount > 0 {
                HStack {
                    Text("\(newMessageCount) new message\(newMessageCount > 1 ? "s" : "")")
                        .font(.caption)
                        .foregroundColor(.green)
                        .padding(.horizontal)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.1))
                        .cornerRadius(10)
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 5)
            }
            
            SearchBarView(
                searchText: $searchText,
                showSuggestions: $showSearchSuggestions,
                searchManager: searchManager
            ) { user in
                startNewChat(with: user)
            }
            
            if chatManager.isLoading {
                ProgressView()
                    .padding()
            }
            
            // Pinned Chats Section
            if !chatManager.pinnedChats.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "pin.fill")
                            .font(.caption)
                            .foregroundColor(.gray)
                        Text("Pinned")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundColor(.gray)
                        Spacer()
                    }
                    .padding(.horizontal)
                    .padding(.top, 5)
                    
                    ForEach(chatManager.pinnedChats) { chat in
                        ChatRow(
                            chat: chat,
                            chatManager: chatManager,
                            showNicknameSheet: $showNicknameSheet,
                            selectedChatForNickname: $selectedChatForNickname
                        )
                        .onAppear {
                            print("🔄 Displaying pinned chat: \(chat.displayName)")
                        }
                    }
                }
            }
            
            // Regular Chats
            List(chatManager.regularChats) { chat in
                ChatRow(
                    chat: chat,
                    chatManager: chatManager,
                    showNicknameSheet: $showNicknameSheet,
                    selectedChatForNickname: $selectedChatForNickname
                )
                .onAppear {
                    print("🔄 Displaying regular chat: \(chat.displayName)")
                    print("   Last message: \(chat.lastMessage)")
                    print("   Sender ID: \(chat.lastMessageSenderId ?? "nil")")
                    print("   Current user ID: \(authViewModel.currentUser?.id ?? "nil")")
                }
            }
            .listStyle(.plain)
            
            // Archived Chats Section
            if !chatManager.archivedChats.isEmpty {
                Button(action: {
                    showArchived.toggle()
                    HapticHelper.triggerHaptic(style: .light)
                }) {
                    HStack {
                        Image(systemName: "archivebox")
                            .font(.caption)
                        Text("Archived")
                            .font(.caption)
                            .fontWeight(.medium)
                        Text("(\(chatManager.archivedChats.count))")
                            .font(.caption2)
                            .foregroundColor(.gray)
                        Spacer()
                        Image(systemName: showArchived ? "chevron.up" : "chevron.down")
                            .font(.caption)
                    }
                    .foregroundColor(.gray)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                
                if showArchived {
                    ForEach(chatManager.archivedChats) { chat in
                        ChatRow(
                            chat: chat,
                            chatManager: chatManager,
                            showNicknameSheet: $showNicknameSheet,
                            selectedChatForNickname: $selectedChatForNickname
                        )
                    }
                }
            }
            
            // Empty State
            if chatManager.pinnedChats.isEmpty &&
               chatManager.regularChats.isEmpty &&
               chatManager.archivedChats.isEmpty &&
               !chatManager.isLoading {
                
                VStack(spacing: 20) {
                    Image(systemName: "message")
                        .font(.system(size: 60))
                        .foregroundColor(.gray)
                    
                    Text("No Chats Yet")
                        .font(.title2)
                        .fontWeight(.semibold)
                    
                    Text("Start a new conversation by searching for users")
                        .font(.body)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                    
                    Button(action: {
                        showNewChatSheet = true
                    }) {
                        Text("New Chat")
                            .fontWeight(.semibold)
                            .padding(.horizontal, 30)
                            .padding(.vertical, 12)
                            .background(Color.green)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                    .padding(.top, 10)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: chatManager.chats) { oldChats, newChats in
            // Update new message count
            let unreadCount = newChats.reduce(0) { $0 + $1.unreadCount }
            newMessageCount = unreadCount
            
            print("📊 Chats changed from \(oldChats.count) to \(newChats.count)")
            print("   New message count: \(unreadCount)")
            
            // Debug: Print all chats
            for (index, chat) in newChats.enumerated() {
                print("   Chat \(index + 1): \(chat.displayName)")
                print("     Last message: \(chat.lastMessage)")
                print("     Sender ID: \(chat.lastMessageSenderId ?? "nil")")
                print("     Time: \(chat.time)")
                print("     Unread: \(chat.unreadCount)")
            }
        }
        .onAppear {
            print("🚀 ChatsView appeared")
            print("   Current user ID: \(authViewModel.currentUser?.id ?? "nil")")
            print("   Linked auth UID: \(authViewModel.currentUser?.linkedAuthUid ?? "nil")")
            print("   Total chats: \(chatManager.chats.count)")
            
            // Listen for new chats
            setupChatNotifications()
            
            // Debug: Check if chat manager is set up
            if let linkedAuthUid = authViewModel.currentUser?.linkedAuthUid {
                print("✅ ChatManager should be set up for: \(linkedAuthUid)")
            } else {
                print("❌ No linked auth UID found")
            }
        }
        .onDisappear {
            print("👋 ChatsView disappeared")
        }
        .background(
            Color(.systemBackground)
                .onTapGesture {         // ✅ tap only hits background, never children
                    UIApplication.shared.sendAction(
                        #selector(UIResponder.resignFirstResponder),
                        to: nil, from: nil, for: nil
                    )
                }
        )
        .sheet(isPresented: $showNewChatSheet) {
            NewChatView(searchManager: searchManager) { user in
                startNewChat(with: user)
                showNewChatSheet = false
            }
        }
    }
    
    // Setup notifications for new chats
    private func setupChatNotifications() {
        NotificationCenter.default.addObserver(
            forName: NSNotification.Name("NewChatCreated"),
            object: nil,
            queue: .main
        ) { notification in
            if let chat = notification.userInfo?["chat"] as? Chat {
                print("📱 Received new chat notification: \(chat.displayName)")
                print("   Chat ID: \(chat.id)")
                print("   Last message: \(chat.lastMessage)")
                print("   Sender ID: \(chat.lastMessageSenderId ?? "nil")")
                
                // Trigger haptic or show a banner here
                HapticHelper.triggerNotificationHaptic(type: .success)
            }
        }
    }
    
    private func startNewChat(with user: AppUser) {
        guard let linkedAuthUid = authViewModel.currentUser?.linkedAuthUid,
              let currentUserId = authViewModel.currentUser?.id else {
            print("❌ Cannot start new chat: No user ID found")
            return
        }
        
        print("🚀 Starting new chat with: \(user.displayName)")
        print("   Current user ID: \(currentUserId)")
        print("   Target user ID: \(user.id)")
        print("   Linked auth UID: \(linkedAuthUid)")
        
        let chatId = chatManager.createOrGetChatId(with: user.id)
        
        print("   Generated chat ID: \(chatId)")
        
        let newChat = Chat(
            id: chatId,
            userId: user.id,
            username: user.username,
            phoneNumber: user.phoneNumber,
            lastMessage: "Say hello! 👋",
            time: "Now",
            unreadCount: 0,
            timestamp: Date(),
            isPinned: false,
            linkedAuthUid: linkedAuthUid,
            lastMessageSenderId: linkedAuthUid // Set to current user's ID
        )
        
        print("   Created chat object: \(newChat.displayName)")
        
        chatManager.addChat(newChat)
        
        createChatForOtherUser(chatId: chatId, otherUser: user, linkedAuthUid: linkedAuthUid, currentUserId: currentUserId)
        
        selectedChat = newChat
        print("✅ Chat started with: \(user.displayName)")
    }

    private func createChatForOtherUser(chatId: String, otherUser: AppUser, linkedAuthUid: String, currentUserId: String) {
        let db = Firestore.firestore()
        
        print("📝 Creating chat for other user: \(otherUser.displayName)")
        
        // Get current user's info
        db.collection("users1").document(currentUserId).getDocument { snapshot, error in
            if let error = error {
                print("❌ Error fetching current user: \(error.localizedDescription)")
                return
            }
            
            guard let document = snapshot, document.exists,
                  let data = document.data() else {
                print("❌ Current user not found in users1 collection")
                return
            }
            
            let currentUsername = data["username"] as? String
            let currentPhoneNumber = data["phoneNumber"] as? String ?? ""
            
            print("   Current user info: \(currentUsername ?? "no username"), \(currentPhoneNumber)")
            
            // Create chat data for the other user
            var chatData: [String: Any] = [
                "id": chatId,
                "userId": currentUserId,
                "phoneNumber": currentPhoneNumber,
                "lastMessage": "Say hello! 👋",
                "lastMessageSenderId": linkedAuthUid,
                "lastMessageTimestamp": Timestamp(date: Date()),
                "unreadCount": 1, // Set to 1 so they see it as new
                "isPinned": false,
                "isArchived": false,
                "linkedAuthUid": otherUser.linkedAuthUid ?? otherUser.id,
                "createdAt": Timestamp(date: Date()),
                "updatedAt": Timestamp(date: Date())
            ]
            
            if let username = currentUsername {
                chatData["username"] = username
            }
            
            // Create the chat document in the other user's collection
            let otherUserLinkedAuthUid = otherUser.linkedAuthUid ?? otherUser.id
            print("   Saving chat to other user's collection: \(otherUserLinkedAuthUid)")
            
            db.collection("users").document(otherUserLinkedAuthUid).collection("chats").document(chatId)
                .setData(chatData) { error in
                    if let error = error {
                        print("❌ Error creating chat for other user: \(error.localizedDescription)")
                    } else {
                        print("✅ Chat created for other user: \(otherUser.displayName)")
                        
                        // Also create an initial message
                        self.createInitialMessage(
                            chatId: chatId,
                            receiverId: otherUserLinkedAuthUid,
                            senderId: currentUserId,
                            senderUsername: currentUsername ?? "User"
                        )
                    }
                }
        }
    }
    
    // Create an initial message when starting a new chat
    private func createInitialMessage(chatId: String, receiverId: String, senderId: String, senderUsername: String) {
        let db = Firestore.firestore()
        
        print("💬 Creating initial message in chat: \(chatId)")
        print("   Sender: \(senderId)")
        print("   Receiver: \(receiverId)")
        
        let messageData: [String: Any] = [
            "id": UUID().uuidString,
            "text": "Say hello! 👋",
            "senderId": senderId,
            "receiverId": receiverId,
            "senderUsername": senderUsername,
            "timestamp": Timestamp(date: Date()),
            "isRead": false,
            "type": "text"
        ]
        
        // Create the message in the messages subcollection
        db.collection("chats").document(chatId).collection("messages").document(messageData["id"] as! String)
            .setData(messageData) { error in
                if let error = error {
                    print("❌ Error creating initial message: \(error.localizedDescription)")
                } else {
                    print("✅ Initial message created in chat: \(chatId)")
                }
            }
    }
}

// MARK: - Other Helper Views (Keep the same as before)

struct SearchBarView: View {
    @Binding var searchText: String
    @Binding var showSuggestions: Bool
    @ObservedObject var searchManager: UserSearchManager
    var onUserTap: (AppUser) -> Void
    @FocusState private var isSearchFocused: Bool
    
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.gray)
                
                TextField("Search by username or phone...", text: $searchText)
                    .autocapitalization(.none)
                    .autocorrectionDisabled()
                    .focused($isSearchFocused)
                    .onChange(of: searchText) { oldValue, newValue in
                        if !newValue.isEmpty {
                            searchManager.searchUsers(query: newValue)
                            showSuggestions = true
                        } else {
                            searchManager.clearSearch()
                            showSuggestions = false
                        }
                    }
                    .onSubmit {
                        isSearchFocused = false
                    }
                
                if !searchText.isEmpty {
                    Button(action: {
                        searchText = ""
                        searchManager.clearSearch()
                        showSuggestions = false
                        isSearchFocused = false
                    }) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.gray)
                    }
                }
            }
            .padding(10)
            .background(Color(.systemGray6))
            .cornerRadius(10)
            .padding(.horizontal)
            
            if searchManager.isLoading {
                ProgressView()
                    .padding(.top, 5)
            }
            
            if showSuggestions && !searchManager.searchResults.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(searchManager.searchResults.prefix(5)) { user in
                        Button(action: {
                            HapticHelper.triggerHaptic(style: .light)
                            onUserTap(user)
                            searchText = ""
                            searchManager.clearSearch()
                            showSuggestions = false
                            isSearchFocused = false
                        }) {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(Color.green.opacity(0.2))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        Text(String((user.username ?? user.phoneNumber).prefix(1).uppercased()))
                                            .font(.headline)
                                            .fontWeight(.bold)
                                            .foregroundColor(.green)
                                    )
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    if let username = user.username {
                                        Text("@\(username)")
                                            .font(.subheadline)
                                            .fontWeight(.medium)
                                            .foregroundColor(.primary)
                                    }
                                    
                                    Text(user.phoneNumber)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                
                                Spacer()
                            }
                            .padding(.horizontal)
                            .padding(.vertical, 10)
                        }
                        .background(Color(.systemBackground))
                        
                        if user.id != searchManager.searchResults.prefix(5).last?.id {
                            Divider()
                                .padding(.leading, 60)
                        }
                    }
                }
                .background(Color(.systemBackground))
                .cornerRadius(10)
                .shadow(color: Color.black.opacity(0.1), radius: 5, x: 0, y: 2)
                .padding(.horizontal)
                .padding(.top, 5)
            }
            
            if showSuggestions && searchText.count >= 3 && !searchManager.isLoading && searchManager.searchResults.isEmpty {
                Text("No users found")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 10)
            }
        }
        .padding(.vertical, 10)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    isSearchFocused = false
                }
            }
        }
    }
}
struct ChatRow: View {
    let chat: Chat
    @ObservedObject var chatManager: ChatManager
    @Binding var showNicknameSheet: Bool
    @Binding var selectedChatForNickname: Chat?
    
    // Add current user ID from environment
    @EnvironmentObject var authViewModel: AuthViewModel
    
    var body: some View {
        NavigationLink(value: chat) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.green.opacity(0.2))
                        .frame(width: 50, height: 50)
                        .overlay(
                            Text(String(chat.displayName.prefix(1).uppercased()))
                                .font(.title3)
                                .fontWeight(.bold)
                                .foregroundColor(.green)
                        )
                    
                    // Debug indicator for sender
                    if let lastMessageSenderId = chat.lastMessageSenderId,
                       let currentUserId = authViewModel.currentUser?.id {
                        Circle()
                            .stroke(lastMessageSenderId == currentUserId ? Color.blue : Color.gray, lineWidth: 1)
                            .frame(width: 50, height: 50)
                    }
                    
                    Circle()
                        .fill(Color.clear)
                        .frame(width: 50, height: 50)
                        .contentShape(Circle())
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Group {
                                if let nickname = chat.customNickname, !nickname.isEmpty {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(nickname)
                                            .font(.headline)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.primary)
                                        
                                        if let username = chat.username {
                                            Text("@\(username)")
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        } else {
                                            Text(chat.phoneNumber)
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                } else {
                                    Text(chat.username ?? chat.phoneNumber)
                                        .font(.headline)
                                        .fontWeight(.semibold)
                                        .foregroundColor(.primary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        
                        if chat.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2)
                                .foregroundColor(.gray)
                        }
                        
                        Spacer()
                        
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(chat.time)
                                .font(.caption)
                                .foregroundColor(.gray)
                            
                            // Only show unread badge for received messages
                            if chat.unreadCount > 0 {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 20, height: 20)
                                    .overlay(
                                        Text("\(chat.unreadCount)")
                                            .font(.caption2)
                                            .fontWeight(.bold)
                                            .foregroundColor(.white)
                                    )
                            }
                        }
                    }
                    
                    // Display last message with prefix if sent by current user
                    VStack(alignment: .leading, spacing: 2) {
                        Text(formattedLastMessage)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .contentShape(Rectangle())
                        
                        // Debug info (only visible during development)
                        if isDebugBuild() {
                            if let lastMessageSenderId = chat.lastMessageSenderId,
                               let currentUserId = authViewModel.currentUser?.id {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(lastMessageSenderId == currentUserId ? Color.blue : Color.gray)
                                        .frame(width: 6, height: 6)
                                    
                                    Text(lastMessageSenderId == currentUserId ? "You" : "Them")
                                        .font(.caption2)
                                        .foregroundColor(.gray)
                                        .opacity(0.5)
                                }
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 8)
            .background(debugBackgroundColor())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(action: {
                HapticHelper.triggerHaptic(style: .medium)
                chatManager.togglePin(chat.id)
            }) {
                Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
            }
            
            // Only show "Mark as Read" if there are unread messages
            // Unread messages should only be those sent by the other user
            if chat.unreadCount > 0 {
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    chatManager.markAsRead(chat.id)
                }) {
                    Label("Mark as Read", systemImage: "checkmark.circle")
                }
            } else {
                // "Mark as Unread" adds an unread count for received messages
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    chatManager.markAsUnread(chat.id)
                }) {
                    Label("Mark as Unread", systemImage: "circle")
                }
            }
            
            Button(action: {
                HapticHelper.triggerHaptic(style: .light)
                selectedChatForNickname = chat
                showNicknameSheet = true
            }) {
                Label(chat.customNickname == nil ? "Set Nickname" : "Edit Nickname",
                      systemImage: "person.crop.circle")
            }
            
            Divider()
            
            if !chat.isArchived {
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    chatManager.archiveChat(chat.id)
                }) {
                    Label("Archive", systemImage: "archivebox")
                }
            } else {
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    chatManager.unarchiveChat(chat.id)
                }) {
                    Label("Unarchive", systemImage: "archivebox.fill")
                }
            }
            
            Button(role: .destructive, action: {
                HapticHelper.triggerHaptic(style: .heavy)
                chatManager.deleteChat(chat.id)
            }) {
                Label("Delete Chat", systemImage: "trash")
            }
            
         
        }
        .onAppear {
            // Debug: Log chat info
            print("🔄 ChatRow appeared for: \(chat.displayName)")
            print("   Last message: \(chat.lastMessage)")
            print("   Last message sender ID: \(chat.lastMessageSenderId ?? "nil")")
            print("   Current user ID: \(authViewModel.currentUser?.id ?? "nil")")
            print("   Is last message from current user?: \(chat.lastMessageSenderId == authViewModel.currentUser?.id ? "YES" : "NO")")
            print("   Formatted message will show: \(formattedLastMessage)")
        }
    }
    
    // Helper to format last message based on sender
    // In ChatRow — REPLACE formattedLastMessage computed property
    private var formattedLastMessage: String {
        guard !chat.lastMessage.isEmpty else {
            return "No messages yet"
        }

        // ✅ Compare against linkedAuthUid (same as senderId stored in messages)
        if let lastMessageSenderId  = chat.lastMessageSenderId,
           let currentLinkedAuthUid = authViewModel.currentUser?.linkedAuthUid {

            if lastMessageSenderId == currentLinkedAuthUid {
                return "You: \(chat.lastMessage)"
            }
        }

        // ✅ Fallback — message from other person, show as-is
        return chat.lastMessage
    }
    // Helper function to check if we're in debug build
    private func isDebugBuild() -> Bool {
        #if DEBUG
        return true
        #else
        return false
        #endif
    }
    
    // Helper function for debug background color
    private func debugBackgroundColor() -> Color {
        if isDebugBuild() && chat.lastMessageSenderId == authViewModel.currentUser?.id {
            return Color.blue.opacity(0.02)
        } else {
            return Color.clear
        }
    }
}
struct NewChatView: View {
    @ObservedObject var searchManager: UserSearchManager
    @State private var searchText = ""
    @State private var showSuggestions = false
    @Environment(\.dismiss) var dismiss
    
    var onUserSelect: (AppUser) -> Void
    
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                SearchBarView(
                    searchText: $searchText,
                    showSuggestions: $showSuggestions,
                    searchManager: searchManager
                ) { user in
                    onUserSelect(user)
                    dismiss()
                }
                
                if searchManager.isLoading {
                    ProgressView()
                        .padding()
                }
                
                List(searchManager.searchResults) { user in
                    Button(action: {
                        HapticHelper.triggerHaptic(style: .light)
                        print("✅ Selected user: \(user.displayName)")
                        print("   User ID: \(user.id)")
                        print("   Username: \(user.username ?? "nil")")
                        print("   Phone: \(user.phoneNumber)")
                        onUserSelect(user)
                        dismiss()
                    }) {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(Color.green.opacity(0.2))
                                .frame(width: 40, height: 40)
                                .overlay(
                                    Text(String((user.username ?? user.phoneNumber).prefix(1).uppercased()))
                                        .font(.headline)
                                        .fontWeight(.bold)
                                        .foregroundColor(.green)
                                )
                            
                            VStack(alignment: .leading, spacing: 2) {
                                if let username = user.username {
                                    Text("@\(username)")
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                        .foregroundColor(.primary)
                                }
                                
                                Text(user.phoneNumber)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            
                            Spacer()
                        }
                        .padding(.vertical, 8)
                    }
                }
                .listStyle(.plain)
                .overlay {
                    if searchText.count >= 2 && !searchManager.isLoading && searchManager.searchResults.isEmpty {
                        VStack(spacing: 20) {
                            Image(systemName: "person.slash")
                                .font(.system(size: 50))
                                .foregroundColor(.gray)
                            
                            Text("No users found")
                                .font(.headline)
                                .foregroundColor(.primary)
                            
                            Text("Try searching with a different username or phone number")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 40)
                        }
                        .padding(.top, 50)
                    }
                }
            }
            .navigationTitle("New Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        print("❌ Cancelled new chat")
                        dismiss()
                    }
                }
            }
            .onAppear {
                print("🚀 NewChatView appeared")
                // Generate a dummy linked auth UID for search
                let linkedAuthUid = "temp_\(UUID().uuidString)"
                searchManager.setup(currentLinkedAuthUid: linkedAuthUid)
                print("   Set up search manager with temp UID: \(linkedAuthUid)")
            }
            .onDisappear {
                print("👋 NewChatView disappeared")
            }
        }
    }
}
struct UpdatesView: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "sparkles")
                .font(.system(size: 60))
                .foregroundColor(.green)
                .padding()
            
            Text("Your Updates")
                .font(.title2)
                .fontWeight(.bold)
            
            Text("Status updates will appear here")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }
}

struct CommunitiesView: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "person.3")
                .font(.system(size: 60))
                .foregroundColor(.green)
                .padding()
            
            Text("Groups")
                .font(.title2)
                .fontWeight(.bold)
            
            Text("Create or join group")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }
}

struct CallsView: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "phone")
                .font(.system(size: 60))
                .foregroundColor(.green)
                .padding()
            
            Text("Calls")
                .font(.title2)
                .fontWeight(.bold)
            
            Text("Your call history will appear here")
                .font(.body)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }
}

struct NicknameSheetView: View {
    let chat: Chat
    @ObservedObject var chatManager: ChatManager
    
    @State private var nicknameInput: String = ""
    @FocusState private var isNicknameFocused: Bool
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            VStack(spacing: 20) {
                Circle()
                    .fill(Color.green.opacity(0.2))
                    .frame(width: 80, height: 80)
                    .overlay(
                        Text(String(chat.displayName.prefix(1).uppercased()))
                            .font(.system(size: 36, weight: .bold))
                            .foregroundColor(.green)
                    )
                    .padding(.top, 20)
                
                VStack(spacing: 4) {
                    if let username = chat.username {
                        Text("@\(username)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }
                    
                    Text(chat.phoneNumber)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                
                VStack(alignment: .leading, spacing: 8) {
                    Text("Nickname")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    
                    TextField("Enter nickname", text: $nicknameInput)
                        .padding()
                        .background(Color(.systemGray6))
                        .cornerRadius(10)
                        .focused($isNicknameFocused)
                        .onAppear {
                            nicknameInput = chat.customNickname ?? ""
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                isNicknameFocused = true
                            }
                        }
                }
                .padding(.horizontal)
                
                if let currentNickname = chat.customNickname, !currentNickname.isEmpty {
                    VStack(spacing: 8) {
                        Text("Current Nickname:")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        
                        Text(currentNickname)
                            .font(.body)
                            .fontWeight(.medium)
                            .foregroundColor(.primary)
                    }
                    .padding()
                    .background(Color(.systemGray6).opacity(0.5))
                    .cornerRadius(10)
                    .padding(.horizontal)
                }
                
                Spacer()
                
                if chat.customNickname != nil {
                    Button(role: .destructive, action: {
                        HapticHelper.triggerHaptic(style: .medium)
                        chatManager.updateNickname(for: chat.id, nickname: nil)
                        dismiss()
                    }) {
                        Text("Remove Nickname")
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                            .padding()
                            .background(Color.red.opacity(0.1))
                            .foregroundColor(.red)
                            .cornerRadius(10)
                    }
                    .padding(.horizontal)
                }
            }
            .navigationTitle("Set Nickname")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") {
                        HapticHelper.triggerHaptic(style: .light)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Save") {
                        HapticHelper.triggerHaptic(style: .light)
                        let trimmedNickname = nicknameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        chatManager.updateNickname(for: chat.id, nickname: trimmedNickname.isEmpty ? nil : trimmedNickname)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(nicknameInput.trimmingCharacters(in: .whitespacesAndNewlines) == chat.customNickname)
                }
            }
            .onTapGesture {
                isNicknameFocused = false
            }
        }
        .presentationDetents([.height(400)])
        .presentationDragIndicator(.visible)
    }
}


// Placeholder for ChatContextMenuView
struct ChatContextMenuView: View {
    let chat: Chat
    let chatManager: ChatManager
    @State private var showNicknameSheet = false
    
    var body: some View {
        VStack {
            Button(action: {
                HapticHelper.triggerHaptic(style: .medium)
                chatManager.togglePin(chat.id)
            }) {
                Label(chat.isPinned ? "Unpin" : "Pin", systemImage: chat.isPinned ? "pin.slash" : "pin")
            }
            
            if chat.unreadCount > 0 {
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    chatManager.markAsRead(chat.id)
                }) {
                    Label("Mark as Read", systemImage: "checkmark.circle")
                }
            } else {
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    chatManager.markAsUnread(chat.id)
                }) {
                    Label("Mark as Unread", systemImage: "circle")
                }
            }
            
            Button(action: {
                HapticHelper.triggerHaptic(style: .light)
                showNicknameSheet = true
            }) {
                Label(chat.customNickname == nil ? "Set Nickname" : "Edit Nickname",
                      systemImage: "person.crop.circle")
            }
            
            Divider()
            
            if !chat.isArchived {
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    chatManager.archiveChat(chat.id)
                }) {
                    Label("Archive", systemImage: "archivebox")
                }
            } else {
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    chatManager.unarchiveChat(chat.id)
                }) {
                    Label("Unarchive", systemImage: "archivebox.fill")
                }
            }
            
            Button(role: .destructive, action: {
                HapticHelper.triggerHaptic(style: .heavy)
                chatManager.deleteChat(chat.id)
            }) {
                Label("Delete Chat", systemImage: "trash")
            }
        }
        .sheet(isPresented: $showNicknameSheet) {
            NicknameSheetView(
                chat: chat,
                chatManager: chatManager
            )
        }
    }
}
