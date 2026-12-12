import CoreImage
import CoreVideo
#if canImport(MediaPipeTasksVision)
import MediaPipeTasksVision
#endif

/// MediaPipe "selfie multiclass 256x256" segmenter (Apache-2.0): per-pixel classes
/// 0 background, 1 hair, 2 body skin, 3 face skin, 4 clothes, 5 others (accessories / held items).
/// This is what makes hair recolor, skin tone and clothes recolor possible locally: Apple's Vision
/// only offers a whole-person mask on live video.
///
/// The model file is NOT committed: run `scripts/download_models.sh` (puts
/// `selfie_multiclass_256x256.tflite` in Resources/Models). Without it the app runs Vision-only
/// and the UI marks hair / clothes / skin edits as unavailable.
final class MultiClassSegmenter: @unchecked Sendable {
    struct ClassMasks {
        var hair: CIImage?
        var bodySkin: CIImage?
        var faceSkin: CIImage?
        var clothes: CIImage?
        var others: CIImage?
    }

    private let emas: [UInt8: MaskEMA] = [1: MaskEMA(), 2: MaskEMA(), 3: MaskEMA(), 4: MaskEMA(), 5: MaskEMA()]
    var smoothing: Double = 0.45 { didSet { emas.values.forEach { $0.retain = smoothing } } }

    #if canImport(MediaPipeTasksVision)
    private var segmenter: ImageSegmenter?
    private var lastTimestamp = -1
    #endif

    private(set) var isAvailable = false
    private(set) var loadError: String?

    init() {
        #if canImport(MediaPipeTasksVision)
        guard let path = Bundle.main.path(forResource: "selfie_multiclass_256x256", ofType: "tflite") else {
            loadError = "Modèle selfie_multiclass_256x256.tflite absent (lancez scripts/download_models.sh)."
            return
        }
        // MediaPipe Tasks 1.4 Swift API: value-type options built by initializer.
        let options = ImageSegmenterOptions(
            baseOptions: BaseOptions(modelAssetPath: path, delegate: .gpu),
            runningMode: .video,
            outputConfidenceMasks: false,
            outputCategoryMask: true
        )
        do {
            segmenter = try ImageSegmenter(options: options)
            isAvailable = true
        } catch {
            loadError = "MediaPipe: \(error.localizedDescription)"
        }
        #else
        loadError = "MediaPipeTasksVision non lié au projet."
        #endif
    }

    func segment(_ pixelBuffer: CVPixelBuffer, timestampMs: Int) -> ClassMasks? {
        #if canImport(MediaPipeTasksVision)
        guard let segmenter, timestampMs > lastTimestamp else { return nil }
        lastTimestamp = timestampMs
        guard let image = try? MPImage(pixelBuffer: pixelBuffer),
              let result = try? segmenter.segment(videoFrame: image, timestampInMilliseconds: timestampMs),
              let mask = result.categoryMask else { return nil }
        let w = mask.width, h = mask.height
        let data = mask.uint8Elements
        guard data.count >= w * h else { return nil }
        func cls(_ c: UInt8) -> CIImage? {
            emas[c]?.update(bytes: data, width: w, height: h, bytesPerRow: w) { $0 == c ? 255 : 0 }
        }
        return ClassMasks(hair: cls(1), bodySkin: cls(2), faceSkin: cls(3), clothes: cls(4), others: cls(5))
        #else
        return nil
        #endif
    }
}
