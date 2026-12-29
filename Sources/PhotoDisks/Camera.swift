import AVFoundation

/// Owns the capture session. Session work happens on `queue`; callbacks arrive on the main queue.
final class Camera: NSObject, AVCapturePhotoCaptureDelegate {
    struct Device: Identifiable, Hashable { let id: String; let name: String }

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "photodisks.camera")
    private var completion: ((Result<Data, Error>) -> Void)?

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func devices() -> [Device] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.continuityCamera, .external, .builtInWideAngleCamera],
            mediaType: .video, position: .unspecified
        ).devices
            .sorted { $0.isContinuityCamera && !$1.isContinuityCamera }
            .map { Device(id: $0.uniqueID, name: $0.localizedName) }
    }

    func start(_ id: String, done: @escaping (Error?) -> Void) {
        queue.async {
            var failure: Error?
            do { try self.configure(id) } catch { failure = error }
            DispatchQueue.main.async { done(failure) }
        }
    }

    func stop() {
        queue.async {
            self.session.stopRunning()
            self.session.inputs.forEach(self.session.removeInput)
        }
    }

    private func configure(_ id: String) throws {
        guard let device = AVCaptureDevice(uniqueID: id) else { throw Failure("That camera is no longer connected.") }
        if session.isRunning { session.stopRunning() }
        let input = try AVCaptureDeviceInput(device: device)

        // The largest frame is the full 4:3 sensor. Starting the session resets the format to
        // 16:9 unless the device stays locked until it is running.
        let format = device.formats.max {
            let a = $0.formatDescription.dimensions, b = $1.formatDescription.dimensions
            return Int(a.width) * Int(a.height) < Int(b.width) * Int(b.height)
        }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }

        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw Failure("\(device.localizedName) cannot be used right now.")
        }
        session.addInput(input)
        if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
        if let format { device.activeFormat = format }
        // Deprecated, but the only way to get 12 MP from an iPhone: its formats list
        // supportedMaxPhotoDimensions of just 1920x1440.
        output.isHighResolutionCaptureEnabled = true
        output.maxPhotoQualityPrioritization = .quality
        session.commitConfiguration()
        if let format { device.activeFormat = format }
        session.startRunning()
        guard session.isRunning else { throw Failure("\(device.localizedName) did not start.") }
    }

    func capture(_ completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async {
            let finish = { (result: Result<Data, Error>) in DispatchQueue.main.async { completion(result) } }
            guard self.completion == nil else { return finish(.failure(Failure("Still taking the last photo."))) }
            guard self.session.isRunning, self.output.connection(with: .video)?.isActive == true else {
                return finish(.failure(Failure("The camera is not running.")))
            }
            self.completion = finish
            let settings = AVCapturePhotoSettings(format: [
                AVVideoCodecKey: AVVideoCodecType.jpeg,
                AVVideoCompressionPropertiesKey: [AVVideoQualityKey: 1.0],
            ])
            settings.isHighResolutionPhotoEnabled = true
            settings.photoQualityPrioritization = .quality
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    private func deliver(_ result: Result<Data, Error>) {
        queue.async {
            self.completion?(result)
            self.completion = nil
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { deliver(.failure(error)) }
        else if let data = photo.fileDataRepresentation() { deliver(.success(data)) }
        else { deliver(.failure(Failure("The camera returned no photo."))) }
    }

    /// Always the last callback; covers captures that ended without a photo (e.g. iPhone unplugged).
    func photoOutput(_ output: AVCapturePhotoOutput,
                     didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: Error?) {
        deliver(.failure(error ?? Failure("The camera returned no photo.")))
    }
}
