import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Vision

/// Reads the text on a disk and stores it in a JPEG's caption, where Spotlight and photo apps find it.
public enum DiskText {
    /// Text found in the image, one line per piece. Works whichever way up the disk is.
    ///
    /// Vision reads a whole picture in one direction. Many labels have print facing one way and
    /// handwriting the other, so when the print is upside down it is blanked and the rest read again.
    public static func read(_ image: CIImage) -> String {
        let first = recognize(image)
        let upsideDownPrint = first.filter { isUpsideDown($0) && isPrintedWord($0) }
        guard !upsideDownPrint.isEmpty else { return join(first) }

        let printed = first.filter(isPrintedWord)
        let second = recognize(blank(printed.map(\.boundingBox), in: image))
        let unmatched = first.filter { piece in
            !isPrintedWord(piece) && !second.contains { overlap($0.boundingBox, piece.boundingBox) }
        }
        return join(second + unmatched + printed)
    }

    private static func recognize(_ image: CIImage) -> [VNRecognizedTextObservation] {
        guard let cg = DiskImage.context.createCGImage(image, from: image.extent.integral) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: cg).perform([request])
        return request.results ?? []
    }

    private static func string(_ o: VNRecognizedTextObservation) -> String { o.topCandidates(1).first?.string ?? "" }

    private static func join(_ pieces: [VNRecognizedTextObservation]) -> String {
        pieces.map(string).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func isUpsideDown(_ o: VNRecognizedTextObservation) -> Bool { o.topRight.x < o.topLeft.x }

    /// Handwriting read the wrong way up comes out as digits and symbols, so only plain words count as print.
    private static func isPrintedWord(_ o: VNRecognizedTextObservation) -> Bool {
        let s = string(o)
        return o.confidence >= 0.5 && s.count >= 3 && s.allSatisfy { $0.isLetter || $0 == " " || $0 == "." }
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> Bool {
        let common = a.intersection(b)
        return !common.isNull && common.width * common.height > 0.3 * min(a.width * a.height, b.width * b.height)
    }

    /// Paints over each box (in Vision's 0...1 coordinates) with the average colour around it.
    private static func blank(_ boxes: [CGRect], in image: CIImage) -> CIImage {
        let e = image.extent
        return boxes.reduce(image) { result, box in
            let r = CGRect(x: e.minX + box.minX * e.width, y: e.minY + box.minY * e.height,
                           width: box.width * e.width, height: box.height * e.height).insetBy(dx: -4, dy: -4)
            let average = CIFilter.areaAverage()
            average.inputImage = image
            average.extent = r.insetBy(dx: -10, dy: -10).intersection(e)
            guard let patch = average.outputImage else { return result }
            return patch.clampedToExtent().cropped(to: r.intersection(e)).composited(over: result)
        }
    }

    /// Returns the JPEG with `text` as its caption. The compressed picture itself is not re-encoded.
    public static func embed(_ text: String, in jpeg: Data) throws -> Data {
        let out = NSMutableData()
        let metadata = CGImageMetadataCreateMutable()
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let destination = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil),
              CGImageMetadataSetValueMatchingImageProperty(
                metadata, kCGImagePropertyIPTCDictionary, kCGImagePropertyIPTCCaptionAbstract, text as CFString),
              CGImageDestinationCopyImageSource(destination, source, [
                kCGImageDestinationMetadata: metadata, kCGImageDestinationMergeMetadata: true,
              ] as CFDictionary, nil)
        else { throw DiskImage.Failure.encoding }
        return out as Data
    }

    /// The caption stored in a JPEG, if any.
    public static func caption(of jpeg: Data) -> String? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let all = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let iptc = all[kCGImagePropertyIPTCDictionary] as? [CFString: Any] else { return nil }
        return iptc[kCGImagePropertyIPTCCaptionAbstract] as? String
    }
}
