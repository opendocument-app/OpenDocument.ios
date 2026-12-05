import Compression
import QuickLookThumbnailing
import UIKit

/// The first page of an OpenDocument file, for the file browser and the Files app: the picture
/// the file carries, `Thumbnails/thumbnail.png`. Without the core, so it fits an extension's memory.
final class ThumbnailProvider: QLThumbnailProvider {

    override func provideThumbnail(
        for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        guard let data = try? Data(contentsOf: request.fileURL, options: .alwaysMapped),
            let png = Zip.entry(named: "Thumbnails/thumbnail.png", in: data),
            let image = UIImage(data: png), image.size.width > 0, image.size.height > 0
        else {
            // the system's icon stays
            handler(nil, nil)
            return
        }

        let scale = min(
            request.maximumSize.width / image.size.width, request.maximumSize.height / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)

        handler(
            QLThumbnailReply(contextSize: size) {
                image.draw(in: CGRect(origin: .zero, size: size))
                return true
            }, nil)
    }
}

/// Just enough of a zip reader for one small entry: the central directory, then the entry,
/// stored or deflated.
enum Zip {

    /// A thumbnail is a few kilobytes; anything far larger is not one.
    private static let maximumSize = 4 << 20

    static func entry(named name: String, in data: Data) -> Data? {
        let bytes = [UInt8](name.utf8)

        // the end of the central directory: its last 22 bytes, or before a comment of up to 64 KB
        guard data.count >= 22 else { return nil }
        let lowest = max(0, data.count - 22 - 0xFFFF)
        guard
            let end = stride(from: data.count - 22, through: lowest, by: -1).first(where: {
                data.u32($0) == 0x0605_4B50
            })
        else { return nil }

        var record = Int(data.u32(end + 16))
        for _ in 0..<Int(data.u16(end + 10)) {
            guard record + 46 <= data.count, data.u32(record) == 0x0201_4B50 else { return nil }

            let method = data.u16(record + 10)
            let packed = Int(data.u32(record + 20))
            let size = Int(data.u32(record + 24))
            let nameLength = Int(data.u16(record + 28))
            let local = Int(data.u32(record + 42))
            let next = record + 46 + nameLength + Int(data.u16(record + 30)) + Int(data.u16(record + 32))

            if nameLength == bytes.count, record + 46 + nameLength <= data.count,
                data[(data.startIndex + record + 46)..<(data.startIndex + record + 46 + nameLength)]
                    .elementsEqual(bytes)
            {
                guard size <= maximumSize, local + 30 <= data.count, data.u32(local) == 0x0403_4B50 else {
                    return nil
                }
                let start = local + 30 + Int(data.u16(local + 26)) + Int(data.u16(local + 28))
                guard start + packed <= data.count else { return nil }
                let content = data[(data.startIndex + start)..<(data.startIndex + start + packed)]

                switch method {
                case 0: return Data(content)
                case 8: return inflate(content, size: size)
                default: return nil
                }
            }

            record = next
        }

        return nil
    }

    private static func inflate(_ packed: Data, size: Int) -> Data? {
        guard size > 0 else { return nil }

        var out = Data(count: size)
        let written = out.withUnsafeMutableBytes { target in
            packed.withUnsafeBytes { source in
                // ZLIB here is raw deflate, what zip stores
                compression_decode_buffer(
                    target.bindMemory(to: UInt8.self).baseAddress!, size,
                    source.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_ZLIB)
            }
        }

        return written == size ? out : nil
    }
}

extension Data {

    fileprivate func u16(_ offset: Int) -> UInt16 {
        UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    fileprivate func u32(_ offset: Int) -> UInt32 {
        UInt32(u16(offset)) | UInt32(u16(offset + 2)) << 16
    }
}
