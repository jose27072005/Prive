// Login.swift
import SwiftUI
import FirebaseCore
import FirebaseAuth
import FirebaseFirestore
import Combine


// MARK: - Auth ViewModel (COMPLETELY REWRITTEN for multi-account)
class AuthViewModel: ObservableObject {
    @Published var isAuthenticated = false
    @Published var currentUser: AppUser?
    @Published var userPhoneNumber: String = ""
    @Published var verificationID: String = ""
    @Published var isLoading = false
    @Published var errorMessage: String = ""
    @Published var registrationState: UserRegistrationState?
    @Published var showExistingUserConfirmation = false
    @Published var existingAccounts: [AppUser] = []
    @Published var availableAccounts: [AppUser] = []
    
    // Use UserDefaults instead of @AppStorage for more complex data
    private let userDefaults = UserDefaults.standard
    private let db = Firestore.firestore()
    private var restoreSessionTask: DispatchWorkItem?
    
    // Keys for storage
    private let isLoggedInKey = "isLoggedIn"
    private let storedUserIdKey = "storedUserId"
    private let storedPhoneNumberKey = "storedPhoneNumber"
    private let storedLinkedAuthUidKey = "storedLinkedAuthUid"
    private let storedAccountsDataKey = "storedAccountsData"
    private let lastLoginTimestampKey = "lastLoginTimestamp"
    
    init() {
        print("🔑 AuthViewModel initialized")
        clearVerificationOnRestart()
        
        if checkStoredLogin() {
            print("🔄 Attempting to restore user session...")
            restoreUserSession()
        } else {
            print("📱 No stored credentials found")
            isLoading = false
            isAuthenticated = false
        }
    }
    
    private func checkStoredLogin() -> Bool {
        let isLoggedIn = userDefaults.bool(forKey: isLoggedInKey)
        let storedUserId = userDefaults.string(forKey: storedUserIdKey) ?? ""
        return isLoggedIn && !storedUserId.isEmpty
    }
    
    private func restoreUserSession() {
        isLoading = true
        guard let storedUserId = userDefaults.string(forKey: storedUserIdKey),
              !storedUserId.isEmpty else {
            print("❌ No stored user ID found")
            isLoading = false
            clearStoredCredentials()
            return
        }
        
        restoreSessionTask?.cancel()
        
        restoreSessionTask = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            
            DispatchQueue.main.async {
                if self.isLoading {
                    print("⚠️ Session restoration timeout (5 seconds)")
                    self.isLoading = false
                    self.clearStoredCredentials()
                    self.clearVerificationState()
                }
            }
        }
        
