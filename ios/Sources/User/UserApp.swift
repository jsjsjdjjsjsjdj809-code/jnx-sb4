import SwiftUI

@main
struct JNXSb4App: App {
    @StateObject private var session = SessionStore()
    @StateObject private var logs = LogStore()

    var body: some Scene {
        WindowGroup {
            UserRootView()
                .environmentObject(session)
                .environmentObject(logs)
                .preferredColorScheme(.dark)
        }
    }
}

// MARK: - Root

struct UserRootView: View {
    @EnvironmentObject var session: SessionStore

    var body: some View {
        ZStack {
            JNXBackground()
            if session.isActive || session.offlineGraceValid {
                HomeView()
            } else {
                ActivationView()
            }
        }
    }
}

// MARK: - Activation

struct ActivationView: View {
    @EnvironmentObject var session: SessionStore
    @State private var key = ""
    @State private var showHelp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(AppConfig.appName)
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundColor(JNXTheme.text)
                    Text("Enter your license key to unlock the panel")
                        .font(.system(size: 13))
                        .foregroundColor(JNXTheme.dim)
                }
                .padding(.top, 30)

                JNXCard {
                    VStack(alignment: .leading, spacing: 14) {
                        JNXField(label: "License key", placeholder: "JNX-XXXX-XXXX-XXXX-XXXX", text: $key)

                        JNXButton(title: session.busy ? "Checking…" : "Activate", enabled: !session.busy && key.count > 5) {
                            Task { await session.activate(key: key) }
                        }

                        if !session.message.isEmpty {
                            Text(session.message)
                                .font(.system(size: 12))
                                .foregroundColor(session.message.contains("activated") ? JNXTheme.accent : JNXTheme.warn)
                        }
                    }
                }

                JNXCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("DEVICE")
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.8)
                            .foregroundColor(JNXTheme.dim)
                        Text(DeviceIdentity.id)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(JNXTheme.text)
                            .lineLimit(2)
                        Text("The key is locked to this device. Ask the seller to unbind it if you change phones.")
                            .font(.system(size: 11))
                            .foregroundColor(JNXTheme.dim)
                    }
                }

                JNXButton(title: "Paste key from clipboard", style: .ghost) {
                    if let clip = UIPasteboard.general.string {
                        key = clip.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 40)
        }
    }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var session: SessionStore
    @EnvironmentObject var logs: LogStore
    @StateObject private var catalogStore = CatalogStore()
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    licenseCard
                    containerCard
                    catalogSection
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 40)
            }
            .background(Color.clear)
            .navigationTitle(AppConfig.appName)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                            .foregroundColor(JNXTheme.text)
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView().environmentObject(session).environmentObject(logs)
            }
            .task { await catalogStore.load(token: session.token) }
        }
        .tint(JNXTheme.accent)
    }

    private var licenseCard: some View {
        JNXCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("LICENSE")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(JNXTheme.dim)
                    Spacer()
                    JNXPill(text: session.license?.plan ?? "basic")
                }
                Text(session.license?.keyText ?? "—")
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundColor(JNXTheme.text)
                HStack(spacing: 16) {
                    stat("Expires", session.license?.expiryText ?? "—")
                    stat("Devices", "\(session.license?.device_count ?? 1)/\(session.license?.max_devices ?? 1)")
                    stat("Catalog", catalogStore.catalog.map { "v\($0.version ?? 0)" } ?? "—")
                }
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.7)
                .foregroundColor(JNXTheme.dim)
            Text(value)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(JNXTheme.text)
        }
    }

    private var containerCard: some View {
        JNXCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("GAME DATA")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.8)
                        .foregroundColor(JNXTheme.dim)
                    Spacer()
                    JNXPill(text: containerInfo.mode.rawValue,
                            color: containerInfo.isAvailable ? JNXTheme.accent : JNXTheme.amber)
                }
                if let bundle = containerInfo.bundleId {
                    Text(bundle)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(JNXTheme.text)
                } else {
                    Text("Open Files → On My iPhone → \(AppConfig.appName) → GameData and drop the game files there. That folder is the one the engine patches.")
                        .font(.system(size: 12))
                        .foregroundColor(JNXTheme.dim)
                }
            }
        }
    }

    private var containerInfo: GameContainer { GameContainer.detect() }

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("MOD CATALOG")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(JNXTheme.dim)
                Spacer()
                if catalogStore.loading {
                    ProgressView().tint(JNXTheme.accent)
                } else {
                    Button("Reload") {
                        Task { await catalogStore.load(token: session.token) }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(JNXTheme.accent)
                }
            }

            if let error = catalogStore.error {
                JNXCard {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundColor(JNXTheme.warn)
                }
            }

            let rules = catalogStore.catalog?.rules ?? []
            if rules.isEmpty && !catalogStore.loading {
                JNXCard {
                    Text("No rules published yet. The seller pushes new rules from the admin app — they appear here on reload.")
                        .font(.system(size: 12))
                        .foregroundColor(JNXTheme.dim)
                }
            } else {
                ForEach(rules) { rule in
                    NavigationLink {
                        ModDetailView(rule: rule).environmentObject(logs)
                    } label: {
                        ruleRow(rule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func ruleRow(_ rule: ModRule) -> some View {
        JNXCard(padding: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(rule.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(JNXTheme.text)
                    Text(rule.kind)
                        .font(.system(size: 11))
                        .foregroundColor(JNXTheme.dim)
                }
                Spacer()
                JNXPill(text: rule.risk ?? "low",
                        color: (rule.risk ?? "low") == "high" ? JNXTheme.warn : JNXTheme.accent)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(JNXTheme.dim)
            }
        }
    }
}

// MARK: - Catalog store

@MainActor
final class CatalogStore: ObservableObject {
    @Published var catalog: CatalogRecord?
    @Published var loading = false
    @Published var error: String?

    func load(token: String?) async {
        guard let token else { return }
        loading = true
        error = nil
        do {
            catalog = try await API.shared.catalog(token: token)
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "Could not load catalog"
        }
        loading = false
    }
}

// MARK: - Mod detail

struct ModDetailView: View {
    let rule: ModRule
    @EnvironmentObject var logs: LogStore
    @State private var running = false
    @State private var result: String = ""

    var body: some View {
        ZStack {
            JNXBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    JNXCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(rule.displayName)
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(JNXTheme.text)
                            Text(rule.kind)
                                .font(.system(size: 12))
                                .foregroundColor(JNXTheme.dim)
                            if let path = rule.match?.path {
                                Text(path)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(JNXTheme.accent)
                            }
                        }
                    }

                    if let patches = rule.patches, !patches.isEmpty {
                        JNXCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("PATTERN")
                                    .font(.system(size: 10, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundColor(JNXTheme.dim)
                                ForEach(Array(patches.enumerated()), id: \.offset) { _, p in
                                    Text(p.pattern ?? "—")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(JNXTheme.text)
                                    if let r = p.replace {
                                        Text("→ " + r)
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(JNXTheme.accent)
                                    }
                                }
                            }
                        }
                    }

                    JNXButton(title: running ? "Applying…" : "Apply patch", enabled: !running) {
                        applyNow()
                    }

                    if !result.isEmpty {
                        JNXCard {
                            Text(result)
                                .font(.system(size: 12))
                                .foregroundColor(JNXTheme.text)
                        }
                    }

                    JNXCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("LOG")
                                .font(.system(size: 10, weight: .semibold))
                                .tracking(0.8)
                                .foregroundColor(JNXTheme.dim)
                            ForEach(logs.lines.suffix(12), id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(JNXTheme.dim)
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 30)
            }
        }
        .navigationTitle("Mod")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func applyNow() {
        running = true
        let container = GameContainer.detect()
        logs.add("Apply \(rule.displayName) · target \(container.mode.rawValue)")
        let outcome = PatchEngine().apply(rule: rule, container: container) { line in
            logs.add(line)
        }
        if outcome.filesChanged == 0 {
            result = outcome.notes.first ?? "Nothing changed — target files not found."
        } else {
            result = "\(outcome.filesChanged) file(s) · \(outcome.patchesApplied) patch(es) applied. Backups saved."
        }
        running = false
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var session: SessionStore
    @EnvironmentObject var logs: LogStore
    @Environment(\.dismiss) private var dismiss
    @State private var deviceName = DeviceIdentity.name

    var body: some View {
        NavigationStack {
            ZStack {
                JNXBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        JNXCard {
                            VStack(alignment: .leading, spacing: 10) {
                                JNXField(label: "Device name", placeholder: "iPhone", text: $deviceName)
                                JNXButton(title: "Save name", style: .ghost) {
                                    DeviceIdentity.saveName(deviceName)
                                    logs.add("Device name saved")
                                }
                            }
                        }

                        JNXCard {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("SERVER")
                                    .font(.system(size: 10, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundColor(JNXTheme.dim)
                                Text(AppConfig.apiBase)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(JNXTheme.text)
                                Text("License: \(session.license?.keyText ?? "none")")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundColor(JNXTheme.dim)
                            }
                        }

                        JNXButton(title: session.busy ? "Checking…" : "Re-check license", style: .ghost, enabled: !session.busy) {
                            Task { await session.refresh() }
                        }

                        JNXButton(title: "Sign out", style: .danger) {
                            session.signOut()
                            dismiss()
                        }

                        JNXCard {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("RECENT LOG")
                                    .font(.system(size: 10, weight: .semibold))
                                    .tracking(0.8)
                                    .foregroundColor(JNXTheme.dim)
                                ForEach(logs.lines.suffix(15), id: \.self) { line in
                                    Text(line)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundColor(JNXTheme.dim)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundColor(JNXTheme.accent)
                }
            }
        }
        .tint(JNXTheme.accent)
    }
}
