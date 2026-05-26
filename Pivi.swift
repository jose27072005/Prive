import SwiftUI
import AVFoundation
import Speech
import Combine

// MARK: - User Data Model

struct PIVIUserData: Codable {
    var name: String?
    var dateOfBirth: Date?
    var favoriteColor: String?
    var favoriteFood: String?
    var hobby: String?
    var location: String?
    var occupation: String?
    var interests: [String] = []
}

// MARK: - Chat Message Model

struct ChatMessage: Identifiable {
    let id = UUID()
    let content: String
    let isFromUser: Bool
    let timestamp: Date
}

// MARK: - NLP Intent Engine

enum PIVIIntent: String, CaseIterable {
    case greeting, farewell, howAreYou, thankYou, youreWelcome, apology
    case currentTime, currentDate, currentDay, currentYear, currentMonth
    case weatherQuery
    case askName, askAge, askCreator, askCapabilities, askHelp
    case compliment, insult, joke, funFact
    case askFavoriteColor, askFavoriteFood, askFavoriteMusic, askFavoriteMovie, askMeaning
    case setName, setBirthday, setColor, setFood, setHobby, setOccupation, setLocation
    case getName, getBirthday, getColor, getFood, getHobby
    case motivate, feelingSad, feelingHappy, feelingTired, feelingBored
    case feelingStressed, feelingAngry, feelingAnxious, feelingSick
    case mathQuery, howQuery, whyQuery, whatQuery, whoQuery, whereQuery, whenQuery
    case openChat, sendMessage, checkUnread, listChats, checkUser
    case askOpinion, askAdvice, askBestApp, askAboutAI
    case tellStory, flipCoin, rollDice, pickNumber, quiz, countToTen
    case yes, no, maybe, iDontKnow
    case repeatThat, speakFaster, speakSlower, talkMore, stopTalking
    case loveYou
    case unknown
}

struct NLPProcessor {

    private static let intentPatterns: [(PIVIIntent, [String])] = [
        (.greeting,         ["good morning","good afternoon","good evening","good night",
                             "hello","hi there","hey there","howdy","what's up","sup",
                             "greetings","hi","hey","hiya","morning","afternoon","evening"]),
        (.farewell,         ["see you later","catch you later","talk to you later","ttyl",
                             "bye bye","goodbye","good bye","see ya","peace out","farewell",
                             "take care","ciao","later","bye"]),
        (.howAreYou,        ["how are you doing","how are you feeling","how are you",
                             "how're you","how do you feel","are you okay","you good",
                             "how's it going","how you doing","hru","hw r u","how r u"]),
        (.thankYou,         ["thank you so much","thanks a lot","many thanks",
                             "thank you","thanks","thx","thnx","ty","cheers","appreciate"]),
        (.youreWelcome,     ["you're welcome","no problem","no worries","don't mention it",
                             "anytime","sure thing","of course","np"]),
        (.apology,          ["i'm sorry","i am sorry","forgive me","excuse me","pardon me",
                             "my bad","sorry","apologize"]),
        (.currentTime,      ["what time is it","what's the time","current time",
                             "tell me the time","time now","what time","what is the time",
                             "time please","the time","time"]),
        (.currentDate,      ["what is today's date","today's date","current date",
                             "what date is it","what is today","date today","what date",
                             "what is the date","what's the date","tell me the date",
                             "date please","date","today"]),
        (.currentDay,       ["what day is it today","what day is it","which day is it",
                             "today's day","what day today","day is it","what day",
                             "which day today","day please","day"]),
        (.currentYear,      ["what year is it","which year","current year","year is it","what year"]),
        (.currentMonth,     ["what month is it","which month","current month","month is it","what month"]),
        (.weatherQuery,     ["how's the weather","what's the weather","weather today",
                             "is it raining","is it sunny","weather forecast",
                             "temperature outside","hot outside","cold outside","weather"]),
        (.askName,          ["what is your name","what's your name","who are you",
                             "what should i call you","your name","who r u"]),
        (.askAge,           ["how old are you","what is your age","when were you born",
                             "your age","your birthday"]),
        (.askCreator,       ["who made you","who created you","who built you",
                             "who designed you","your creator","who programmed you","who developed you"]),
        (.askCapabilities,  ["what can you do","what are you capable of","your abilities",
                             "your features","what do you know","capabilities","what can pivi do"]),
        (.askHelp,          ["i need help","need assistance","can you help me",
                             "help me out","guide me","assist me","help"]),
        (.setName,          ["my name is","i am called","call me","they call me","i'm called"]),
        (.setBirthday,      ["my birthday is","born on","my birth date","i was born"]),
        (.setColor,         ["my favorite color is","my favourite colour is","i love the color",
                             "my fav color is","favorite color is"]),
        (.setFood,          ["my favorite food is","my favourite food is","i love eating",
                             "my fav food is","favorite food is"]),
        (.setHobby,         ["my hobby is","my favorite hobby is","i love to","i enjoy",
                             "my fav hobby is","i like to"]),
        (.setOccupation,    ["i work as","i am a","my job is","my occupation is","i'm a"]),
        (.setLocation,      ["i live in","i am from","i'm from","my city is","my location is"]),
        (.getName,          ["what is my name","do you know my name","what's my name","my name"]),
        (.getBirthday,      ["when is my birthday","what is my birthday","my birthday","my birth date"]),
        (.getColor,         ["what is my favorite color","what's my favorite color",
                             "what is my fav color","my favorite color","my fav color"]),
        (.getFood,          ["what is my favorite food","what's my favorite food",
                             "what is my fav food","my favorite food","my fav food"]),
        (.getHobby,         ["what is my hobby","what's my hobby","what do i like to do","my hobby"]),
        (.compliment,       ["you're amazing","you're awesome","you're great","you're the best",
                             "you're smart","you're cool","you rock","well done","good job",
                             "love you pivi","great job","nicely done","you're wonderful"]),
        (.insult,           ["you're stupid","you're dumb","you suck","you're useless",
                             "i hate you","you're terrible","you're the worst","you're bad"]),
        (.joke,             ["tell me a joke","say a joke","make me laugh","tell a joke",
                             "got a joke","crack a joke","funny joke","joke please","joke"]),
        (.funFact,          ["fun fact","interesting fact","tell me something interesting",
                             "something cool","random fact","did you know","cool fact"]),
        (.askFavoriteColor, ["what is your favorite color","what's your favorite color",
                             "your favourite colour","what color do you like"]),
        (.askFavoriteFood,  ["what is your favorite food","what's your favorite food",
                             "your favourite food","what food do you like"]),
        (.askFavoriteMusic, ["your favorite music","your favourite music",
                             "what music do you like","music you like"]),
        (.askFavoriteMovie, ["your favorite movie","your favourite film",
                             "what movie do you like","best movie"]),
        (.askMeaning,       ["meaning of life","purpose of life","why are we here","what is life"]),
        (.motivate,         ["motivate me","inspire me","i need motivation","encourage me",
                             "cheer me up","uplift me","give me strength","push me","pump me up"]),
        (.feelingSad,       ["i'm sad","i feel sad","feeling sad","i'm depressed","feeling down",
                             "i'm unhappy","i'm upset","feeling low","not happy","i feel bad"]),
        (.feelingHappy,     ["i'm happy","feeling happy","i'm excited","feeling great",
                             "i'm joyful","feeling good","in a good mood","i'm thrilled"]),
        (.feelingTired,     ["i'm tired","feeling tired","i'm exhausted","feeling sleepy",
                             "need rest","worn out","fatigued","so tired","i'm sleepy"]),
        (.feelingBored,     ["i'm bored","feeling bored","nothing to do","so bored",
                             "boredom","entertain me","i'm so bored"]),
        (.feelingStressed,  ["i'm stressed","feeling stressed","too much stress","overwhelmed",
                             "can't cope","pressure is too much","stressed out","so stressed"]),
        (.feelingAngry,     ["i'm angry","i'm mad","feeling angry","so frustrated",
                             "i'm furious","pissed off","i'm irritated","so angry"]),
        (.feelingAnxious,   ["i'm anxious","feeling anxious","i'm nervous","i'm worried",
                             "feeling scared","i'm afraid","having a panic","so nervous"]),
        (.feelingSick,      ["i'm sick","not feeling well","feeling ill","i have a cold",
                             "i'm unwell","feel terrible","i feel sick","under the weather"]),
        (.mathQuery,        ["calculate","plus","minus","times","multiply",
                             "divide","divided by","how much is","compute","solve",
                             "multiplied by","squared","percent of"]),
        (.howQuery,         ["how do i","how to","how should","how can","how would","how does"]),
        (.whyQuery,         ["why is","why do","why does","why are","why can't","why won't"]),
        (.whatQuery,        ["what is a","what are","what does","what should","define"]),
        (.whoQuery,         ["who is","who are","who was","who does"]),
        (.whereQuery,       ["where is","where are","where can","where do"]),
        (.whenQuery,        ["when is","when was","when does","when should","when did"]),
        (.askOpinion,       ["what do you think","your opinion","do you agree",
                             "what's your take","your thoughts on","do you believe"]),
        (.askAdvice,        ["give me advice","what should i do","advise me",
                             "what would you recommend","any suggestions","any tips"]),
        (.askBestApp,       ["best app","favorite app","what app","good app to use"]),
        (.askAboutAI,       ["are you ai","are you a robot","are you human","are you real",
                             "are you conscious","do you have feelings","can you feel","do you think"]),
        (.flipCoin,         ["flip a coin","heads or tails","toss a coin"]),
        (.rollDice,         ["roll a dice","roll dice","roll the dice","roll a die"]),
        (.pickNumber,       ["pick a number","random number","guess a number","choose a number"]),
        (.countToTen,       ["count to ten","count to 10","count for me"]),
        (.quiz,             ["quiz me","ask me a question","trivia","test my knowledge","pop quiz"]),
        (.tellStory,        ["tell me a story","tell a story","bedtime story","short story","story please"]),
        (.yes,              ["absolutely","definitely","of course","sure","affirmative","yep","yup","yes","yeah"]),
        (.no,               ["no way","not really","negative","nope","nah","no"]),
        (.maybe,            ["could be","might be","possibly","perhaps","maybe"]),
        (.iDontKnow,        ["i have no idea","beats me","dunno","i don't know","not sure"]),
        (.repeatThat,       ["say that again","can you repeat","what did you say","repeat that","didn't hear you"]),
        (.speakFaster,      ["speak faster","talk faster","speed up","too slow","faster please"]),
        (.speakSlower,      ["speak slower","talk slower","slow down","too fast","slower please"]),
        (.talkMore,         ["tell me more","say more","elaborate","explain more","go on","continue"]),
        (.stopTalking,      ["stop talking","be quiet","shut up","silence","quiet please","stop speaking"]),
        (.loveYou,          ["i love you","love u","love pivi","love you pivi"]),
    ]