        if let task = restoreSessionTask {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: task)
        }
        
        db.collection("users1").document(storedUserId).getDocument { [weak self] snapshot, error in
            guard let self = self else { return }
            
            self.restoreSessionTask?.cancel()
            
            DispatchQueue.main.async {
                self.isLoading = false
                
                if let error = error {
                    print("❌ Error restoring session: \(error.localizedDescription)")
                    self.clearStoredCredentials()
                    return
                }
                
                guard let document = snapshot, document.exists,
                      let data = document.data() else {
                    print("❌ User document not found")
                    self.clearStoredCredentials()
                    return
                }
                
                // Load the specific user account
                let user = self.parseUser(from: data, documentId: document.documentID)
                self.currentUser = user
                self.isAuthenticated = true
                self.userPhoneNumber = user.phoneNumber
                
                // Load available accounts for this phone number
                self.loadAvailableAccounts(for: user.phoneNumber)
                
                print("✅ User session restored successfully: \(user.displayName)")
            }
        }
    }
    
    private func parseUser(from data: [String: Any], documentId: String) -> AppUser {
        return AppUser(
            id: documentId,
            username: data["username"] as? String,
            phoneNumber: data["phoneNumber"] as? String ?? "",
            createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date(),
            lastSeen: Date(),
            linkedAuthUid: data["linkedAuthUid"] as? String
        )
    }
    
    func loadAvailableAccounts(for phoneNumber: String) {
        db.collection("users1")
            .whereField("phoneNumber", isEqualTo: phoneNumber)
            .getDocuments { [weak self] snapshot, error in
                guard let self = self else { return }
                
                if let error = error {
                    print("❌ Error loading available accounts: \(error.localizedDescription)")
                    return
                }
                
                guard let documents = snapshot?.documents else { return }
                
                let accounts = documents.compactMap { document -> AppUser? in
                    let data = document.data()
                    return AppUser(
                        id: document.documentID,
                        username: data["username"] as? String,
                        phoneNumber: data["phoneNumber"] as? String ?? "",
                        createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date(),
                        lastSeen: Date(),
                        linkedAuthUid: data["linkedAuthUid"] as? String
                    )
                }
                
                DispatchQueue.main.async {
                    self.availableAccounts = accounts
                }
            }
    }
    
    private func storeUserCredentials(user: AppUser) {
        userDefaults.set(true, forKey: isLoggedInKey)
        userDefaults.set(user.id, forKey: storedUserIdKey)
        userDefaults.set(user.phoneNumber, forKey: storedPhoneNumberKey)
        userDefaults.set(user.linkedAuthUid, forKey: storedLinkedAuthUidKey)
        userDefaults.set(Date().timeIntervalSince1970, forKey: lastLoginTimestampKey)
        
        // Save the specific user to accounts list if not already there
        if !availableAccounts.contains(where: { $0.id == user.id }) {
            availableAccounts.append(user)
            saveAccountsToStorage()
        }
        
        print("✅ User credentials stored:")
        print("   - User ID: \(user.id)")
        print("   - Phone: \(user.phoneNumber)")
        print("   - Username: \(user.username ?? "nil")")
        print("   - Linked Auth UID: \(user.linkedAuthUid ?? "nil")")
    }
    
    private func saveAccountsToStorage() {
        let encoder = JSONEncoder()
        if let encoded = try? encoder.encode(availableAccounts) {
            userDefaults.set(encoded, forKey: storedAccountsDataKey)
        }
    }
    
    private func loadAccountsFromStorage() {
        guard let data = userDefaults.data(forKey: storedAccountsDataKey) else { return }
        
        let decoder = JSONDecoder()
        if let accounts = try? decoder.decode([AppUser].self, from: data) {
            availableAccounts = accounts
        }
    }
    
    private func clearStoredCredentials() {
        userDefaults.set(false, forKey: isLoggedInKey)
        userDefaults.removeObject(forKey: storedUserIdKey)
        userDefaults.removeObject(forKey: storedPhoneNumberKey)
        userDefaults.removeObject(forKey: storedLinkedAuthUidKey)
        userDefaults.removeObject(forKey: storedAccountsDataKey)
        userDefaults.removeObject(forKey: lastLoginTimestampKey)
        availableAccounts = []
        print("✅ User credentials cleared")
    }
    
    func sendOTP(phoneNumber: String, completion: @escaping (Bool) -> Void = { _ in }) {
        isLoading = true
        errorMessage = ""
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.isLoading = false
            
            if phoneNumber.count < 12 {
                self.errorMessage = "Please enter a valid phone number"
                completion(false)
                return
            }
            
            self.verificationID = "test_verification_id_\(UUID().uuidString)"
            self.userPhoneNumber = phoneNumber
            
            print("📱 OTP sent to \(phoneNumber)")
            print("⏰ For testing, use OTP: 333333")
            
            completion(true)
        }
    }
    
    func checkPhoneNumberRegistration(phoneNumber: String) {
        print("🔍 Checking registration for: \(phoneNumber)")
        
        db.collection("users1")
            .whereField("phoneNumber", isEqualTo: phoneNumber)
            .getDocuments { [weak self] snapshot, error in
                guard let self = self else { return }
                
                DispatchQueue.main.async {
                    if let error = error {
                        print("❌ Error checking phone registration: \(error.localizedDescription)")
                        self.registrationState = .newUser
                        return
                    }
                    
                    guard let documents = snapshot?.documents, !documents.isEmpty else {
                        print("📱 New phone number - requires registration")
                        self.registrationState = .newUser
                        return
                    }
                    
                    let accounts = documents.compactMap { document -> AppUser? in
                        let data = document.data()
                        return AppUser(
                            id: document.documentID,
                            username: data["username"] as? String,
                            phoneNumber: data["phoneNumber"] as? String ?? "",
                            createdAt: (data["createdAt"] as? Timestamp)?.dateValue() ?? Date(),
                            lastSeen: Date(),
                            linkedAuthUid: data["linkedAuthUid"] as? String
                        )
                    }
                    
                    if !accounts.isEmpty {
                        print("✅ Found \(accounts.count) existing accounts")
                        self.existingAccounts = accounts
                        self.showExistingUserConfirmation = true
                        self.registrationState = .existingUser(accounts: accounts)
                    } else {
                        self.registrationState = .newUser
                    }
                }
            }
    }
    
    func verifyOTP(otp: String, completion: @escaping (Bool) -> Void) {
        isLoading = true
        errorMessage = ""
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.isLoading = false
            
            if otp == "333333" {
                print("✅ OTP verified successfully")
                print("📞 Phone number being verified: \(self.userPhoneNumber)")
                
                self.checkPhoneNumberRegistration(phoneNumber: self.userPhoneNumber)
                self.verificationID = ""
                completion(true)
            } else {
                self.errorMessage = "Invalid OTP. For testing, use 333333"
                completion(false)
            }
        }
    }
    
    func confirmExistingUserProfile(account: AppUser) {
        isLoading = true
        
        // Generate a linkedAuthUid if not exists (for backward compatibility)
        let linkedAuthUid = account.linkedAuthUid ?? "auth_\(UUID().uuidString)"
        
        updateLastSeen(userId: account.id, linkedAuthUid: linkedAuthUid) { success in
            DispatchQueue.main.async {
                self.isLoading = false
                if success {
                    self.storeUserCredentials(user: account)
                    self.currentUser = account
                    self.isAuthenticated = true
                    self.showExistingUserConfirmation = false
                    self.existingAccounts = []
                    self.registrationState = nil
                    print("✅ Existing user logged in: \(account.username ?? "")")
                } else {
                    self.errorMessage = "Failed to login. Please try again."
                }
            }
        }
    }
    
    func createNewAccountForExistingNumber() {
        guard !existingAccounts.isEmpty else { return }
        registrationState = .createNewAccount(existingAccounts: existingAccounts)
        showExistingUserConfirmation = false
    }
    
    func checkUsernameAvailability(username: String, completion: @escaping (Bool) -> Void) {
        print("🔍 Checking username availability: \(username)")
        
        db.collection("users1")
            .whereField("username_lowercase", isEqualTo: username.lowercased())
            .getDocuments { snapshot, error in
                if let error = error {
                    print("❌ Error checking username: \(error.localizedDescription)")
                    completion(false)
                    return
                }
                
                let isAvailable = snapshot?.documents.isEmpty ?? true
                print(isAvailable ? "✅ Username available" : "❌ Username taken")
                completion(isAvailable)
            }
    }
    
    func completeUserRegistration(username: String, isAdditionalAccount: Bool = false, completion: @escaping (Bool) -> Void) {
        print("📝 Starting registration - Username: \(username), Phone: \(userPhoneNumber)")
        
        guard !userPhoneNumber.isEmpty else {
            print("❌ ERROR: Phone number is empty!")
            DispatchQueue.main.async {
                self.errorMessage = "Session expired. Please start again."
                completion(false)
            }
            return
        }
        
        checkUsernameAvailability(username: username) { [weak self] isUsernameAvailable in
            guard let self = self else { return }
            
            if !isUsernameAvailable {
                DispatchQueue.main.async {
                    self.errorMessage = "Username is already taken. Please choose another."
                    completion(false)
                }
                return
            }
            
            // **CRITICAL FIX**: Check if main account exists and generate new ID if needed
            self.preSaveCheck { finalDocumentId, linkedAuthUid in
                self.createNewAccount(
                    documentId: finalDocumentId,
                    username: username,
                    linkedAuthUid: linkedAuthUid,
                    completion: completion
                )
            }
        }
    }
    
    private func preSaveCheck(completion: @escaping (String, String) -> Void) {
        // Generate a linked auth UID for this phone number
        let linkedAuthUid = "auth_\(UUID().uuidString)"
        
        // Check if we already have accounts with this phone number
        if !existingAccounts.isEmpty {
            // Generate a completely new document ID (like Android does)
            let finalDocumentId = db.collection("users1").document().documentID
            completion(finalDocumentId, linkedAuthUid)
        } else {
            // First account - create new document ID
            let finalDocumentId = db.collection("users1").document().documentID
            completion(finalDocumentId, linkedAuthUid)
        }
    }
    
    private func createNewAccount(documentId: String, username: String, linkedAuthUid: String, completion: @escaping (Bool) -> Void) {
        let userData: [String: Any] = [
            "username": username,
            "username_lowercase": username.lowercased(),
            "phoneNumber": self.userPhoneNumber,
            "userId": documentId,
            "linkedAuthUid": linkedAuthUid,
            "createdAt": Timestamp(date: Date()),
            "lastSeen": Timestamp(date: Date())
        ]
        
        self.db.collection("users1").document(documentId).setData(userData) { error in
            DispatchQueue.main.async {
                if let error = error {
                    print("❌ Error creating user: \(error.localizedDescription)")
                    self.errorMessage = "Failed to create account. Please try again."
                    completion(false)
                } else {
                    print("✅ User created successfully with ID: \(documentId)")
                    let newUser = AppUser(
                        id: documentId,
                        username: username,
                        phoneNumber: self.userPhoneNumber,
                        createdAt: Date(),
                        lastSeen: Date(),
                        linkedAuthUid: linkedAuthUid
                    )
                    
                    self.storeUserCredentials(user: newUser)
                    self.currentUser = newUser
                    self.isAuthenticated = true
                    self.registrationState = nil
                    self.verificationID = ""
                    self.errorMessage = ""
                    
                    print("✅ Registration complete - navigating to home")
                    completion(true)
                }
            }
        }
    }
    
    private func updateLastSeen(userId: String, linkedAuthUid: String?, completion: ((Bool) -> Void)? = nil) {
        guard let linkedAuthUid = linkedAuthUid else {
            completion?(false)
            return
        }
        
        let updateData: [String: Any] = [
            "lastSeen": Timestamp(date: Date()),
            "linkedAuthUid": linkedAuthUid
        ]
        
        self.db.collection("users1").document(userId).updateData(updateData) { error in
            if let error = error {
                print("❌ Error updating last seen: \(error.localizedDescription)")
                completion?(false)
            } else {
                print("✅ Last seen updated for user: \(userId)")
                completion?(true)
            }
        }
    }
    
    func switchAccount(to account: AppUser) {
        isLoading = true
        
        let linkedAuthUid = account.linkedAuthUid ?? "auth_\(UUID().uuidString)"
        
        updateLastSeen(userId: account.id, linkedAuthUid: linkedAuthUid) { success in
            DispatchQueue.main.async {
                self.isLoading = false
                if success {
                    self.storeUserCredentials(user: account)
                    self.currentUser = account
                    self.isAuthenticated = true
                    print("✅ Switched to account: \(account.username ?? "")")
                } else {
                    self.errorMessage = "Failed to switch account. Please try again."
                }
            }
        }
    }
    
    func signOut() {
        clearStoredCredentials()
        
        isAuthenticated = false
        currentUser = nil
        userPhoneNumber = ""
        verificationID = ""
        registrationState = nil
        showExistingUserConfirmation = false
        existingAccounts = []
        availableAccounts = []
        errorMessage = ""
        isLoading = false
        
        print("✅ User signed out and credentials cleared")
    }
    
    func clearVerificationState() {
        verificationID = ""
        registrationState = nil
        showExistingUserConfirmation = false
        existingAccounts = []
        errorMessage = ""
        print("✅ Verification state cleared")
    }
    
    func clearVerificationOnRestart() {
        if !checkStoredLogin() {
            verificationID = ""
            registrationState = nil
            showExistingUserConfirmation = false
            existingAccounts = []
            userPhoneNumber = ""
            errorMessage = ""
            isLoading = false
            print("✅ Verification state cleared on app restart")
        }
    }
    
    func checkSessionValidity() -> Bool {
        guard checkStoredLogin() else { return false }
        
        let currentTime = Date().timeIntervalSince1970
        let lastLogin = userDefaults.double(forKey: lastLoginTimestampKey)
        let sessionDuration: TimeInterval = 30 * 24 * 60 * 60
        
        if lastLogin > 0 && (currentTime - lastLogin) > sessionDuration {
            print("⚠️ Session expired. Auto-signing out...")
            signOut()
            return false
        }
        
        return true
    }
    
    deinit {
        restoreSessionTask?.cancel()
    }
}

