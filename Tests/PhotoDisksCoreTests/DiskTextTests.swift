import CoreImage
import XCTest
@testable import PhotoDisksCore

final class DiskTextTests: XCTestCase {
    func crop(_ name: String) throws -> CIImage {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "jpg"))
        let image = try DiskImage.load(Data(contentsOf: url))
        return DiskImage.crop(image, to: try XCTUnwrap(DiskImage.findDisk(in: image)))
    }

    func testReadsPrintedText() throws {
        XCTAssertTrue(DiskText.read(try crop("sleeved-525")).contains("FREE REPLACEMENT IF DEFECTIVE"))
        // This disk is upside down.
        XCTAssertTrue(DiskText.read(try crop("bare-35")).contains("COMPUTER"))
    }

    /// Handwritten "DOS 6.22" is upright; the label's printed WRITE and SAFE are upside down.
    func testReadsHandwritingOnUpsideDownLabel() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/mixed-directions", withExtension: "jpg"))
        let text = DiskText.read(try DiskImage.load(Data(contentsOf: url)))
        XCTAssertTrue(text.contains("DOS 6"), text)
        XCTAssertTrue(text.contains("WRITE"), text)
    }

    func testCaptionRoundTripLeavesPictureUntouched() throws {
        let jpeg = try DiskImage.jpeg(try crop("bare-35"), quality: 0.8)
        let text = "WP51\nPrinter 3 – café"
        let tagged = try DiskText.embed(text, in: jpeg)
        XCTAssertEqual(DiskText.caption(of: tagged), text)
        XCTAssertNil(DiskText.caption(of: jpeg))
        XCTAssertEqual(scan(tagged), scan(jpeg))
    }

    /// The compressed picture data: everything from the start-of-scan marker.
    func scan(_ jpeg: Data) -> Data? {
        jpeg.range(of: Data([0xFF, 0xDA]), options: .backwards).map { jpeg[$0.lowerBound...] }
    }
}