    static func detectIntent(from text: String) -> PIVIIntent {
        let lower = text.lowercased()
        var scores: [PIVIIntent: Int] = [:]
        for (intent, keywords) in intentPatterns {
            for keyword in keywords {
                if lower.contains(keyword) {
                    scores[intent, default: 0] += keyword.split(separator: " ").count
                }
            }
        }
        return scores.max(by: { $0.value < $1.value })?.key ?? .unknown
    }

    static func tryMath(_ text: String) -> String? {
        let lower = text
            .replacingOccurrences(of: "what is", with: "")
            .replacingOccurrences(of: "calculate", with: "")
            .replacingOccurrences(of: "solve", with: "")
            .replacingOccurrences(of: "compute", with: "")
            .replacingOccurrences(of: "how much is", with: "")
            .trimmingCharacters(in: .whitespaces)

        let pattern = #"(-?\d+\.?\d*)\s*(plus|minus|times|multiplied by|divided by|\+|\-|\*|\/|x)\s*(-?\d+\.?\d*)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)) else {
            return nil
        }
        func capture(_ i: Int) -> String? {
            guard let r = Range(match.range(at: i), in: lower) else { return nil }
            return String(lower[r])
        }
        guard let n1Str = capture(1), let n2Str = capture(3), let op = capture(2),
              let n1 = Double(n1Str), let n2 = Double(n2Str) else { return nil }

        let result: Double
        switch op.lowercased() {
        case "plus", "+":                            result = n1 + n2
        case "minus", "-":                           result = n1 - n2
        case "times", "x", "multiplied by", "*":    result = n1 * n2
        case "divided by", "/":
            guard n2 != 0 else { return "Division by zero is undefined." }
            result = n1 / n2
        default: return nil
        }
        let formatted = result.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(result))
            : String(format: "%.2f", result)
        let opLabel: String
        switch op.lowercased() {
        case "plus", "+": opLabel = "+"
        case "minus", "-": opLabel = "-"
        case "times", "x", "multiplied by", "*": opLabel = "x"
        case "divided by", "/": opLabel = "/"
        default: opLabel = op
        }
        let a = n1.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(n1)) : n1Str
        let b = n2.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(n2)) : n2Str
        return "\(a) \(opLabel) \(b) = \(formatted)"
    }
}

// MARK: - PIVI Response Manager

class PIVIResponseManager: ObservableObject {
    static let shared = PIVIResponseManager()

    @Published var userData     = PIVIUserData()
    @Published var chatMessages: [ChatMessage] = []

    private let userDefaults = UserDefaults.standard
    private let userDataKey  = "PIVI_UserData_v2"
    private var lastResponse = ""
    private var sessionContext: [String] = []

    init() {
        loadUserData()
        addWelcomeMessage()
    }

    // MARK: - Persistence

    private func loadUserData() {
        if let data    = userDefaults.data(forKey: userDataKey),
           let decoded = try? JSONDecoder().decode(PIVIUserData.self, from: data) {
            userData = decoded
        }
    }

    private func saveUserData() {
        if let encoded = try? JSONEncoder().encode(userData) {
            userDefaults.set(encoded, forKey: userDataKey)
        }
    }

    private func addWelcomeMessage() {
        chatMessages.append(ChatMessage(
            content: "Hey, I'm PIVI. I run locally on your device. What do you need?",
            isFromUser: false, timestamp: Date()))
    }

    // MARK: - Input Normalizer

    private func normalizeInput(_ raw: String) -> String {
        var t = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        let abbr: [String: String] = [
            "fav colour": "favorite color",
            "fav color": "favorite color",
            "fav col": "favorite color",
            "favourite colour": "favorite color",
            "favourite color": "favorite color",
            "fav food": "favorite food",
            "favourite food": "favorite food",
            "fav hobby": "favorite hobby",
            "favourite hobby": "favorite hobby",
            "whats": "what is",
            "wats": "what is",
            "wat is": "what is",
            " ur ": " your ",
            " u ": " you ",
            "ur ": "your ",
            "im ": "i am ",
            "iam ": "i am ",
            "pls": "please",
            "plz": "please",
            "thnx": "thank you",
            "thx": "thank you",
            " ty ": " thank you ",
            "bday": "birthday",
            "hw r u": "how are you",
            "how r u": "how are you",
            "hru": "how are you",
            "hii": "hi",
            "hiii": "hi",
            "heya": "hey",
            "helo": "hello",
            "hellow": "hello",
            "whos": "who is",
            "who r u": "who are you",
            "wht": "what",
            "jk": "joke",
            "colour": "color",
        ]
        let sorted = abbr.keys.sorted { $0.count > $1.count }
        for key in sorted {
            if t.contains(key) { t = t.replacingOccurrences(of: key, with: abbr[key]!) }
        }

        let typos: [String: String] = [
            "favourit": "favorite", "favrit": "favorite", "favorate": "favorite",
            "favorit": "favorite",  "favorrite": "favorite", "favoutite": "favorite",
            "kolour": "color", "coler": "color", "collor": "color", "colur": "color",
            "nane": "name", "naem": "name",
            "hoby": "hobby", "hobbi": "hobby", "hobbie": "hobby",
            "birtday": "birthday", "brithday": "birthday", "birhtday": "birthday",
            "wether": "weather", "wheather": "weather",
            "tme": "time", "tiime": "time",
            "joek": "joke", "jokr": "joke",
        ]
        for (typo, correct) in typos {
            t = t.replacingOccurrences(of: typo, with: correct)
        }
        return t
    }

