import Foundation
import SwiftUI
import ZIPFoundation

struct Game: Identifiable, Hashable {
    let title: String
    let system: ConsoleSystem
    let url: URL
    let isFolder: Bool
    var id: String { url.path }
    var launchPath: String? { isFolder ? Library.mainFile(in: url, system: system)?.path : url.path }
}

/// A group of files waiting to be filed under a console.
final class StagedImport: Identifiable {
    let id = UUID()
    let title: String
    let dir: URL
    let zipURL: URL?
    var candidates: [ConsoleSystem] = []
    init(title: String, dir: URL, zipURL: URL?) {
        self.title = title
        self.dir = dir
        self.zipURL = zipURL
    }
}

enum ImportMode { case games, bios }

final class Library: ObservableObject {
    static let shared = Library()

    @Published var games: [Game] = []
    @Published var busy: String? = nil
    @Published var notice: String? = nil
    @Published var pending: StagedImport? = nil

    let gamesDir: URL
    let biosDir: URL
    let savesDir: URL
    let statesDir: URL
    private let stagingDir: URL
    private var queue: [StagedImport] = []
    private let fm = FileManager.default

    init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        gamesDir = docs.appendingPathComponent("Giochi", isDirectory: true)
        biosDir = docs.appendingPathComponent("BIOS", isDirectory: true)
        savesDir = docs.appendingPathComponent("Salvataggi", isDirectory: true)
        statesDir = docs.appendingPathComponent("Stati", isDirectory: true)
        stagingDir = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Staging", isDirectory: true)
        for d in [gamesDir, biosDir, savesDir, statesDir] {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        }
        try? fm.removeItem(at: stagingDir)
        try? fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        reload()
    }

    // MARK: - Library

    func reload() {
        var out: [Game] = []
        for sys in Systems.all {
            let d = gamesDir.appendingPathComponent(sys.id, isDirectory: true)
            guard let items = try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            let sorted = items.sorted { $0.lastPathComponent.lowercased() < $1.lastPathComponent.lowercased() }
            for u in sorted {
                let isDir = (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir {
                    if Library.mainFile(in: u, system: sys) != nil {
                        out.append(Game(title: u.lastPathComponent, system: sys, url: u, isFolder: true))
                    }
                } else if sys.exts.contains(u.pathExtension.lowercased()) {
                    out.append(Game(title: u.deletingPathExtension().lastPathComponent, system: sys, url: u, isFolder: false))
                }
            }
        }
        DispatchQueue.main.async { self.games = out }
    }

    func delete(_ g: Game) {
        try? fm.removeItem(at: g.url)
        reload()
    }

    static func regularFiles(in dir: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
        var files: [URL] = []
        for case let u as URL in e {
            if u.path.contains("__MACOSX") { continue }
            if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { files.append(u) }
        }
        return files
    }

    /// The file to hand to the core when a game is a folder (e.g. a .cue next to its .bin files).
    static func mainFile(in dir: URL, system: ConsoleSystem) -> URL? {
        let files = regularFiles(in: dir)
        for ext in Systems.mainFilePriority where system.exts.contains(ext) {
            if let f = files.first(where: { $0.pathExtension.lowercased() == ext }) { return f }
        }
        return files.first { system.exts.contains($0.pathExtension.lowercased()) }
    }

    func saveName(for g: Game) -> String {
        g.title.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
    }

    func statePath(for g: Game) -> String {
        let d = statesDir.appendingPathComponent(g.system.id, isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(saveName(for: g) + ".state").path
    }

    // MARK: - Import

    func importFiles(_ urls: [URL], mode: ImportMode) {
        guard !urls.isEmpty else { return }
        DispatchQueue.main.async { self.busy = mode == .games ? "Importazione in corso…" : "Aggiunta BIOS…" }
        DispatchQueue.global(qos: .userInitiated).async {
            var errors: [String] = []
            let session = self.stagingDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? self.fm.createDirectory(at: session, withIntermediateDirectories: true)

            var copies: [URL] = []
            for u in urls {
                let scoped = u.startAccessingSecurityScopedResource()
                defer { if scoped { u.stopAccessingSecurityScopedResource() } }
                let dest = session.appendingPathComponent(u.lastPathComponent)
                do {
                    try? self.fm.removeItem(at: dest)
                    try self.fm.copyItem(at: u, to: dest)
                    copies.append(dest)
                } catch {
                    errors.append("Non riesco a leggere «\(u.lastPathComponent)».")
                }
            }

            if mode == .bios {
                var count = 0
                for c in copies {
                    if c.pathExtension.lowercased() == "zip" {
                        do { try self.fm.unzipItem(at: c, to: self.biosDir); count += 1 }
                        catch { errors.append("ZIP non valido: \(c.lastPathComponent)") }
                    } else {
                        let dest = self.biosDir.appendingPathComponent(c.lastPathComponent)
                        try? self.fm.removeItem(at: dest)
                        do { try self.fm.moveItem(at: c, to: dest); count += 1 }
                        catch { errors.append("Non riesco a salvare \(c.lastPathComponent)") }
                    }
                }
                try? self.fm.removeItem(at: session)
                var msg = count > 0 ? "BIOS aggiunto (\(count) file)." : ""
                if !errors.isEmpty { msg += (msg.isEmpty ? "" : "\n") + errors.joined(separator: "\n") }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.busy = nil; self.notice = msg.isEmpty ? nil : msg }
                return
            }

            // Games: build staged groups
            var staged: [StagedImport] = []
            var singles: [URL] = []
            for c in copies {
                if c.pathExtension.lowercased() == "zip" {
                    let title = c.deletingPathExtension().lastPathComponent
                    let dir = session.appendingPathComponent("zip-" + UUID().uuidString, isDirectory: true)
                    try? self.fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    do {
                        try self.fm.unzipItem(at: c, to: dir)
                        staged.append(StagedImport(title: title, dir: dir, zipURL: c))
                    } catch {
                        errors.append("Il file ZIP «\(c.lastPathComponent)» e' danneggiato.")
                    }
                } else {
                    singles.append(c)
                }
            }
            // loose disc images: .cue + .bin selected together belong to one game
            let discParts: Set<String> = ["cue", "bin", "img", "ccd", "sub", "wav", "mds"]
            if let cue = singles.first(where: { $0.pathExtension.lowercased() == "cue" }) {
                let dir = session.appendingPathComponent("disc-" + UUID().uuidString, isDirectory: true)
                try? self.fm.createDirectory(at: dir, withIntermediateDirectories: true)
                var rest: [URL] = []
                for s in singles {
                    if discParts.contains(s.pathExtension.lowercased()) {
                        try? self.fm.moveItem(at: s, to: dir.appendingPathComponent(s.lastPathComponent))
                    } else { rest.append(s) }
                }
                staged.append(StagedImport(title: cue.deletingPathExtension().lastPathComponent, dir: dir, zipURL: nil))
                singles = rest
            }
            for s in singles {
                let dir = session.appendingPathComponent("one-" + UUID().uuidString, isDirectory: true)
                try? self.fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try? self.fm.moveItem(at: s, to: dir.appendingPathComponent(s.lastPathComponent))
                staged.append(StagedImport(title: s.deletingPathExtension().lastPathComponent, dir: dir, zipURL: nil))
            }

            var added = 0
            var toAsk: [StagedImport] = []
            for s in staged {
                s.candidates = self.candidates(for: s)
                if s.candidates.isEmpty {
                    errors.append("Non riconosco «\(s.title)». Prova con un file ZIP, ISO, CUE, CHD o la ROM originale.")
                    try? self.fm.removeItem(at: s.dir)
                } else if s.candidates.count == 1 {
                    if self.finalize(s, as: s.candidates[0]) { added += 1 } else { errors.append("Non riesco a salvare «\(s.title)».") }
                } else {
                    toAsk.append(s)
                }
            }
            try? self.fm.removeItem(at: session)
            self.reload()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                self.busy = nil
                var parts: [String] = []
                if added > 0 { parts.append(added == 1 ? "1 gioco aggiunto." : "\(added) giochi aggiunti.") }
                parts.append(contentsOf: errors)
                self.notice = parts.isEmpty ? nil : parts.joined(separator: "\n")
                self.queue.append(contentsOf: toAsk)
                if self.pending == nil { self.advanceQueue() }
            }
        }
    }

    /// Which consoles can this file belong to?
    private func candidates(for s: StagedImport) -> [ConsoleSystem] {
        let files = Library.regularFiles(in: s.dir)
        let exts = Set(files.map { $0.pathExtension.lowercased() })
        var main: String? = Systems.mainFilePriority.first { exts.contains($0) }
        if main == nil {
            main = exts.sorted().first { e in Systems.all.contains { $0.exts.contains(e) && !$0.keepZip } }
        }
        var list: [ConsoleSystem] = []
        if let m = main { list = Systems.all.filter { $0.exts.contains(m) && !$0.keepZip } }
        if s.zipURL != nil, let arcade = Systems.byId("arcade") {
            if list.isEmpty || (main == "bin" && files.count >= 3) { list.append(arcade) }
        }
        return list
    }

    func advanceQueue() {
        guard pending == nil, !queue.isEmpty else { return }
        pending = queue.removeFirst()
    }

    func choose(_ sys: ConsoleSystem) {
        guard let s = pending else { return }
        pending = nil
        busy = "Salvataggio…"
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = self.finalize(s, as: sys)
            self.reload()
            DispatchQueue.main.async {
                self.busy = nil
                if !ok { self.notice = "Non riesco a salvare «\(s.title)»." }
            }
        }
    }

    func cancelPending() {
        if let s = pending { try? fm.removeItem(at: s.dir) }
        pending = nil
    }

    private func unique(_ dir: URL, name: String) -> URL {
        var u = dir.appendingPathComponent(name)
        var n = 2
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        while fm.fileExists(atPath: u.path) {
            u = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return u
    }

    @discardableResult
    private func finalize(_ s: StagedImport, as sys: ConsoleSystem) -> Bool {
        let dest = gamesDir.appendingPathComponent(sys.id, isDirectory: true)
        try? fm.createDirectory(at: dest, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: s.dir); if let z = s.zipURL { try? fm.removeItem(at: z) } }
        do {
            if sys.keepZip, let z = s.zipURL {
                try fm.moveItem(at: z, to: unique(dest, name: s.title + ".zip"))
                return true
            }
            let files = Library.regularFiles(in: s.dir)
            if files.isEmpty { return false }
            if files.count == 1 {
                try fm.moveItem(at: files[0], to: unique(dest, name: files[0].lastPathComponent))
            } else {
                let target = unique(dest, name: s.title)
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                let base = s.dir.resolvingSymlinksInPath().path
                for f in files {
                    let full = f.resolvingSymlinksInPath().path
                    let rel = full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : f.lastPathComponent
                    let to = target.appendingPathComponent(rel)
                    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(at: f, to: to)
                }
            }
            return true
        } catch {
            return false
        }
    }
}
