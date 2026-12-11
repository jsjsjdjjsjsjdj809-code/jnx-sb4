import Foundation

// MARK: - Byte pattern (offset independent matching)

struct BytePattern {
    let bytes: [UInt8]
    let mask: [Bool]

    var length: Int { bytes.count }

    init?(_ text: String) {
        var b: [UInt8] = []
        var m: [Bool] = []
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "," })
        guard !tokens.isEmpty else { return nil }
        for raw in tokens {
            let t = String(raw)
            if t == "??" || t == "?" || t == "**" || t.uppercased() == "XX" {
                b.append(0)
                m.append(false)
                continue
            }
            guard t.count == 2, let v = UInt8(t, radix: 16) else { return nil }
            b.append(v)
            m.append(true)
        }
        bytes = b
        mask = m
    }

    func matches(_ hay: [UInt8], at index: Int) -> Bool {
        guard index >= 0, index + bytes.count <= hay.count else { return false }
        for i in 0..<bytes.count where mask[i] {
            if hay[index + i] != bytes[i] { return false }
        }
        return true
    }

    func findAll(in data: Data) -> [Int] {
        let hay = [UInt8](data)
        guard bytes.count > 0, hay.count >= bytes.count else { return [] }
        var hits: [Int] = []
        let last = hay.count - bytes.count
        var i = 0
        while i <= last {
            if matches(hay, at: i) {
                hits.append(i)
                i += bytes.count
            } else {
                i += 1
            }
        }
        return hits
    }
}

// MARK: - Game container access

enum ContainerMode: String {
    case system = "Direct"
    case imported = "Imported"
    case none = "Not found"
}

final class GameContainer {
    let mode: ContainerMode
    let root: URL?
    let bundleId: String?

    init(mode: ContainerMode, root: URL?, bundleId: String?) {
        self.mode = mode
        self.root = root
        self.bundleId = bundleId
    }

    var isAvailable: Bool { root != nil }

    /// Imported workspace: Documents/GameData — always writable by the app itself.
    static var importedRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("GameData", isDirectory: true)
    }

    static func ensureImportedRoot() -> URL {
        let url = importedRoot
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    /// Attempts to find the game's data container directly.
    /// Works on jailbroken / unsandboxed deployments; returns nil on a stock device,
    /// in which case the app falls back to the imported workspace.
    static func systemContainer() -> GameContainer? {
        let fm = FileManager.default
        let appsDir = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application", isDirectory: true)
        guard let dirs = try? fm.contentsOfDirectory(at: appsDir,
                                                     includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles]) else {
            return nil
        }
        for dir in dirs {
            let meta = dir.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
            guard let data = try? Data(contentsOf: meta),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let identifier = plist["MCMMetadataIdentifier"] as? String else { continue }
            if AppConfig.gameBundles.contains(identifier) {
                return GameContainer(mode: .system, root: dir, bundleId: identifier)
            }
        }
        return nil
    }

    static func detect() -> GameContainer {
        if let direct = systemContainer() { return direct }
        let imported = ensureImportedRoot()
        let hasFiles = (try? FileManager.default.contentsOfDirectory(atPath: imported.path).count) ?? 0
        return GameContainer(mode: hasFiles > 0 ? .imported : .none,
                             root: hasFiles > 0 ? imported : imported,
                             bundleId: nil)
    }

    // MARK: Files

    func files(matching glob: String) -> [URL] {
        guard let root else { return [] }
        let fm = FileManager.default
        guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        let regex = Self.globRegex(glob)
        var out: [URL] = []
        for case let url as URL in walker {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let relative = url.path.replacingOccurrences(of: root.path, with: "")
            let candidate = relative.hasPrefix("/") ? String(relative.dropFirst()) : relative
            if regex?.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)) != nil {
                out.append(url)
            }
            if out.count > 400 { break }
        }
        return out
    }

    static func globRegex(_ glob: String) -> NSRegularExpression? {
        var pattern = "^"
        var i = glob.startIndex
        while i < glob.endIndex {
            let c = glob[i]
            if c == "*" {
                let next = glob.index(after: i)
                if next < glob.endIndex && glob[next] == "*" {
                    pattern += ".*"
                    i = glob.index(after: next)
                    continue
                }
                pattern += "[^/]*"
            } else if c == "?" {
                pattern += "[^/]"
            } else if ".+()[]{}^$|\\".contains(c) {
                pattern += "\\" + String(c)
            } else {
                pattern += String(c)
            }
            i = glob.index(after: i)
        }
        pattern += "$"
        return try? NSRegularExpression(pattern: pattern)
    }

    // MARK: Backup + write

    static var backupRoot: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Backups", isDirectory: true)
    }

    func backupAndWrite(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let name = "\(stamp)-\(url.lastPathComponent)"
        let dir = Self.backupRoot
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let original = try? Data(contentsOf: url) {
            try? original.write(to: dir.appendingPathComponent(name))
        }
        try data.write(to: url, options: .atomic)
    }
}