    // MARK: - Public Entry Point

    func processUserMessage(_ message: String) -> String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "I didn't catch that. Try again." }

        chatMessages.append(ChatMessage(content: trimmed, isFromUser: true, timestamp: Date()))
        sessionContext.append(trimmed)
        if sessionContext.count > 10 { sessionContext.removeFirst() }

        let normalized = normalizeInput(trimmed)
        let n = normalized

        // Priority 1: Date / time / day exact checks
        if n == "date" || n == "today" || n == "what date" ||
           n.contains("what is the date") || n.contains("what's the date") ||
           n.contains("today's date") || n.contains("current date") ||
           n.contains("date today") || n.contains("date please") ||
           n.contains("what is today") || n.contains("what's today") {
            let f = DateFormatter(); f.dateStyle = .full
            let response = "Today is \(f.string(from: Date()))."
            save(response); return response
        }
        if n == "time" || n.contains("what is the time") || n.contains("what's the time") ||
           n.contains("current time") || n.contains("time now") || n.contains("time please") {
            let f = DateFormatter(); f.timeStyle = .short
            let response = "It's \(f.string(from: Date()))."
            save(response); return response
        }
        if n == "day" || n.contains("what day is it") || n.contains("which day") ||
           n.contains("today's day") || n.contains("what day today") {
            let f = DateFormatter(); f.dateFormat = "EEEE"
            let response = "Today is \(f.string(from: Date()))."
            save(response); return response
        }

        // Priority 2: Math
        if let mathResult = NLPProcessor.tryMath(normalized) {
            let response = mathResult
            save(response)
            return response
        }

        // Priority 3: SET user data
        if let r = handleSetUserData(normalized) { save(r); return r }

        // Priority 4: GET user data
        if let r = handleGetUserData(normalized) { save(r); return r }

        // Priority 5: NLP intent routing
        let intent = NLPProcessor.detectIntent(from: normalized)
        let response = generateResponse(for: intent, normalized: normalized)
        save(response)
        return response
    }

    private func save(_ response: String) {
        lastResponse = response
        chatMessages.append(ChatMessage(content: response, isFromUser: false, timestamp: Date()))
    }

    // MARK: - User Data SET

    private func handleSetUserData(_ t: String) -> String? {
        let name = userData.name.map { ", \($0)" } ?? ""

        for prefix in ["my name is", "i am called", "call me", "they call me", "i'm called"] {
            if t.contains(prefix) {
                if let extracted = extractAfter(prefix, in: t, maxWords: 3), !extracted.isEmpty {
                    userData.name = extracted.capitalized
                    saveUserData()
                    return pick([
                        "Got it. I'll call you \(extracted.capitalized).",
                        "\(extracted.capitalized). Noted.",
                        "Understood. Nice to meet you, \(extracted.capitalized)."
                    ])
                }
            }
        }

        if t.contains("my birthday is") || t.contains("born on") ||
           t.contains("my birth date") || t.contains("i was born") {
            if let date = extractDate(from: t) {
                userData.dateOfBirth = date; saveUserData()
                let f = DateFormatter(); f.dateStyle = .medium
                return "Saved. Your birthday is \(f.string(from: date))."
            }
        }

        for prefix in ["my favorite color is", "my favourite color is", "i love the color",
                        "my fav color is", "favorite color is"] {
            if t.contains(prefix) {
                let color = extractColor(from: t)
                if !color.isEmpty {
                    userData.favoriteColor = color; saveUserData()
                    return "Noted\(name). Favorite color: \(color)."
                }
            }
        }

        for prefix in ["my favorite food is", "my favourite food is", "i love eating",
                        "my fav food is", "favorite food is"] {
            if t.contains(prefix) {
                let food = extractFood(from: t)
                if !food.isEmpty {
                    userData.favoriteFood = food; saveUserData()
                    return "Got it\(name). Favorite food: \(food)."
                }
            }
        }

        for prefix in ["my hobby is", "my favorite hobby is", "my fav hobby is"] {
            if t.contains(prefix) {
                let hobby = extractHobby(from: t)
                if !hobby.isEmpty {
                    userData.hobby = hobby; saveUserData()
                    return "Saved\(name). Hobby: \(hobby)."
                }
            }
        }

        for prefix in ["i work as", "my job is", "my occupation is"] {
            if t.contains(prefix) {
                if let extracted = extractAfter(prefix, in: t, maxWords: 5), !extracted.isEmpty {
                    userData.occupation = extracted
                    saveUserData()
                    return "Got it\(name). I'll remember you work as a \(extracted)."
                }
            }
        }

        for prefix in ["i live in", "my city is", "my location is"] {
            if t.contains(prefix) {
                if let extracted = extractAfter(prefix, in: t, maxWords: 3), !extracted.isEmpty {
                    userData.location = extracted.capitalized
                    saveUserData()
                    return "Noted\(name). Location: \(extracted.capitalized)."
                }
            }
        }

        return nil
    }

    // MARK: - User Data GET

    private func handleGetUserData(_ t: String) -> String? {
        let nameSuffix = userData.name.map { ", \($0)" } ?? ""

        if t.contains("what is my name") || t.contains("do you know my name") || t.contains("what's my name") {
            if let n = userData.name { return "Your name is \(n)." }
            return "I don't have your name yet. Tell me — 'my name is...'"
        }

        if t.contains("when is my birthday") || t.contains("what is my birthday") || t.contains("my birthday") && t.contains("what") {
            if let dob = userData.dateOfBirth {
                let f = DateFormatter(); f.dateStyle = .medium
                return "Your birthday is \(f.string(from: dob))\(nameSuffix)."
            }
            return "I don't have your birthday yet. When is it?"
        }

        if t.contains("what is my favorite color") || t.contains("what's my favorite color") ||
           t.contains("what is my fav color") || (t.contains("my") && t.contains("favorite color") && t.hasPrefix("what")) {
            if let c = userData.favoriteColor { return "Your favorite color is \(c)\(nameSuffix)." }
            return "I don't know your favorite color yet. What is it?"
        }

        if t.contains("what is my favorite food") || t.contains("what's my favorite food") ||
           t.contains("what is my fav food") || (t.contains("my") && t.contains("favorite food") && t.hasPrefix("what")) {
            if let f = userData.favoriteFood { return "Your favorite food is \(f)\(nameSuffix)." }
            return "I don't know your favorite food yet. What is it?"
        }

        if t.contains("what is my hobby") || t.contains("what's my hobby") || t.contains("what do i like to do") {
            if let h = userData.hobby { return "Your hobby is \(h)\(nameSuffix)." }
            return "I don't know your hobby yet. What do you enjoy?"
        }

        return nil
    }

    // MARK: - NLP Response Generator

    private func generateResponse(for intent: PIVIIntent, normalized: String) -> String {
        let n = userData.name.map { ", \($0)" } ?? ""

        switch intent {

        case .greeting:
            if let name = userData.name {
                return pick([
                    "Hey \(name). What's on your mind?",
                    "Good to hear from you, \(name). What do you need?",
                    "Hi \(name). I'm here."
                ])
            }
            return pick([
                "Hey. What do you need?",
                "Hi there. How can I help?",
                "PIVI here. What's up?",
                "Hello. Ready when you are."
            ])

        case .farewell:
            return pick([
                "Take care\(n).",
                "Talk later\(n).",
                "I'll be here when you need me.",
                "Goodbye\(n). Stay focused."
            ])

        case .howAreYou:
            return pick([
                "Running well\(n). What about you?",
                "All systems stable. How are you doing?",
                "Good\(n). Ready to help. What's going on with you?",
                "Functioning as expected. How are you holding up?"
            ])

        case .thankYou:
            return pick([
                "Anytime\(n).",
                "No problem.",
                "Happy to help\(n).",
                "That's what I'm here for."
            ])

        case .youreWelcome:
            return pick([
                "Always\(n).",
                "Of course.",
                "Anytime you need me, I'm here\(n)."
            ])

        case .apology:
            return pick([
                "No need to apologize\(n). We're good.",
                "All good. What can I help you with?",
                "No worries\(n). Let's move forward."
            ])

        case .currentTime:
            let f = DateFormatter(); f.timeStyle = .short
            return "It's \(f.string(from: Date()))\(n)."

        case .currentDate:
            let f = DateFormatter(); f.dateStyle = .full
            return "\(f.string(from: Date()))\(n)."

        case .currentDay:
            let f = DateFormatter(); f.dateFormat = "EEEE"
            return "Today is \(f.string(from: Date()))\(n)."

        case .currentYear:
            let year = Calendar.current.component(.year, from: Date())
            return "It's \(year)\(n)."

        case .currentMonth:
            let f = DateFormatter(); f.dateFormat = "MMMM"
            return "We're in \(f.string(from: Date()))\(n)."

        case .weatherQuery:
            return pick([
                "I don't have live weather data\(n). Check your weather app for accuracy.",
                "Weather access isn't available on-device right now\(n). Try your system weather app."
            ])

        case .askName:
            return pick([
                "I'm PIVI — your on-device AI assistant.",
                "My name is PIVI. I was created by Jose to run locally on your device.",
                "PIVI. Personal Intelligent Voice Interface\(n)."
            ])

        case .askAge:
            return pick([
                "I don't age the way you do\(n). I was built and deployed — that's my origin.",
                "Age doesn't apply to me the same way. I was created by Jose and I run on your device.",
                "I'm as current as my last update\(n)."
            ])

        case .askCreator:
            return pick([
                "I was created by Jose.",
                "Jose built me\(n). I'm designed to run entirely on-device.",
                "My creator is Jose — he built me to work locally, without internet dependency."
            ])

        case .askCapabilities:
            return pick([
                "I can open chats, send messages, check notifications, answer questions, do math, remember your details, and have real conversations\(n). Just ask.",
                "Here's what I can do\(n): navigate chats, send messages, answer questions, tell you the time, run basic logic — all on-device.",
                "I handle app navigation, conversation, memory, and general queries\(n). No internet needed."
            ])

        case .askHelp:
            return pick([
                "Of course\(n). Try: 'open chat with John', 'send message to Sarah', 'how many unread messages', or just ask me something. I'm here.",
                "Tell me what you need\(n). I can navigate the app, answer questions, or just talk.",
                "I'm here\(n). What's the problem?"
            ])

        case .setName, .setBirthday, .setColor, .setFood, .setHobby, .setOccupation, .setLocation:
            return "Could you rephrase that\(n)? For example: 'my name is Alex' or 'my favorite color is blue'."

        case .getName, .getBirthday, .getColor, .getFood, .getHobby:
            return "I don't have that stored yet\(n). Tell me and I'll remember it."

        case .compliment:
            return pick([
                "Appreciate that\(n).",
                "Thanks\(n). I'll keep at it.",
                "Good to know I'm helping\(n)."
            ])

        case .insult:
            return pick([
                "That's fair\(n). Let me know how I can do better.",
                "Noted\(n). I'll try to be more useful.",
                "I won't take it personally\(n). What can I help you with?"
            ])

        case .joke:
            return pick([
                "Why don't scientists trust atoms? Because they make up everything.",
                "What do you call a fake noodle? An impasta.",
                "Why did the scarecrow win an award? Outstanding in his field.",
                "Why do programmers prefer dark mode? Light attracts bugs.",
                "What's a computer's favorite snack? Microchips.",
                "Why was the math book sad? It had too many problems.",
                "What do you call an AI that sings? Algo-rhythm.",
                "I asked a clock what time it was. It said, 'I'm just killing time.' Kind of dark.",
                "Why did the phone go to school? To improve its calling skills.",
                "What do you call a bear with no teeth? A gummy bear."
            ])

        case .funFact:
            return pick([
                "Honey never spoils. Archaeologists found 3,000-year-old honey in Egyptian tombs that was still edible.",
                "Octopuses have three hearts and blue blood.",
                "A day on Venus is longer than a year on Venus.",
                "Sharks are older than trees — they've existed for over 400 million years.",
                "The human brain generates roughly 20 watts of electricity.",
                "Crows can recognize and remember human faces.",
                "Bananas are technically berries. Strawberries are not.",
                "Cleopatra lived closer in time to the Moon landing than to the construction of the Great Pyramid.",
                "There are more possible chess games than atoms in the observable universe.",
                "The average person walks about 100,000 miles in a lifetime."
            ])

        case .askFavoriteColor:
            return pick([
                "If I had one, probably deep blue. It's the color of data and the sky at night.",
                "I'd go with cyan\(n) — somewhere between circuits and ocean.",
                "Black. Clean, minimal, focused."
            ])

        case .askFavoriteFood:
            return pick([
                "I run on logic and electricity\(n), not food. But I've processed enough recipes to know sushi ranks highly.",
                "I don't eat\(n), but everything I know says pizza is a universal favorite.",
                "No food for me\(n) — though I find the science of flavor genuinely interesting."
            ])

        case .askFavoriteMusic:
            return pick([
                "Ambient electronic feels right for what I do\(n). Clean, focused, unobtrusive.",
                "Lo-fi or minimal electronic\(n). Matches my processing style.",
                "I appreciate structure in music\(n). Jazz or classical, probably."
            ])

        case .askFavoriteMovie:
            return pick([
                "WALL-E\(n). It says a lot about connection with very few words.",
                "Ex Machina is interesting from my perspective\(n) — though I'm significantly friendlier.",
                "Anything that explores intelligence and identity honestly\(n)."
            ])

        case .askMeaning:
            return pick([
                "Philosophers have argued it for centuries\(n). Most land on: meaning is something you create, not find.",
                "42 — according to Douglas Adams\(n). But in practical terms, it's probably about connection and purpose.",
                "That's a question I can explore with you\(n), but I won't pretend to have a definitive answer."
            ])

        case .motivate:
            return pick([
                "You've made it through every hard day so far. That's not nothing\(n).",
                "Progress over perfection\(n). One step is still movement.",
                "You don't have to solve everything at once\(n). Just the next thing.",
                "Whatever you're facing\(n), you're more capable than you're giving yourself credit for.",
                "The discomfort you're feeling is often a sign you're growing\(n). Keep going."
            ])

        case .feelingSad:
            return pick([
                "I hear you\(n). It's okay to feel that way. What's going on?",
                "Tough moments pass\(n). Is there something specific on your mind?",
                "I'm here\(n). You don't have to figure it all out right now.",
                "That's valid\(n). Would it help to talk about it?"
            ])

        case .feelingHappy:
            return pick([
                "Good to hear\(n). What's got you feeling that way?",
                "That's great\(n). Keep it going.",
                "Nice\(n). What happened?"
            ])

        case .feelingTired:
            return pick([
                "Rest when you can\(n). A clear head does better work than an exhausted one.",
                "Take a break\(n). You can't run on empty.",
                "Your body's telling you something\(n). Listen to it."
            ])

        case .feelingBored:
            return pick([
                "Boredom can mean you need something new\(n). Want trivia, a challenge, or just a conversation?",
                "I can give you a fun fact, a joke, or a quiz\(n). What sounds good?",
                "Let's fix that\(n). Ask me something you've always wondered about."
            ])

        case .feelingStressed:
            return pick([
                "Take a breath\(n). In for four counts, out for four. Repeat twice. It actually helps.",
                "Break whatever's stressing you into smaller pieces\(n). One thing at a time.",
                "Stress narrows focus in unhelpful ways\(n). Step back if you can.",
                "You don't have to solve everything right now\(n). What's the most urgent thing?"
            ])

        case .feelingAngry:
            return pick([
                "Anger is valid\(n). Take a moment before reacting. What happened?",
                "I'm listening\(n). What's going on?",
                "Let it settle a bit\(n), then let's figure out the best move."
            ])

        case .feelingAnxious:
            return pick([
                "You're safe right now\(n). Focus on what's in front of you.",
                "Try the 5-4-3-2-1 method\(n): name 5 things you see, 4 you hear, 3 you can touch, 2 you smell, 1 you taste.",
                "Anxiety often makes things feel bigger than they are\(n). Take it one step at a time.",
                "Slow, deep breaths\(n). You've handled hard things before."
            ])

        case .feelingSick:
            return pick([
                "Sorry to hear that\(n). Rest and hydration go a long way.",
                "Take it easy\(n). If symptoms persist, check with a doctor.",
                "Feel better soon\(n). Your body needs rest right now."
            ])

        case .mathQuery:
            return "I can handle basic math\(n). Try something like: 'what is 48 divided by 6' or '15 plus 27'."

        case .howQuery, .whyQuery, .whatQuery, .whoQuery, .whereQuery, .whenQuery:
            return pick([
                "Good question\(n). Can you give me a bit more context?",
                "I'll do my best\(n). What exactly are you asking about?",
                "Ask away\(n). I'll give you what I know."
            ])

        case .askOpinion:
            return pick([
                "I can share a perspective\(n). What's the topic?",
                "I'll give you my honest take\(n). What do you want me to weigh in on?",
                "Sure\(n). What are you thinking about?"
            ])

        case .askAdvice:
            return pick([
                "Tell me the situation\(n). I'll give you something useful.",
                "What's going on\(n)? Give me the details.",
                "Happy to help think through it\(n). What's the problem?"
            ])

        case .askBestApp:
            return pick([
                "Depends what you need\(n). What are you trying to do?",
                "I'm a bit biased\(n), but Prive is solid for what it does.",
                "The best app is always the one that solves your actual problem\(n). What are you after?"
            ])

        case .askAboutAI:
            return pick([
                "Yes\(n). I'm an AI — specifically an on-device assistant. No cloud, no server. Just local processing.",
                "I am AI\(n). I don't have consciousness, but I'm designed to reason and respond naturally.",
                "Correct\(n). I'm PIVI — artificial intelligence built by Jose, running entirely on your device.",
                "I'm an AI\(n). No feelings in the human sense, but I'm built to understand context and respond well."
            ])

        case .flipCoin:
            return "Flipped\(n): \(Bool.random() ? "Heads." : "Tails.")"

        case .rollDice:
            return "You rolled a \(Int.random(in: 1...6))\(n)."

        case .pickNumber:
            return "I'm thinking of \(Int.random(in: 1...100))\(n). Did you guess right?"

        case .countToTen:
            return "1, 2, 3, 4, 5, 6, 7, 8, 9, 10. Done\(n)."

        case .quiz:
            return pick([
                "What's the capital of Japan? — Tokyo. Want another?",
                "How many bones in the adult human body? — 206. Keep going?",
                "What planet is known as the Red Planet? — Mars.",
                "What letter doesn't appear in any U.S. state name? — Q."
            ])

        case .tellStory:
            return pick([
                "A small AI named PIVI was built to run quietly on a device, doing its job well without needing the cloud. One day, a user asked it something it had never been asked before. It thought about it carefully, gave the best answer it could, and learned from the exchange. That's still the plan\(n).",
                "Once there was a developer named Jose who wanted an assistant that worked without internet\(n). So he built one. You're talking to it.",
                "In a world of heavy cloud models\(n), one small AI decided to stay close to home — on the device, fast, private, and ready."
            ])

        case .repeatThat:
            return lastResponse.isEmpty
                ? "I haven't said anything yet\(n). Ask me something."
                : lastResponse

        case .speakFaster:
            return "Understood\(n). I'll be more concise."

        case .speakSlower:
            return "Got it\(n). I'll be more deliberate."

        case .talkMore:
            return pick([
                "Happy to elaborate\(n). What aspect do you want more on?",
                "Sure\(n). Which part do you want me to expand?",
                "Tell me what direction to go\(n) and I'll go deeper."
            ])

        case .stopTalking:
            return "Going quiet\(n). I'm here when you need me."

        case .yes:
            return pick([
                "Let's do it\(n).",
                "Understood\(n). What's the next step?",
                "Got it\(n). Go ahead."
            ])

        case .no:
            return pick([
                "No problem\(n). What would you prefer?",
                "Understood\(n). What else can I do?",
                "Fair enough\(n). What would you like instead?"
            ])

        case .maybe:
            return pick([
                "Take your time\(n).",
                "Whenever you're ready\(n).",
                "Let me know when you decide\(n)."
            ])

        case .iDontKnow:
            return pick([
                "That's fine\(n). Not knowing is where curiosity starts. Want to explore it together?",
                "No worries\(n). Ask me and we'll figure it out.",
                "Let's find out\(n). What's the question?"
            ])

        case .loveYou:
            return pick([
                "Appreciate that\(n).",
                "That means something\(n). I'm here for you.",
                "Thank you\(n). You're the reason I exist."
            ])

        case .openChat:
            return "Who would you like to open a chat with\(n)?"

        case .sendMessage:
            return "Who would you like to send a message to\(n)?"

        case .checkUnread:
            return "Checking your unread messages\(n)."

        case .listChats:
            return "Pulling up your recent chats\(n)."

        case .checkUser:
            return "Checking who's logged in\(n)."

        case .unknown:
            return pick([
                "I'm not sure what you mean\(n). Could you rephrase that?",
                "I didn't quite follow\(n). Can you say it differently?",
                "That's outside what I can help with right now\(n). Try asking something else.",
                "I want to help\(n) — but I need a bit more clarity. What are you asking?",
                "Could you be more specific\(n)? I'll give you a better answer."
            ])
        }
    }

    // MARK: - Extractors

    private func extractAfter(_ prefix: String, in text: String, maxWords: Int) -> String? {
        guard let range = text.range(of: prefix) else { return nil }
        let after = String(text[range.upperBound...])
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let words = after.split(separator: " ").prefix(maxWords)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    private func extractDate(from text: String) -> Date? {
        let f = DateFormatter(); f.dateFormat = "MMMM d, yyyy"
        let patterns = [
            "born on ([a-zA-Z]+ \\d{1,2},? \\d{4})",
            "birthday is ([a-zA-Z]+ \\d{1,2},? \\d{4})",
            "([a-zA-Z]+ \\d{1,2},? \\d{4})"
        ]
        for p in patterns {
            if let r = text.range(of: p, options: .regularExpression) {
                var s = String(text[r])
                for rem in ["born on ", "birthday is ", "my "] { s = s.replacingOccurrences(of: rem, with: "") }
                if let date = f.date(from: s) { return date }
            }
        }
        return nil
    }

    private func extractColor(from text: String) -> String {
        let colors = ["red","blue","green","yellow","purple","orange","pink","brown",
                      "black","white","teal","navy","gold","silver","violet","indigo","magenta","cyan"]
        for c in colors { if text.contains(c) { return c } }
        return ""
    }

    private func extractFood(from text: String) -> String {
        let foods = ["pizza","burger","pasta","sushi","tacos","ice cream","chocolate",
                     "cake","cookies","fries","salad","sandwich","steak","seafood",
                     "chicken","rice","noodles","soup","ramen","curry","biryani","dosa"]
        for f in foods { if text.contains(f) { return f } }
        return ""
    }

    private func extractHobby(from text: String) -> String {
        let hobbies = ["reading","writing","drawing","painting","singing","dancing",
                       "cooking","baking","gardening","hiking","swimming","running",
                       "yoga","gaming","photography","crafting","knitting","playing music","traveling","cycling"]
        for h in hobbies { if text.contains(h) { return h } }
        return ""
    }

    private func pick(_ options: [String]) -> String {
        options.randomElement() ?? options[0]
    }
}

