import AVFoundation
import PhotoDisksCore
import SwiftUI

@main
struct PhotoDisksApp: App {
    @StateObject private var model = Model()
    @NSApplicationDelegateAdaptor private var delegate: Delegate

    final class Delegate: NSObject, NSApplicationDelegate {
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    }

    var body: some Scene {
        Window("PhotoDisks", id: "main") {
            ContentView().environmentObject(model).frame(minWidth: 860, minHeight: 600)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Choose Folder…") { model.chooseFolder() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Last Photo") { model.undo() }
                    .keyboardShortcut("z").disabled(model.history.isEmpty || model.busy)
            }
        }
    }
}

struct Preview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}

/// The keyboard shortcut shown inside a button.
struct KeyHint: View {
    let key: String
    init(_ key: String) { self.key = key }
    var body: some View { Text(key).font(.caption).opacity(0.7).fixedSize().accessibilityHidden(true) }
}

struct ContentView: View {
    @EnvironmentObject private var model: Model
    @State private var numberText = "001"
    @State private var keyMonitor: Any?
    @FocusState private var editingNumber: Bool

    var body: some View {
        HStack(spacing: 0) {
            Preview(session: model.camera.session)
                .overlay { if model.devices.isEmpty { Text("No camera").foregroundStyle(.white) } }
            Divider()
            ScrollView { sidebar.padding(16) }.frame(width: 280)
        }
        .onAppear {
            numberText = DiskStore.label(model.number)
            keyMonitor = keyMonitor ?? NSEvent.addLocalMonitorForEvents(matching: .keyDown) { handle($0) ? nil : $0 }
        }
        .onChange(of: model.number) { numberText = DiskStore.label(model.number) }
        .onChange(of: editingNumber) { if !editingNumber { commitNumber() } }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Save to").font(.caption).foregroundStyle(.secondary)
                Button(action: model.chooseFolder) {
                    HStack {
                        Label(model.folder?.lastPathComponent ?? "Choose Folder…", systemImage: "folder")
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        KeyHint("⌘O")
                    }
                }
                .help(model.folder?.path ?? "Choose where photos are saved")
            }

            VStack(spacing: 6) {
                HStack {
                    Button { model.step(-1) } label: {
                        VStack(spacing: 2) { Image(systemName: "minus").frame(height: 14); KeyHint("←") }
                            .frame(width: 24, height: 36)
                    }
                        .accessibilityLabel("Previous number").disabled(model.number == 0)
                    TextField("Number", text: $numberText)
                        .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                        .multilineTextAlignment(.center).textFieldStyle(.plain)
                        .focused($editingNumber)
                        .onSubmit { editingNumber = false }
                    Button { model.step(1) } label: {
                        VStack(spacing: 2) { Image(systemName: "plus").frame(height: 14); KeyHint("→") }
                            .frame(width: 24, height: 36)
                    }
                        .accessibilityLabel("Next number")
                }
                if let store = model.store {
                    Text("Next: \(store.nextName(for: model.number))").font(.callout).foregroundStyle(.secondary)
                }
            }

            Button { commitNumber(); model.shoot() } label: {
                HStack {
                    Label(model.busy ? "Saving…" : "Take Photo", systemImage: "camera.fill").font(.title3)
                    KeyHint("Space")
                }
                .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent).disabled(!model.canShoot)

            if let image = model.lastImage, let name = model.lastName {
                VStack(alignment: .leading, spacing: 6) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 220)
                    HStack {
                        Text(name).font(.callout.weight(.medium))
                        Spacer()
                        Button(action: model.undo) { HStack(spacing: 6) { Text("Undo"); KeyHint("⌘Z") } }
                            .disabled(model.busy)
                            .help("Move this photo to the Trash and go back to its number")
                    }
                    Text(model.lastText ?? "No text found").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(6).textSelection(.enabled).help("Text saved in the photo's caption")
                }
            }
            switch model.note {
            case .info(let text): Text(text).font(.callout).foregroundStyle(.secondary)
            case .warning(let text): Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            case .error(let text): Label(text, systemImage: "xmark.octagon").foregroundStyle(.red)
            case nil: EmptyView()
            }

            Divider()
            Picker("Camera", selection: Binding(get: { model.deviceID }, set: model.pickCamera)) {
                if model.devices.isEmpty { Text("None").tag(String?.none) }
                ForEach(model.devices) { Text($0.name).tag(Optional($0.id)) }
            }
            Picker("Quality", selection: $model.quality) {
                ForEach(Quality.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Crop to the disk", isOn: $model.autoCrop)
        }
    }

    private func commitNumber() {
        if let n = Int(numberText.trimmingCharacters(in: .whitespaces)), (0...999_999).contains(n) { model.number = n }
        numberText = DiskStore.label(model.number)
    }

    /// Returns true when the key was used.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window?.title == "PhotoDisks", event.window?.attachedSheet == nil,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch event.keyCode {
        case 49: // Space
            if event.isARepeat { return true }
            if editingNumber { commitNumber(); editingNumber = false }
            model.shoot()
        case 36, 76: // Return, Enter: finish typing, or take a photo
            if editingNumber { return false }
            if !event.isARepeat { model.shoot() }
        case 126, 124: // Up, Right
            if editingNumber { return false }
            model.step(1)
        case 125, 123: // Down, Left
            if editingNumber { return false }
            model.step(-1)
        default: return false
        }
        return true
    }
}
