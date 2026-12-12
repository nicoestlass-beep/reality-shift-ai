import Foundation
import Observation
import Security

/// User preferences (UserDefaults) + the backend access code (Keychain). No provider secret is
/// ever stored in the app: the backend mints short-lived tokens.
@MainActor @Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    var backendURL: String { didSet { defaults.set(backendURL, forKey: "backendURL") } }
    var generativeModel: String { didSet { defaults.set(generativeModel, forKey: "generativeModel") } }
    var showPerformanceHUD: Bool { didSet { defaults.set(showPerformanceHUD, forKey: "showHUD") } }
    var maskSmoothing: Double { didSet { defaults.set(maskSmoothing, forKey: "maskSmoothing") } }
    var useOnDeviceLLM: Bool { didSet { defaults.set(useOnDeviceLLM, forKey: "useOnDeviceLLM") } }
    var hasAcknowledgedCloudNotice: Bool { didSet { defaults.set(hasAcknowledgedCloudNotice, forKey: "cloudNoticeOK") } }

    var accessCode: String {
        get { Keychain.read("rsai.accessCode") ?? "" }
        set { Keychain.write("rsai.accessCode", newValue) }
    }

    init() {
        backendURL = defaults.string(forKey: "backendURL") ?? ""
        generativeModel = defaults.string(forKey: "generativeModel") ?? "lucy-2.5"
        showPerformanceHUD = defaults.object(forKey: "showHUD") as? Bool ?? true
        maskSmoothing = defaults.object(forKey: "maskSmoothing") as? Double ?? 0.45
        useOnDeviceLLM = defaults.object(forKey: "useOnDeviceLLM") as? Bool ?? true
        hasAcknowledgedCloudNotice = defaults.bool(forKey: "cloudNoticeOK")
    }

    var isBackendConfigured: Bool {
        guard let u = URL(string: backendURL), u.scheme == "https" || u.host == "localhost" else { return false }
        return !accessCode.isEmpty
    }

    /// "Supprimer mes données": gallery, session history, settings, keychain.
    func deleteAllData() {
        Gallery.deleteAll()
        SessionStore.delete()
        for key in ["backendURL", "generativeModel", "showHUD", "maskSmoothing", "useOnDeviceLLM", "cloudNoticeOK"] {
            defaults.removeObject(forKey: key)
        }
        Keychain.delete("rsai.accessCode")
        backendURL = ""; generativeModel = "lucy-2.5"; hasAcknowledgedCloudNotice = false
    }
}

enum Keychain {
    static func write(_ key: String, _ value: String) {
        delete(key)
        guard !value.isEmpty else { return }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecValueData as String: Data(value.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
    }
    static func read(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func delete(_ key: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key] as CFDictionary)
    }
}