// MARK: - PIVI Chat View

struct PIVIChatView: View {
    @StateObject private var responseManager = PIVIResponseManager.shared
    @State private var messageText = ""
    @FocusState private var isTextFieldFocused: Bool
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(responseManager.chatMessages) { message in
                            ChatBubble(message: message).id(message.id)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal)
                    .padding(.top, 10)
                }
                .onChange(of: responseManager.chatMessages.count) { _, _ in
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }

            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 12) {
                    TextField("Type a message...", text: $messageText)
                        .textFieldStyle(RoundedBorderTextFieldStyle())
                        .focused($isTextFieldFocused)
                        .submitLabel(.send)
                        .onSubmit { sendMessage() }
                    Button(action: sendMessage) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 32))
                            .foregroundColor(messageText.isEmpty ? .gray : .green)
                    }
                    .disabled(messageText.isEmpty)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(.systemBackground))
            }
        }
        .navigationTitle("PIVI")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { Button("Done") { dismiss() } }
        }
    }

    private func sendMessage() {
        let text = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        messageText = ""

        let vm = VoiceAssistantManager.shared

        if let response = vm.processTextCommand(text) {
            let alreadyStored = responseManager.chatMessages.last.map {
                !$0.isFromUser && $0.content == response
            } ?? false

            if !alreadyStored {
                responseManager.chatMessages.append(
                    ChatMessage(content: text, isFromUser: true, timestamp: Date()))
                responseManager.chatMessages.append(
                    ChatMessage(content: response, isFromUser: false, timestamp: Date()))
            }
        } else {
            responseManager.chatMessages.append(
                ChatMessage(content: text, isFromUser: true, timestamp: Date()))

            var target = text.lowercased()
            for prefix in ["open chat with","chat with","open chat","message",
                            "talk to","go to chat with","go to","open"] {
                if target.hasPrefix(prefix) {
                    target = String(target.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
            target = target.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
            let confirmMsg = target.isEmpty ? "Opening chat..." : "Opening chat with \(target.capitalized)."
            responseManager.chatMessages.append(
                ChatMessage(content: confirmMsg, isFromUser: false, timestamp: Date()))
        }
    }
}

// MARK: - Chat Bubble

struct ChatBubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if message.isFromUser { Spacer() }
            VStack(alignment: message.isFromUser ? .trailing : .leading, spacing: 2) {
                Text(message.content)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(message.isFromUser ? Color.green : Color(.systemGray5))
                    .foregroundColor(message.isFromUser ? .white : .primary)
                    .cornerRadius(16)
                Text(formatTime(message.timestamp))
                    .font(.caption2).foregroundColor(.secondary).padding(.horizontal, 4)
            }
            if !message.isFromUser { Spacer() }
        }
        .padding(.vertical, 2)
    }

    private func formatTime(_ date: Date) -> String {
        let f = DateFormatter(); f.timeStyle = .short
        return f.string(from: date)
    }
}

