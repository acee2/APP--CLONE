import Foundation
import SwiftUI

/// One supported console and the libretro core that runs it.
struct ConsoleSystem: Identifiable, Hashable {
    let id: String
    let name: String
    let short: String
    let core: String
    let exts: [String]
    let colorHex: UInt32
    var keepZip = false        // the core reads .zip directly (arcade sets)
    var hasTriggers = false    // show L2/R2
    var experimental = false   // 3D cores: may not work on every game
    var biosHint: String? = nil

    var frameworkName: String { core.replacingOccurrences(of: "_", with: ".") + ".libretro" }

    var corePath: String? {
        guard let dir = Bundle.main.privateFrameworksPath else { return nil }
        return "\(dir)/\(frameworkName).framework/\(frameworkName)"
    }

    var color: Color {
        Color(red: Double((colorHex >> 16) & 0xFF) / 255, green: Double((colorHex >> 8) & 0xFF) / 255, blue: Double(colorHex & 0xFF) / 255)
    }
}

enum Systems {
    static let all: [ConsoleSystem] = [
        ConsoleSystem(id: "ps1", name: "PlayStation", short: "PS1", core: "pcsx_rearmed",
                      exts: ["cue", "chd", "pbp", "iso", "img", "ccd", "m3u", "bin"], colorHex: 0x3B6FD8, hasTriggers: true,
                      biosHint: "Molti giochi funzionano anche senza BIOS. Se uno non parte, aggiungi il BIOS (es. scph1001.bin)."),
        ConsoleSystem(id: "ps2", name: "PlayStation 2", short: "PS2", core: "play",
                      exts: ["iso", "isz", "chd", "cso", "bin"], colorHex: 0x2747A8, hasTriggers: true, experimental: true,
                      biosHint: "Serve il BIOS della PS2 (aggiungilo da Menu > Aggiungi BIOS)."),
        ConsoleSystem(id: "psp", name: "PSP", short: "PSP", core: "ppsspp",
                      exts: ["iso", "cso", "pbp", "chd"], colorHex: 0x1F2A44, experimental: true),
        ConsoleSystem(id: "nes", name: "NES", short: "NES", core: "fceumm",
                      exts: ["nes", "fds", "unf", "unif"], colorHex: 0xC0392B),
        ConsoleSystem(id: "snes", name: "Super Nintendo", short: "SNES", core: "snes9x",
                      exts: ["sfc", "smc", "swc", "fig"], colorHex: 0x8E6FB5),
        ConsoleSystem(id: "gb", name: "Game Boy / Color", short: "GB", core: "gambatte",
                      exts: ["gb", "gbc"], colorHex: 0x6B8E23),
        ConsoleSystem(id: "gba", name: "Game Boy Advance", short: "GBA", core: "mgba",
                      exts: ["gba"], colorHex: 0x5A4FCF),
        ConsoleSystem(id: "n64", name: "Nintendo 64", short: "N64", core: "mupen64plus_next",
                      exts: ["n64", "z64", "v64", "ndd"], colorHex: 0x2E8B57, experimental: true),
        ConsoleSystem(id: "nds", name: "Nintendo DS", short: "NDS", core: "melonds",
                      exts: ["nds"], colorHex: 0x7F8C8D),
        ConsoleSystem(id: "vb", name: "Virtual Boy", short: "VB", core: "mednafen_vb",
                      exts: ["vb", "vboy"], colorHex: 0xB03A2E),
        ConsoleSystem(id: "md", name: "Mega Drive / Genesis", short: "MD", core: "genesis_plus_gx",
                      exts: ["md", "gen", "smd", "bin"], colorHex: 0x1B1B1B),
        ConsoleSystem(id: "sms", name: "Master System", short: "SMS", core: "genesis_plus_gx",
                      exts: ["sms"], colorHex: 0x34495E),
        ConsoleSystem(id: "gg", name: "Game Gear", short: "GG", core: "genesis_plus_gx",
                      exts: ["gg"], colorHex: 0x16A085),
        ConsoleSystem(id: "saturn", name: "Sega Saturn", short: "SAT", core: "mednafen_saturn",
                      exts: ["cue", "ccd", "chd", "toc", "m3u", "iso", "mds"], colorHex: 0x4A4A8A, hasTriggers: true,
                      biosHint: "Serve il BIOS del Saturn (es. sega_101.bin e mpr-17933.bin)."),
        ConsoleSystem(id: "pce", name: "PC Engine", short: "PCE", core: "mednafen_pce",
                      exts: ["pce", "sgx", "cue", "ccd", "chd"], colorHex: 0xD35400,
                      biosHint: "I giochi su CD richiedono syscard3.pce nel BIOS."),
        ConsoleSystem(id: "a2600", name: "Atari 2600", short: "2600", core: "stella",
                      exts: ["a26", "bin"], colorHex: 0x935116),
        ConsoleSystem(id: "lynx", name: "Atari Lynx", short: "LYNX", core: "handy",
                      exts: ["lnx"], colorHex: 0xB7950B,
                      biosHint: "Se non parte, aggiungi lynxboot.img nel BIOS."),
        ConsoleSystem(id: "arcade", name: "Arcade / Neo Geo", short: "ARC", core: "fbneo",
                      exts: ["zip"], colorHex: 0xE67E22, keepZip: true,
                      biosHint: "Per Neo Geo serve anche neogeo.zip nel BIOS."),
    ]

    static func byId(_ id: String) -> ConsoleSystem? { all.first { $0.id == id } }

    /// File types a disc/cartridge dump can have, most informative first.
    static let mainFilePriority = ["m3u", "cue", "ccd", "toc", "chd", "iso", "isz", "cso", "pbp", "mds", "img", "bin"]
}