// MARK: - Phone Login View
struct PhoneLoginView: View {
    @EnvironmentObject var authViewModel: AuthViewModel
    @State private var selectedCountry = Country(name: "India", code: "IN", dialCode: "+91", flag: "🇮🇳")
    @State private var phoneNumber = ""
    @State private var previousPhoneNumber = ""
    @FocusState private var isPhoneFieldFocused: Bool
    
    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            
            VStack(spacing: 30) {
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 80))
                        .foregroundColor(.blue)
                        .padding()
                        .background(
                            Circle()
                                .fill(Color.blue.opacity(0.1))
                        )
                    
                    Text("Prive")
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundColor(.primary)
                    
                    Text("Secure Private Messaging")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .padding(.top, 50)
                
                VStack(alignment: .leading, spacing: 15) {
                    Text("Enter your phone number")
                        .font(.headline)
                        .foregroundColor(.primary)
                    
                    HStack(spacing: 12) {
                        CountryCodePicker(selectedCountry: $selectedCountry)
                        
                        TextField("Phone number", text: $phoneNumber)
                            .keyboardType(.phonePad)
                            .font(.system(.body, design: .rounded))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(Color(.systemGray6))
                            .cornerRadius(10)
                            .focused($isPhoneFieldFocused)
                            .onChange(of: phoneNumber) { oldValue, newValue in
                                let filtered = newValue.filter { $0.isNumber }
                                if filtered != newValue {
                                    phoneNumber = filtered
                                }
                                if filtered.count == 10 && previousPhoneNumber.count != 10 {
                                    HapticHelper.triggerHaptic(style: .medium)
                                }
                                previousPhoneNumber = filtered
                            }
                    }
                    
                    if !authViewModel.errorMessage.isEmpty {
                        Text(authViewModel.errorMessage)
                            .font(.caption)
                            .foregroundColor(.red)
                            .padding(.top, 5)
                    }
                }
                .padding(.horizontal, 30)
                
                Spacer()
                
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    isPhoneFieldFocused = false
                    let fullNumber = selectedCountry.dialCode + phoneNumber
                    
                    authViewModel.sendOTP(phoneNumber: fullNumber) { success in
                        // OTP sent successfully
                    }
                }) {
                    HStack {
                        if authViewModel.isLoading {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        } else {
                            Text("Continue")
                                .font(.system(.body, design: .rounded))
                                .fontWeight(.semibold)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(
                        phoneNumber.count >= 10 ? Color.blue : Color.gray
                    )
                    .foregroundColor(.white)
                    .cornerRadius(15)
                    .shadow(color: phoneNumber.count >= 10 ? Color.blue.opacity(0.3) : Color.clear, radius: 10, y: 5)
                }
                .disabled(phoneNumber.count < 10 || authViewModel.isLoading)
                .padding(.horizontal, 30)
                .padding(.bottom, 50)
            }
        }
        .navigationBarHidden(true)
        .onTapGesture {
            isPhoneFieldFocused = false
        }
        .onAppear {
            authViewModel.clearVerificationState()
            print("PhoneLoginView appeared - verification cleared")
        }
    }
}