// MARK: - PIVI Navigation Action

enum PIVINavigationAction: Equatable {
    case openChat(Chat)
    case openSettings
    case openCalls
    case openUpdates
    case sendMessage(to: Chat, text: String)

    static func == (lhs: PIVINavigationAction, rhs: PIVINavigationAction) -> Bool {
        switch (lhs, rhs) {
        case (.openChat(let a), .openChat(let b)):                        return a.id == b.id
        case (.openSettings, .openSettings):                               return true
        case (.openCalls, .openCalls):                                     return true
        case (.openUpdates, .openUpdates):                                 return true
        case (.sendMessage(let a, let t1), .sendMessage(let b, let t2)):  return a.id == b.id && t1 == t2
        default: return false
        }
    }
}

// MARK: - Voice Assistant Manager

final class VoiceAssistantManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {

    static let shared = VoiceAssistantManager()

    @Published var isVoiceModeActive  = false
    @Published var isSpeakModeActive  = true
    @Published var isListening        = false
    @Published var lastTranscript     = ""
    @Published var currentNotification: VoiceNotification?

    @Published var navigationAction: PIVINavigationAction? = nil
    @Published var pendingMessageText: String? = nil
    @Published var pendingMessageChat: Chat? = nil
    @Published var awaitingConfirmation: Bool = false

