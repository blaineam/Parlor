// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// What the library shows for one RomM game, and the decisions about how to download it.
extension RommRom {
    /// Nothing to download: a physical-only entry, a metadata-only entry, or a file the server lost.
    var isDownloadable: Bool { hasFileOnDisk && !isPhysical && !isMetadataOnly && !missingFromFs }

    var title: String {
        if let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
        return fsNameNoExt.isEmpty ? fsName : fsNameNoExt
    }

    /// RomM streams a zip when the game has more than one file (or a folder of files); one file is served as it is.
    var downloadsAsZip: Bool { files.filter { !$0.missingFromFs }.count > 1 }

    /// The size to show: the sum of the files, else the folder size RomM reports.
    var sizeBytes: Int {
        let s = files.filter { !$0.missingFromFs }.reduce(0) { $0 + $1.fileSizeBytes }
        return s > 0 ? s : fsSizeBytes
    }

    /// The file name Parlor saves the download under (never trusts the server for a path: one clean component).
    var downloadFileName: String {
        let base = downloadsAsZip ? (fsNameNoExt.isEmpty ? fsName : fsNameNoExt) + ".zip" : fsName
        return RommGameName.safe(base.isEmpty ? "romm-\(id)" : base)
    }

    /// The `{file_name}` path segment of `/api/roms/{id}/content/{file_name}`.
    var contentPathName: String { downloadsAsZip ? (fsNameNoExt.isEmpty ? fsName : fsNameNoExt) : fsName }

    /// 4-digit year of first release, from seconds or (when the number is too big to be seconds) milliseconds.
    var releaseYear: Int? {
        guard var t = metadatum.firstReleaseDate, t != 0 else { return nil }
        if abs(t) > 100_000_000_000 { t /= 1000 }
        let y = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: Date(timeIntervalSince1970: TimeInterval(t))).year
        return y.flatMap { (1950...2100).contains($0) ? $0 : nil }
    }

    /// The library link kept on the downloaded game, so a second tap finds it again instead of downloading twice.
    func libraryKey(server: String) -> String { RommGameName.libraryKey(server: server, romID: id) }
}

enum RommGameName {
    /// A single safe path component.
    static func safe(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-").replacingOccurrences(of: ":", with: "-")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.controlCharacters))
        return t.isEmpty ? "download" : String(t.prefix(180))
    }
    /// `romm:<server>:<id>` where server is a short stable hash of the address (the address itself is not stored on the row).
    static func libraryKey(server: String, romID: Int) -> String { "romm:\(server):\(romID)" }

    /// A short stable id for a server address (FNV-1a, 8 hex).
    static func serverTag(_ address: String) -> String {
        var h: UInt32 = 2166136261
        for b in address.lowercased().utf8 { h = (h ^ UInt32(b)) &* 16777619 }
        return String(format: "%08x", h)
    }
}
