import CoreImage
import XCTest
@testable import PhotoDisksCore

final class DiskImageTests: XCTestCase {
    func photo(_ name: String = "sleeved-525") throws -> CIImage {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "jpg"))
        return try DiskImage.load(Data(contentsOf: url))
    }

    func testFindsSleevedDiskOnWhitePaper() throws {
        let r = try XCTUnwrap(DiskImage.findDisk(in: photo()))
        // Measured by eye from the photo: x 1050...3000, y (from the top) 580...2530.
        XCTAssertEqual(r.center.x - r.width / 2, 1050, accuracy: 30)
        XCTAssertEqual(r.center.x + r.width / 2, 3000, accuracy: 30)
        XCTAssertEqual(3024 - (r.center.y + r.height / 2), 580, accuracy: 30)
        XCTAssertEqual(3024 - (r.center.y - r.height / 2), 2530, accuracy: 30)
    }

    func testLeavesOutStandBehindSmallDisk() throws {
        let r = try XCTUnwrap(DiskImage.findDisk(in: photo("bare-35")))
        // The disk's top edge is 1172 px down; the stand sticks up to about 1131.
        XCTAssertEqual(3024 - (r.center.y + r.height / 2), 1172, accuracy: 18)
        XCTAssertEqual(r.width, 1250, accuracy: 30)
        XCTAssertEqual(r.height, 1350, accuracy: 30)
    }

    func testStraightensTiltedDisk() throws {
        let image = try photo()
        let tilted = image.transformed(by: CGAffineTransform(rotationAngle: 6 * .pi / 180))
        let r = try XCTUnwrap(DiskImage.findDisk(in: tilted))
        XCTAssertEqual(r.angle * 180 / .pi, 6, accuracy: 1)
        let size = DiskImage.crop(tilted, to: r).extent.size
        XCTAssertEqual(size.width, 1970, accuracy: 60)
        XCTAssertEqual(size.height, 1950, accuracy: 60)
    }

    func testBlankFrameHasNoDisk() {
        let blank = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1600, height: 1200))
        XCTAssertNil(DiskImage.findDisk(in: blank))
    }

    func testMinAreaRect() throws {
        let turn = CGAffineTransform(translationX: 100, y: 80).rotated(by: 0.3)
        let corners = [CGPoint(x: -50, y: -20), CGPoint(x: 50, y: -20), CGPoint(x: 50, y: 20), CGPoint(x: -50, y: 20)]
        let points = corners.map { $0.applying(turn) }
        let r = try XCTUnwrap(DiskImage.minAreaRect(points))
        XCTAssertEqual(r.width, 100, accuracy: 0.01)
        XCTAssertEqual(r.height, 40, accuracy: 0.01)
        XCTAssertEqual(r.angle, 0.3, accuracy: 0.001)
        XCTAssertEqual(r.center.x, 100, accuracy: 0.01)
    }

    func testJPEGKeepsPixelSize() throws {
        let image = try photo().cropped(to: CGRect(x: 100, y: 50, width: 640, height: 480))
        let back = try DiskImage.load(DiskImage.jpeg(image, quality: 0.8))
        XCTAssertEqual(back.extent.size, CGSize(width: 640, height: 480))
    }
}