// MARK: - OTP Verification View
struct OTPVerificationView: View {
    @ObservedObject var authViewModel: AuthViewModel
    @State private var otpCode = ""
    @State private var timeRemaining = 60
    @State private var timer: Timer? = nil
    @State private var canResendOTP = false
    @State private var previousOTP = ""
    @FocusState private var isOTPFieldFocused: Bool
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            
            VStack(spacing: 25) {
                HStack {
                    Button(action: {
                        HapticHelper.triggerHaptic(style: .light)
                        authViewModel.clearVerificationState()
                        dismiss()
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                                .font(.body.weight(.semibold))
                            Text("Back")
                                .font(.body)
                        }
                        .foregroundColor(.blue)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.blue.opacity(0.1))
                        .cornerRadius(10)
                    }
                    
                    Spacer()
                }
                .padding(.top, 10)
                .padding(.horizontal, 20)
                
                VStack(spacing: 20) {
                    Image(systemName: "message.fill")
                        .font(.system(size: 60))
                        .foregroundColor(.green)
                        .padding()
                        .background(
                            Circle()
                                .fill(Color.green.opacity(0.1))
                        )
                    
                    Text("Verify your number")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text("Enter the 6-digit code sent to")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    
                    Text(authViewModel.userPhoneNumber)
                        .font(.headline)
                        .foregroundColor(.primary)
                }
                .padding(.top, 10)
                
