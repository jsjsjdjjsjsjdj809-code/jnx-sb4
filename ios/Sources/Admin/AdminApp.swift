import SwiftUI

@main
struct JNXSb4AdminApp: App {
    @StateObject private var store = AdminStore()
    var body: some Scene {
        WindowGroup {
            AdminRootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}

// MARK: - Store

@MainActor
final class AdminStore: ObservableObject {
    @Published var token: String?
    @Published var email = "admin@jnx.local"
    @Published var password = ""
    @Published var licenses: [LicenseRecord] = []
    @Published var devices: [DeviceRecord] = []
    @Published var catalogs: [CatalogRecord] = []
    @Published var busy = false
    @Published var error = ""
    @Published var generated: [String] = []

    var isLoggedIn: Bool { token != nil }

    func login() async {
        busy = true
        error = ""
        do {
            let auth = try await API.shared.adminLogin(email: email, password: password)
            guard (auth.record.plan ?? "") == "admin" else {
                error = "This account is not an admin"
                busy = false
                return
            }
            token = auth.token
            await refreshAll()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Login failed"
        }
        busy = false
    }

    func logout() {
        token = nil
        licenses = []
        devices = []
        catalogs = []
        password = ""
    }

    func refreshAll() async {
        guard let token else { return }
        licenses = (try? await API.shared.licenses(token: token)) ?? []
        devices = (try? await API.shared.allDevices(token: token)) ?? []
        catalogs = (try? await API.shared.catalogs(token: token)) ?? []
    }

    func createKeys(count: Int, days: Int, devices: Int, plan: String, note: String) async {
        guard let token else { return }
        busy = true
        error = ""
        let batch = "A" + String(Int(Date().timeIntervalSince1970), radix: 36).uppercased()
        var made: [String] = []
        for _ in 0..<count {
            let key = KeyGenerator.make()
            do {
                _ = try await API.shared.createLicense(token: token,
                                                       key: key,
                                                       plan: plan,
                                                       days: days,
                                                       devices: devices,
                                                       note: note,
                                                       batch: batch)
                made.append(key)
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? "Create failed"
            }
        }
        generated = made
        await refreshAll()
        busy = false
    }

    func setStatus(_ record: LicenseRecord, to status: String) async {
        guard let token else { return }
        do {
            try await API.shared.patchLicense(token: token, id: record.id, fields: ["status": status])
            await refreshAll()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Update failed"
        }
    }

    func extend(_ record: LicenseRecord, days: Int) async {
        guard let token else { return }
        let base = max(Date(), LicenseDate.parse(record.expires_at) ?? Date())
        let next = Calendar.current.date(byAdding: .day, value: days, to: base) ?? base
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS'Z'"
        f.timeZone = TimeZone(identifier: "UTC")
        f.locale = Locale(identifier: "en_US_POSIX")
        do {
            try await API.shared.patchLicense(token: token, id: record.id, fields: [
                "expires_at": f.string(from: next),
                "status": "active"
            ])
            await refreshAll()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Update failed"
        }
    }

    func delete(_ record: LicenseRecord) async {
        guard let token else { return }
        do {
            try await API.shared.deleteLicense(token: token, id: record.id)
            await refreshAll()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Delete failed"
        }
    }

    func unbind(_ device: DeviceRecord) async {
        guard let token else { return }
        do {
            try await API.shared.deleteDevice(token: token, recordId: device.id)
            await refreshAll()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Unbind failed"
        }
    }

    func publish(game: String, build: String, notes: String, rules: String) async {
        guard let token else { return }
        busy = true
        do {
            try await API.shared.publishCatalog(token: token, game: game, build: build, notes: notes, rulesJSON: rules)
            await refreshAll()
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Publish failed"
        }
        busy = false
    }
}

enum KeyGenerator {
    static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static func block(_ n: Int) -> String {
        var out = ""
        for _ in 0..<n {
            let idx = Int.random(in: 0..<alphabet.count)
            out.append(alphabet[idx])
        }
        return out
    }

    static func make(prefix: String = "JNX") -> String {
        "\(prefix)-\(block(4))-\(block(4))-\(block(4))-\(block(4))"
    }
}

// MARK: - Root

struct AdminRootView: View {
    @EnvironmentObject var store: AdminStore

    var body: some View {
        ZStack {
            JNXBackground()
            if store.isLoggedIn {
                AdminHomeView()
            } else {
                AdminLoginView()
            }
        }
    }
}

struct AdminLoginView: View {
    @EnvironmentObject var store: AdminStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("JNX Admin")
                        .font(.system(size: 32, weight: .heavy))
                        .foregroundColor(JNXTheme.text)
                    Text("Keygen · devices · catalog")
                        .font(.system(size: 13))
                        .foregroundColor(JNXTheme.dim)
                }
                .padding(.top, 46)

                JNXCard {
                    VStack(alignment: .leading, spacing: 14) {
                        JNXField(label: "Admin email", placeholder: "admin@jnx.local", text: $store.email, keyboard: .emailAddress)
                        JNXField(label: "Password", placeholder: "••••••••", text: $store.password, secure: true)
                        JNXButton(title: store.busy ? "Signing in…" : "Sign in", enabled: !store.busy) {
                            Task { await store.login() }
                        }
                        if !store.error.isEmpty {
                            Text(store.error)
                                .font(.system(size: 12))
                                .foregroundColor(JNXTheme.warn)
                        }
                    }
                }

                JNXCard {
                    Text("Admin accounts are license records with plan = admin. Only they can read or write keys.")
                        .font(.system(size: 12))
                        .foregroundColor(JNXTheme.dim)
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 40)
        }
    }
}

