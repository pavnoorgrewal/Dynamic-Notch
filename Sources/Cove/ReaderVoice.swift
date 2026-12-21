import AVFoundation
import Speech
import SwiftUI

@MainActor
final class ReaderVoice: ObservableObject {
    @Published private(set) var active = false
    @Published private(set) var preparing = false
    @Published private(set) var transcript = ""
    @Published private(set) var error: String?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?
    private var session = UUID()

    func start() {
        guard !active, !preparing else { return }
        error = nil
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition, recognizer.isAvailable else {
            error = "On-device speech recognition is unavailable for this Mac or language."
            return
        }
        preparing = true
        transcript = ""
        let session = UUID()
        self.session = session
        Task {
            let speech = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            guard self.session == session else { return }
            guard speech == .authorized else {
                fail("Allow Speech Recognition in System Settings.")
                return
            }
            let microphone = await AVCaptureDevice.requestAccess(for: .audio)
            guard self.session == session else { return }
            guard microphone else {
                fail("Allow Microphone access in System Settings.")
                return
            }
            begin(recognizer, session: session)
        }
    }

    func stop() {
        session = UUID()
        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        engine = nil
        request = nil
        task = nil
        recognizer = nil
        active = false
        preparing = false
    }

    private func begin(_ recognizer: SFSpeechRecognizer, session: UUID) {
        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("No microphone is available.")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        self.engine = engine
        self.request = request
        self.recognizer = recognizer
        engine.prepare()
        do {
            try engine.start()
            active = true
            preparing = false
        } catch {
            fail("Couldn’t start the microphone.")
            return
        }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let transcript = result?.bestTranscription.formattedString
            let finished = result?.isFinal == true || error != nil
            Task { @MainActor [weak self] in
                guard let self, self.session == session else { return }
                if let transcript { self.transcript = transcript }
                if finished {
                    self.stop()
                    self.error = error == nil ? "Voice paused. Press Voice to continue." : "Voice recognition paused."
                }
            }
        }
    }

    private func fail(_ message: String) {
        stop()
        error = message
    }

    nonisolated static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    nonisolated static func matchEnd(passage: String, transcript: String, after consumed: Int) -> Int? {
        let spoken = words(transcript)
        let passage = words(passage)
        let tail = Array(passage.suffix(min(4, passage.count)))
        guard !tail.isEmpty, consumed >= 0, spoken.count >= consumed + tail.count else { return nil }
        for start in consumed...(spoken.count - tail.count) {
            if spoken[start..<(start + tail.count)].elementsEqual(tail) { return start + tail.count }
        }
        return nil
    }
}
