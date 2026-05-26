// ChatScreen.swift
import SwiftUI
import FirebaseFirestore
import Combine
import UIKit
import FirebaseAuth

// MARK: - Enhanced Message Model
struct Message: Identifiable, Codable, Hashable {
    let id: String
    let senderId: String
    let receiverId: String
    let text: String
    let timestamp: Date
    var isRead: Bool
    var messageType: String
    var reactions: [String: String] // userId: emoji
    var replyToMessageId: String?
    var isPinned: Bool
    var isDeletedForSender: [String: Bool] // userId: isDeleted
    var isDeletedForEveryone: Bool
    var repliedMessageText: String? // Store replied message text for display
    var edited: Bool // Add this field for edited messages
    var editedAt: Date? // Add timestamp for when message was edited
    
    // Computed properties
    var timeString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: timestamp)
    }
    
    var dateString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: timestamp)
    }
    
    var isToday: Bool {
        Calendar.current.isDateInToday(timestamp)
    }
    
    var isYesterday: Bool {
        Calendar.current.isDateInYesterday(timestamp)
    }
    
    // Updated initializer with edited fields
    init(id: String, senderId: String, receiverId: String, text: String,
         timestamp: Date, isRead: Bool = false, messageType: String = "text",
         reactions: [String: String] = [:], replyToMessageId: String? = nil,
         isPinned: Bool = false, isDeletedForSender: [String: Bool] = [:],
         isDeletedForEveryone: Bool = false, repliedMessageText: String? = nil,
         edited: Bool = false, editedAt: Date? = nil) {
        self.id = id
        self.senderId = senderId
        self.receiverId = receiverId
        self.text = text
        self.timestamp = timestamp
        self.isRead = isRead
        self.messageType = messageType
        self.reactions = reactions
        self.replyToMessageId = replyToMessageId
        self.isPinned = isPinned
        self.isDeletedForSender = isDeletedForSender
        self.isDeletedForEveryone = isDeletedForEveryone
        self.repliedMessageText = repliedMessageText
        self.edited = edited
        self.editedAt = editedAt
    }
}

// MARK: - User Profile Model
struct UserProfile: Identifiable, Codable {
    let id: String
    let username: String
    let mobileNumber: String
    let email: String
    let profileImageUrl: String?
    let isOnline: Bool
    let lastSeen: Date
    
    var formattedMobileNumber: String {
        var formatted = mobileNumber
        if formatted.count == 10 {
            let index3 = formatted.index(formatted.startIndex, offsetBy: 3)
            let index7 = formatted.index(formatted.startIndex, offsetBy: 7)
            formatted.insert("-", at: index3)
            formatted.insert("-", at: index7)
        }
        return formatted
    }
}

// MARK: - Enhanced Message Manager
class MessageManager: ObservableObject {
    @Published var messages: [Message] = []
    @Published var isLoading = false
    @Published var errorMessage: String = ""
    @Published var isSending = false
    @Published var userProfile: UserProfile?
    @Published var pinnedMessages: [Message] = []
    @Published var isTyping: Bool = false
    @Published var otherUserIsTyping: Bool = false
    @Published var otherUserIsOnline: Bool = false
    
    private let db = Firestore.firestore()
    private var messagesListener: ListenerRegistration?
    private var userListener: ListenerRegistration?
    private var typingListener: ListenerRegistration?
    private var onlineStatusListener: ListenerRegistration?
    
    private var chatId: String?
    private var currentUserId: String?
    private var otherUserId: String?
    
    private var replyToMessage: Message?
    private var shouldScrollToMessageId: String?
    
    // Add this to MessageManager class
    private var userNamesCache: [String: String] = [:]

    func getUserName(for userId: String, completion: @escaping (String) -> Void) {
        // Check cache first
        if let cachedName = userNamesCache[userId] {
            completion(cachedName)
            return
        }
        
        // Return "You" for current user
        if let currentUserId = currentUserId, userId == currentUserId {
            userNamesCache[userId] = "You"
            completion("You")
            return
        }
        
        // Fetch from Firestore
        db.collection("users1").document(userId).getDocument { [weak self] snapshot, _ in
            guard let self = self else { return }
            
            let userName: String
            if let data = snapshot?.data(),
               let username = data["username"] as? String {
                userName = username
                // Cache the result
                self.userNamesCache[userId] = username
            } else {
                userName = "User"
            }
            
            completion(userName)
        }
    }
    
    func setup(chatId: String, currentUserId: String, otherUserId: String) {
        self.chatId = chatId
        self.currentUserId = currentUserId
        self.otherUserId = otherUserId
        
        loadMessages()
        loadUserProfile(userId: otherUserId)
        setupMessagesListener()
        setupUserTypingListener()
        setupOnlineStatusListener()
    }
    
    // MARK: - Real-time Listeners
    private func setupMessagesListener() {
        guard let chatId = chatId else { return }
        
        messagesListener?.remove()
        
        messagesListener = db.collection("chats").document(chatId).collection("messages")
            .order(by: "timestamp", descending: false)
            .addSnapshotListener { [weak self] snapshot, error in
                guard let self = self else { return }
                
                if let error = error {
                    print("❌ Error listening to messages: \(error.localizedDescription)")
                    DispatchQueue.main.async {
                        self.errorMessage = "Failed to load messages"
                    }
                    return
                }
                
                guard let documents = snapshot?.documents else {
                    DispatchQueue.main.async {
                        self.messages = []
                    }
                    return
                }
                
                let loadedMessages = documents.compactMap { document -> Message? in
                    self.parseMessage(from: document.data(), messageId: document.documentID)
                }
                
                DispatchQueue.main.async {
                    print("📱 Received \(loadedMessages.count) messages")
                    self.messages = loadedMessages.filter { message in
                        if message.isDeletedForEveryone { return false }
                        if let isDeleted = message.isDeletedForSender[self.currentUserId ?? ""], isDeleted {
                            return false
                        }
                        return true
                    }
                    self.updatePinnedMessages()
                    self.markMessagesAsRead()
                    
                    // Debug: Print messages
                    for message in self.messages {
                        print("💬 Message: \(message.text), Sender: \(message.senderId), Time: \(message.timeString)")
                    }
                }
            }
    }
    
    private func loadMessages() {
        guard let chatId = chatId else { return }
        
        isLoading = true
        
        db.collection("chats").document(chatId).collection("messages")
            .order(by: "timestamp", descending: false)
            .getDocuments { [weak self] snapshot, error in
                guard let self = self else { return }
                
                DispatchQueue.main.async {
                    self.isLoading = false
                    
                    if let error = error {
                        print("❌ Error loading messages: \(error.localizedDescription)")
                        self.errorMessage = "Failed to load messages"
                        return
                    }
                    
                    guard let documents = snapshot?.documents else {
                        print("📭 No messages found")
                        self.messages = []
                        return
                    }
                    
                    let loadedMessages = documents.compactMap { document -> Message? in
                        self.parseMessage(from: document.data(), messageId: document.documentID)
                    }
                    
                    self.messages = loadedMessages
                    print("✅ Loaded \(loadedMessages.count) messages")
                    
                    self.markMessagesAsRead()
                }
            }
    }
    
    private func setupUserTypingListener() {
        guard let chatId = chatId, let otherUserId = otherUserId else { return }
        
        typingListener = db.collection("chats").document(chatId)
            .collection("typingStatus").document(otherUserId)
            .addSnapshotListener { [weak self] snapshot, _ in
                guard let self = self,
                      let data = snapshot?.data(),
                      let isTyping = data["isTyping"] as? Bool else {
                    return
                }
                
                DispatchQueue.main.async {
                    self.otherUserIsTyping = isTyping
                }
            }
    }
    