// MARK: - Home

struct AdminHomeView: View {
    @EnvironmentObject var store: AdminStore
    @State private var tab = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text("Keys").tag(0)
                    Text("Create").tag(1)
                    Text("Devices").tag(2)
                    Text("Catalog").tag(3)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch tab {
                        case 0: KeysView()
                        case 1: CreateKeysView()
                        case 2: DevicesView()
                        default: CatalogAdminView()
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 40)
                }
            }
            .navigationTitle("JNX Admin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sign out") { store.logout() }
                        .foregroundColor(JNXTheme.warn)
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .task { await store.refreshAll() }
        }
        .tint(JNXTheme.accent)
    }
}

struct KeysView: View {
    @EnvironmentObject var store: AdminStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(store.licenses.count) keys")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(JNXTheme.dim)
                Spacer()
                Button("Reload") { Task { await store.refreshAll() } }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(JNXTheme.accent)
            }

            if !store.error.isEmpty {
                Text(store.error).font(.system(size: 12)).foregroundColor(JNXTheme.warn)
            }

            ForEach(store.licenses) { rec in
                JNXCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(rec.keyText)
                                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                                .foregroundColor(JNXTheme.text)
                            Spacer()
                            JNXPill(text: rec.isActive ? "active" : (rec.status ?? "off"),
                                    color: rec.isActive ? JNXTheme.accent : JNXTheme.warn)
                        }
                        Text("\(rec.plan ?? "basic") · \(rec.device_count ?? 0)/\(rec.max_devices ?? 1) devices · exp \(rec.expiryText)")
                            .font(.system(size: 11))
                            .foregroundColor(JNXTheme.dim)
                        HStack(spacing: 8) {
                            Button(rec.status == "revoked" ? "Restore" : "Revoke") {
                                Task { await store.setStatus(rec, to: rec.status == "revoked" ? "active" : "revoked") }
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(JNXTheme.text)

                            Button("+30d") {
                                Task { await store.extend(rec, days: 30) }
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(JNXTheme.accent)

                            Spacer()

                            Button("Copy") {
                                UIPasteboard.general.string = rec.keyText
                            }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(JNXTheme.dim)
                        }
                    }
                }
            }
        }
    }
}