                VStack(spacing: 20) {
                    OTPTextField(otpCode: $otpCode, isFocused: $isOTPFieldFocused)
                        .onChange(of: otpCode) { oldValue, newValue in
                            if newValue.count == 6 && previousOTP.count != 6 {
                                HapticHelper.triggerHaptic(style: .medium)
                                verifyOTP()
                            }
                            previousOTP = otpCode
                        }
                    
                    if !authViewModel.errorMessage.isEmpty {
                        Text(authViewModel.errorMessage)
                            .font(.caption)
                            .foregroundColor(.red)
                    }
                    
                    HStack {
                        Text("Didn't receive code?")
                            .foregroundColor(.secondary)
                        
                        Button(action: {
                            if canResendOTP {
                                HapticHelper.triggerHaptic(style: .light)
                                resendOTP()
                            }
                        }) {
                            Text(canResendOTP ? "Resend OTP" : "Resend in \(timeRemaining)s")
                                .fontWeight(.medium)
                                .foregroundColor(canResendOTP ? .blue : .gray)
                        }
                        .disabled(!canResendOTP)
                    }
                    .font(.caption)
                }
                .padding(.horizontal, 30)
                
                Spacer()
                
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    isOTPFieldFocused = false
                    verifyOTP()
                }) {
                    HStack {
                        if authViewModel.isLoading {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        } else {
                            Text("Verify")
                                .font(.system(.body, design: .rounded))
                                .fontWeight(.semibold)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(
                        otpCode.count == 6 ? Color.green : Color.gray
                    )
                    .foregroundColor(.white)
                    .cornerRadius(15)
                    .shadow(color: otpCode.count == 6 ? Color.green.opacity(0.3) : Color.clear, radius: 10, y: 5)
                }
                .disabled(otpCode.count != 6 || authViewModel.isLoading)
                .padding(.horizontal, 30)
                .padding(.bottom, 50)
            }
        }
        .navigationBarHidden(true)
        .onAppear {
            startTimer()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                isOTPFieldFocused = true
            }
        }
        .onDisappear {
            timer?.invalidate()
        }
        .onTapGesture {
            isOTPFieldFocused = false
        }
    }
    
    private func verifyOTP() {
        authViewModel.verifyOTP(otp: otpCode) { success in
            // OTP verification completed
        }
    }
    
    private func resendOTP() {
        canResendOTP = false
        timeRemaining = 60
        startTimer()
        
        authViewModel.sendOTP(phoneNumber: authViewModel.userPhoneNumber) { success in
            if success {
                print("OTP resent to \(authViewModel.userPhoneNumber)")
                print("For testing, use OTP: 333333")
            }
        }
    }
    
    private func startTimer() {
        timer?.invalidate()
        timeRemaining = 60
        canResendOTP = false
        
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            if timeRemaining > 0 {
                timeRemaining -= 1
            } else {
                canResendOTP = true
                timer?.invalidate()
            }
        }
    }
}