    // In MessageManager — REPLACE setupOnlineStatusListener entirely
    private func setupOnlineStatusListener() {
        guard let otherUserId = otherUserId else { return }
        
        // ✅ Watch users1 for lastSeen + isOnline (correct collection)
        onlineStatusListener = db.collection("users1").document(otherUserId)
            .addSnapshotListener { [weak self] snapshot, error in
                guard let self = self,
                      let data = snapshot?.data() else { return }
                
                let isOnline  = data["isOnline"]  as? Bool ?? false
                let lastSeen  = (data["lastSeen"] as? Timestamp)?.dateValue() ?? Date()
                
                DispatchQueue.main.async {
                    self.otherUserIsOnline = isOnline
                    
                    // ✅ Also keep userProfile lastSeen in sync reactively
                    if let profile = self.userProfile {
                        let updated = UserProfile(
                            id:              profile.id,
                            username:        profile.username,
                            mobileNumber:    profile.mobileNumber,
                            email:           profile.email,
                            profileImageUrl: profile.profileImageUrl,
                            isOnline:        isOnline,
                            lastSeen:        lastSeen
                        )
                        self.userProfile = updated
                    }
                    
                    if isOnline {
                        self.updateAllMessagesAsReadWhenUserOnline()
                    }
                }
            }
    }
    // In MessageManager — add these two methods
    func markCurrentUserOnline() {
        guard let currentUserId = currentUserId else { return }
        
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
    }

    func markCurrentUserOffline() {
        guard let currentUserId = currentUserId else { return }
        
        db.collection("users1").document(currentUserId).updateData([
            "isOnline":  false,
            "lastSeen":  Timestamp(date: Date())
        ]) { error in
            if let error = error {
                print("❌ Error marking offline: \(error.localizedDescription)")
            } else {
                print("✅ Marked offline with lastSeen: \(Date())")
            }
        }
    }
    private func updateAllMessagesAsReadWhenUserOnline() {
        // Update all unread messages from current user to read status
        for i in 0..<self.messages.count {
            if self.messages[i].senderId == self.currentUserId && !self.messages[i].isRead {
                self.messages[i].isRead = true
                
                // Also update in Firestore
                self.markSingleMessageAsRead(messageId: self.messages[i].id)
            }
        }
        
        // Update the chat's unread count to 0
        self.resetChatUnreadCount()
    }
    
    private func markSingleMessageAsRead(messageId: String) {
        guard let chatId = chatId else { return }
        
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(["isRead": true]) { error in
                if let error = error {
                    print("❌ Error marking single message as read: \(error.localizedDescription)")
                }
            }
    }
    
    private func resetChatUnreadCount() {
        guard let chatId = chatId, let currentUserId = currentUserId else { return }
        
        db.collection("users").document(currentUserId).collection("chats").document(chatId)
            .updateData(["unreadCount": 0]) { error in
                if let error = error {
                    print("❌ Error resetting unread count when user online: \(error.localizedDescription)")
                }
            }
    }
    
    // MARK: - User Profile Management
    func loadUserProfile(userId: String) {
        db.collection("users1").document(userId).getDocument { [weak self] snapshot, error in
            guard let self = self else { return }
            
            if let error = error {
                print("❌ Error loading user profile: \(error.localizedDescription)")
                return
            }
            
            guard let data = snapshot?.data() else { return }
            
            let profile = UserProfile(
                id: userId,
                username: data["username"] as? String ?? "Unknown",
                mobileNumber: data["mobileNumber"] as? String ?? data["phoneNumber"] as? String ?? "Not provided",
                email: data["email"] as? String ?? "",
                profileImageUrl: data["profileImageUrl"] as? String,
                isOnline: data["isOnline"] as? Bool ?? false,
                lastSeen: (data["lastSeen"] as? Timestamp)?.dateValue() ?? Date()
            )
            
            DispatchQueue.main.async {
                self.userProfile = profile
            }
        }
    }
    
    // MARK: - Message Operations
    private func parseMessage(from data: [String: Any], messageId: String) -> Message? {
        guard let senderId = data["senderId"] as? String,
              let receiverId = data["receiverId"] as? String,
              let text = data["text"] as? String,
              let timestamp = data["timestamp"] as? Timestamp else {
            return nil
        }
        
        var reactions: [String: String] = [:]
        if let reactionsData = data["reactions"] as? [String: String] {
            reactions = reactionsData
        }
        
        var isDeletedForSender: [String: Bool] = [:]
        if let deletedData = data["isDeletedForSender"] as? [String: Bool] {
            isDeletedForSender = deletedData
        }
        
        var editedAt: Date? = nil
        if let editedTimestamp = data["editedAt"] as? Timestamp {
            editedAt = editedTimestamp.dateValue()
        }
        
        return Message(
            id: messageId,
            senderId: senderId,
            receiverId: receiverId,
            text: text,
            timestamp: timestamp.dateValue(),
            isRead: data["isRead"] as? Bool ?? false,
            messageType: data["messageType"] as? String ?? "text",
            reactions: reactions,
            replyToMessageId: data["replyToMessageId"] as? String,
            isPinned: data["isPinned"] as? Bool ?? false,
            isDeletedForSender: isDeletedForSender,
            isDeletedForEveryone: data["isDeletedForEveryone"] as? Bool ?? false,
            repliedMessageText: data["repliedMessageText"] as? String,
            edited: data["edited"] as? Bool ?? false,
            editedAt: editedAt
        )
    }
    
    func sendMessage(text: String, replyToMessage: Message? = nil, completion: @escaping (Bool) -> Void) {
        guard let chatId = chatId,
              let currentUserId = currentUserId,
              let otherUserId = otherUserId else {
            completion(false)
            return
        }
        
        isSending = true
        stopTyping()
        
        let messageId = UUID().uuidString
        let now = Date()
        
        var messageData: [String: Any] = [
            "id": messageId,
            "senderId": currentUserId,
            "receiverId": otherUserId,
            "text": text,
            "timestamp": Timestamp(date: now),
            "isRead": false,
            "messageType": "text",
            "createdAt": Timestamp(date: now),
            "reactions": [:] as [String: String],
            "isPinned": false as Bool,
            "isDeletedForSender": [:] as [String: Bool],
            "isDeletedForEveryone": false as Bool,
            "edited": false as Bool
        ]
        
        if let replyMessage = replyToMessage {
            messageData["replyToMessageId"] = replyMessage.id
            messageData["repliedMessageText"] = replyMessage.text
        }
        
        // Save message to Firestore
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .setData(messageData) { [weak self] error in
                guard let self = self else { return }
                
                DispatchQueue.main.async {
                    self.isSending = false
                    
                    if let error = error {
                        print("❌ Error sending message: \(error.localizedDescription)")
                        self.errorMessage = "Failed to send message"
                        completion(false)
                    } else {
                        print("✅ Message sent successfully: \(text)")
                        
                        // Update last message for BOTH users
                        self.updateLastMessageForBothUsers(
                            text: text,
                            currentUserId: currentUserId,
                            otherUserId: otherUserId,
                            chatId: chatId
                        )
                        
                        // Also update the other user's chat
                        self.createOrUpdateChatForOtherUser(
                            chatId: chatId,
                            currentUserId: currentUserId,
                            otherUserId: otherUserId,
                            messageText: text
                        )
                        
                        completion(true)
                        self.replyToMessage = nil
                    }
                }
            }
    }
    private func createOrUpdateChatForOtherUser(chatId: String, currentUserId: String, otherUserId: String, messageText: String) {
        let db = Firestore.firestore()
        
        // Get current user info to create chat for other user
        db.collection("users1").document(currentUserId).getDocument { snapshot, error in
            if let error = error {
                print("❌ Error fetching current user for other user's chat: \(error.localizedDescription)")
                return
            }
            
            guard let data = snapshot?.data() else {
                print("❌ Current user data not found")
                return
            }
            
            _ = data["username"] as? String
            let phoneNumber = data["phoneNumber"] as? String ?? ""
            
            let chatData: [String: Any] = [
                "id": chatId,
                "userId": currentUserId,
                "phoneNumber": phoneNumber,
                "lastMessage": messageText,
                "lastMessageSenderId": currentUserId, // Current user sent this
                "lastMessageTimestamp": Timestamp(date: Date()),
                "unreadCount": 1, // Other user should see this as unread
                "isPinned": false,
                "isArchived": false,
                "linkedAuthUid": otherUserId, // This chat belongs to the other user
                "createdAt": Timestamp(date: Date()),
                "updatedAt": Timestamp(date: Date())
            ]
            
            // Save to other user's chat collection
            db.collection("users").document(otherUserId).collection("chats").document(chatId)
                .setData(chatData) { error in
                    if let error = error {
                        print("❌ Error creating/updating chat for other user: \(error.localizedDescription)")
                    } else {
                        print("✅ Chat updated for other user: \(otherUserId)")
                    }
                }
        }
    }
    
