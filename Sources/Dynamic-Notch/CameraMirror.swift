import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

private final class MirrorSession: ObservableObject {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "local.dynamic-notch.camera")
    private var ticket = UUID()
    private let photoOutput = AVCapturePhotoOutput()
    private var captureDelegate: SnapshotDelegate?
    @Published private(set) var snapshotAvailable = false
    @Published private(set) var takingSnapshot = false
    @Published private(set) var running = false
    @Published private(set) var starting = false
    @Published private(set) var error: String?
    @Published private(set) var devices: [AVCaptureDevice] = []
    @Published var deviceID = ""

    func select(_ id: String) {
        guard id != deviceID else { return }
        deviceID = id
        if running { stop(); start() }
    }

    private func prepare(_ request: UUID) {
        devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                                   mediaType: .video, position: .unspecified).devices
        if !devices.contains(where: { $0.uniqueID == deviceID }) {
            deviceID = AVCaptureDevice.default(for: .video)?.uniqueID ?? devices.first?.uniqueID ?? ""
        }
        run(request, device: devices.first { $0.uniqueID == deviceID } ?? AVCaptureDevice.default(for: .video))
    }

    func start() {
        guard !starting, !running else { return }
        starting = true
        error = nil
        let request = UUID()
        ticket = request
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            prepare(request)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.ticket == request else { return }
                    if granted { self.prepare(request) }
                    else { self.fail("Camera access is off.") }
                }
            }
        default:
            fail("Camera access is off.")
        }
    }

    func stop() {
        ticket = UUID()
        running = false
        starting = false
        let session = self.session
        queue.async {
            if session.isRunning { session.stopRunning() }
        }
    }

    func snapshot(mirrored: Bool) {
        guard running, snapshotAvailable, !takingSnapshot else { return }
        error = nil
        takingSnapshot = true
        let request = ticket
        let receiver = SnapshotDelegate { [weak self] data in
            DispatchQueue.main.async {
                guard let self else { return }
                self.takingSnapshot = false
                self.queue.async { self.captureDelegate = nil }
                guard self.ticket == request else { return }
                if let data {
                    let save = NSSavePanel()
                    save.allowedContentTypes = [.jpeg]
                    save.nameFieldStringValue = "Dynamic Notch Snapshot.jpg"
                    if save.runModal() == .OK, let url = save.url {
                        do { try data.write(to: url, options: .atomic) }
                        catch { self.error = error.localizedDescription }
                    }
                } else {
                    self.error = "Couldn’t capture a snapshot."
                }
            }
        }
        queue.async {
            guard self.session.isRunning, let connection = self.photoOutput.connection(with: .video),
                  self.photoOutput.availablePhotoCodecTypes.contains(.jpeg) else {
                receiver.complete(nil)
                return
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirrored
            }
            self.captureDelegate = receiver
            self.photoOutput.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]),
                                          delegate: receiver)
        }
    }

    private func run(_ request: UUID, device: AVCaptureDevice?) {
        queue.async { [weak self] in
            guard let self else { return }
            let session = self.session
            if (session.inputs.first as? AVCaptureDeviceInput)?.device.uniqueID != device?.uniqueID || session.inputs.isEmpty {
                guard let device, let input = try? AVCaptureDeviceInput(device: device) else {
                    DispatchQueue.main.async {
                        if self.ticket == request { self.fail("No available camera.") }
                    }
                    return
                }
                session.beginConfiguration()
                let existing = session.inputs
                existing.forEach(session.removeInput)
                guard session.canAddInput(input) else {
                    existing.filter(session.canAddInput).forEach(session.addInput)
                    session.commitConfiguration()
                    DispatchQueue.main.async {
                        if self.ticket == request { self.fail("Couldn’t switch to that camera.") }
                    }
                    return
                }
                session.addInput(input)
                if !session.outputs.contains(where: { $0 === self.photoOutput }), session.canAddOutput(self.photoOutput) {
                    session.addOutput(self.photoOutput)
                }
                if session.canSetSessionPreset(.high) { session.sessionPreset = .high }
                session.commitConfiguration()
            }
            session.startRunning()
            let running = session.isRunning
            let canTakePhoto = self.photoOutput.connection(with: .video) != nil &&
                self.photoOutput.availablePhotoCodecTypes.contains(.jpeg)
            DispatchQueue.main.async {
                guard self.ticket == request else { return }
                self.starting = false
                self.running = running
                self.snapshotAvailable = running && canTakePhoto
                if !running { self.error = "Couldn’t start the camera." }
            }
        }
    }

    private func fail(_ message: String) {
        starting = false
        error = message
    }
}