// MARK: - OTP Text Field Component
struct OTPTextField: View {
    @Binding var otpCode: String
    var isFocused: FocusState<Bool>.Binding
    @State private var previousOTP = ""
    
    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                HStack(spacing: 15) {
                    ForEach(0..<6, id: \.self) { index in
                        ZStack {
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(index < otpCode.count ? Color.green : Color.gray, lineWidth: 2)
                                .frame(width: 50, height: 60)
                                .background(Color(.systemGray6).cornerRadius(12))
                            
                            if index < otpCode.count {
                                let charIndex = otpCode.index(otpCode.startIndex, offsetBy: index)
                                Text(String(otpCode[charIndex]))
                                    .font(.title2)
                                    .fontWeight(.bold)
                                    .foregroundColor(.primary)
                            }
                        }
                        .onTapGesture {
                            isFocused.wrappedValue = true
                        }
                    }
                }
                
                TextField("", text: $otpCode)
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .focused(isFocused)
                    .keyboardType(.numberPad)
                    .onChange(of: otpCode) { oldValue, newValue in
                        let filtered = newValue.filter { $0.isNumber }
                        if filtered != newValue {
                            otpCode = String(filtered.prefix(6))
                        } else {
                            otpCode = String(newValue.prefix(6))
                        }
                        previousOTP = otpCode
                    }
            }
            
            Text("Enter 6-digit code")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - Existing User Confirmation View
struct ExistingUserConfirmationView: View {
    @ObservedObject var authViewModel: AuthViewModel
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            
            VStack(spacing: 30) {
                VStack(spacing: 20) {
                    Image(systemName: "person.3.fill")
                        .font(.system(size: 80))
                        .foregroundColor(.green)
                        .padding()
                        .background(
                            Circle()
                                .fill(Color.green.opacity(0.1))
                        )
                    
                    Text("Welcome Back!")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    Text("We found \(authViewModel.existingAccounts.count) existing account(s)")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 50)
                
                ScrollView {
                    VStack(spacing: 15) {
                        ForEach(authViewModel.existingAccounts) { account in
                            AccountSelectionCard(
                                account: account,
                                onSelect: {
                                    HapticHelper.triggerHaptic(style: .medium)
                                    authViewModel.confirmExistingUserProfile(account: account)
                                }
                            )
                        }
                        
                        // Create New Account Button (only show if less than 3 accounts)
                        if authViewModel.existingAccounts.count < 3 {
                            Button(action: {
                                HapticHelper.triggerHaptic(style: .light)
                                authViewModel.createNewAccountForExistingNumber()
                            }) {
                                VStack(spacing: 15) {
                                    Image(systemName: "person.badge.plus")
                                        .font(.system(size: 40))
                                        .foregroundColor(.blue)
                                    
                                    VStack(spacing: 5) {
                                        Text("Create New Account")
                                            .font(.headline)
                                            .fontWeight(.semibold)
                                            .foregroundColor(.primary)
                                        
                                        Text("Add another account to this phone number")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                            .multilineTextAlignment(.center)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Color(.systemGray6))
                                .cornerRadius(15)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 15)
                                        .stroke(Color.blue.opacity(0.3), lineWidth: 1)
                                )
                            }
                            .padding(.top, 10)
                        }
                    }
                    .padding(.horizontal, 30)
                }
                
                Spacer()
                
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    authViewModel.registrationState = .newUser
                    authViewModel.showExistingUserConfirmation = false
                    authViewModel.existingAccounts = []
                }) {
                    Text("No, Create New Account")
                        .font(.system(.body, design: .rounded))
                        .fontWeight(.medium)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color(.systemGray6))
                        .foregroundColor(.blue)
                        .cornerRadius(15)
                }
                .padding(.horizontal, 30)
                .padding(.bottom, 50)
            }
        }
        .navigationBarHidden(true)
    }
}