    func updateMessage(_ messageId: String, newText: String, completion: @escaping (Bool) -> Void) {
        guard let chatId = chatId else {
            completion(false)
            return
        }
        
        let updateData: [String: Any] = [
            "text": newText,
            "edited": true,
            "editedAt": Timestamp(date: Date())
        ]
        
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(updateData) { error in
                DispatchQueue.main.async {
                    if let error = error {
                        print("❌ Error updating message: \(error.localizedDescription)")
                        completion(false)
                    } else {
                        // Update the last message in chat
                        self.updateLastMessageForBothUsers(
                            text: newText,
                            currentUserId: self.currentUserId ?? "",
                            otherUserId: self.otherUserId ?? "",
                            chatId: chatId
                        )
                        completion(true)
                    }
                }
            }
    }
    
    func updateTypingStatus(isTyping: Bool) {
        guard let chatId = chatId, let currentUserId = currentUserId else { return }
        
        db.collection("chats").document(chatId)
            .collection("typingStatus").document(currentUserId)
            .setData([
                "isTyping": isTyping,
                "timestamp": Timestamp(date: Date())
            ])
    }
    
    func startTyping() {
        isTyping = true
        updateTypingStatus(isTyping: true)
    }
    
    func stopTyping() {
        isTyping = false
        updateTypingStatus(isTyping: false)
    }
    
    // MARK: - Message Actions
    func addReaction(_ emoji: String, to messageId: String) {
        guard let chatId = chatId, let currentUserId = currentUserId else { return }
        
        let updateData = [
            "reactions.\(currentUserId)": emoji
        ]
        
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(updateData) { error in
                if let error = error {
                    print("❌ Error adding reaction: \(error.localizedDescription)")
                }
            }
    }
    
    func removeReaction(from messageId: String) {
        guard let chatId = chatId, let currentUserId = currentUserId else { return }
        
        let updateData = [
            "reactions.\(currentUserId)": FieldValue.delete()
        ]
        
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(updateData) { error in
                if let error = error {
                    print("❌ Error removing reaction: \(error.localizedDescription)")
                }
            }
    }
    
    func deleteMessageForMe(_ messageId: String) {
        guard let chatId = chatId, let currentUserId = currentUserId else { return }
        
        let updateData = [
            "isDeletedForSender.\(currentUserId)": true
        ]
        
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(updateData) { error in
                if let error = error {
                    print("❌ Error deleting message for me: \(error.localizedDescription)")
                }
            }
    }
    
    func deleteMessageForEveryone(_ messageId: String) {
        guard let chatId = chatId else { return }
        
        let updateData = [
            "isDeletedForEveryone": true,
            "text": "This message was deleted",
            "messageType": "deleted"
        ] as [String : Any]
        
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(updateData) { error in
                if let error = error {
                    print("❌ Error deleting message for everyone: \(error.localizedDescription)")
                }
            }
    }
    
    func pinMessage(_ messageId: String) {
        guard let chatId = chatId else { return }
        
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(["isPinned": true]) { [weak self] error in
                if let error = error {
                    print("❌ Error pinning message: \(error.localizedDescription)")
                } else {
                    self?.updatePinnedMessages()
                }
            }
    }
    
    func unpinMessage(_ messageId: String) {
        guard let chatId = chatId else { return }
        
        db.collection("chats").document(chatId).collection("messages").document(messageId)
            .updateData(["isPinned": false]) { [weak self] error in
                if let error = error {
                    print("❌ Error unpinning message: \(error.localizedDescription)")
                } else {
                    self?.updatePinnedMessages()
                }
            }
    }
    
    func replyToMessage(_ message: Message) {
        replyToMessage = message
    }
    
    func clearReply() {
        replyToMessage = nil
    }
    
    private func updatePinnedMessages() {
        pinnedMessages = messages.filter { $0.isPinned }
    }
    
    private func updateMessageReadStatuses() {
        DispatchQueue.main.async {
            for i in 0..<self.messages.count {
                if self.messages[i].senderId == self.currentUserId && !self.messages[i].isRead {
                    self.messages[i].isRead = true
                }
            }
        }
    }
    
    private func updateLastMessageForBothUsers(text: String, currentUserId: String, otherUserId: String, chatId: String, replyToMessage: Message? = nil) {
        let updateData: [String: Any] = [
            "lastMessage": text,
            "lastMessageTimestamp": Timestamp(date: Date()),
            "lastMessageSenderId": currentUserId,
            "updatedAt": Timestamp(date: Date()),
            "hasUnreadMessages": true
        ]
        
        // Update the main chat document
        db.collection("chats").document(chatId).updateData(updateData) { error in
            if let error = error {
                print("❌ Error updating last message in chat: \(error.localizedDescription)")
            }
        }
        
        // Update current user's chat
        updateUserChat(userId: currentUserId, chatId: chatId, text: text, unreadCount: 0, senderId: currentUserId)
        
        // Update other user's chat (with unread count)
        updateUserChat(userId: otherUserId, chatId: chatId, text: text, unreadCount: 1, senderId: currentUserId)
    }

    private func updateUserChat(userId: String, chatId: String, text: String, unreadCount: Int, senderId: String) {
        let updateData: [String: Any] = [
            "lastMessage": text,
            "lastMessageSenderId": senderId,
            "lastMessageTimestamp": Timestamp(date: Date()),
            "unreadCount": unreadCount,
            "updatedAt": Timestamp(date: Date())
        ]
        
        db.collection("users").document(userId).collection("chats").document(chatId)
            .updateData(updateData) { error in
                if let error = error {
                    print("❌ Error updating user chat for \(userId): \(error.localizedDescription)")
                } else {
                    print("✅ User chat updated for \(userId)")
                }
            }
    }
    private func updateUserChat(userId: String, chatId: String, text: String, unreadCount: Int) {
        db.collection("users").document(userId).collection("chats").document(chatId)
            .updateData([
                "lastMessage": text,
                "lastMessageTimestamp": Timestamp(date: Date()),
                "unreadCount": unreadCount,
                "updatedAt": Timestamp(date: Date())
            ]) { error in
                if let error = error {
                    print("❌ Error updating user chat for \(userId): \(error.localizedDescription)")
                }
            }
    }
    
    private func markMessagesAsRead() {
        guard let chatId = chatId, let currentUserId = currentUserId else { return }
        
        let unreadMessages = messages.filter { $0.senderId != currentUserId && !$0.isRead }
        
        for message in unreadMessages {
            db.collection("chats").document(chatId).collection("messages").document(message.id)
                .updateData(["isRead": true]) { error in
                    if let error = error {
                        print("❌ Error marking message as read: \(error.localizedDescription)")
                    }
                }
        }
        
        db.collection("users").document(currentUserId).collection("chats").document(chatId)
            .updateData(["unreadCount": 0]) { error in
                if let error = error {
                    print("❌ Error resetting unread count: \(error.localizedDescription)")
                }
            }
    }
    
    // MARK: - Cleanup
    deinit {
        messagesListener?.remove()
        userListener?.remove()
        typingListener?.remove()
        onlineStatusListener?.remove()
        stopTyping()
    }
}