struct CreateKeysView: View {
    @EnvironmentObject var store: AdminStore
    @State private var count = 1.0
    @State private var days = 30.0
    @State private var devices = 1.0
    @State private var plan = "pro"
    @State private var note = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            JNXCard {
                VStack(alignment: .leading, spacing: 12) {
                    stepper("How many", value: $count, range: 1...50)
                    stepper("Days", value: $days, range: 1...365)
                    stepper("Devices", value: $devices, range: 1...20)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("PLAN")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.8)
                            .foregroundColor(JNXTheme.dim)
                        Picker("Plan", selection: $plan) {
                            Text("basic").tag("basic")
                            Text("pro").tag("pro")
                            Text("lifetime").tag("lifetime")
                        }
                        .pickerStyle(.segmented)
                    }

                    JNXField(label: "Note", placeholder: "customer / reseller", text: $note)

                    JNXButton(title: store.busy ? "Generating…" : "Generate keys", enabled: !store.busy) {
                        Task {
                            await store.createKeys(count: Int(count), days: Int(days),
                                                   devices: Int(devices), plan: plan, note: note)
                        }
                    }
                }
            }

            if !store.generated.isEmpty {
                JNXCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("GENERATED")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundColor(JNXTheme.dim)
                        ForEach(store.generated, id: \.self) { key in
                            Text(key)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundColor(JNXTheme.text)
                        }
                        JNXButton(title: "Copy all", style: .ghost) {
                            UIPasteboard.general.string = store.generated.joined(separator: "\n")
                        }
                    }
                }
            }
        }
    }

    private func stepper(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(JNXTheme.dim)
            Stepper(value: value, in: range, step: 1) {
                Text("\(Int(value.wrappedValue))")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(JNXTheme.text)
            }
        }
    }
}

struct DevicesView: View {
    @EnvironmentObject var store: AdminStore

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(store.devices.count) bound devices")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(JNXTheme.dim)

            ForEach(store.devices) { device in
                JNXCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(device.device_name ?? "iPhone")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(JNXTheme.text)
                            Spacer()
                            JNXPill(text: device.status ?? "active")
                        }
                        Text(String((device.device_id ?? "").prefix(22)) + "…")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(JNXTheme.dim)
                        Button("Unbind") {
                            Task { await store.unbind(device) }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(JNXTheme.warn)
                    }
                }
            }
        }
    }
}

struct CatalogAdminView: View {
    @EnvironmentObject var store: AdminStore
    @State private var game = "freefire"
    @State private var build = ""
    @State private var notes = ""
    @State private var rules = """
    [
      {
        "id": "esp.v1",
        "name": "ESP Box",
        "type": "filePatch",
        "match": { "kind": "file", "path": "**/*.json" },
        "patches": [{ "pattern": "41 42 ?? 44", "replace": "41 42 00 44" }],
        "risk": "low"
      }
    ]
    """

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            JNXCard {
                VStack(alignment: .leading, spacing: 10) {
                    JNXField(label: "Game", placeholder: "freefire", text: $game)
                    JNXField(label: "Game build", placeholder: "1.104.1", text: $build)
                    JNXField(label: "Notes", placeholder: "what changed", text: $notes)

                    Text("RULES (JSON)")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(JNXTheme.dim)
                    TextEditor(text: $rules)
                        .font(.system(size: 11, design: .monospaced))
                        .frame(height: 190)
                        .padding(6)
                        .background(JNXTheme.cardAlt)
                        .foregroundColor(JNXTheme.text)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                    JNXButton(title: store.busy ? "Publishing…" : "Publish catalog") {
                        Task { await store.publish(game: game, build: build, notes: notes, rules: rules) }
                    }
                    if !store.error.isEmpty {
                        Text(store.error).font(.system(size: 12)).foregroundColor(JNXTheme.warn)
                    }
                }
            }

            Text("PUBLISHED VERSIONS")
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.8)
                .foregroundColor(JNXTheme.dim)

            ForEach(store.catalogs) { cat in
                JNXCard(padding: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("v\(cat.version ?? 0) · \(cat.game_build ?? "—")")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(JNXTheme.text)
                            Spacer()
                            JNXPill(text: cat.status ?? "draft",
                                    color: (cat.status ?? "") == "published" ? JNXTheme.accent : JNXTheme.dim)
                        }
                        Text("\((cat.rules ?? []).count) rule(s)")
                            .font(.system(size: 11))
                            .foregroundColor(JNXTheme.dim)
                    }
                }
            }
        }
    }
}