// MARK: - Username Registration View
struct UsernameRegistrationView: View {
    @ObservedObject var authViewModel: AuthViewModel
    let isAdditionalAccount: Bool
    var existingAccounts: [AppUser] = []
    @State private var username = ""
    @State private var isCheckingUsername = false
    @State private var isUsernameAvailable = false
    @State private var usernameErrorMessage = ""
    @State private var showSuccessCheckmark = false
    @FocusState private var isUsernameFieldFocused: Bool
    
    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            
            VStack(spacing: 30) {
                VStack(spacing: 20) {
                    Image(systemName: isAdditionalAccount ? "person.badge.plus" : "person.crop.circle.badge.plus")
                        .font(.system(size: 60))
                        .foregroundColor(.blue)
                        .padding()
                        .background(
                            Circle()
                                .fill(Color.blue.opacity(0.1))
                        )
                    
                    Text(isAdditionalAccount ? "Add Another Account" : "Choose Your Username")
                        .font(.title2)
                        .fontWeight(.bold)
                    
                    if isAdditionalAccount {
                        Text("This will create a new account linked to your phone number")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    } else {
                        Text("This will be your unique identifier on Prive")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    
                    Text("Phone: \(authViewModel.userPhoneNumber)")
                        .font(.caption)
                        .foregroundColor(.gray)
                    
                    if isAdditionalAccount && !existingAccounts.isEmpty {
                        Text("Existing accounts: \(existingAccounts.compactMap { $0.username }.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .padding(.top, 5)
                    }
                }
                .padding(.top, 50)
                
                VStack(alignment: .leading, spacing: 15) {
                    HStack(spacing: 12) {
                        TextField("@username", text: $username)
                            .autocapitalization(.none)
                            .autocorrectionDisabled()
                            .font(.system(.body, design: .rounded))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(Color(.systemGray6))
                            .cornerRadius(10)
                            .focused($isUsernameFieldFocused)
                            .overlay(
                                HStack {
                                    Spacer()
                                    if isCheckingUsername {
                                        ProgressView()
                                            .scaleEffect(0.8)
                                            .padding(.trailing, 12)
                                    } else if showSuccessCheckmark && isUsernameAvailable {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(.green)
                                            .padding(.trailing, 12)
                                    }
                                }
                            )
                            .onChange(of: username) { oldValue, newValue in
                                let filtered = newValue.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
                                if filtered != newValue {
                                    username = filtered
                                }
                                
                                isUsernameAvailable = false
                                showSuccessCheckmark = false
                                usernameErrorMessage = ""
                                
                                if !filtered.isEmpty {
                                    validateUsernameFormat(filtered)
                                }
                            }
                    }
                    
                    if !usernameErrorMessage.isEmpty {
                        Text(usernameErrorMessage)
                            .font(.caption)
                            .foregroundColor(.red)
                            .padding(.top, 5)
                    } else if showSuccessCheckmark && isUsernameAvailable {
                        Text("Username is available!")
                            .font(.caption)
                            .foregroundColor(.green)
                            .padding(.top, 5)
                    }
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Username requirements:")
                            .font(.caption)
                            .fontWeight(.medium)
                            .foregroundColor(.secondary)
                        
                        Text("• 3-20 characters")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text("• Letters, numbers, underscore, or period")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text("• No spaces or special characters")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 10)
                }
                .padding(.horizontal, 30)
                
                Spacer()
                
                Button(action: {
                    HapticHelper.triggerHaptic(style: .light)
                    isUsernameFieldFocused = false
                    completeRegistration()
                }) {
                    HStack {
                        if authViewModel.isLoading {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        } else {
                            Text(isAdditionalAccount ? "Create New Account" : "Complete Registration")
                                .font(.system(.body, design: .rounded))
                                .fontWeight(.semibold)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(
                        isUsernameAvailable && !username.isEmpty ? Color.blue : Color.gray
                    )
                    .foregroundColor(.white)
                    .cornerRadius(15)
                    .shadow(color: isUsernameAvailable && !username.isEmpty ? Color.blue.opacity(0.3) : Color.clear, radius: 10, y: 5)
                }
                .disabled(!isUsernameAvailable || username.isEmpty || authViewModel.isLoading)
                .padding(.horizontal, 30)
                .padding(.bottom, 50)
            }
        }
        .navigationBarHidden(true)
        .onTapGesture {
            isUsernameFieldFocused = false
        }
    }
    
    private func validateUsernameFormat(_ username: String) {
        if username.count < 3 {
            usernameErrorMessage = "Username must be at least 3 characters"
            return
        }
        
        if username.count > 20 {
            usernameErrorMessage = "Username must be less than 20 characters"
            return
        }
        
        let usernameRegex = "^[a-zA-Z0-9._]+$"
        let predicate = NSPredicate(format: "SELF MATCHES %@", usernameRegex)
        
        if !predicate.evaluate(with: username) {
            usernameErrorMessage = "Only letters, numbers, underscore (_), and period (.) are allowed"
            return
        }
        
        // Check if username is already used in existing accounts for this phone
        if isAdditionalAccount {
            let existingUsernames = existingAccounts.compactMap { $0.username }
            if existingUsernames.contains(username) {
                usernameErrorMessage = "This username is already used in your accounts"
                isUsernameAvailable = false
                showSuccessCheckmark = false
                return
            }
        }
        
        checkUsernameAvailability()
    }
    
    private func checkUsernameAvailability() {
        guard !username.isEmpty, username.count >= 3, username.count <= 20 else { return }
        
        isCheckingUsername = true
        usernameErrorMessage = ""
        
        authViewModel.checkUsernameAvailability(username: username) { isAvailable in
            DispatchQueue.main.async {
                self.isCheckingUsername = false
                self.isUsernameAvailable = isAvailable
                
                if isAvailable {
                    self.showSuccessCheckmark = true
                    self.usernameErrorMessage = ""
                } else {
                    self.usernameErrorMessage = "Username '@\(self.username)' is already taken"
                    self.showSuccessCheckmark = false
                }
            }
        }
    }
    
    private func completeRegistration() {
        guard isUsernameAvailable && !username.isEmpty else { return }
        
        print("📱 Complete Registration - Phone: \(authViewModel.userPhoneNumber)")
        print("📱 Complete Registration - Username: \(username)")
        print("📱 Is Additional Account: \(isAdditionalAccount)")
        
        authViewModel.completeUserRegistration(
            username: username,
            isAdditionalAccount: isAdditionalAccount
        ) { success in
            if !success {
                HapticHelper.triggerNotificationHaptic(type: .error)
            } else {
                HapticHelper.triggerNotificationHaptic(type: .success)
            }
        }
    }
}

// MARK: - Account Selection Card
struct AccountSelectionCard: View {
    let account: AppUser
    let onSelect: () -> Void
    
    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 15) {
                Circle()
                    .fill(Color.green.opacity(0.2))
                    .frame(width: 60, height: 60)
                    .overlay(
                        Text(String((account.username ?? account.phoneNumber).prefix(1).uppercased()))
                            .font(.title2)
                            .fontWeight(.bold)
                            .foregroundColor(.green)
                    )
                
                VStack(alignment: .leading, spacing: 4) {
                    if let username = account.username {
                        Text("@\(username)")
                            .font(.headline)
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)
                    } else {
                        Text("No username")
                            .font(.headline)
                            .fontWeight(.semibold)
                            .foregroundColor(.primary)
                    }
                    
                    Text(account.phoneNumber)
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    
                    Text("Created: \(account.createdAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption)
                        .foregroundColor(.gray)
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.gray)
            }
            .padding()
            .background(Color(.systemGray6))
            .cornerRadius(15)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Country Code Picker
struct CountryCodePicker: View {
    @Binding var selectedCountry: Country
    @State private var isShowingPicker = false
    
