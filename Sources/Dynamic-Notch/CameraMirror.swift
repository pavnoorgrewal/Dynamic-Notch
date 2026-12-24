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
    private var observers: [NSObjectProtocol] = []

    @Published private(set) var snapshotAvailable = false
    @Published private(set) var takingSnapshot = false
    @Published private(set) var running = false
    @Published private(set) var starting = false
    @Published private(set) var interrupted = false
    @Published private(set) var error: String?
    @Published private(set) var devices: [AVCaptureDevice] = []
    @Published var deviceID = ""

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification,
            object: session, queue: .main
        ) { [weak self] _ in
            self?.interrupted = true
            self?.error = "Camera is in use by another app."
        })
        observers.append(center.addObserver(
            forName: AVCaptureSession.interruptionEndedNotification,
            object: session, queue: .main
        ) { [weak self] _ in
            self?.interrupted = false
            self?.error = nil
        })
        observers.append(center.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil, queue: .main
        ) { [weak self] notification in
            guard let self,
                  let device = notification.object as? AVCaptureDevice,
                  device.uniqueID == self.deviceID else { return }
            self.stop()
            self.error = "Camera disconnected."
        })
        observers.append(center.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.stopImmediately()
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        let session = self.session
        if session.isRunning { session.stopRunning() }
    }

    func select(_ id: String) {
        guard id != deviceID else { return }
        deviceID = id
        if running {
            stop()
            start()
        }
    }

    private func prepare(_ request: UUID) {
        devices = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
            mediaType: .video,
            position: .unspecified
        ).devices
        if !devices.contains(where: { $0.uniqueID == deviceID }) {
            deviceID = AVCaptureDevice.default(for: .video)?.uniqueID ?? devices.first?.uniqueID ?? ""
        }
        guard !devices.isEmpty else {
            fail("No camera found on this Mac.")
            return
        }
        run(request, device: devices.first { $0.uniqueID == deviceID } ?? AVCaptureDevice.default(for: .video))
    }

    func start() {
        guard !starting, !running else { return }
        starting = true
        interrupted = false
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
                    else { self.fail("Camera access is off. Enable it in System Settings → Privacy & Security → Camera.") }
                }
            }
        case .denied:
            fail("Camera access is off. Enable it in System Settings → Privacy & Security → Camera.")
        case .restricted:
            fail("Camera access is restricted on this Mac.")
        @unknown default:
            fail("Camera access is unavailable.")
        }
    }

    func stop() {
        ticket = UUID()
        running = false
        starting = false
        interrupted = false
        snapshotAvailable = false
        let session = self.session
        queue.async {
            if session.isRunning { session.stopRunning() }
        }
    }

    private func stopImmediately() {
        ticket = UUID()
        running = false
        starting = false
        if session.isRunning { session.stopRunning() }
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
            self.photoOutput.capturePhoto(
                with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]),
                delegate: receiver
            )
        }
    }

    private func run(_ request: UUID, device: AVCaptureDevice?) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.ticket == request else { return }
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
            guard self.ticket == request else { return }
            session.startRunning()
            // Re-check ticket after synchronous startRunning so rapid closes always stop capture.
            if self.ticket != request {
                if session.isRunning { session.stopRunning() }
                return
            }
            let running = session.isRunning
            let canTakePhoto = self.photoOutput.connection(with: .video) != nil &&
                self.photoOutput.availablePhotoCodecTypes.contains(.jpeg)
            DispatchQueue.main.async {
                guard self.ticket == request else {
                    self.queue.async { if session.isRunning { session.stopRunning() } }
                    return
                }
                self.starting = false
                self.running = running
                self.snapshotAvailable = running && canTakePhoto
                if !running { self.error = "Couldn’t start the camera." }
            }
        }
    }

    private func fail(_ message: String) {
        starting = false
        running = false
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
    let fitAspect: Bool

    func makeNSView(context: Context) -> Preview {
        let view = Preview()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = fitAspect ? .resizeAspect : .resizeAspectFill
        view.layer = layer
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: Preview, context: Context) {
        guard let layer = view.layer as? AVCaptureVideoPreviewLayer else { return }
        let targetGravity: AVLayerVideoGravity = fitAspect ? .resizeAspect : .resizeAspectFill
        if layer.videoGravity != targetGravity { layer.videoGravity = targetGravity }
        guard let connection = layer.connection, connection.isVideoMirroringSupported else { return }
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
    var embedded = false
    @Environment(\.notchMotionReduced) private var reduceMotion
    @StateObject private var mirror = MirrorSession()
    @AppStorage("Notch.cameraMirrored") private var mirrored = true
    @AppStorage("Notch.cameraFit") private var compactSize = false

    private var previewShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
    }

    var body: some View {
        ZStack(alignment: .top) {
            previewContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.62), in: previewShape)
                .clipShape(previewShape)
                .overlay {
                    previewShape.strokeBorder(.white.opacity(0.11), lineWidth: 0.75)
                        .allowsHitTesting(false)
                }

            floatingControls
                .padding(8)
        }
        .padding(embedded ? 8 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(CameraEmbeddedModifier(enabled: embedded))
        .animation(reduceMotion ? nil : NotchMotion.route, value: mirror.running)
        .animation(reduceMotion ? nil : NotchMotion.selection, value: compactSize)
        .onChange(of: expanded, initial: true) { _, open in
            if open { mirror.start() }
            else { mirror.stop() }
        }
        .onDisappear { mirror.stop() }
    }

    @ViewBuilder private var previewContent: some View {
        if mirror.running {
            ZStack(alignment: .bottom) {
                CameraSurface(session: mirror.session, mirrored: mirrored, fitAspect: compactSize)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Live camera preview")
                    .transition(.opacity)
                if let error = mirror.error {
                    Text(error)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.65), in: Capsule())
                        .padding(.bottom, 8)
                }
            }
        } else if mirror.starting {
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Starting camera…")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.opacity)
        } else {
            CameraUnavailableView(
                message: mirror.error ?? "Camera preview is ready when you open it.",
                denied: AVCaptureDevice.authorizationStatus(for: .video) == .denied,
                showRetry: mirror.error != nil,
                retry: mirror.start
            )
            .padding(.top, 26)
        }
    }

    private var floatingControls: some View {
        HStack(spacing: 6) {
            // Status badge on left.
            HStack(spacing: 5) {
                Circle()
                    .fill(mirror.running && !mirror.interrupted ? Color(red: 0.22, green: 0.88, blue: 0.44) : Color.white.opacity(0.38))
                    .frame(width: 6, height: 6)
                Text(mirror.running && !mirror.interrupted ? "Live" : "Camera")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.50), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }

            Spacer(minLength: 6)

            // Minimal floating pill controls.
            if mirror.running {
                HStack(spacing: 3) {
                    cameraControl(
                        mirrored ? "Disable mirror" : "Mirror video",
                        symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                        active: mirrored
                    ) { mirrored.toggle() }

                    cameraControl(
                        compactSize ? "Fill frame" : "Fit frame",
                        symbol: compactSize ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left",
                        active: compactSize
                    ) { compactSize.toggle() }

                    if mirror.devices.count > 1 {
                        Menu {
                            ForEach(mirror.devices, id: \.uniqueID) { device in
                                Button {
                                    mirror.select(device.uniqueID)
                                } label: {
                                    if device.uniqueID == mirror.deviceID {
                                        Label(device.localizedName, systemImage: "checkmark")
                                    } else {
                                        Text(device.localizedName)
                                    }
                                }
                            }
                        } label: {
                            Image(systemName: "camera.rotate")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.90))
                                .frame(width: 22, height: 22)
                                .contentShape(Circle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Select camera")
                        .accessibilityLabel("Select camera")
                    }

                    if mirror.snapshotAvailable {
                        cameraControl("Save snapshot", symbol: "camera.fill", active: false) {
                            mirror.snapshot(mirrored: mirrored)
                        }
                        .disabled(mirror.takingSnapshot)
                    }
                }
                .padding(2.5)
                .background(.black.opacity(0.50), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
            }

            Button {
                mirror.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 24, height: 24)
                    .background(.black.opacity(0.50), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
            }
            .buttonStyle(.plain)
            .help("Close camera mirror")
            .accessibilityLabel("Close camera mirror")
        }
    }

    private func cameraControl(_ label: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.white.opacity(0.84))
                .frame(width: 22, height: 22)
                .background(active ? Color.white.opacity(0.22) : Color.clear, in: Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct CameraUnavailableView: View {
    let message: String
    let denied: Bool
    let showRetry: Bool
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: denied ? "video.slash.fill" : "camera.fill")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Color(red: 0.72, green: 0.63, blue: 1.0).opacity(0.85))
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.70))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
            HStack(spacing: 8) {
                if showRetry {
                    Button("Try Again", action: retry)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                if denied {
                    Button("Camera Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CameraEmbeddedModifier: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.dynamicNotchCard() }
        else { content }
    }
}