// MARK: - ViewModel for Reaction Details
class ReactionDetailsViewModel: ObservableObject {
    @Published var emojiGroups: [String: [String]] = [:]
    @Published var userNames: [String: String] = [:]
    
    private var messageManager: MessageManager
    
    init(messageManager: MessageManager) {
        self.messageManager = messageManager
    }
    
    func loadReactionDetails(message: Message, currentUserId: String?) {
        // Group reactions by emoji
        let grouped = Dictionary(grouping: message.reactions.keys, by: { userId in
            message.reactions[userId] ?? ""
        })
        
        self.emojiGroups = grouped
        
        // Load user names for all user IDs
        let allUserIds = Set(message.reactions.keys)
        for userId in allUserIds {
            messageManager.getUserName(for: userId) { [weak self] userName in
                DispatchQueue.main.async {
                    self?.userNames[userId] = userName
                }
            }
        }
        
        // Set current user name immediately
        if let currentUserId = currentUserId {
            userNames[currentUserId] = "You"
        }
    }
}

// MARK: - Enhanced Chat Screen
struct ChatScreen: View {
    let chat: Chat
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var authViewModel: AuthViewModel
    @StateObject private var messageManager = MessageManager()
    
    @State private var messageText = ""
    @State private var showDeleteAlert = false
    @State private var messageToDelete: Message?
    @State private var deleteOption: DeleteOption = .forMe
    @State private var showProfileView = false
    @State private var showReactionPicker = false
    @State private var messageForReaction: Message?
    @State private var showMessageOptions = false
    @State private var selectedMessage: Message?
    @State private var replyToMessage: Message?
    @State private var showPinnedMessages = false
    @State private var showClearChatConfirmation = false
    @State private var showNicknameSheet = false
    @State private var nicknameInput = ""
    @State private var showEditMessage = false
    @State private var editingMessageText = ""
    @State private var messageToEdit: Message?
    
    @State private var showReactionDetails = false
    @State private var reactionDetailsForMessage: Message?
    
    @FocusState private var isMessageFieldFocused: Bool
    @Environment(\.dismiss) var dismiss
    @State private var typingTimer: Timer?
    
    enum DeleteOption {
        case forMe, forEveryone
    }
    
    var body: some View {
        chatContent
            .onTapGesture {
                // Dismiss keyboard when tapping anywhere
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                
                // Also dismiss reaction picker if keyboard is active
                if showReactionPicker {
                    withAnimation {
                        showReactionPicker = false
                    }
                }
            }
    }
    
    private var chatContent: some View {
        ZStack {
            VStack(spacing: 0) {
                header
                
                if let replyMessage = replyToMessage {
                    ReplyBannerView(message: replyMessage, onClose: {
                        replyToMessage = nil
                        messageManager.clearReply()
                    })
                    .transition(.move(edge: .top))
                }
                
                messagesList()
                
                EnhancedMessageInputView(
                    messageText: $messageText,
                    isSending: messageManager.isSending,
                    replyToMessage: $replyToMessage,
                    onSend: sendMessage,
                    onStartTyping: {
                        messageManager.startTyping()
                        resetTypingTimer()
                    },
                    onClearReply: {
                        replyToMessage = nil
                        messageManager.clearReply()
                    }
                )
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(Color(.systemBackground))
                .overlay(
                    Rectangle()
                        .frame(height: 0.5)
                        .foregroundColor(Color(.separator)),
                    alignment: .top
                )
            }
            .navigationBarHidden(true)
            .background(Color(.systemGroupedBackground))
            .onTapGesture {
                // Dismiss keyboard when tapping anywhere
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            
            overlays
        }
        .sheet(isPresented: $showPinnedMessages) {
            PinnedMessagesView(messages: messageManager.pinnedMessages)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showNicknameSheet) {
            ChatNicknameSheetView(
                chat: chat,
                nicknameInput: $nicknameInput,
                chatManager: chatManager,
                isPresented: $showNicknameSheet
            )
        }
        .sheet(isPresented: $showEditMessage) {
            EditMessageView(
                messageText: $editingMessageText,
                isPresented: $showEditMessage,
                onSave: {
                    if let message = messageToEdit {
                        messageManager.updateMessage(message.id, newText: editingMessageText) { success in
                            if success {
                                messageToEdit = nil
                                editingMessageText = ""
                            }
                        }
                    }
                }
            )
            .presentationDetents([.height(200)])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showReactionDetails) {
            ReactionDetailsSheet(
                message: reactionDetailsForMessage,
                messageManager: messageManager,
                currentUserId: authViewModel.currentUser?.id,
                isPresented: $showReactionDetails,
                onRemoveReaction: { messageId in
                    messageManager.removeReaction(from: messageId)
                }
            )
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog("Message Options", isPresented: $showMessageOptions, titleVisibility: .visible) {
            if let message = selectedMessage {
                Button("Reply") {
                    replyToMessage = message
                    messageManager.replyToMessage(message)
                    showMessageOptions = false
                }
                
                if message.senderId == authViewModel.currentUser?.id {
                    Button("Edit") {
                        messageToEdit = message
                        editingMessageText = message.text
                        showEditMessage = true
                        showMessageOptions = false
                    }
                }
                
                if message.isPinned {
                    Button("Unpin Message") {
                        messageManager.unpinMessage(message.id)
                        showMessageOptions = false
                    }
                } else {
                    Button("Pin Message") {
                        messageManager.pinMessage(message.id)
                        showMessageOptions = false
                    }
                }
                
                Button("React") {
                    messageForReaction = message
                    showReactionPicker = true
                    showMessageOptions = false
                }
                
                if message.senderId == authViewModel.currentUser?.id {
                    Divider()
                    
                    Button("Delete for Me", role: .destructive) {
                        messageManager.deleteMessageForMe(message.id)
                        showMessageOptions = false
                    }
                    
                    Button("Delete for Everyone", role: .destructive) {
                        messageToDelete = message
                        deleteOption = .forEveryone
                        showDeleteAlert = true
                        showMessageOptions = false
                    }
                } else {
                    Button("Delete for Me", role: .destructive) {
                        messageManager.deleteMessageForMe(message.id)
                        showMessageOptions = false
                    }
                }
            }
        }
        .alert("Delete Message", isPresented: $showDeleteAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Delete", role: .destructive) {
                if let message = messageToDelete {
                    if deleteOption == .forEveryone {
                        messageManager.deleteMessageForEveryone(message.id)
                    } else {
                        messageManager.deleteMessageForMe(message.id)
                    }
                }
            }
        } message: {
            if deleteOption == .forEveryone {
                Text("Are you sure you want to delete this message for everyone? This action cannot be undone.")
            } else {
                Text("Are you sure you want to delete this message for yourself?")
            }
        }
        .alert("Clear Chat", isPresented: $showClearChatConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Clear", role: .destructive) {
                clearChat()
            }
        } message: {
            Text("Are you sure you want to clear all messages in this chat? This action cannot be undone.")
        }
        .onAppear {
            setupMessageManager()
            // In ChatScreen — inside .onAppear, add after existing observer
            messageManager.markCurrentUserOnline()
            
            NotificationCenter.default.addObserver(
                forName: NSNotification.Name("PIVISendMessage"),
                object: nil,
                queue: .main
            ) { note in
                guard let text    = note.userInfo?["text"]   as? String,
                      let chatId  = note.userInfo?["chatId"] as? String,
                      chatId == chat.id else { return }

                messageText = text
                sendMessage()
            }
        }
        .onDisappear {
            messageManager.stopTyping()
            messageManager.markCurrentUserOffline()
            typingTimer?.invalidate()
            // In ChatScreen .onDisappear — add alongside existing removeObserver
            NotificationCenter.default.removeObserver(
                self,
                name: NSNotification.Name("PIVISendMessage"),
                object: nil
            )
        }
        .animation(.spring(), value: showProfileView)
    }
    
    // MARK: - Private Computed Views and Methods
    