// MARK: - Patch engine

struct PatchOutcome {
    var filesChanged = 0
    var patchesApplied = 0
    var notes: [String] = []
}

final class PatchEngine {

    func apply(rule: ModRule, container: GameContainer, log: (String) -> Void) -> PatchOutcome {
        var outcome = PatchOutcome()

        guard let match = rule.match, let path = match.path, !path.isEmpty else {
            outcome.notes.append("\(rule.displayName): no target path")
            log("\(rule.displayName): skipped (no target)")
            return outcome
        }

        switch rule.kind {
        case "fileReplace":
            applyReplace(rule: rule, container: container, path: path, outcome: &outcome, log: log)
        case "filePatch", "patch":
            applyPatch(rule: rule, container: container, path: path, outcome: &outcome, log: log)
        default:
            outcome.notes.append("\(rule.displayName): unsupported type \(rule.kind)")
            log("\(rule.displayName): unsupported type \(rule.kind)")
        }
        return outcome
    }

    private func applyPatch(rule: ModRule,
                            container: GameContainer,
                            path: String,
                            outcome: inout PatchOutcome,
                            log: (String) -> Void) {
        let targets = container.files(matching: path)
        guard !targets.isEmpty else {
            outcome.notes.append("\(rule.displayName): target not found")
            log("\(rule.displayName): target not found — \(path)")
            return
        }

        var compiled: [(BytePattern, BytePattern)] = []
        for p in rule.patches ?? [] {
            guard let patText = p.pattern,
                  let pat = BytePattern(patText),
                  let repText = p.replace,
                  let rep = BytePattern(repText) else {
                outcome.notes.append("\(rule.displayName): bad pattern")
                continue
            }
            guard pat.length == rep.length else {
                outcome.notes.append("\(rule.displayName): length mismatch")
                continue
            }
            compiled.append((pat, rep))
        }
        guard !compiled.isEmpty else { return }

        for file in targets {
            guard var bytes = try? Data(contentsOf: file) else { continue }
            var changedHere = 0
            for (pat, rep) in compiled {
                let hits = pat.findAll(in: bytes)
                if hits.isEmpty { continue }
                var raw = [UInt8](bytes)
                for hit in hits {
                    for k in 0..<rep.length where rep.mask[k] {
                        raw[hit + k] = rep.bytes[k]
                    }
                }
                bytes = Data(raw)
                changedHere += hits.count
            }
            guard changedHere > 0 else { continue }
            do {
                try container.backupAndWrite(bytes, to: file)
                outcome.filesChanged += 1
                outcome.patchesApplied += changedHere
                log("\(rule.displayName): \(changedHere) patch(es) in \(file.lastPathComponent)")
            } catch {
                outcome.notes.append("\(rule.displayName): write failed on \(file.lastPathComponent)")
                log("\(rule.displayName): write failed on \(file.lastPathComponent)")
            }
        }
    }

    private func applyReplace(rule: ModRule,
                              container: GameContainer,
                              path: String,
                              outcome: inout PatchOutcome,
                              log: (String) -> Void) {
        guard let assetName = rule.patches?.first?.value, !assetName.isEmpty else {
            outcome.notes.append("\(rule.displayName): no asset name")
            return
        }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let candidates = [
            docs.appendingPathComponent("Assets/\(assetName)"),
            Bundle.main.bundleURL.appendingPathComponent("ModAssets/\(assetName)")
        ]
        guard let source = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let payload = try? Data(contentsOf: source) else {
            outcome.notes.append("\(rule.displayName): asset \(assetName) missing")
            log("\(rule.displayName): asset missing (\(assetName))")
            return
        }
        let targets = container.files(matching: path)
        guard let destination = targets.first else {
            outcome.notes.append("\(rule.displayName): target not found")
            log("\(rule.displayName): target not found — \(path)")
            return
        }
        do {
            try container.backupAndWrite(payload, to: destination)
            outcome.filesChanged += 1
            outcome.patchesApplied += 1
            log("\(rule.displayName): replaced \(destination.lastPathComponent)")
        } catch {
            outcome.notes.append("\(rule.displayName): write failed")
            log("\(rule.displayName): write failed")
        }
    }
}
