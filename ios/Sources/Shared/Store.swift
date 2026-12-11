import Foundation
import Security

// MARK: - Device identity

enum DeviceIdentity {
    private static let storeKey = "jnx.device.id"

    static var id: String {
        if let saved = UserDefaults.standard.string(forKey: storeKey), !saved.isEmpty {
            return saved
        }
        let generated = UUID().uuidString
        UserDefaults.standard.set(generated, forKey: storeKey)
        return generated
    }

    static var name: String {
        let n = UserDefaults.standard.string(forKey: "jnx.device.name") ?? ""
        return n.isEmpty ? "iPhone" : n
    }

    static func saveName(_ name: String) {
        UserDefaults.standard.set(name, forKey: "jnx.device.name")
    }
}

// MARK: - Keychain

enum Keychain {
    private static let service = "com.jnx.sb4"

    static func set(_ value: String, for key: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func remove(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Session

@MainActor
final class SessionStore: ObservableObject {
    @Published var license: LicenseRecord?
    @Published var token: String?
    @Published var busy = false
    @Published var message: String = ""
    @Published var lastSync: Date?

    private let tokenKey = "license.token"
    private let licenseKey = "license.record"
    private let syncKey = "license.lastSync"

    var isActive: Bool { license?.isActive ?? false }

    init() { restore() }

    private func restore() {
        token = Keychain.get(tokenKey)
        if let raw = UserDefaults.standard.data(forKey: licenseKey),
           let rec = try? JSONDecoder().decode(LicenseRecord.self, from: raw) {
            license = rec
        }
        let ts = UserDefaults.standard.double(forKey: syncKey)
        lastSync = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

    private func persist() {
        if let token { Keychain.set(token, for: tokenKey) } else { Keychain.remove(tokenKey) }
        if let license, let data = try? JSONEncoder().encode(license) {
            UserDefaults.standard.set(data, forKey: licenseKey)
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: syncKey)
    }

    /// Offline grace: keep the app usable for a while if the server can't be reached.
    var offlineGraceValid: Bool {
        guard let last = lastSync, let lic = license, lic.isActive else { return false }
        return Date().timeIntervalSince(last) < AppConfig.offlineGraceHours * 3600
    }

    func activate(key: String) async {
        busy = true
        message = ""
        do {
            let auth = try await API.shared.activate(
                key: key,
                deviceId: DeviceIdentity.id,
                deviceName: DeviceIdentity.name
            )
            token = auth.token
            license = auth.record
            persist()

            // Bind this device (ignore "already bound" style errors).
            if let licId = license?.id {
                _ = try? await API.shared.bindDevice(
                    token: auth.token,
                    licenseId: licId,
                    deviceId: DeviceIdentity.id,
                    deviceName: DeviceIdentity.name,
                    appVersion: AppConfig.appVersion
                )
            }
            message = "License activated"
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "Activation failed"
        }
        busy = false
    }

    func refresh() async {
        guard let token else { return }
        busy = true
        do {
            let auth = try await API.shared.refresh(token: token)
            self.token = auth.token
            license = auth.record
            persist()
            message = "License verified"
        } catch {
            message = offlineGraceValid ? "Offline — using cached license" : "License check failed"
        }
        busy = false
    }

    func signOut() {
        token = nil
        license = nil
        Keychain.remove(tokenKey)
        UserDefaults.standard.removeObject(forKey: licenseKey)
        UserDefaults.standard.removeObject(forKey: syncKey)
        lastSync = nil
    }
}

// MARK: - Log

@MainActor
final class LogStore: ObservableObject {
    @Published var lines: [String] = []
    private let limit = 300

    func add(_ line: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        lines.append("[\(f.string(from: Date()))] \(line)")
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }

    func clear() { lines.removeAll() }
}