    private var header: some View {
        HStack {
            Button(action: {
                HapticHelper.triggerHaptic(style: .light)
                dismiss()
            }) {
                Image(systemName: "chevron.left")
                    .font(.title3)
                    .foregroundColor(.primary)
            }
            
            // Profile picture and name (tappable for profile view)
            Button(action: {
                HapticHelper.triggerHaptic(style: .light)
                showProfileView = true
            }) {
                HStack {
                    Circle()
                        .fill(Color.gray.opacity(0.3))
                        .frame(width: 40, height: 40)
                        .overlay(
                            Image(systemName: "person.fill")
                                .foregroundColor(.gray)
                        )
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chat.displayName)
                            .font(.headline)
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)
                        
                        // In ChatScreen header — REPLACE the last seen Text block
                        if messageManager.otherUserIsTyping {
                            Text("typing...")
                                .font(.caption)
                                .foregroundColor(.green)
                        } else if messageManager.otherUserIsOnline {
                            Text("online")
                                .font(.caption)
                                .foregroundColor(.green)
                        } else if let profile = messageManager.userProfile {
                            // ✅ Use profile.lastSeen which is now updated reactively
                            Text("last seen \(relativeTime(from: profile.lastSeen))")
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .id(profile.lastSeen) // ✅ Force SwiftUI to re-render when lastSeen changes
                        }
                    }
                }
            }
            
            Spacer()
            
            // More options button
            Menu {
                // View Profile option
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    showProfileView = true
                }) {
                    Label("View Profile", systemImage: "person.circle")
                }
                
                // Nickname option
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    nicknameInput = chat.customNickname ?? ""
                    showNicknameSheet = true
                }) {
                    Label(chat.customNickname == nil ? "Set Nickname" : "Edit Nickname",
                          systemImage: "person.crop.circle")
                }
                
                // Clear Chat option
                Button(role: .destructive, action: {
                    HapticHelper.triggerHaptic(style: .medium)
                    showClearChatConfirmation = true
                }) {
                    Label("Clear Chat", systemImage: "trash")
                }
                
            } label: {
                Image(systemName: "ellipsis")
                    .font(.title3)
                    .foregroundColor(.primary)
            }
        }
        .padding()
        .background(Color(.systemBackground))
        .overlay(
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(Color(.separator)),
            alignment: .bottom
        )
    }
    
    private func messagesList() -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if messageManager.isLoading {
                        ProgressView()
                            .padding()
                    } else if messageManager.messages.isEmpty {
                        EmptyChatView()
                    } else {
                        ForEach(messageManager.messages) { message in
                            MessageRow(
                                message: message,
                                isCurrentUser: message.senderId == authViewModel.currentUser?.id,
                                messageManager: messageManager,
                                onReact: { msg in
                                    messageForReaction = msg
                                    showReactionPicker = true
                                },
                                onLongPress: { msg in
                                    selectedMessage = msg
                                    showMessageOptions = true
                                },
                                onSwipeRight: { msg in
                                    // Handle swipe right to reply
                                    replyToMessage = msg
                                    messageManager.replyToMessage(msg)
                                    HapticHelper.triggerHaptic(style: .light)
                                }
                            )
                            .id(message.id)
                            
                            if shouldShowDateSeparator(for: message) {
                                DateSeparator(date: message.timestamp)
                                    .padding(.vertical, 8)
                            }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            .onChange(of: messageManager.messages.count) { _, _ in
                scrollToBottom(proxy: proxy)
            }
            .onChange(of: replyToMessage) { _, newValue in
                if let message = newValue {
                    scrollToMessage(id: message.id, proxy: proxy)
                }
            }
            .onAppear {
                scrollToBottom(proxy: proxy, animated: false)
            }
        }
    }
    
    private var overlays: some View {
        Group {
            // Reaction Picker Overlay
            if showReactionPicker, let message = messageForReaction {
                ReactionPickerOverlay(
                    message: message,
                    isPresented: $showReactionPicker,
                    onReactionSelected: { emoji in
                        messageManager.addReaction(emoji, to: message.id)
                    },
                    onReactionRemoved: {
                        messageManager.removeReaction(from: message.id)
                    }
                )
                .zIndex(999) // Ensure it's above keyboard
                .ignoresSafeArea(.keyboard) // KEY FIX: Ignore keyboard safe area
            }
            
            // Center Profile View Overlay
            if showProfileView {
                Color.black.opacity(0.4)
                    .edgesIgnoringSafeArea(.all)
                    .onTapGesture {
                        withAnimation {
                            showProfileView = false
                        }
                    }
                
                CenteredProfileView(
                    profile: messageManager.userProfile,
                    isPresented: $showProfileView
                )
                .transition(.scale.combined(with: .opacity))
                .zIndex(1)
            }
        }
    }
    
    // MARK: - Private Methods
    
    private func setupMessageManager() {
        if let currentUserId = authViewModel.currentUser?.id {
            messageManager.setup(
                chatId: chat.id,
                currentUserId: currentUserId,
                otherUserId: chat.userId
            )
            chatManager.markAsRead(chat.id)
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            isMessageFieldFocused = true
        }
    }
    
    private func sendMessage() {
        let trimmedText = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else { return }
        
        HapticHelper.triggerHaptic(style: .light)
        messageManager.sendMessage(text: trimmedText, replyToMessage: replyToMessage) { success in
            if success {
                messageText = ""
                replyToMessage = nil
                messageManager.clearReply()
                chatManager.updateLastMessage(for: chat.id, message: trimmedText)
            }
        }
    }
    
    private func clearChat() {
        for message in messageManager.messages {
            messageManager.deleteMessageForMe(message.id)
        }
    }
    
    private func resetTypingTimer() {
        typingTimer?.invalidate()
        typingTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false) { _ in
            messageManager.stopTyping()
        }
    }
    
    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool = true) {
        if let lastMessage = messageManager.messages.last {
            if animated {
                withAnimation {
                    proxy.scrollTo(lastMessage.id, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(lastMessage.id, anchor: .bottom)
            }
        }
    }
    
    private func scrollToMessage(id: String, proxy: ScrollViewProxy) {
        withAnimation {
            proxy.scrollTo(id, anchor: .center)
        }
    }
    
    private func shouldShowDateSeparator(for message: Message) -> Bool {
        guard let index = messageManager.messages.firstIndex(where: { $0.id == message.id }) else {
            return false
        }
        
        if index == 0 {
            return true
        }
        
        let previousMessage = messageManager.messages[index - 1]
        return !Calendar.current.isDate(message.timestamp, inSameDayAs: previousMessage.timestamp)
    }
    
    private func relativeTime(from date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Message Row with Swipe and Double Tap Gesture
private struct MessageRow: View {
    let message: Message
    let isCurrentUser: Bool
    @ObservedObject var messageManager: MessageManager
    let onReact: (Message) -> Void
    let onLongPress: (Message) -> Void
    let onSwipeRight: (Message) -> Void
    
    @State private var offset: CGFloat = 0
    @State private var isSwiping = false
    
    var body: some View {
        ZStack {
            // Swipe background (Reply indicator)
            if offset > 50 {
                HStack {
                    Spacer()
                    VStack {
                        Image(systemName: "arrowshape.turn.up.left.fill")
                            .font(.title2)
                            .foregroundColor(.blue)
                        Text("Reply")
                            .font(.caption)
                            .foregroundColor(.blue)
                    }
                    .padding(.trailing, 20)
                }
            }
            
            EnhancedMessageBubble(
                message: message,
                isCurrentUser: isCurrentUser,
                onReact: onReact,
                onLongPress: onLongPress,
                messageManager: messageManager
            )
            .offset(x: offset)
            .gesture(
                DragGesture()
                    .onChanged { gesture in
                        // Only allow swipe right for non-current user messages
                        // Allow both directions for current user messages
                        if gesture.translation.width > 0 || isCurrentUser {
                            isSwiping = true
                            offset = gesture.translation.width
                        }
                    }
                    .onEnded { gesture in
                        withAnimation(.spring()) {
                            if offset > 100 { // Swipe threshold for reply
                                onSwipeRight(message)
                            }
                            offset = 0
                            isSwiping = false
                        }
                    }
            )
            .simultaneousGesture(
                TapGesture(count: 2).onEnded {
                    // Double tap shows reaction picker
                    HapticHelper.triggerHaptic(style: .medium)
                    onReact(message)
                }
            )
        }
    }
}

// MARK: - Enhanced Message Bubble
struct EnhancedMessageBubble: View {
    let message: Message
    let isCurrentUser: Bool
    let onReact: (Message) -> Void
    let onLongPress: (Message) -> Void
    @ObservedObject var messageManager: MessageManager
    
    @State private var isPressed = false
    
    // Check if current user has reacted to this message
    private var currentUserReaction: String? {
        guard let currentUserId = Auth.auth().currentUser?.uid else { return nil }
        return message.reactions[currentUserId]
    }
    
    private var hasCurrentUserReacted: Bool {
        return currentUserReaction != nil
    }
    
    // Determine if message should be shown as "seen" (green) based on online/lastSeen
    private var hasMessageBeenSeenByOtherUser: Bool {
        // Check if other user is currently online (they can see messages)
        if messageManager.otherUserIsOnline {
            return true
        }
        
        // OR check if other user's lastSeen is after this message was sent
        if let otherUserLastSeen = messageManager.userProfile?.lastSeen,
           otherUserLastSeen >= message.timestamp {
            return true
        }
        
        return false
    }
    
    private var bubbleColor: Color {
        if isCurrentUser {
            // Bubble turns green if other user is online/has lastSeen after message
            // OR if message is marked as read in Firestore
            if hasMessageBeenSeenByOtherUser || message.isRead {
                return Color.green
            } else {
                return Color.blue.opacity(0.8)
            }
        } else {
            return Color(.systemGray5)
        }
    }
    
    private var textColor: Color {
        isCurrentUser ? .white : .primary
    }
    
    var body: some View {
        VStack(alignment: isCurrentUser ? .trailing : .leading, spacing: 2) {
            // Reply indicator if this is a reply
            if let repliedMessageText = message.repliedMessageText, !repliedMessageText.isEmpty {
                ReplyPreviewView(text: repliedMessageText, isCurrentUser: isCurrentUser)
            }
            
            HStack {
                if isCurrentUser {
                    Spacer(minLength: 60)
                    
                    VStack(alignment: .trailing, spacing: 4) {
                        // Message bubble with context menu
                        messageContent
                        
                        // Reactions appear below message (WhatsApp style)
                        if !message.reactions.isEmpty {
                            ReactionsView(
                                reactions: message.reactions,
                                isCurrentUser: isCurrentUser,
                                currentUserId: Auth.auth().currentUser?.uid,
                                onReactionTap: { emoji in
                                    if let currentUserId = Auth.auth().currentUser?.uid,
                                       message.reactions[currentUserId] == emoji {
                                        messageManager.removeReaction(from: message.id)
                                    } else {
                                        // Open details sheet
                                        NotificationCenter.default.post(
                                            name: Notification.Name("OpenReactionDetails"),
                                            object: nil,
                                            userInfo: ["messageId": message.id]
                                        )
                                    }
                                },
                                onOpenDetails: {
                                    NotificationCenter.default.post(
                                        name: Notification.Name("OpenReactionDetails"),
                                        object: nil,
                                        userInfo: ["messageId": message.id]
                                    )
                                }
                            )
                            .padding(.top, 2)
                        }
                        
                        // Time and read status
                        timeAndStatusView
                    }
                    .padding(.trailing, 8)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        // Message bubble with context menu
                        messageContent
                        
                        // Reactions appear below message (WhatsApp style)
                        if !message.reactions.isEmpty {
                            ReactionsView(
                                reactions: message.reactions,
                                isCurrentUser: isCurrentUser,
                                currentUserId: Auth.auth().currentUser?.uid,
                                onReactionTap: { emoji in
                                    if let currentUserId = Auth.auth().currentUser?.uid,
                                       message.reactions[currentUserId] == emoji {
                                        messageManager.removeReaction(from: message.id)
                                    } else {
                                        // Open details sheet
                                        NotificationCenter.default.post(
                                            name: Notification.Name("OpenReactionDetails"),
                                            object: nil,
                                            userInfo: ["messageId": message.id]
                                        )
                                    }
                                },
                                onOpenDetails: {
                                    NotificationCenter.default.post(
                                        name: Notification.Name("OpenReactionDetails"),
                                        object: nil,
                                        userInfo: ["messageId": message.id]
                                    )
                                }
                            )
                            .padding(.top, 2)
                        }
                        
                        // Time
                        Text(message.timeString)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding(.leading, 8)
                    
                    Spacer(minLength: 60)
                }
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
    }
    
    private var messageContent: some View {
        Group {
            if message.isDeletedForEveryone {
                Text("This message was deleted")
                    .italic()
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(bubbleColor)
                    .cornerRadius(18)
                    .cornerRadius(4, corners: [.topLeft, .topRight, .bottomLeft])
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(message.text)
                    
                    if message.edited {
                        Text("edited")
                            .font(.caption2)
                            .foregroundColor(isCurrentUser ? .white.opacity(0.7) : .secondary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(bubbleColor)
                .foregroundColor(textColor)
                .cornerRadius(18)
                .cornerRadius(4, corners: isCurrentUser ? [.topLeft, .topRight, .bottomLeft] : [.topLeft, .topRight, .bottomRight])
                .scaleEffect(isPressed ? 0.95 : 1.0)
                .onLongPressGesture(minimumDuration: 0.5) {
                    HapticHelper.triggerHaptic(style: .medium)
                    onLongPress(message)
                    isPressed = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        isPressed = false
                    }
                }
                // REMOVED: Single tap gesture since we only want long press for options
                // Double tap is handled in MessageRow
            }
        }
    }
    
    private var timeAndStatusView: some View {
        HStack(spacing: 4) {
            Text(message.timeString)
                .font(.caption2)
                .foregroundColor(isCurrentUser ? .white.opacity(0.7) : .secondary)
            
            if isCurrentUser {
                if message.isRead {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption2)
                        .foregroundColor(.white)
                } else {
                    Image(systemName: "checkmark.circle")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.7))
                }
            }
        }
    }
}

// MARK: - Reactions View
struct ReactionsView: View {
    let reactions: [String: String]
    let isCurrentUser: Bool
    let currentUserId: String?
    let onReactionTap: ((String) -> Void)?
    let onOpenDetails: (() -> Void)?
    
    init(reactions: [String: String],
         isCurrentUser: Bool,
         currentUserId: String? = nil,
         onReactionTap: ((String) -> Void)? = nil,
         onOpenDetails: (() -> Void)? = nil) {
        self.reactions = reactions
        self.isCurrentUser = isCurrentUser
        self.currentUserId = currentUserId
        self.onReactionTap = onReactionTap
        self.onOpenDetails = onOpenDetails
    }
    
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(reactions.values).prefix(3), id: \.self) { emoji in
                Button(action: {
                    onReactionTap?(emoji)
                    if let currentUserId = currentUserId,
                       reactions[currentUserId] != emoji {
                        onOpenDetails?()
                    }
                }) {
                    Text(emoji)
                        .font(.caption)
                        .padding(4)
                        .background(
                            // Highlight current user's reaction
                            Group {
                                if let userId = currentUserId,
                                   reactions[userId] == emoji {
                                    isCurrentUser ?
                                        Color.white.opacity(0.3) :
                                        Color.blue.opacity(0.2)
                                } else {
                                    isCurrentUser ?
                                        Color.white.opacity(0.2) :
                                        Color(.systemBackground)
                                }
                            }
                        )
                        .clipShape(Circle())
                        .shadow(color: .black.opacity(0.1), radius: 1, x: 0, y: 1)
                        .overlay(
                            // Add border for current user's reaction
                            Group {
                                if let userId = currentUserId,
                                   reactions[userId] == emoji {
                                    Circle()
                                        .stroke(isCurrentUser ? Color.white : Color.blue, lineWidth: 1)
                                }
                            }
                        )
                }
                .buttonStyle(PlainButtonStyle())
            }
            
            if reactions.count > 3 {
                Button(action: {
                    onOpenDetails?()
                }) {
                    Text("+\(reactions.count - 3)")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(isCurrentUser ? Color.white.opacity(0.2) : Color(.systemBackground))
                        .clipShape(Capsule())
                }
                .buttonStyle(PlainButtonStyle())
            }
        }
        .padding(.horizontal, 8)
    }
}