private final class SnapshotDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    let complete: (Data?) -> Void
    private var photo: Data?

    init(complete: @escaping (Data?) -> Void) { self.complete = complete }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if error == nil { self.photo = photo.fileDataRepresentation() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
                     error: Error?) {
        complete(error == nil ? photo : nil)
    }
}

private struct CameraSurface: NSViewRepresentable {
    let session: AVCaptureSession
    let mirrored: Bool

    func makeNSView(context: Context) -> Preview {
        let view = Preview()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: Preview, context: Context) {
        guard let layer = view.layer as? AVCaptureVideoPreviewLayer, let connection = layer.connection,
              connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = mirrored
    }

    final class Preview: NSView {
        override func layout() {
            super.layout()
            layer?.frame = bounds
        }
    }
}

struct CameraMirror: View {
    let expanded: Bool
    let dismiss: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion
    @StateObject private var mirror = MirrorSession()
    @AppStorage("Notch.cameraMirrored") private var mirrored = true
    @AppStorage("Notch.cameraFit") private var compactSize = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionLabel("Mirror", icon: "video")
                Spacer()
                if mirror.running {
                    if mirror.devices.count > 1 {
                        Picker("Camera", selection: Binding(get: { mirror.deviceID }, set: mirror.select)) {
                            ForEach(mirror.devices, id: \.uniqueID) { Text($0.localizedName).tag($0.uniqueID) }
                        }.labelsHidden().frame(maxWidth: 170)
                    }
                    Menu {
                        Toggle("Mirror video", isOn: $mirrored)
                        Toggle("Compact preview", isOn: $compactSize)
                    } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Preview options") }
                    .menuStyle(.borderlessButton).fixedSize()
                    if mirror.snapshotAvailable {
                        IconAction("Save camera snapshot", icon: "camera") { mirror.snapshot(mirrored: mirrored) }
                            .disabled(mirror.takingSnapshot)
                    }
                }
                IconAction("Close camera mirror", icon: "xmark") {
                    mirror.stop()
                    dismiss()
                }
            }
            if mirror.running {
                if let error = mirror.error { Text(error).font(.caption).foregroundStyle(peach) }
                CameraSurface(session: mirror.session, mirrored: mirrored)
                    .frame(maxWidth: compactSize ? 250 : .infinity)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityLabel("Live camera preview")
                    .transition(.opacity)
            } else if mirror.starting {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Starting camera…").font(.system(size: 11)).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black.opacity(0.36), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .transition(.opacity)
            } else {
                Text(mirror.error ?? "Preview your camera framing.")
                    .foregroundStyle(muted)
                    .font(.system(size: 11))
                if mirror.error != nil {
                    Action("Try Again", icon: "video", action: mirror.start)
                }
                if AVCaptureDevice.authorizationStatus(for: .video) == .denied {
                    Button("Camera Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .dynamicNotchCard()
        .animation(reduceMotion ? nil : NotchMotion.route, value: mirror.running)
        .onChange(of: expanded, initial: true) { _, open in
            if open { mirror.start() }
            else { mirror.stop() }
        }
        .onDisappear { mirror.stop() }
    }
}
