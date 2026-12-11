import Foundation

final class API {
    static let shared = API()

    private let base = URL(string: AppConfig.apiBase)!
    private let decoder = JSONDecoder()

    // MARK: - Transport

    private func send<T: Decodable>(_ path: String,
                                    method: String = "GET",
                                    token: String? = nil,
                                    body: [String: Any]? = nil) async throws -> T {
        guard let url = URL(string: path, relativeTo: base) else {
            throw JNXError.message("Bad request path")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }

        let (data, response) = try await self.sessionData(req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = Self.serverMessage(data)
            throw JNXError.http(code, msg)
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw JNXError.message("Unexpected server response")
        }
    }

    private func sendVoid(_ path: String, method: String, token: String? = nil, body: [String: Any]? = nil) async throws {
        guard let url = URL(string: path, relativeTo: base) else {
            throw JNXError.message("Bad request path")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            req.setValue(token, forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }
        let (data, response) = try await sessionData(req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            throw JNXError.http(code, Self.serverMessage(data))
        }
    }

    private func sessionData(_ req: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await URLSession.shared.data(for: req)
        } catch {
            throw JNXError.message("Network unreachable")
        }
    }

    private static func serverMessage(_ data: Data) -> String {
        guard
            let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return "" }
        if let m = obj["message"] as? String { return m }
        if let d = obj["data"] as? [String: Any], let m = d["message"] as? String { return m }
        return ""
    }

    // MARK: - License (user)

    /// Activates a key: logs in as `<KEY>@jnx.local` with the key as password.
    func activate(key: String, deviceId: String, deviceName: String) async throws -> PBAuth {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let auth: PBAuth = try await send(
            "/api/collections/licenses/auth-with-password",
            method: "POST",
            body: [
                "identity": clean + AppConfig.licenseEmailSuffix,
                "password": clean
            ]
        )
        guard auth.record.isActive else {
            throw JNXError.message(auth.record.status == "revoked" ? "Key revoked" : "Key expired")
        }
        return auth
    }

    func refresh(token: String) async throws -> PBAuth {
        try await send("/api/collections/licenses/auth-refresh", method: "POST", token: token)
    }

    func bindDevice(token: String,
                    licenseId: String,
                    deviceId: String,
                    deviceName: String,
                    appVersion: String) async throws -> DeviceRecord {
        let now = ISO8601DateFormatter().string(from: Date())
        do {
            return try await send("/api/collections/jnx_devices/records", method: "POST", token: token, body: [
                "license": licenseId,
                "device_id": deviceId,
                "device_name": deviceName,
                "platform": "iOS",
                "app_version": appVersion,
                "status": "active",
                "first_seen": now,
                "last_seen": now
            ])
        } catch {
            throw error
        }
    }

    func touchDevice(token: String, recordId: String, appVersion: String) async throws {
        let now = ISO8601DateFormatter().string(from: Date())
        let _: DeviceRecord = try await send("/api/collections/jnx_devices/records/\(recordId)",
                                             method: "PATCH",
                                             token: token,
                                             body: ["last_seen": now, "app_version": appVersion])
    }

    func devices(token: String, licenseId: String) async throws -> [DeviceRecord] {
        let escaped = licenseId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? licenseId
        let filter = "license=\"\(escaped)\""
        let encoded = filter.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? filter
        let list: PBList<DeviceRecord> = try await send(
            "/api/collections/jnx_devices/records?perPage=50&sort=-last_seen&filter=\(encoded)",
            token: token
        )
        return list.items
    }

    func deleteDevice(token: String, recordId: String) async throws {
        try await sendVoid("/api/collections/jnx_devices/records/\(recordId)", method: "DELETE", token: token)
    }

    // MARK: - Catalog (user)

    func catalog(token: String, game: String = "freefire") async throws -> CatalogRecord? {
        let filter = "game=\"\(game)\" && status=\"published\""
        let encoded = filter.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? filter
        let list: PBList<CatalogRecord> = try await send(
            "/api/collections/jnx_catalog/records?perPage=1&sort=-version&filter=\(encoded)",
            token: token
        )
        return list.items.first
    }

    // MARK: - Admin

    func adminLogin(email: String, password: String) async throws -> PBAuth {
        try await send("/api/collections/licenses/auth-with-password",
                       method: "POST",
                       body: ["identity": email, "password": password])
    }

    func licenses(token: String, search: String = "") async throws -> [LicenseRecord] {
        var path = "/api/collections/licenses/records?perPage=100&sort=-created"
        let q = search.trimmingCharacters(in: .whitespaces).uppercased()
        if !q.isEmpty {
            let filter = "email ~ \"\(q)\""
            if let encoded = filter.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
                path += "&filter=\(encoded)"
            }
        }
        let list: PBList<LicenseRecord> = try await send(path, token: token)
        return list.items.filter { ($0.plan ?? "") != "admin" }
    }

    func createLicense(token: String,
                       key: String,
                       plan: String,
                       days: Int,
                       devices: Int,
                       note: String,
                       batch: String) async throws -> LicenseRecord {
        let expires: String
        if plan == "lifetime" {
            expires = "2099-12-31 00:00:00.000Z"
        } else {
            let d = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS'Z'"
            f.timeZone = TimeZone(identifier: "UTC")
            f.locale = Locale(identifier: "en_US_POSIX")
            expires = f.string(from: d)
        }
        let email = key + AppConfig.licenseEmailSuffix
        return try await send("/api/collections/licenses/records", method: "POST", token: token, body: [
            "email": email,
            "password": key,
            "passwordConfirm": key,
            "plan": plan,
            "status": "active",
            "max_devices": devices,
            "device_count": 0,
            "expires_at": expires,
            "note": note,
            "batch": batch
        ])
    }

    func patchLicense(token: String, id: String, fields: [String: Any]) async throws {
        let _: LicenseRecord = try await send("/api/collections/licenses/records/\(id)",
                                              method: "PATCH", token: token, body: fields)
    }

    func deleteLicense(token: String, id: String) async throws {
        try await sendVoid("/api/collections/licenses/records/\(id)", method: "DELETE", token: token)
    }

    func allDevices(token: String) async throws -> [DeviceRecord] {
        let list: PBList<DeviceRecord> = try await send(
            "/api/collections/jnx_devices/records?perPage=100&sort=-last_seen", token: token)
        return list.items
    }

    func catalogs(token: String) async throws -> [CatalogRecord] {
        let list: PBList<CatalogRecord> = try await send(
            "/api/collections/jnx_catalog/records?perPage=30&sort=-version", token: token)
        return list.items
    }

    func publishCatalog(token: String, game: String, build: String, notes: String, rulesJSON: String) async throws {
        guard let data = rulesJSON.data(using: .utf8),
              let rules = try? JSONSerialization.jsonObject(with: data) else {
            throw JNXError.message("Rules must be valid JSON")
        }
        let existing = try await catalogs(token: token)
        let nextVersion = (existing.first?.version ?? 0) + 1
        if let current = existing.first {
            try await patchCatalogStatus(token: token, id: current.id, status: "archived")
        }
        let _: CatalogRecord = try await send("/api/collections/jnx_catalog/records",
                                              method: "POST", token: token, body: [
                                                "game": game,
                                                "game_build": build,
                                                "notes": notes,
                                                "version": nextVersion,
                                                "rules": rules,
                                                "status": "published"
                                              ])
    }

    func patchCatalogStatus(token: String, id: String, status: String) async throws {
        let _: CatalogRecord = try await send("/api/collections/jnx_catalog/records/\(id)",
                                              method: "PATCH", token: token, body: ["status": status])
    }
}

struct EmptyResponse: Decodable {}