// MARK: - Edit Message View
struct EditMessageView: View {
    @Binding var messageText: String
    @Binding var isPresented: Bool
    let onSave: () -> Void
    
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            VStack(spacing: 16) {
                TextField("Edit message", text: $messageText, axis: .vertical)
                    .padding()
                    .background(Color(.systemGray6))
                    .cornerRadius(10)
                    .focused($isFocused)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            isFocused = true
                        }
                    }
                    .lineLimit(1...5)
                
                Spacer()
            }
            .padding()
            .navigationTitle("Edit Message")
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
                        onSave()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

// MARK: - Centered Profile View
struct CenteredProfileView: View {
    let profile: UserProfile?
    @Binding var isPresented: Bool
    
    var body: some View {
        VStack(spacing: 0) {
            // Close button at top
            HStack {
                Spacer()
                Button(action: {
                    withAnimation {
                        isPresented = false
                    }
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundColor(.gray)
                        .padding(.top, 20)
                        .padding(.trailing, 20)
                }
            }
            
            Spacer()
            
            VStack(spacing: 24) {
                // Profile Image (centered)
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.1))
                        .frame(width: 120, height: 120)
                    
                    Image(systemName: "person.fill")
                        .font(.system(size: 50))
                        .foregroundColor(.blue)
                }
                
                // User Info (centered)
                VStack(spacing: 8) {
                    if let profile = profile {
                        Text(profile.username)
                            .font(.title)
                            .fontWeight(.bold)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                        
                        HStack {
                            Image(systemName: profile.isOnline ? "circle.fill" : "circle")
                                .font(.caption)
                                .foregroundColor(profile.isOnline ? .green : .gray)
                            
                            Text(profile.isOnline ? "Online" : "Last seen \(relativeTime(from: profile.lastSeen))")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                    } else {
                        Text("Loading...")
                            .font(.title)
                            .fontWeight(.bold)
                            .foregroundColor(.primary)
                    }
                }
                
                // Contact Information
                if let profile = profile {
                    VStack(alignment: .center, spacing: 20) {
                        VStack(spacing: 4) {
                            Text("Mobile Number")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            
                            Text(profile.formattedMobileNumber)
                                .font(.body)
                                .fontWeight(.medium)
                                .foregroundColor(.primary)
                        }
                        
                        VStack(spacing: 4) {
                            Text("Email")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            
                            Text(profile.email)
                                .font(.body)
                                .foregroundColor(.primary)
                        }
                    }
                    .padding()
                    .background(Color(.systemGray6))
                    .cornerRadius(12)
                    .padding(.horizontal, 40)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .background(Color(.systemBackground))
            .cornerRadius(20)
            .shadow(color: .black.opacity(0.2), radius: 20, x: 0, y: 10)
            .padding(.horizontal, 20)
            
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    
    private func relativeTime(from date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Chat Nickname Sheet View
struct ChatNicknameSheetView: View {
    let chat: Chat
    @Binding var nicknameInput: String
    @ObservedObject var chatManager: ChatManager
    @Binding var isPresented: Bool
    
    @FocusState private var isNicknameFocused: Bool
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            VStack(spacing: 20) {
                // Profile circle
                Circle()
                    .fill(Color.green.opacity(0.2))
                    .frame(width: 80, height: 80)
                    .overlay(
                        Text(String(chat.displayName.prefix(1).uppercased()))
                            .font(.system(size: 36, weight: .bold))
                            .foregroundColor(.green)
                    )
                    .padding(.top, 20)
                
                // Current name info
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
                
                // Nickname input field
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
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                isNicknameFocused = true
                            }
                        }
                }
                .padding(.horizontal)
                
                // Current nickname display (if exists)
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
                
                // Remove nickname button if exists
                if chat.customNickname != nil {
                    Button(role: .destructive, action: {
                        HapticHelper.triggerHaptic(style: .medium)
                        chatManager.updateNickname(for: chat.id, nickname: nil)
                        isPresented = false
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

// MARK: - Enhanced Message Input View
struct EnhancedMessageInputView: View {
    @Binding var messageText: String
    let isSending: Bool
    @Binding var replyToMessage: Message?
    let onSend: () -> Void
    let onStartTyping: () -> Void
    let onClearReply: () -> Void
    
    @FocusState private var isFocused: Bool
    
    var body: some View {
        HStack(spacing: 12) {
            Button(action: {
                HapticHelper.triggerHaptic(style: .light)
            }) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundColor(.green)
            }
            
            TextField("Message...", text: $messageText, axis: .vertical)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(.systemGray6))
                .cornerRadius(20)
                .focused($isFocused)
                .onChange(of: messageText) { _, newValue in
                    if !newValue.isEmpty {
                        onStartTyping()
                    }
                }
                .onSubmit {
                    onSend()
                }
                .lineLimit(1...5)
            
            Button(action: {
                onSend()
            }) {
                if isSending {
                    ProgressView()
                        .scaleEffect(0.8)
                } else {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title2)
                        .foregroundColor(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .gray : .green)
                }
            }
            .disabled(messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
        }
    }
}

// MARK: - Empty Chat View
struct EmptyChatView: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "message")
                .font(.system(size: 60))
                .foregroundColor(.gray)
            
            Text("No messages yet")
                .font(.headline)
                .foregroundColor(.primary)
            
            Text("Say hello to start the conversation!")
                .font(.subheadline)
                .foregroundColor(.secondary)
        }
        .padding(.top, 100)
    }
}

// MARK: - Reply Preview View
struct ReplyPreviewView: View {
    let text: String
    let isCurrentUser: Bool
    