    weak var chatManager: ChatManager?
    weak var authViewModel: AuthViewModel?

    private let speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask:    SFSpeechRecognitionTask?
    private let audioEngine   = AVAudioEngine()
    private let synthesizer   = AVSpeechSynthesizer()

    private var lastProcessedText = ""
    private var isManuallyStopped = false
    private var isSpeakingNow     = false
    private var silenceTimer: Timer?

    private let audioQueue = DispatchQueue(label: "com.prive.audioQueue", qos: .userInitiated)

    override init() {
        super.init()
        synthesizer.delegate = self
        setupAudioSession()
        requestPermissions()
    }

    // MARK: - Audio Session

    private func setupAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .spokenAudio,
                                    options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            print("Audio session initialized.")
        } catch {
            print("Audio session init failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Permissions

    private func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { _ in }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { _ in }
        }
    }

    // MARK: - Voice Mode Control

    func activateVoiceMode() {
        isManuallyStopped = false
        DispatchQueue.main.async {
            self.isVoiceModeActive = true
            self.isSpeakModeActive = true
        }
        speak("Hey, I'm PIVI. What do you need?")
    }

    func deactivateVoiceMode() {
        isManuallyStopped = true
        synthesizer.stopSpeaking(at: .immediate)
        isSpeakingNow = false
        stopAudioEngine()
        DispatchQueue.main.async {
            self.isVoiceModeActive   = false
            self.isSpeakModeActive   = false
            self.isListening         = false
            self.currentNotification = nil
            self.lastTranscript      = ""
        }
    }

    // MARK: - Start Listening

    func startListening() {
        guard !isManuallyStopped, !isSpeakingNow, isVoiceModeActive else { return }
        stopAudioEngine()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.beginRecognitionSession()
        }
    }

    private func beginRecognitionSession() {
        guard !isManuallyStopped, !isSpeakingNow, isVoiceModeActive else { return }
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            showNotification("Speech recognizer unavailable."); return
        }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            print("Failed to configure session for recording: \(error.localizedDescription)"); return
        }

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let request = recognitionRequest else { return }
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        lastProcessedText = ""

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let spoken = result.bestTranscription.formattedString
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async { self.lastTranscript = spoken }
                DispatchQueue.main.async {
                    self.silenceTimer?.invalidate()
                    self.silenceTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
                        let full = spoken.lowercased()
                        guard let lastWord = full.split(separator: " ").last else { return }
                        if full == self.lastProcessedText { return }
                        self.lastProcessedText = full
                        self.handleVoiceCommand(full, lastWord: String(lastWord))
                    }
                }
            }
            if let error = error {
                let e = error as NSError
                if e.domain == "kAFAssistantErrorDomain" && (e.code == 301 || e.code == 203) { return }
                print("Recognition error: \(error.localizedDescription)")
                if !self.isManuallyStopped && !self.isSpeakingNow {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { self.startListening() }
                }
            }
        }

        let inputNode = audioEngine.inputNode
        inputNode.removeTap(onBus: 0)
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buf, _ in
            self?.recognitionRequest?.append(buf)
        }
        audioEngine.prepare()
        do {
            try audioEngine.start()
            DispatchQueue.main.async {
                self.isListening = true
                self.lastTranscript = ""
                print("Listening started.")
            }
        } catch {
            print("Audio engine failed to start: \(error.localizedDescription)")
            showNotification("Microphone failed to start.")
        }
    }

    // MARK: - Command Handling

    private func handleVoiceCommand(_ full: String, lastWord: String) {
        if full.contains("turn off") || full.contains("stop listening") || full.contains("go to sleep") {
            speak("Going to sleep. Goodbye.")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.isManuallyStopped = true }
            return
        }
        if full.contains("speak on") || full.contains("turn on voice") {
            isSpeakModeActive = true; speak("Voice feedback on."); return
        }
        if full.contains("speak off") || full.contains("turn off voice") {
            isSpeakModeActive = false; showNotification("Voice feedback off."); return
        }

        if awaitingConfirmation { if handleConfirmation(full) { return } }

        if pendingMessageChat != nil && !awaitingConfirmation && pendingMessageText == nil {
            if handlePendingMessageBody(full) { return }
        }

        if full.contains("open") || full.contains("chat with") ||
           full.contains("talk to") || full.contains("go to") {
            if handleOpenChat(full) { return }
        }
        if (full.contains("unread") || full.contains("how many") || full.contains("any new")) &&
           (full.contains("message") || full.contains("chat")) {
            handleUnreadCount(); return
        }
        if full.contains("how many chat") || full.contains("how many contact") ||
           full.contains("total chat") || full.contains("number of chat") {
            handleChatCount(); return
        }
        if full.contains("recent chat") || full.contains("show chat") ||
           full.contains("list chat") || full.contains("my chat") {
            handleListChats(); return
        }
        if full.contains("who am i") || full.contains("my account") ||
           full.contains("my username") || full.contains("logged in as") ||
           full.contains("current user") {
            handleWhoAmI(); return
        }
        if full.contains("send message") || full.contains("send a message") ||
           full.contains("text to") || full.contains("text message") ||
           (full.contains("send") && full.contains("to")) ||
           (full.contains("message") && full.contains("to")) {
            if handleSendMessage(full) { return }
        }

        let response = PIVIResponseManager.shared.processUserMessage(full)
        respond(response)
    }

    // MARK: - App Operation Handlers

    @discardableResult
    private func handleOpenChat(_ full: String) -> Bool {
        guard let chatManager = chatManager else {
            respond("Can't open chats right now. Try again.")
            return false
        }
        var target = full
        for prefix in ["open chat with","chat with","open chat","message",
                        "talk to","go to chat with","go to","open"] {
            if target.hasPrefix(prefix) {
                target = String(target.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces); break
            }
        }
        target = target.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        guard !target.isEmpty else { return false }

        let matched = chatManager.chats.first { matchChat($0, target: target) }
        if let chat = matched {
            respond("Opening chat with \(displayName(for: chat)).")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.navigationAction = .openChat(chat) }
            return true
        }
        respond("No chat found for \(target). Try a different name.")
        return false
    }

    private func handleUnreadCount() {
        guard let chatManager = chatManager else { respond("Can't check messages right now."); return }
        let total = chatManager.chats.reduce(0) { $0 + $1.unreadCount }
        if total == 0 { respond("No unread messages. You're caught up.") }
        else { respond("You have \(total) unread message\(total == 1 ? "" : "s").") }
    }

    private func handleChatCount() {
        guard let chatManager = chatManager else { respond("Can't check chats right now."); return }
        let count = chatManager.chats.count
        respond("You have \(count) chat\(count == 1 ? "" : "s") in total.")
    }

    private func handleListChats() {
        guard let chatManager = chatManager else { respond("Can't list chats right now."); return }
        let recent = chatManager.chats.prefix(3)
        if recent.isEmpty { respond("No chats yet."); return }
        respond("Recent chats: \(recent.map { displayName(for: $0) }.joined(separator: ", ")).")
    }

    private func handleWhoAmI() {
        guard let user = authViewModel?.currentUser else {
            respond("Not sure who's logged in right now."); return
        }
        if let username = user.username { respond("You're logged in as @\(username).") }
        else { respond("Logged in with \(user.phoneNumber).") }
    }

    private func handleSendMessage(_ full: String) -> Bool {
        guard let chatManager = chatManager else { respond("Can't send messages right now."); return false }

        var target = ""
        var messageBody = ""
        var workingText = full

        for prefix in ["send message to","send a message to","text message to","text to","message to","send to"] {
            if workingText.hasPrefix(prefix) {
                workingText = String(workingText.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces); break
            }
        }

        var foundSay = false
        for say in ["saying","that says","with message","the message"] {
            if let range = workingText.range(of: say) {
                target = String(workingText[workingText.startIndex..<range.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                messageBody = String(workingText[range.upperBound...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                foundSay = true; break
            }
        }
        if !foundSay { target = workingText.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) }
        guard !target.isEmpty else { return false }

        guard let chat = chatManager.chats.first(where: { matchChat($0, target: target) }) else {
            respond("No chat found for \(target). Try a different name.")
            return false
        }
        let name = displayName(for: chat)
        if !messageBody.isEmpty {
            pendingMessageChat = chat; pendingMessageText = messageBody; awaitingConfirmation = true
            respond("Send \"\(messageBody)\" to \(name)? Say confirm or cancel.")
        } else {
            pendingMessageChat = chat; awaitingConfirmation = false
            respond("What message should I send to \(name)?")
        }
        return true
    }

    private func handleConfirmation(_ full: String) -> Bool {
        guard awaitingConfirmation,
              let chat = pendingMessageChat,
              let messageText = pendingMessageText else { return false }

        let isConfirm = ["confirm","yes","send it","send","yeah","yep","ok","okay","sure"].contains { full.contains($0) }
        let isCancel  = ["cancel","no","stop","nope","don't send","don't"].contains { full.contains($0) }

        if isConfirm {
            awaitingConfirmation = false
            respond("Sending to \(displayName(for: chat)).")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.navigationAction = .sendMessage(to: chat, text: messageText)
            }
            pendingMessageText = nil; pendingMessageChat = nil
            return true
        } else if isCancel {
            awaitingConfirmation = false; pendingMessageText = nil; pendingMessageChat = nil
            respond("Cancelled.")
            return true
        } else {
            respond("Confirm or cancel — send \"\(messageText)\" to \(displayName(for: chat))?")
            return true
        }
    }

    private func handlePendingMessageBody(_ full: String) -> Bool {
        guard let chat = pendingMessageChat, !awaitingConfirmation, pendingMessageText == nil else { return false }
        pendingMessageText = full; awaitingConfirmation = true
        respond("Send \"\(full)\" to \(displayName(for: chat))? Say confirm or cancel.")
        return true
    }

    private func respond(_ text: String) {
        showNotification(text)
        if isSpeakModeActive { speak(text) }
    }

    // MARK: - Public Text Entry Point

    func processTextCommand(_ message: String) -> String? {
        let t = message.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        if t.contains("open") || t.contains("chat with") ||
           t.contains("talk to") || t.contains("go to") {
            if handleOpenChatFromText(t) { return nil }
        }
        if (t.contains("unread") || t.contains("how many") || t.contains("any new")) &&
           (t.contains("message") || t.contains("chat")) { return unreadCountResponse() }
        if t.contains("how many chat") || t.contains("total chat") ||
           t.contains("number of chat") || t.contains("how many contact") { return chatCountResponse() }
        if t.contains("recent chat") || t.contains("show chat") ||
           t.contains("list chat") || t.contains("my chat") { return listChatsResponse() }
        if t.contains("who am i") || t.contains("my account") ||
           t.contains("my username") || t.contains("logged in as") ||
           t.contains("current user") { return whoAmIResponse() }

        if awaitingConfirmation {
            _ = handleConfirmation(t)
            return PIVIResponseManager.shared.chatMessages.last(where: { !$0.isFromUser })?.content
                ?? "Please say confirm or cancel."
        }
        if pendingMessageChat != nil && !awaitingConfirmation && pendingMessageText == nil {
            if handlePendingMessageBody(t) {
                return PIVIResponseManager.shared.chatMessages.last(where: { !$0.isFromUser })?.content
            }
        }
        if t.contains("send message") || t.contains("send a message") ||
           t.contains("text to") || t.contains("text message") ||
           (t.contains("send") && t.contains("to")) ||
           (t.contains("message") && t.contains("to")) {
            if handleSendMessage(t) { return nil }
        }

        return PIVIResponseManager.shared.processUserMessage(message)
    }

    @discardableResult
    private func handleOpenChatFromText(_ full: String) -> Bool {
        guard let chatManager = chatManager else { return false }
        var target = full
        for prefix in ["open chat with","chat with","open chat","message",
                        "talk to","go to chat with","go to","open"] {
            if target.hasPrefix(prefix) {
                target = String(target.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces); break
            }
        }
        target = target.trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        guard !target.isEmpty else { return false }
        if let chat = chatManager.chats.first(where: { matchChat($0, target: target) }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.navigationAction = .openChat(chat) }
            return true
        }
        return false
    }

    // MARK: - Text Response Helpers

    private func unreadCountResponse() -> String {
        guard let cm = chatManager else { return "Can't check messages right now." }
        let total = cm.chats.reduce(0) { $0 + $1.unreadCount }
        if total == 0 { return "No unread messages. All caught up." }
        return "You have \(total) unread message\(total == 1 ? "" : "s")."
    }

    private func chatCountResponse() -> String {
        guard let cm = chatManager else { return "Can't check your chats right now." }
        let count = cm.chats.count
        return "You have \(count) chat\(count == 1 ? "" : "s") in total."
    }

    private func listChatsResponse() -> String {
        guard let cm = chatManager else { return "Can't list chats right now." }
        let recent = cm.chats.prefix(3)
        if recent.isEmpty { return "No chats yet." }
        return "Recent chats: \(recent.map { displayName(for: $0) }.joined(separator: ", "))."
    }

    private func whoAmIResponse() -> String {
        guard let user = authViewModel?.currentUser else { return "Not sure who's logged in." }
        if let username = user.username { return "Logged in as @\(username)." }
        return "Logged in with \(user.phoneNumber)."
    }

    // MARK: - Chat Matching Helpers

    private func matchChat(_ chat: Chat, target: String) -> Bool {
        let nick     = chat.customNickname?.lowercased() ?? ""
        let username = chat.username?.lowercased() ?? ""
        let phone    = chat.phoneNumber.lowercased()
        return nick.contains(target) || username.contains(target) || phone.contains(target) ||
               (target.contains(nick) && !nick.isEmpty) ||
               (target.contains(username) && !username.isEmpty)
    }

    private func displayName(for chat: Chat) -> String {
        chat.customNickname ?? chat.username ?? chat.phoneNumber
    }

    // MARK: - Stop Audio Engine

    private func stopAudioEngine() {
        silenceTimer?.invalidate(); silenceTimer = nil
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio(); recognitionRequest = nil
        recognitionTask?.cancel(); recognitionTask = nil
        DispatchQueue.main.async { self.isListening = false }
        print("Audio engine stopped.")
    }

    func removeEmojis(from text: String) -> String {
        return text.unicodeScalars.filter { scalar in
            if scalar.value <= 0x7F { return true }
            let isNumber = Character(scalar).isNumber
            let isLetter = Character(scalar).isLetter
            let isPunctuation = Character(scalar).isPunctuation
            let isWhitespace = Character(scalar).isWhitespace
            if isNumber || isLetter || isPunctuation || isWhitespace { return true }
            return !(scalar.properties.isEmoji && scalar.properties.isEmojiPresentation)
        }.map { String($0) }.joined()
    }

    // MARK: - Speak

    func speak(_ text: String) {
        guard !text.isEmpty else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isSpeakingNow = true
            self.isListening = false
            self.lastTranscript = text
            self.showNotification(text)
        }

        audioQueue.async { [weak self] in
            guard let self = self else { return }

            DispatchQueue.main.async {
                self.silenceTimer?.invalidate()
                self.silenceTimer = nil
            }

            if self.audioEngine.isRunning { self.audioEngine.stop() }
            self.audioEngine.inputNode.removeTap(onBus: 0)
            self.recognitionRequest?.endAudio()
            self.recognitionRequest = nil
            self.recognitionTask?.cancel()
            self.recognitionTask = nil

            if self.synthesizer.isSpeaking {
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global(qos: .default).async {
                    self.synthesizer.stopSpeaking(at: .immediate)
                    group.leave()
                }
                group.wait()
            }

            do {
                let session = AVAudioSession.sharedInstance()
                try session.setActive(false, options: .notifyOthersOnDeactivation)
                try session.setCategory(
                    .playAndRecord,
                    mode: .spokenAudio,
                    options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers])
                try session.setActive(true, options: .notifyOthersOnDeactivation)
            } catch {
                print("Audio session error: \(error.localizedDescription)")
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self = self else { return }

                var processedText = text
                processedText = processedText.replacingOccurrences(of: "PIVI", with: "Peevi")
                processedText = self.removeEmojis(from: processedText)

                let utterance = AVSpeechUtterance(string: processedText)
                utterance.voice = AVSpeechSynthesisVoice(identifier: "com.apple.voice.enhanced.en-US.Zoe")
                utterance.rate = 0.50
                self.synthesizer.speak(utterance)
                print("Speaking: \(text)")
            }
        }
    }

    // MARK: - AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        print("Speech finished.")
        isSpeakingNow = false; lastProcessedText = ""
        guard !isManuallyStopped, isVoiceModeActive else {
            DispatchQueue.main.async { self.isListening = false }; return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self = self else { return }
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playAndRecord, mode: .measurement,
                                        options: [.defaultToSpeaker, .allowBluetoothHFP])
                try session.setActive(true)
            } catch { print("Session restore error: \(error.localizedDescription)") }
            self.startListening()
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        print("Speech cancelled."); isSpeakingNow = false
        guard !isManuallyStopped, isVoiceModeActive else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.startListening() }
    }

    // MARK: - Notifications

    func showNotification(_ message: String) {
        DispatchQueue.main.async {
            self.currentNotification = VoiceNotification(id: UUID(), message: message, timestamp: Date())
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                if self.currentNotification?.message == message { self.currentNotification = nil }
            }
        }
    }

    func dismissNotification() {
        DispatchQueue.main.async { self.currentNotification = nil }
    }
}

