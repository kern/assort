import AppKit
import PDFKit
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// The start of a file, in forms any agent can use: some text, a picture, or both.
/// Without this, agents have to find their own way to read PDFs, Word files and iPhone photos.
enum Preview {
    private static let textLimit = 2_000, imageSize = 1_024

    static func text(of file: URL) -> String? {
        let type = UTType(filenameExtension: file.pathExtension)
        var text: String?
        if type?.conforms(to: .pdf) == true {
            guard let document = PDFDocument(url: file) else { return nil }
            text = (0..<min(3, document.pageCount)).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        } else if let format = documents[file.pathExtension.lowercased()] {
            text = try? NSAttributedString(url: file, options: [.documentType: format], documentAttributes: nil).string
        } else if type == nil || type!.conforms(to: .text) || type!.conforms(to: .data), let start = start(of: file) {
            text = start
        }
        let trimmed = text?.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: "\n")
        return trimmed.flatMap { $0.isEmpty ? nil : String($0.prefix(textLimit)) }
    }

    /// Saves a picture of the file as a JPEG. False if it has no picture worth showing.
    static func saveImage(of file: URL, to target: URL) async -> Bool {
        var image: CGImage?
        if UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true, let source = CGImageSourceCreateWithURL(file as CFURL, nil) {
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                                                    kCGImageSourceThumbnailMaxPixelSize: imageSize] as CFDictionary)
        }
        if image == nil {
            let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: imageSize, height: imageSize), scale: 1, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
        guard let image, let output = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(output)
    }

    private static let documents: [String: NSAttributedString.DocumentType] =
        ["rtf": .rtf, "rtfd": .rtfd, "doc": .docFormat, "docx": .officeOpenXML, "odt": .openDocument]

    /// Plain text only: anything with a zero byte, or that isn't valid UTF-8, is something else.
    private static func start(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file), let data = try? handle.read(upToCount: textLimit * 4), !data.contains(0) else { return nil }
        // The cut may fall inside a character, so allow for a few missing bytes.
        return (0...3).lazy.compactMap { String(data: data.dropLast($0), encoding: .utf8) }.first
    }
}