    var body: some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(isCurrentUser ? Color.white.opacity(0.5) : Color.gray)
                .frame(width: 3, height: 30)
                .cornerRadius(1.5)
            
            VStack(alignment: .leading, spacing: 2) {
                Text("Reply")
                    .font(.caption)
                    .foregroundColor(isCurrentUser ? .white.opacity(0.8) : .secondary)
                
                Text(text)
                    .font(.caption)
                    .foregroundColor(isCurrentUser ? .white.opacity(0.9) : .primary)
                    .lineLimit(1)
            }
            
            Spacer()
        }
        .padding(.horizontal, isCurrentUser ? 16 : 8)
        .padding(.vertical, 4)
        .background(isCurrentUser ? Color.blue.opacity(0.3) : Color(.systemGray6))
        .cornerRadius(8)
        .padding(.horizontal, isCurrentUser ? 0 : 8)
    }
}

// MARK: - Reaction Picker Overlay
struct ReactionPickerOverlay: View {
    let message: Message
    @Binding var isPresented: Bool
    let onReactionSelected: (String) -> Void
    let onReactionRemoved: () -> Void
    
    let emojis = ["👍", "❤️", "😂", "😮", "😢", "🙏"]
    
    var body: some View {
        GeometryReader { geometry in
            Color.black.opacity(0.3)
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation {
                        isPresented = false
                    }
                }
                .ignoresSafeArea()
            
            VStack {
                Spacer()
                
                // Center vertically on screen (not near keyboard)
                VStack(spacing: 12) {
                    // Check if current user already reacted to this message
                    if let currentUserId = Auth.auth().currentUser?.uid,
                       let currentReaction = message.reactions[currentUserId] {
                        
                        // Show current reaction with remove option
                        Button(action: {
                            onReactionRemoved()
                            withAnimation {
                                isPresented = false
                            }
                        }) {
                            VStack(spacing: 4) {
                                Text(currentReaction)
                                    .font(.title2)
                                    .padding(10)
                                    .background(
                                        Circle()
                                            .fill(Color.blue.opacity(0.2))
                                            .overlay(
                                                Circle()
                                                    .stroke(Color.blue, lineWidth: 2)
                                            )
                                    )
                                
                                Text("Remove")
                                    .font(.caption2)
                                    .foregroundColor(.red)
                            }
                        }
                        .buttonStyle(PlainButtonStyle())
                        
                        // Add separator
                        Divider()
                            .frame(height: 40)
                            .padding(.horizontal, 4)
                    }
                    
                    // Emoji buttons with double-tap detection
                    HStack(spacing: 12) {
                        ForEach(emojis, id: \.self) { emoji in
                            EmojiButton(
                                emoji: emoji,
                                isSelected: isCurrentUserReaction(emoji),
                                onTap: {
                                    if isCurrentUserReaction(emoji) {
                                        onReactionRemoved()
                                    } else {
                                        onReactionSelected(emoji)
                                    }
                                    withAnimation {
                                        isPresented = false
                                    }
                                },
                                onDoubleTap: {
                                    onReactionRemoved()
                                    withAnimation {
                                        isPresented = false
                                    }
                                }
                            )
                        }
                    }
                }
                .padding(20)
                .background(
                    RoundedRectangle(cornerRadius: 25)
                        .fill(Color(.systemBackground))
                        .shadow(color: .black.opacity(0.2), radius: 15, x: 0, y: 5)
                )
                // Center in the middle of screen (vertically)
                .frame(width: geometry.size.width * 0.9)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
        }
        .ignoresSafeArea()
        .transition(.opacity)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isPresented)
    }
    
    private func isCurrentUserReaction(_ emoji: String) -> Bool {
        guard let currentUserId = Auth.auth().currentUser?.uid else { return false }
        return message.reactions[currentUserId] == emoji
    }
}

