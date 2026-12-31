import Foundation
import OdrCore
import OdrCoreObjC

/// Serves the pages of one document to its web view, on a port of its own.
final class PageServer {

    private let lock = NSLock()
    private var server: HttpServer?
    private var handle: HttpServer.ServerHandle?
    private var served: UInt64 = 0

    deinit {
        // it stops with its last reference, which can take seconds
        let last = handle
        DispatchQueue.global(qos: .utility).async { last?.stop() }
    }

    /// Serves `service` in place of the one before, under a fresh address to bypass WebKit's caches.
    func serve(_ service: HtmlService) throws -> URL {
        try lock.withLock {
            let (server, handle) = try running()
            served += 1
            let prefix = "odr\(served)"
            // nobody is going to ask for the pages before these again
            try server.clear()
            try server.connect(service, prefix: prefix)

            return handle.url(prefix: prefix)
        }
    }

    /// Whether `url` is one of these pages, rather than somewhere a link in the document leads.
    func serves(_ url: URL) -> Bool {
        guard let port = lock.withLock({ handle?.port }), port != 0 else { return false }

        return url.scheme == "http" && url.host == "127.0.0.1" && url.port == Int(port)
    }

    private func running() throws -> (HttpServer, HttpServer.ServerHandle) {
        if let server, let handle { return (server, handle) }

        let server = HttpServer()
        let handle = try server.serve()
        self.server = server
        self.handle = handle

        return (server, handle)
    }
}
