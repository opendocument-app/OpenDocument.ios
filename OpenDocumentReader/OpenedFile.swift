import Foundation
import OdrCore
import OdrCoreObjC

/// The file as it was opened, and what was saved since, to build the document again beside the
/// open one. The page names its elements after that first state, so a later state of the file
/// does not take its operations.
final class OpenedFile {

    /// The bytes as they were opened: a copy, because a save replaces the file.
    let url: URL
    let password: String?

    private let folder: URL?
    private let lock = NSLock()
    /// The payload of every save since, only in memory.
    private var saved: [String] = []

    /// Copies `file`, which on the same volume takes no room.
    init(copying file: URL, password: String?) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "opened-\(UUID().uuidString)", isDirectory: true)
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

    func decode() throws -> DecodedFile {
        let file = try DecodedFile.decode(path: url.path)

        return file.isPasswordEncrypted ? try file.decrypt(withPassword: password ?? "") : file
    }

    /// The document with every save since and then `operations` applied.
    func document(applying operations: String) throws -> OdrCoreObjC.Document {
        let document = try decode().asDocumentFile().document()
        let config = HtmlConfig()
        config.editable = true
        // a session, because it knows what an earlier payload created
        let session = try HtmlTranslator.translate(document: document, config: config).editSession()
        for payload in lock.withLock({ saved }) + [operations] {
            // what a save dropped is dropped again
            _ = try CoreWrapper.apply(payload, with: session)
        }

        return document
    }
}