// MARK: - Emoji Button with Double Tap Support
struct EmojiButton: View {
    let emoji: String
    let isSelected: Bool
    let onTap: () -> Void
    let onDoubleTap: () -> Void
    
    @State private var tapCount = 0
    @State private var timer: Timer?
    
    var body: some View {
        Button(action: {
            tapCount += 1
            
            if tapCount == 1 {
                // Start timer for double tap
                timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { _ in
                    if tapCount == 1 {
                        onTap()
                    }
                    tapCount = 0
                    timer?.invalidate()
                }
            } else if tapCount == 2 {
                timer?.invalidate()
                onDoubleTap()
                tapCount = 0
            }
        }) {
            Text(emoji)
                .font(.title2)
                .padding(10)
                .background(
                    Circle()
                        .fill(isSelected ? Color.blue.opacity(0.2) : Color(.systemBackground))
                        .overlay(
                            Circle()
                                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 2)
                        )
                        .shadow(color: .black.opacity(0.1), radius: 2, x: 0, y: 1)
                )
                .scaleEffect(1.2)
        }
        .buttonStyle(PlainButtonStyle())
    }
}

// MARK: - Pinned Messages View
struct PinnedMessagesView: View {
    let messages: [Message]
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        NavigationView {
            List {
                ForEach(messages) { message in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Circle()
                                .fill(Color.gray.opacity(0.3))
                                .frame(width: 32, height: 32)
                                .overlay(
                                    Image(systemName: "person.fill")
                                        .font(.caption)
                                )
                            
                            Text(message.senderId == (Auth.auth().currentUser?.uid ?? "") ? "You" : "Other")
                                .font(.headline)
                            
                            Spacer()
                            
                            Text(message.timeString)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        
                        Text(message.text)
                            .font(.body)
                            .foregroundColor(.primary)
                    }
                    .padding(.vertical, 8)
                }
            }
            .navigationTitle("Pinned Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Date Separator
struct DateSeparator: View {
    let date: Date
    
    var body: some View {
        HStack {
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(.gray.opacity(0.3))
            
            Text(formatDate(date))
                .font(.caption)
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
            
            Rectangle()
                .frame(height: 0.5)
                .foregroundColor(.gray.opacity(0.3))
        }
    }
    
    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        if Calendar.current.isDateInToday(date) {
            return "Today"
        } else if Calendar.current.isDateInYesterday(date) {
            return "Yesterday"
        } else {
            formatter.dateFormat = "MMMM d, yyyy"
            return formatter.string(from: date)
        }
    }
}

// MARK: - Corner Radius Extension
struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners
    
    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}

extension View {
    func cornerRadius(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
}

// MARK: - Reply Banner View
struct ReplyBannerView: View {
    let message: Message
    let onClose: () -> Void
    
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Replying to \(message.senderId == (Auth.auth().currentUser?.uid ?? "") ? "yourself" : "message")")
                    .font(.caption)
                    .foregroundColor(.secondary)
                
                Text(message.text)
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundColor(.primary)
            }
            
            Spacer()
            
            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.gray)
            }
        }
        .padding()
        .background(Color(.systemGray6))
        .cornerRadius(8)
        .padding(.horizontal)
        .padding(.top, 8)
    }
}

// MARK: - Reaction Details Sheet
struct ReactionDetailsSheet: View {
    let message: Message?
    let messageManager: MessageManager
    let currentUserId: String?
    @Binding var isPresented: Bool
    let onRemoveReaction: (String) -> Void
    
    @StateObject private var viewModel: ReactionDetailsViewModel
    @State private var selectedEmoji: String = ""
    
    init(message: Message?,
         messageManager: MessageManager,
         currentUserId: String?,
         isPresented: Binding<Bool>,
         onRemoveReaction: @escaping (String) -> Void) {
        self.message = message
        self.messageManager = messageManager
        self.currentUserId = currentUserId
        self._isPresented = isPresented
        self.onRemoveReaction = onRemoveReaction
        
        _viewModel = StateObject(wrappedValue: ReactionDetailsViewModel(messageManager: messageManager))
    }
    
    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Tabs for each emoji
                if !viewModel.emojiGroups.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(viewModel.emojiGroups.keys.sorted(), id: \.self) { emoji in
                                Button(action: { selectedEmoji = emoji }) {
                                    Text(emoji)
                                        .font(.title3)
                                        .padding(.vertical, 8)
                                        .padding(.horizontal, 14)
                                        .background(
                                            selectedEmoji == emoji ?
                                            Color.blue.opacity(0.2) :
                                            Color(.systemGray6)
                                        )
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(PlainButtonStyle())
                            }
                        }
                        .padding(.horizontal)
                        .padding(.top, 12)
                    }
                }
                
                List {
                    if let message = message {
                        let userIds = viewModel.emojiGroups[selectedEmoji] ?? []
                        ForEach(userIds, id: \.self) { userId in
                            HStack {
                                Circle()
                                    .fill(Color.gray.opacity(0.2))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        Image(systemName: "person.fill")
                                            .font(.caption)
                                            .foregroundColor(.gray)
                                    )
                                
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(viewModel.userNames[userId] ?? "Loading...")
                                        .font(.body)
                                        .fontWeight(.medium)
                                    
                                    Text(selectedEmoji)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                
                                Spacer()
                                
                                if userId == currentUserId {
                                    Button(role: .destructive) {
                                        onRemoveReaction(message.id)
                                        isPresented = false
                                    } label: {
                                        Text("Remove")
                                            .font(.caption)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Color.red.opacity(0.1))
                                            .cornerRadius(8)
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
            .onAppear {
                if let message = message {
                    viewModel.loadReactionDetails(message: message, currentUserId: currentUserId)
                    if let firstEmoji = viewModel.emojiGroups.keys.first {
                        selectedEmoji = firstEmoji
                    }
                }
            }
            .navigationTitle("Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") {
                        isPresented = false
                    }
                }
            }
        }
    }
}
