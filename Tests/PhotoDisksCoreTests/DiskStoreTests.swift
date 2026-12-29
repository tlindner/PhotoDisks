import XCTest
@testable import PhotoDisksCore

final class DiskStoreTests: XCTestCase {
    var folder: URL!
    var store: DiskStore!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = DiskStore(folder: folder)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func files() throws -> [String: String] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .reduce(into: [:]) { $0[$1.lastPathComponent] = try String(contentsOf: $1, encoding: .utf8) }
    }
    @discardableResult func shoot(_ n: Int, _ text: String) throws -> DiskStore.Saved {
        let expected = store.nextName(for: n)
        let saved = try store.save(Data(text.utf8), number: n)
        XCTAssertEqual(saved.url.lastPathComponent, expected)
        return saved
    }

    func testFrontBackExtras() throws {
        try shoot(1, "a")
        XCTAssertEqual(try files(), ["001.jpg": "a"])
        try shoot(1, "b")
        XCTAssertEqual(try files(), ["001 front.jpg": "a", "001 back.jpg": "b"])
        try shoot(1, "c"); try shoot(1, "d"); try shoot(2, "e")
        XCTAssertEqual(try files(), ["001 front.jpg": "a", "001 back.jpg": "b", "001 extra 1.jpg": "c",
                                     "001 extra 2.jpg": "d", "002.jpg": "e"])
        XCTAssertEqual(store.firstFreeNumber(), 3)
    }

    func testNeverOverwritesWhenPlainAndFrontBothExist() throws {
        for (name, text) in [("001.jpg", "p"), ("001 front.jpg", "f"), ("001 back.jpg", "b")] {
            try Data(text.utf8).write(to: folder.appendingPathComponent(name))
        }
        try shoot(1, "x")
        XCTAssertEqual(try files(), ["001.jpg": "p", "001 front.jpg": "f", "001 back.jpg": "b", "001 extra 1.jpg": "x"])
    }

    func testStartNumberIgnoresOtherFiles() throws {
        XCTAssertEqual(store.firstFreeNumber(), 1)
        for name in ["041 back.jpg", "1000.jpg", "IMG_9999.jpg", "2024 notes.txt"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        XCTAssertEqual(store.firstFreeNumber(), 1001)
        XCTAssertEqual(DiskStore.label(7), "007")
    }

    func testUndoRestoresPlainName() throws {
        try shoot(1, "a")
        let trashed = try XCTUnwrap(store.undo(shoot(1, "b")))
        try FileManager.default.removeItem(at: trashed)
        XCTAssertEqual(try files(), ["001.jpg": "a"])
    }

    func testMissingFolderFails() {
        let gone = DiskStore(folder: folder.appendingPathComponent("missing"))
        XCTAssertThrowsError(try gone.save(Data(), number: 1))
    }
}