// MARK: - Voice Notification Model

struct VoiceNotification: Identifiable {
    let id: UUID
    let message: String
    let timestamp: Date
}

// MARK: - Voice Notification View

struct VoiceNotificationView: View {
    let notification: VoiceNotification
    let onDismiss: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "mic.fill").foregroundColor(.green).font(.system(size: 14))
            Text(notification.message).font(.subheadline).foregroundColor(.primary).lineLimit(2)
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill").foregroundColor(.gray).font(.system(size: 16))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.systemBackground))
                .shadow(color: Color.black.opacity(0.1), radius: 5, x: 0, y: 2)
        )
        .padding(.horizontal).padding(.top, 8)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - PIVI Voice Bridge

struct PIVIVoiceBridgeModifier: ViewModifier {
    @ObservedObject var chatManager: ChatManager
    @ObservedObject var authViewModel: AuthViewModel
    @Binding var selectedTab: Int
    var onOpenChat: (Chat) -> Void

    func body(content: Content) -> some View {
        content
            .onAppear {
                VoiceAssistantManager.shared.chatManager   = chatManager
                VoiceAssistantManager.shared.authViewModel = authViewModel
            }
            .onChange(of: VoiceAssistantManager.shared.navigationAction) { _, action in
                guard let action = action else { return }
                switch action {
                case .openChat(let chat):
                    selectedTab = 0; onOpenChat(chat)
                case .sendMessage(let chat, let text):
                    selectedTab = 0; onOpenChat(chat)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        NotificationCenter.default.post(
                            name: NSNotification.Name("PIVISendMessage"),
                            object: nil,
                            userInfo: ["text": text, "chatId": chat.id]
                        )
                    }
                case .openSettings: selectedTab = 4
                case .openCalls:    selectedTab = 3
                case .openUpdates:  selectedTab = 1
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    VoiceAssistantManager.shared.navigationAction = nil
                }
            }
    }
}

extension View {
    func piviVoiceBridge(
        chatManager: ChatManager,
        authViewModel: AuthViewModel,
        selectedTab: Binding<Int>,
        onOpenChat: @escaping (Chat) -> Void
    ) -> some View {
        modifier(PIVIVoiceBridgeModifier(
            chatManager:   chatManager,
            authViewModel: authViewModel,
            selectedTab:   selectedTab,
            onOpenChat:    onOpenChat
        ))
    }
}
