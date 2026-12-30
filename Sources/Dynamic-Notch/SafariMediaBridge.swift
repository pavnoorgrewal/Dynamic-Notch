import Foundation
import SafariServices

/// The lease makes the Safari handler inert unless the containing app is running and opted in.
final class SafariMediaBridge {
    static var isConfigured: Bool {
        Bundle.main.object(forInfoDictionaryKey: SafariMailbox.groupKey) is String
    }

    private let io = DispatchQueue(label: "local.cove.notch.safari-mailbox", qos: .utility)
    private var timer: Timer?
    private var generation: UUID?

    func update(enabled: Bool, receive: @escaping (BrowserPacket, Date) -> BrowserReply,
                updateStatus: @escaping (Bool) -> Void) {
        guard enabled, Self.isConfigured else {
            stop()
            return
        }
        guard timer == nil else { return }
        let generation = UUID()
        self.generation = generation
        let timer = Timer(timeInterval: 0.75, repeats: true) { [weak self] _ in
            self?.poll(generation: generation, receive: receive, updateStatus: updateStatus)
        }
        timer.tolerance = 0.08
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        timer.fire()
    }

    func stop(waitForCleanup: Bool = false) {
        timer?.invalidate()
        timer = nil
        guard let expired = generation else { return }
        generation = nil
        let close: @Sendable () -> Void = { SafariMailbox.configured?.close(generation: expired) }
        if waitForCleanup { io.sync(execute: close) }
        else { io.async(execute: close) }
    }

    private func poll(generation: UUID, receive: @escaping (BrowserPacket, Date) -> BrowserReply,
                      updateStatus: @escaping (Bool) -> Void) {
        io.async { [weak self] in
            let now = Date.now
            guard let mailbox = SafariMailbox.configured,
                  (try? mailbox.renew(generation: generation, at: now)) != nil else {
                DispatchQueue.main.async { [weak self] in
                    if self?.generation == generation { updateStatus(false) }
                }
                return
            }
            let samples = mailbox.samples(generation: generation, at: now)
                .filter { !mailbox.waitingForDelivery(slot: $0.slot, sample: $0.sample, at: now) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == generation else { return }
                updateStatus(true)
                for (slot, sample) in samples {
                    let report = BrowserExchange(instance: slot, media: sample.report.media, sequence: sample.report.sequence,
                                                 sentAt: sample.report.sentAt, producer: sample.report.instance, receipt: sample.report.receipt)
                    if let instruction = receive(BrowserPacket(source: .safari, report: report), sample.received).command {
                        self.io.async { mailbox.deliver(instruction, slot: slot, sample: sample, at: .now) }
                    }
                }
            }
        }
    }

    deinit { stop() }
}