    let countries = [
        Country(name: "India", code: "IN", dialCode: "+91", flag: "🇮🇳"),
        Country(name: "United States", code: "US", dialCode: "+1", flag: "🇺🇸"),
        Country(name: "United Kingdom", code: "GB", dialCode: "+44", flag: "🇬🇧"),
        Country(name: "Canada", code: "CA", dialCode: "+1", flag: "🇨🇦"),
        Country(name: "Australia", code: "AU", dialCode: "+61", flag: "🇦🇺"),
        Country(name: "Germany", code: "DE", dialCode: "+49", flag: "🇩🇪"),
        Country(name: "France", code: "FR", dialCode: "+33", flag: "🇫🇷"),
        Country(name: "Japan", code: "JP", dialCode: "+81", flag: "🇯🇵"),
        Country(name: "Brazil", code: "BR", dialCode: "+55", flag: "🇧🇷"),
        Country(name: "China", code: "CN", dialCode: "+86", flag: "🇨🇳")
    ]
    
    var body: some View {
        Button(action: {
            withAnimation {
                isShowingPicker.toggle()
            }
            HapticHelper.triggerHaptic(style: .light)
        }) {
            HStack(spacing: 8) {
                Text(selectedCountry.flag)
                    .font(.title3)
                Text(selectedCountry.dialCode)
                    .font(.system(.body, design: .rounded))
                    .fontWeight(.medium)
                Image(systemName: "chevron.down")
                    .font(.caption)
                    .foregroundColor(.gray)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.systemGray6))
            .cornerRadius(10)
        }
        .sheet(isPresented: $isShowingPicker) {
            CountryPickerList(selectedCountry: $selectedCountry, countries: countries)
        }
    }
}

// MARK: - Country Picker List
struct CountryPickerList: View {
    @Binding var selectedCountry: Country
    let countries: [Country]
    @Environment(\.dismiss) var dismiss
    
    var body: some View {
        NavigationView {
            List(countries) { country in
                Button(action: {
                    selectedCountry = country
                    HapticHelper.triggerHaptic(style: .light)
                    dismiss()
                }) {
                    HStack {
                        Text(country.flag)
                            .font(.title2)
                        VStack(alignment: .leading) {
                            Text(country.name)
                                .font(.body)
                            Text(country.dialCode)
                                .font(.caption)
                                .foregroundColor(.gray)
                        }
                        Spacer()
                        if country.id == selectedCountry.id {
                            Image(systemName: "checkmark")
                                .foregroundColor(.blue)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Select Country")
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

// MARK: - Previews
struct PhoneLoginView_Previews: PreviewProvider {
    static var previews: some View {
        PhoneLoginView()
            .environmentObject(AuthViewModel())
    }
}

struct OTPVerificationView_Previews: PreviewProvider {
    static var previews: some View {
        OTPVerificationView(authViewModel: AuthViewModel())
    }
}

struct UsernameRegistrationView_Previews: PreviewProvider {
    static var previews: some View {
        UsernameRegistrationView(
            authViewModel: AuthViewModel(),
            isAdditionalAccount: false
        )
    }
}

struct ExistingUserConfirmationView_Previews: PreviewProvider {
    static var previews: some View {
        ExistingUserConfirmationView(authViewModel: AuthViewModel())
    }
}
