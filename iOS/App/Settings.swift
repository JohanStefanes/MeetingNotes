import Foundation
import MeetingCore
import Security

/// Everything the user can choose. Plain UserDefaults keys, shared by @AppStorage in the views.
enum Prefs {
    private static var d: UserDefaults { .standard }
    static var myName: String { d.string(forKey: "meName")?.trimmingCharacters(in: .whitespaces).nonEmpty ?? "Me" }
    static var language: String { d.string(forKey: "language") ?? "de" }
    static var output: OutputLanguage { d.string(forKey: "output").flatMap(OutputLanguage.init) ?? .meeting }
    static var model: String { d.string(forKey: "claudeModel") ?? "" }
    static var autoSummary: Bool { d.bool(forKey: "autoSummary") }
    static var calendar: Bool { d.bool(forKey: "calendar") }
    static var icloud: Bool { d.object(forKey: "icloud") as? Bool ?? true }
    static var buttons: [Recipe] { Recipe.parseButtons(d.string(forKey: "customButtons") ?? "") }

    static var voice: [Float]? {
        get { try? JSONDecoder().decode([Float].self, from: Data(contentsOf: voiceFile)) }
        set {
            if let newValue { try? JSONEncoder().encode(newValue).write(to: voiceFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
            else { try? FileManager.default.removeItem(at: voiceFile) }
        }
    }
    private static var voiceFile: URL { Library.support.appending(path: "voice.json") }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// The Claude API key, only on this device.
enum Keychain {
    private static let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.johankoller.MeetingNotes.mobile", kSecAttrAccount: "claude"]

    static var claudeKey: String {
        get {
            var out: CFTypeRef?
            let q = query.merging([kSecReturnData: true]) { $1 }
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return "" }
            return String(decoding: d, as: UTF8.self)
        }
        set {
            SecItemDelete(query as CFDictionary)
            guard !newValue.isEmpty else { return }
            SecItemAdd(query.merging([kSecValueData: Data(newValue.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
        }
    }
}
