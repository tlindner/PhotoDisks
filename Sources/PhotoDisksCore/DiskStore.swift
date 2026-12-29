import Foundation

/// Names and writes the photos in one destination folder.
///
/// First shot of a number:  `001.jpg`
/// Second shot:             `001.jpg` becomes `001 front.jpg`, the new one is `001 back.jpg`
/// After that:              `001 extra 1.jpg`, `001 extra 2.jpg`, ...
///
/// Existing files are never overwritten.
public struct DiskStore: Sendable {
    public struct Saved: Equatable, Sendable {
        public let number: Int
        public let url: URL
        /// Set when this shot caused `001.jpg` to be renamed to `001 front.jpg`.
        public let renamedFrom: URL?
        public let renamedTo: URL?
    }

    public let folder: URL
    private var fm: FileManager { .default }

    public init(folder: URL) { self.folder = folder }

    public static func label(_ number: Int) -> String { String(format: "%03d", number) }

    private func url(_ number: Int, _ suffix: String = "") -> URL {
        folder.appendingPathComponent(Self.label(number) + suffix + ".jpg")
    }

    private func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    /// Where the next shot of `number` goes, and whether the plain file must be renamed first.
    private func plan(_ number: Int) -> (target: URL, rename: (from: URL, to: URL)?) {
        let plain = url(number), front = url(number, " front"), back = url(number, " back")
        var extra = 1
        while exists(url(number, " extra \(extra)")) { extra += 1 }
        let hasPlain = exists(plain), hasFront = exists(front), hasBack = exists(back)

        if !hasPlain && !hasFront && !hasBack && extra == 1 { return (plain, nil) }
        let target = hasBack ? url(number, " extra \(extra)") : back
        return (target, hasPlain && !hasFront ? (plain, front) : nil)
    }

    /// File name the next shot of `number` will get.
    public func nextName(for number: Int) -> String { plan(number).target.lastPathComponent }

    public func save(_ data: Data, number: Int) throws -> Saved {
        let (target, rename) = plan(number)
        // Write first: if this fails, nothing has been renamed.
        try data.write(to: target, options: .withoutOverwriting)
        if let rename {
            do { try fm.moveItem(at: rename.from, to: rename.to) } catch {
                try? fm.removeItem(at: target)
                throw error
            }
        }
        return Saved(number: number, url: target, renamedFrom: rename?.from, renamedTo: rename?.to)
    }

    /// Moves the photo to the Trash and puts a renamed front back to its plain name.
    /// Returns where the photo ended up in the Trash.
    @discardableResult
    public func undo(_ saved: Saved) throws -> URL? {
        var trashed: NSURL?
        try fm.trashItem(at: saved.url, resultingItemURL: &trashed)
        if let from = saved.renamedFrom, let to = saved.renamedTo, exists(to), !exists(from) {
            try fm.moveItem(at: to, to: from)
        }
        return trashed as URL?
    }

    /// One more than the highest numbered photo already in the folder.
    public func firstFreeNumber() -> Int {
        let names = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        let pattern = #/^(\d{3,6})( front| back| extra \d+)?\.jpg$/#.ignoresCase()
        return (names.compactMap { $0.wholeMatch(of: pattern).flatMap { Int($0.1) } }.max() ?? 0) + 1
    }
}
