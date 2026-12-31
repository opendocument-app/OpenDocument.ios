import UIKit
import UniformTypeIdentifiers

/// A picture as a document takes it: PNG, JPEG or GIF, upright, and no larger than a page needs.
struct InsertedPicture {

    let data: Data
    /// The mime type.
    let type: String
    /// In pixels.
    let pixels: CGSize

    /// odrcore takes 10 MiB; a document that is mailed wants less.
    private static let dataLimit = 5 * 1024 * 1024
    /// The longest side of a picture written anew, sharp across a printed page.
    private static let sideLimit: CGFloat = 2400

    /// Nil where the system cannot read `data` as a picture.
    init?(data: Data) {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }

        let size = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)

        // these keep their transparency and motion
        if data.count <= Self.dataLimit, let type = Self.keptType(of: data) {
            self.data = data
            self.type = type
            pixels = size

            return
        }

        // a photo may be HEIC, which no office reads, or lie on its side with a note to turn it
        let scale = min(1, Self.sideLimit / max(size.width, size.height))
        let target = CGSize(
            width: max((size.width * scale).rounded(), 1), height: max((size.height * scale).rounded(), 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let jpeg = UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.85) {
            context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard jpeg.count <= Self.dataLimit else { return nil }

        self.data = jpeg
        type = "image/jpeg"
        pixels = target
    }

    private static func keptType(of data: Data) -> String? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if data.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "image/gif" }

        return nil
    }

    /// In points: its own size at 96 dpi, within 60% of the page's width and 40% of its height.
    func size(on page: CGSize?) -> CGSize {
        let page = page ?? CGSize(width: 595, height: 842)
        let natural = CGSize(width: pixels.width * 0.75, height: pixels.height * 0.75)
        let scale = min(1, page.width * 0.6 / natural.width, page.height * 0.4 / natural.height)

        return CGSize(width: max(natural.width * scale, 1), height: max(natural.height * scale, 1))
    }
}
