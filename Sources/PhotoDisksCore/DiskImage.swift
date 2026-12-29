import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import Vision

/// A rectangle, possibly slightly rotated, in image pixels (origin bottom left).
public struct DiskRect: Equatable {
    public var center: CGPoint
    public var width: CGFloat
    public var height: CGFloat
    /// Radians, always within ±45°.
    public var angle: CGFloat
}

public enum DiskImage {
    static let context = CIContext()

    public enum Failure: LocalizedError {
        case unreadable, encoding
        public var errorDescription: String? {
            self == .unreadable ? "The camera returned an unreadable photo." : "The photo could not be encoded."
        }
    }

    public static func load(_ data: Data) throws -> CIImage {
        guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
            throw Failure.unreadable
        }
        return image
    }

    // MARK: Finding the disk

    /// Finds the disk (with its sleeve, if it is in one). Nil when nothing convincing is in the frame.
    public static func findDisk(in image: CIImage) -> DiskRect? {
        let scale = 1024 / max(image.extent.width, image.extent.height)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(small, from: small.extent.integral) else { return nil }

        guard var r = foregroundRect(cg) ?? rectangleRect(cg) else { return nil }
        r.center.x = r.center.x / scale + image.extent.minX
        r.center.y = r.center.y / scale + image.extent.minY
        r.width /= scale
        r.height /= scale
        return r
    }

    private static func plausible(_ r: DiskRect, _ w: Int, _ h: Int) -> Bool {
        let aspect = r.width / max(r.height, 1)
        let share = r.width * r.height / CGFloat(w * h)
        return (0.55...1.8).contains(aspect) && share > 0.03 && share < 0.97
    }

    private static func foregroundRect(_ cg: CGImage) -> DiskRect? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cg)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first,
              let buffer = try? found.generateScaledMaskForImage(forInstances: found.allInstances, from: handler)
        else { return nil }

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent32Float,
              let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        var mask = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            let row = (base + y * stride).assumingMemoryBound(to: Float.self)
            for x in 0..<w { mask[y * w + x] = row[x] > 0.5 }
        }

        // Opening removes thin spurs such as stand clips and segmentation noise.
        let radius = max(w, h) / 100
        mask = spread(spread(mask, w, h, radius, to: false), w, h, radius, to: true)

        guard let blob = bestBlob(mask, w, h) else { return nil }
        // Mask rows run top to bottom; image coordinates run bottom to top.
        guard let loose = minAreaRect(blob.outline.map { CGPoint(x: $0.x, y: CGFloat(h) - $0.y) }) else { return nil }
        let r = trim(loose, mask, w, h)
        guard plausible(r, w, h), CGFloat(blob.area) / (r.width * r.height) > 0.8 else { return nil }
        return r
    }

    /// Pulls each side in past rows or columns that belong to a disk stand rather than the disk.
    ///
    /// Clips fill little of a side. The curved top of a stand can fill two thirds of one, as much as
    /// a sleeve does, but it leaves a gap at both ends, while a disk or sleeve reaches a corner.
    private static func trim(_ r: DiskRect, _ mask: [Bool], _ w: Int, _ h: Int) -> DiskRect {
        struct Line {
            var count = 0, first = Int.max, last = -1
            mutating func add(_ i: Int) { count += 1; first = min(first, i); last = max(last, i) }
            func isDisk(_ length: Int) -> Bool {
                let gap = length * 8 / 100
                return count * 10 > length * 6 && (first <= gap || last >= length - 1 - gap)
            }
        }
        let cols = Int(r.width), rows = Int(r.height)
        guard cols > 10, rows > 10 else { return r }
        let c = cos(r.angle), s = sin(r.angle)
        var col = [Line](repeating: Line(), count: cols), row = [Line](repeating: Line(), count: rows)
        for j in 0..<rows {
            let v = CGFloat(j) + 0.5 - r.height / 2
            for i in 0..<cols {
                let u = CGFloat(i) + 0.5 - r.width / 2
                let x = Int(r.center.x + u * c - v * s), y = Int(CGFloat(h) - (r.center.y + u * s + v * c))
                if x >= 0, x < w, y >= 0, y < h, mask[y * w + x] { col[i].add(j); row[j].add(i) }
            }
        }
        guard let u0 = col.firstIndex(where: { $0.isDisk(rows) }), let u1 = col.lastIndex(where: { $0.isDisk(rows) }),
              let v0 = row.firstIndex(where: { $0.isDisk(cols) }), let v1 = row.lastIndex(where: { $0.isDisk(cols) })
        else { return r }
        let u = CGFloat(u0 + u1 + 1) / 2 - r.width / 2, v = CGFloat(v0 + v1 + 1) / 2 - r.height / 2
        return DiskRect(center: CGPoint(x: r.center.x + u * c - v * s, y: r.center.y + u * s + v * c),
                        width: CGFloat(u1 - u0 + 1), height: CGFloat(v1 - v0 + 1), angle: r.angle)
    }

    private static func rectangleRect(_ cg: CGImage) -> DiskRect? {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 10
        request.minimumSize = 0.2
        request.minimumAspectRatio = 0.55
        request.quadratureTolerance = 15
        guard (try? VNImageRequestHandler(cgImage: cg).perform([request])) != nil else { return nil }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        return (request.results ?? []).lazy.compactMap { o in
            minAreaRect([o.topLeft, o.topRight, o.bottomRight, o.bottomLeft].map { CGPoint(x: $0.x * w, y: $0.y * h) })
        }.first { plausible($0, cg.width, cg.height) }
    }

    /// Sets every pixel within `radius` (box) of a `value` pixel to `value`.
    private static func spread(_ src: [Bool], _ w: Int, _ h: Int, _ radius: Int, to value: Bool) -> [Bool] {
        func pass(_ input: [Bool], lines: Int, length: Int, lineStep: Int, step: Int) -> [Bool] {
            var out = input
            for line in 0..<lines {
                let start = line * lineStep
                var last = Int.min / 2
                for i in 0..<length {
                    if input[start + i * step] == value { last = i }
                    if i - last <= radius { out[start + i * step] = value }
                }
                last = Int.max / 2
                for i in Swift.stride(from: length - 1, through: 0, by: -1) {
                    if input[start + i * step] == value { last = i }
                    if last - i <= radius { out[start + i * step] = value }
                }
            }
            return out
        }
        let across = pass(src, lines: h, length: w, lineStep: w, step: 1)
        return pass(across, lines: w, length: h, lineStep: 1, step: w)
    }

    /// Largest connected region, favouring ones near the middle of the frame.
    private static func bestBlob(_ mask: [Bool], _ w: Int, _ h: Int) -> (area: Int, outline: [CGPoint])? {
        var seen = [Bool](repeating: false, count: w * h)
        var best: (score: CGFloat, area: Int, outline: [CGPoint])?
        for seed in 0..<(w * h) where mask[seed] && !seen[seed] {
            var stack = [seed], area = 0, sx = 0, sy = 0
            var left = [Int](repeating: Int.max, count: h), right = [Int](repeating: -1, count: h)
            seen[seed] = true
            while let p = stack.popLast() {
                let x = p % w, y = p / w
                area += 1; sx += x; sy += y
                left[y] = min(left[y], x); right[y] = max(right[y], x)
                if x > 0, mask[p - 1], !seen[p - 1] { seen[p - 1] = true; stack.append(p - 1) }
                if x < w - 1, mask[p + 1], !seen[p + 1] { seen[p + 1] = true; stack.append(p + 1) }
                if y > 0, mask[p - w], !seen[p - w] { seen[p - w] = true; stack.append(p - w) }
                if y < h - 1, mask[p + w], !seen[p + w] { seen[p + w] = true; stack.append(p + w) }
            }
            let dx = CGFloat(sx) / CGFloat(area) / CGFloat(w) - 0.5
            let dy = CGFloat(sy) / CGFloat(area) / CGFloat(h) - 0.5
            let score = CGFloat(area) * max(0.05, 1 - 1.5 * hypot(dx, dy))
            guard score > best?.score ?? 0 else { continue }
            var outline: [CGPoint] = []
            for y in 0..<h where right[y] >= 0 {
                for cy in [y, y + 1] {
                    outline.append(CGPoint(x: left[y], y: cy))
                    outline.append(CGPoint(x: right[y] + 1, y: cy))
                }
            }
            best = (score, area, outline)
        }
        return best.map { ($0.area, $0.outline) }
    }

    static func minAreaRect(_ points: [CGPoint]) -> DiskRect? {
        let hull = convexHull(points)
        guard hull.count >= 3 else { return nil }
        var best: DiskRect?
        for i in hull.indices {
            let a = hull[i], b = hull[(i + 1) % hull.count]
            var angle = atan2(b.y - a.y, b.x - a.x)
            // Same rectangle every quarter turn; keep the one that is closest to upright.
            angle -= (angle / (.pi / 2)).rounded() * (.pi / 2)
            let c = cos(angle), s = sin(angle)
            let us = hull.map { $0.x * c + $0.y * s }, vs = hull.map { $0.y * c - $0.x * s }
            let u0 = us.min()!, u1 = us.max()!, v0 = vs.min()!, v1 = vs.max()!
            if let b = best, (u1 - u0) * (v1 - v0) >= b.width * b.height { continue }
            let u = (u0 + u1) / 2, v = (v0 + v1) / 2
            best = DiskRect(center: CGPoint(x: u * c - v * s, y: u * s + v * c),
                            width: u1 - u0, height: v1 - v0, angle: angle)
        }
        return best
    }

    private static func convexHull(_ points: [CGPoint]) -> [CGPoint] {
        let p = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        guard p.count > 2 else { return p }
        func half(_ pts: [CGPoint]) -> [CGPoint] {
            var out: [CGPoint] = []
            for q in pts {
                while out.count >= 2 {
                    let a = out[out.count - 2], b = out[out.count - 1]
                    if (b.x - a.x) * (q.y - a.y) - (b.y - a.y) * (q.x - a.x) > 0 { break }
                    out.removeLast()
                }
                out.append(q)
            }
            out.removeLast()
            return out
        }
        return half(p) + half(p.reversed())
    }

    // MARK: Cropping and encoding

    /// Straightens and crops to `rect`, keeping a sliver of margin so edges are not shaved off.
    public static func crop(_ image: CIImage, to rect: DiskRect, margin: CGFloat = 0.002) -> CIImage {
        let pad = max(rect.width, rect.height) * margin
        // Below about a quarter of a degree, resampling costs more sharpness than straightening gains.
        let angle = abs(rect.angle) < 0.0045 ? 0 : rect.angle
        let turn = CGAffineTransform(translationX: rect.center.x, y: rect.center.y)
            .rotated(by: -angle)
            .translatedBy(x: -rect.center.x, y: -rect.center.y)
        let box = CGRect(x: rect.center.x - rect.width / 2, y: rect.center.y - rect.height / 2,
                         width: rect.width, height: rect.height).insetBy(dx: -pad, dy: -pad).integral
        let turned = angle == 0 ? image : image.transformed(by: turn)
        return turned.cropped(to: box.intersection(image.extent))
    }

    public static func jpeg(_ image: CIImage, quality: Double) throws -> Data {
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let data = NSMutableData()
        guard let cg = context.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: space),
              let out = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)
        else { throw Failure.encoding }
        CGImageDestinationAddImage(out, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw Failure.encoding }
        return data as Data
    }
}
