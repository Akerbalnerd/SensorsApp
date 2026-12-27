import CoreTransferable
import Foundation
import Observation
import UniformTypeIdentifiers

struct SavedScan: Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    let sensor: ScanSensor
    /// The scale correction that is already part of the file.
    let scale: Float
    let triangleCount: Int

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }

    func mesh() throws -> ScanMesh { try ScanFile.readPLY(Data(contentsOf: url)).mesh }
}

/// The scans in the app's documents folder.
@MainActor
@Observable
final class ScanLibrary {
    private(set) var scans: [SavedScan] = []
    let folder = URL.documentsDirectory.appending(path: "Scans", directoryHint: .isDirectory)

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reload()
    }

    func reload() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        scans = files.compactMap(Self.read).sorted { $0.date > $1.date }
    }

    func delete(_ scan: SavedScan) throws {
        try FileManager.default.removeItem(at: scan.url)
        reload()
    }

    /// Makes a saved scan larger or smaller, and returns the updated scan.
    func rescale(_ scan: SavedScan, mesh: ScanMesh, by factor: Float) async throws -> SavedScan? {
        let scale = scan.scale * factor
        try await Task.detached {
            var mesh = mesh
            mesh.scale(by: factor)
            try ScanFile.ply(mesh, sensor: scan.sensor, scale: scale).write(to: scan.url, options: .atomic)
        }.value
        reload()
        return scans.first { $0.name == scan.name }
    }

    nonisolated static func newFile(in folder: URL) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return folder.appending(path: "Scan \(formatter.string(from: .now)).ply")
    }

    private static func read(_ url: URL) -> SavedScan? {
        // Only the start of the file is needed for the list.
        guard url.pathExtension == "ply", let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let start = try? file.read(upToCount: 2000), let header = try? ScanFile.header(of: start).header else { return nil }
        let date = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        return SavedScan(url: url, date: date, sensor: header.sensor, scale: header.scale, triangleCount: header.triangleCount)
    }
}

/// Converts a scan to STL when it is shared.
struct STLExport: Transferable {
    let scan: SavedScan

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType(filenameExtension: "stl") ?? .data) { export in
            let url = URL.temporaryDirectory.appending(path: export.scan.name + ".stl")
            try ScanFile.stl(export.scan.mesh()).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}
