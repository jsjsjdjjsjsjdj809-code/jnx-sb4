import Foundation

// MARK: - App configuration

enum AppConfig {
    /// License + catalog backend (same deployment, api prefix only).
    static let apiBase = "https://jnx-sb4-api.web.zaka.live"

    /// Keys authenticate as `<KEY>@jnx.local`, password = the key itself.
    static let licenseEmailSuffix = "@jnx.local"

    static let appName = "jnx Sb4"
    static let appVersion = "0.1.0"

    /// Offline tolerance: the app keeps working this long without reaching the server.
    static let offlineGraceHours: Double = 72

    /// Game bundle identifiers we look for on disk.
    static let gameBundles = [
        "com.dts.freefireth",
        "com.dts.freefiremax",
        "com.garena.game.kgvn",
        "com.dts.freefire"
    ]
}

// MARK: - API models

struct LicenseRecord: Codable, Identifiable {
    let id: String
    var email: String?
    var plan: String?
    var max_devices: Int?
    var expires_at: String?
    var status: String?
    var note: String?
    var batch: String?
    var device_count: Int?
    var last_seen: String?

    var keyText: String {
        (email ?? "").replacingOccurrences(of: AppConfig.licenseEmailSuffix, with: "")
    }

    var isActive: Bool {
        guard (status ?? "active") == "active" else { return false }
        if let exp = LicenseDate.parse(expires_at) {
            return exp > Date()
        }
        return true
    }

    var expiryText: String {
        guard let d = LicenseDate.parse(expires_at) else { return "never" }
        return LicenseDate.dayFormatter.string(from: d)
    }
}

struct RuleMatch: Codable {
    var kind: String?
    var path: String?
    var bytes: String?
}

struct RulePatch: Codable {
    var pattern: String?
    var replace: String?
    var value: String?
}

struct ModRule: Codable, Identifiable {
    let id: String
    var name: String?
    var type: String?
    var match: RuleMatch?
    var patches: [RulePatch]?
    var notes: String?
    var risk: String?

    var displayName: String { name ?? id }
    var kind: String { type ?? "filePatch" }
}

struct CatalogRecord: Codable, Identifiable {
    let id: String
    var game: String?
    var game_build: String?
    var version: Int?
    var rules: [ModRule]?
    var status: String?
    var notes: String?
    var updated: String?
}

struct DeviceRecord: Codable, Identifiable {
    let id: String
    var device_id: String?
    var device_name: String?
    var platform: String?
    var app_version: String?
    var status: String?
    var last_seen: String?
    var license: String?
}

struct PBAuth: Decodable {
    let token: String
    let record: LicenseRecord
}

struct PBList<T: Decodable>: Decodable {
    let items: [T]
    let totalItems: Int?
}

// MARK: - Dates

enum LicenseDate {
    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    private static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoPlain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func parse(_ raw: String?) -> Date? {
        guard var s = raw, !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: " ", with: "T")
        if !s.hasSuffix("Z") && !s.contains("+") { s += "Z" }
        return iso.date(from: s) ?? isoPlain.date(from: s)
    }
}

// MARK: - Errors

enum JNXError: LocalizedError {
    case message(String)
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .http(let code, let m): return m.isEmpty ? "Server error \(code)" : m
        }
    }
}
