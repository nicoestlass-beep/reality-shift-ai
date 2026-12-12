import CoreImage
import CoreVideo

/// Exponential moving average on small 8-bit masks, on the CPU (masks are <= 512 px, so this costs
/// well under a millisecond and keeps the Core Image graph per frame bounded).
final class MaskEMA: @unchecked Sendable {
    private var acc: [UInt8] = []
    private var width = 0, height = 0
    /// Weight of the previous frame (0...0.9).
    var retain: Double = 0.45

    /// From raw bytes (row-major, first row = top of the image).
    func update(bytes: UnsafePointer<UInt8>, width w: Int, height h: Int, bytesPerRow: Int, transform: (UInt8) -> UInt8 = { $0 }) -> CIImage? {
        guard w > 0, h > 0 else { return nil }
        if w != width || h != height { acc = [UInt8](repeating: 0, count: w * h); width = w; height = h; return update(bytes: bytes, width: w, height: h, bytesPerRow: bytesPerRow, transform: transform, fresh: true) }
        return update(bytes: bytes, width: w, height: h, bytesPerRow: bytesPerRow, transform: transform, fresh: false)
    }

    private func update(bytes: UnsafePointer<UInt8>, width w: Int, height h: Int, bytesPerRow: Int, transform: (UInt8) -> UInt8, fresh: Bool) -> CIImage? {
        let keep = fresh ? 0 : Int(max(0, min(0.9, retain)) * 256)
        let take = 256 - keep
        acc.withUnsafeMutableBufferPointer { out in
            for y in 0..<h {
                let row = bytes + y * bytesPerRow
                let o = y * w
                for x in 0..<w {
                    let v = Int(transform(row[x]))
                    out[o + x] = UInt8((Int(out[o + x]) * keep + v * take) >> 8)
                }
            }
        }
        let data = Data(acc)
        return CIImage(bitmapData: data, bytesPerRow: w, size: CGSize(width: w, height: h), format: .L8, colorSpace: nil)
    }

    func update(pixelBuffer pb: CVPixelBuffer) -> CIImage? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        return update(bytes: base.assumingMemoryBound(to: UInt8.self),
                      width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb),
                      bytesPerRow: CVPixelBufferGetBytesPerRow(pb))
    }

    func reset() { acc = []; width = 0; height = 0 }
}
