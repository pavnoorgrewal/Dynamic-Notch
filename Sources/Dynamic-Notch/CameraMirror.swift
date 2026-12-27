import AppKit
import AVFoundation
import os
import SwiftUI
import UniformTypeIdentifiers

private final class CameraRequests {
    private let active = OSAllocatedUnfairLock<UUID?>(initialState: nil)

    var current: UUID? { active.withLock { $0 } }

    func begin() -> UUID {
        let request = UUID()
        active.withLock { $0 = request }
        return request
    }

    func cancel() { active.withLock { $0 = nil } }

    func includes(_ request: UUID) -> Bool { current == request }
}

final class MirrorSession: ObservableObject {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "local.dynamic-notch.camera")
    private let requests = CameraRequests()
    private let photoOutput = AVCapturePhotoOutput()
    private let authorization: () -> AVAuthorizationStatus
    private let requestAccess: (@escaping @MainActor @Sendable (Bool) -> Void) -> Void
    // Capture delegates and session observers belong to the capture queue.
    private var captureDelegates: [UUID: SnapshotDelegate] = [:]
    private var sessionObservers: [NSObjectProtocol] = []
    private var terminationObserver: NSObjectProtocol?

    @Published private(set) var snapshotAvailable = false
    @Published private(set) var takingSnapshot = false
    @Published private(set) var running = false
    @Published private(set) var starting = false
    @Published private(set) var interrupted = false
    @Published private(set) var permissionDenied = false
    @Published private(set) var error: String?
    @Published private(set) var devices: [AVCaptureDevice] = []
    @Published var deviceID = ""

    init(authorization: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
         requestAccess: @escaping (@escaping @MainActor @Sendable (Bool) -> Void) -> Void = {
             completion in
             AVCaptureDevice.requestAccess(for: .video) { granted in
                 Task { @MainActor in completion(granted) }
             }
         }) {
        self.authorization = authorization
        self.requestAccess = requestAccess
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.requests.cancel()
            self.queue.sync { self.stopSession() }
        }
    }

    deinit {
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        requests.cancel()
        let session = self.session
        let observers = sessionObservers
        queue.async {
            observers.forEach(NotificationCenter.default.removeObserver)
            if session.isRunning { session.stopRunning() }
        }
    }

    @MainActor
    func select(_ id: String) {
        guard id != deviceID else { return }
        deviceID = id
        if running || starting {
            stop()
            start()
        }
    }

    private func prepare(_ request: UUID) {
        guard requests.includes(request) else { return }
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

    @MainActor
    func start() {
        guard !starting, !running else { return }
        starting = true
        interrupted = false
        permissionDenied = false
        error = nil
        let request = requests.begin()
        switch authorization() {
        case .authorized:
            prepare(request)
        case .notDetermined:
            requestAccess { [weak self] granted in
                guard let self, self.requests.includes(request) else { return }
                if granted { self.prepare(request) }
                else {
                    self.permissionDenied = true
                    self.fail("Allow camera access in Privacy & Security to use the mirror.")
                }
            }
        case .denied:
            permissionDenied = true
            fail("Allow camera access in Privacy & Security to use the mirror.")
        case .restricted:
            fail("Camera access is restricted on this Mac.")
        @unknown default:
            fail("Camera access is unavailable.")
        }
    }

    func stop() {
        requests.cancel()
        running = false
        starting = false
        interrupted = false
        snapshotAvailable = false
        takingSnapshot = false
        queue.async { [self] in stopSession() }
    }

    private func stopSession() {
        sessionObservers.forEach(NotificationCenter.default.removeObserver)
        sessionObservers.removeAll()
        if session.isRunning { session.stopRunning() }
    }

    private func observe(_ request: UUID, device: AVCaptureDevice) {
        let center = NotificationCenter.default
        sessionObservers = [
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification,
                               object: session, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.requests.includes(request) else { return }
                    self.interrupted = true
                    self.error = "Camera is in use by another app."
                }
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification,
                               object: session, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.requests.includes(request) else { return }
                    self.interrupted = false
                    self.error = nil
                }
            },
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification,
                               object: nil, queue: nil) { [weak self, id = device.uniqueID] notification in
                guard (notification.object as? AVCaptureDevice)?.uniqueID == id else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.requests.includes(request) else { return }
                    self.devices.removeAll { $0.uniqueID == id }
                    self.stop()
                    self.error = "Camera disconnected."
                }
            },
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                               object: session, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.requests.includes(request) else { return }
                    self.stop()
                    self.error = "The camera stopped unexpectedly."
                }
            }
        ]
    }

    func snapshot(mirrored: Bool) {
        guard running, snapshotAvailable, !takingSnapshot,
              let request = requests.current else { return }
        error = nil
        takingSnapshot = true
        let receiver = SnapshotDelegate { [weak self] data in
            guard let self else { return }
            self.queue.async { self.captureDelegates.removeValue(forKey: request) }
            DispatchQueue.main.async {
                guard self.requests.includes(request) else { return }
                self.takingSnapshot = false
                if let data {
                    let save = NSSavePanel()
                    save.allowedContentTypes = [.jpeg]
                    save.nameFieldStringValue = "Dynamic Notch Snapshot.jpg"
                    if save.runModal() == .OK, self.requests.includes(request), let url = save.url {
                        do { try data.write(to: url, options: .atomic) }
                        catch { self.error = error.localizedDescription }
                    }
                } else {
                    self.error = "Couldn’t capture a snapshot."
                }
            }
        }
        queue.async {
            guard self.requests.includes(request), self.session.isRunning,
                  let connection = self.photoOutput.connection(with: .video),
                  self.photoOutput.availablePhotoCodecTypes.contains(.jpeg) else {
                receiver.complete(nil)
                return
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirrored
            }
            self.captureDelegates[request] = receiver
            self.photoOutput.capturePhoto(
                with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]),
                delegate: receiver
            )
        }
    }

    private func run(_ request: UUID, device: AVCaptureDevice?) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.requests.includes(request) else { return }
            let session = self.session
            guard let device else {
                DispatchQueue.main.async {
                    if self.requests.includes(request) { self.fail("No available camera.") }
                }
                return
            }
            if (session.inputs.first as? AVCaptureDeviceInput)?.device.uniqueID != device.uniqueID {
                guard let input = try? AVCaptureDeviceInput(device: device) else {
                    DispatchQueue.main.async {
                        if self.requests.includes(request) { self.fail("No available camera.") }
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
                        if self.requests.includes(request) { self.fail("Couldn’t switch to that camera.") }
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
            guard self.requests.includes(request) else { return }
            self.observe(request, device: device)
            session.startRunning()
            // A close can arrive while startRunning is blocked. The capture queue still
            // owns this run here, so stopping it cannot affect a newer request.
            guard self.requests.includes(request) else { self.stopSession(); return }
            let running = session.isRunning
            if !running { self.stopSession() }
            let canTakePhoto = self.photoOutput.connection(with: .video) != nil &&
                self.photoOutput.availablePhotoCodecTypes.contains(.jpeg)
            DispatchQueue.main.async {
                guard self.requests.includes(request) else { return }
                self.starting = false
                self.running = running
                self.snapshotAvailable = running && canTakePhoto
                if !running { self.error = "Couldn’t start the camera." }
            }
        }
    }

    private func fail(_ message: String) {
        requests.cancel()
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
    @ObservedObject var mirror: MirrorSession
    let active: Bool
    let activate: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion
    @AppStorage("Notch.cameraMirrored") private var mirrored = true
    @AppStorage("Notch.cameraFit") private var compactSize = false

    private var previewShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous)
    }

    var body: some View {
        ZStack(alignment: .top) {
            previewContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.black, in: previewShape)
                .clipShape(previewShape)

            if mirror.running { floatingControls.padding(8) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : NotchMotion.route, value: mirror.running)
        .animation(reduceMotion ? nil : NotchMotion.selection, value: compactSize)
        .onChange(of: active, initial: true) { _, visible in
            if visible { activate() }
        }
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
            EmptyNotice(icon: "camera.fill", title: "Starting camera…", detail: "", tint: NotchDesign.camera, loading: true)
        } else {
            CameraUnavailableView(
                message: mirror.error ?? "Camera preview is ready when you open it.",
                denied: mirror.permissionDenied,
                showRetry: mirror.error != nil,
                retry: activate
            )
        }
    }

    private var floatingControls: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Circle()
                    .fill(mirror.interrupted ? NotchDesign.timer : NotchDesign.system)
                    .frame(width: 6, height: 6)
                Text(mirror.interrupted ? "Interrupted" : "Live").font(NotchDesign.caption)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.65), in: Capsule())

            Spacer(minLength: 6)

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
            .background(.black.opacity(0.48), in: Capsule())
            .notchGlass(in: Capsule(), tint: .black.opacity(0.35))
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
        .buttonStyle(NotchButtonStyle(radius: 11))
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
                .foregroundStyle(NotchDesign.camera)
            Text(message)
                .font(NotchDesign.supporting)
                .foregroundStyle(NotchDesign.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
            HStack(spacing: 8) {
                if denied {
                    Action("Camera Settings", icon: "gearshape", color: NotchDesign.camera) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                if showRetry { Button("Try Again", action: retry).buttonStyle(.borderless) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
