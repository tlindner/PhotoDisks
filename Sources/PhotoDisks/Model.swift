import AppKit
import AVFoundation
import PhotoDisksCore
import SwiftUI

/// JPEG quality in percent.
enum Quality: Int, CaseIterable, Identifiable {
    case small = 50, standard = 80, best = 95
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .small: "Small (50%)"
        case .standard: "Standard (80%)"
        case .best: "Best (95%)"
        }
    }
}

@MainActor
final class Model: ObservableObject {
    enum Note: Equatable { case info(String), warning(String), error(String) }

    let camera = Camera()
    @Published var devices: [Camera.Device] = []
    @Published var deviceID: String? { didSet { if deviceID != oldValue { startCamera() } } }
    @Published var folder: URL?
    @Published var number = 1
    @Published var busy = false
    @Published var lastImage: NSImage?
    @Published var lastName: String?
    @Published var lastText: String?
    @Published var note: Note?
    @Published private(set) var history: [DiskStore.Saved] = []
    @AppStorage("quality") var quality = Quality.standard
    @AppStorage("autoCrop") var autoCrop = true

    private let defaults = UserDefaults.standard
    private var observers: [NSObjectProtocol] = []

    var store: DiskStore? { folder.map(DiskStore.init) }
    var canShoot: Bool { folder != nil && deviceID != nil && !busy }

    init() {
        if let path = defaults.string(forKey: "folder") {
            var isFolder: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isFolder), isFolder.boolValue {
                use(URL(fileURLWithPath: path))
            }
        }
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDevices() }
            })
        }
        AVCaptureDevice.requestAccess(for: .video) { granted in
            Task { @MainActor in
                if granted { self.refreshDevices() } else {
                    self.note = .error("Allow camera access in System Settings > Privacy & Security > Camera, then reopen the app.")
                }
            }
        }
    }

    func refreshDevices() {
        devices = Camera.devices()
        if let id = deviceID, devices.contains(where: { $0.id == id }) { return }
        // devices() lists iPhones first.
        let remembered = defaults.string(forKey: "camera")
        deviceID = (devices.first { $0.id == remembered } ?? devices.first)?.id
    }

    func pickCamera(_ id: String?) {
        deviceID = id
        defaults.set(id, forKey: "camera")
    }

    private func startCamera() {
        guard let id = deviceID else {
            camera.stop()
            note = .warning("No camera found. Connect your iPhone.")
            return
        }
        camera.start(id) { error in
            MainActor.assumeIsolated {
                if let error { self.note = .error(error.localizedDescription) }
                else if case .info = self.note {} else { self.note = nil }
            }
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = "Choose"
        panel.message = "Choose where the disk photos are saved"
        if panel.runModal() == .OK, let url = panel.url { use(url) }
    }

    private func use(_ url: URL) {
        folder = url
        defaults.set(url.path, forKey: "folder")
        number = DiskStore(folder: url).firstFreeNumber()
        history = []
    }

    func step(_ delta: Int) { number = min(max(number + delta, 0), 999_999) }

    func shoot() {
        guard !busy else { return }
        guard let store else { return chooseFolder() }
        guard deviceID != nil else { return NSSound.beep() }
        busy = true
        let number = number, quality = Double(quality.rawValue) / 100, autoCrop = autoCrop
        camera.capture { result in
            Task { @MainActor in
                do {
                    let shot = try await Self.process(result.get(), store, number, quality, autoCrop)
                    self.finish(shot, number)
                } catch {
                    NSSound.beep()
                    self.note = .error(error.localizedDescription)
                }
                self.busy = false
            }
        }
    }

    private struct Shot: Sendable { let saved: DiskStore.Saved; let jpeg: Data; let missed: Bool }

    private nonisolated static func process(_ data: Data, _ store: DiskStore, _ number: Int,
                                            _ quality: Double, _ autoCrop: Bool) async throws -> Shot {
        let image = try DiskImage.load(data)
        let rect = autoCrop ? DiskImage.findDisk(in: image) : nil
        let picture = rect.map { DiskImage.crop(image, to: $0) } ?? image
        var jpeg = try DiskImage.jpeg(picture, quality: quality)
        let text = DiskText.read(picture)
        // A photo without its caption is still worth saving.
        if !text.isEmpty, let tagged = try? DiskText.embed(text, in: jpeg) { jpeg = tagged }
        return Shot(saved: try store.save(jpeg, number: number), jpeg: jpeg, missed: autoCrop && rect == nil)
    }

    private func finish(_ shot: Shot, _ number: Int) {
        history.append(shot.saved)
        lastImage = NSImage(data: shot.jpeg)
        lastName = shot.saved.url.lastPathComponent
        lastText = DiskText.caption(of: shot.jpeg)
        // Leave the number alone if it was changed while the photo was being processed.
        if self.number == number { step(1) }
        if shot.missed {
            NSSound.beep()
            note = .warning("No disk found, so the whole frame was saved.")
        } else {
            NSSound(named: "Pop")?.play()
            let size = ByteCountFormatter.string(fromByteCount: Int64(shot.jpeg.count), countStyle: .file)
            note = .info(shot.saved.renamedTo.map { "\(size). First photo is now \($0.lastPathComponent)" } ?? size)
        }
    }

    /// Moves the last photo to the Trash and goes back to its number, ready for a retake.
    func undo() {
        guard !busy, let store, let last = history.last else { return }
        do {
            try store.undo(last)
            history.removeLast()
            number = last.number
            lastImage = history.last.flatMap { NSImage(contentsOf: $0.url) }
            lastName = history.last?.url.lastPathComponent
            lastText = history.last.flatMap { try? Data(contentsOf: $0.url) }.flatMap(DiskText.caption)
            note = .info("\(last.url.lastPathComponent) moved to the Trash")
        } catch { note = .error(error.localizedDescription) }
    }
}
