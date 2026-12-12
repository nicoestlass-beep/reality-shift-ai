import AVFoundation
import CoreImage
import Photos
import UIKit

/// Visible "AI-modified" notice burned into every captured photo and video.
enum AINotice {
    static let text = "Modifié par IA · Reality Shift"

    static func badge(for size: CGSize) -> CIImage? {
        let fontSize = max(14, size.width * 0.032)
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pad = fontSize * 0.6
        let badgeSize = CGSize(width: textSize.width + pad * 2, height: textSize.height + pad)
        let renderer = UIGraphicsImageRenderer(size: badgeSize)
        let img = renderer.image { _ in
            UIColor.black.withAlphaComponent(0.55).setFill()
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: badgeSize), cornerRadius: badgeSize.height / 2).fill()
            (text as NSString).draw(at: CGPoint(x: pad, y: pad / 2), withAttributes: attrs)
        }
        guard let cg = img.cgImage else { return nil }
        let margin = size.width * 0.03
        return CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: margin, y: margin))
    }

    static func stamp(_ image: CIImage) -> CIImage {
        guard let b = badge(for: image.extent.size) else { return image }
        return b.transformed(by: CGAffineTransform(translationX: image.extent.minX, y: image.extent.minY))
            .composited(over: image).cropped(to: image.extent)
    }
}

/// Local gallery (app sandbox, never uploaded). Deletable from Settings.
enum Gallery {
    static var directory: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Gallery", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static func newURL(ext: String) -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        return directory.appendingPathComponent("RealityShift-\(f.string(from: Date())).\(ext)")
    }
    static func items() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return urls.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
    static func deleteAll() { try? FileManager.default.removeItem(at: directory) }

    /// Optional copy to Photos (add-only permission), only on explicit user action.
    static func saveToPhotos(_ url: URL) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                if url.pathExtension == "mov" || url.pathExtension == "mp4" {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                } else {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
                }
            }
            return true
        } catch { return false }
    }
}

enum PhotoCapture {
    static func save(_ image: CIImage, context: CIContext) -> URL? {
        let stamped = AINotice.stamp(image)
        let url = Gallery.newURL(ext: "jpg")
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        do {
            try context.writeJPEGRepresentation(of: stamped, to: url, colorSpace: space,
                                                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9])
            return url
        } catch { return nil }
    }
}

/// Records the RENDERED frames (what the user sees) with the AI notice burned in. H.264, no audio.
final class MediaRecorder: @unchecked Sendable {
    let url: URL
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let context: CIContext
    private let queue = DispatchQueue(label: "rsai.recorder")
    private var started = false
    private var badge: CIImage?
    private var finished = false

    init(size: CGSize, context: CIContext) throws {
        url = Gallery.newURL(ext: "mov")
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000],
        ])
        input.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ])
        guard writer.canAdd(input) else { throw NSError(domain: "rsai.recorder", code: 1) }
        writer.add(input)
        self.context = context
        badge = AINotice.badge(for: size)
    }

    func append(_ image: CIImage, at time: CMTime) {
        queue.async { [self] in
            guard !finished else { return }
            if !started {
                guard writer.startWriting() else { return }
                writer.startSession(atSourceTime: time)
                started = true
            }
            guard input.isReadyForMoreMediaData, let pool = adaptor.pixelBufferPool else { return }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let pb else { return }
            let frame = badge.map { $0.composited(over: image) } ?? image
            context.render(frame, to: pb)
            adaptor.append(pb, withPresentationTime: time)
        }
    }

    func finish() async -> URL? {
        await withCheckedContinuation { cont in
            queue.async { [self] in
                finished = true
                guard started else { cont.resume(returning: nil); return }
                input.markAsFinished()
                writer.finishWriting { cont.resume(returning: self.writer.status == .completed ? self.url : nil) }
            }
        }
    }
}
