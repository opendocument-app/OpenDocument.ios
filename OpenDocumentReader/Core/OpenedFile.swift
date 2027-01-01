import Foundation
import OdrCore
import OdrCoreObjC

/// The file as it was opened, and what was saved since, to build the document again beside the
/// open one. The page names its elements after that first state, so a later state of the file
/// does not take its operations.
final class OpenedFile {

    /// The bytes as they were opened: a copy, because a save replaces the file.
    let url: URL
    var password: String?

    private static let folderPrefix = "opened-"

    private let folder: URL?
    private let lock = NSLock()
    /// The payload of every save since, only in memory.
    private var saved: [String] = []

    /// Copies `file`, which on the same volume takes no room.
    init(copying file: URL, password: String?) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            Self.folderPrefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // the extension helps odrcore to tell the format
        let copy = folder.appendingPathComponent("file").appendingPathExtension(file.pathExtension)
        do {
            try FileManager.default.copyItem(at: file, to: copy)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        url = copy
        self.folder = folder
        self.password = password
    }

    /// Reads `file` where it is, which is enough for one that nobody changes.
    init(reading file: URL, password: String?) {
        url = file
        folder = nil
        self.password = password
    }

    deinit {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    func remember(_ payload: String) {
        lock.withLock { saved.append(payload) }
    }

    var saves: [String] { lock.withLock { saved } }

    /// The copies an app that was killed could not remove.
    static func removeLeftovers() {
        let folder = FileManager.default.temporaryDirectory
        let copies = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for copy in copies where copy.lastPathComponent.hasPrefix(folderPrefix) {
            try? FileManager.default.removeItem(at: copy)
        }
    }

    func decode() throws -> DecodedFile {
        let file = try DecodedFile.decode(path: url.path)

        return file.isPasswordEncrypted ? try file.decrypt(withPassword: password ?? "") : file
    }

    /// The document with every save since and then `operations` applied.
    func document(applying operations: String) throws -> OdrCoreObjC.Document {
        guard let document = try decode().findDocument() else {
            throw CocoaError(.fileReadCorruptFile)
        }

        _ = try apply(saves + [operations], to: document)

        return document
    }

    /// Writes the file with `payloads` applied, each one the page's operations or its marks. Answers
    /// whether all of the last one went in.
    func write(applying payloads: [String], to output: URL) throws -> Bool {
        let file = try decode()
        if let document = try file.findDocument() {
            let isComplete = try apply(payloads, to: document)
            if let password {
                try document.save(to: output.path, password: password)
            } else {
                try document.save(to: output.path)
            }

            return isComplete
        } else if file.isPdfFile {
            // a pdf is opened again after a save, so its marks are always the last ones
            try file.asPdfFile().annotate(payloads.last ?? "").write(to: output)
        } else {
            let text = try file.asTextFile()
            for payload in payloads { try text.edit(operations: payload) }
            try text.save(to: output.path)
        }

        return true
    }

    /// Answers whether all of the last one went in: what a save dropped is dropped again.
    private func apply(_ payloads: [String], to document: OdrCoreObjC.Document) throws -> Bool {
        try payloads.reduce(true) { _, payload in try document.applyWhatFits(of: payload) }
    }
}

extension OdrCoreObjC.Document {

    /// Applies what it can of the page's operations, and answers whether all went in.
    func applyWhatFits(of payload: String) throws -> Bool {
        let refused = try editFitting(operations: payload)
        for edit in refused {
            CrashManager.shared.log(RefusedEditError(operation: edit.op, reason: edit.message))
        }

        return refused.isEmpty
    }
}

/// For the log.
private struct RefusedEditError: Error {
    let operation: String
    let reason: String
}
