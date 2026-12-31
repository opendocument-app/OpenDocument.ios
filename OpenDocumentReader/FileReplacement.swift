import Foundation

/// Writes a file beside the one it replaces and swaps it in, so a failed write leaves the old one
/// as it was.
enum FileReplacement {

    static func write(to output: URL, _ write: (URL) throws -> Void) throws {
        let folder = try stagingFolder(for: output)
        defer { try? FileManager.default.removeItem(at: folder) }

        let staged = stagedFile(in: folder, for: output)
        try write(staged)
        // replaceItemAt needs something to replace, and a newly named target has nothing
        if FileManager.default.fileExists(atPath: output.path) {
            _ = try FileManager.default.replaceItemAt(output, withItemAt: staged)
        } else {
            try FileManager.default.moveItem(at: staged, to: output)
        }
    }

    /// On `output`'s own volume, because `replaceItemAt` cannot swap across one.
    private static func stagingFolder(for output: URL) throws -> URL {
        // a target the user has only just named does not exist yet, so its directory
        // names the volume instead
        let exists = FileManager.default.fileExists(atPath: output.path)

        return try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask,
            appropriateFor: exists ? output : output.deletingLastPathComponent(), create: true)
    }

    /// Keeps `output`'s extension, which is what odrcore detects the file type from.
    private static func stagedFile(in folder: URL, for output: URL) -> URL {
        let staged = folder.appendingPathComponent("odr-save-\(UUID().uuidString)")

        return output.pathExtension.isEmpty ? staged : staged.appendingPathExtension(output.pathExtension)
    }
}
