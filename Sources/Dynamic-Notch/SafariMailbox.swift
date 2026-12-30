import Darwin
import Foundation

/// A short-lived inbox inside the app group shared by the Safari extension and its containing app.
struct SafariMailbox {
    static let extensionID = "local.cove.notch.SafariMedia"
    static let groupKey = "DynamicNotchSafariAppGroup"
    static let messageLimit = 16 * 1024
    static let leaseLifetime: TimeInterval = 4
    static let maximumSlots = 16

    struct Lease: Codable {
        let generation: UUID
        let expires: Date
    }

    struct Sample: Codable {
        let generation: UUID
        let received: Date
        let report: BrowserExchange
    }

    private struct Command: Codable {
        let generation: UUID
        let instance: UUID
        let validUntil: Date
        let instruction: BrowserInstruction
    }

    static var configured: Self? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: groupKey) as? String,
              !group.isEmpty,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return Self(directory: container.appendingPathComponent("SafariMedia-v1", isDirectory: true))
    }

    let directory: URL
    private var leaseFile: URL { directory.appendingPathComponent("lease.json") }
    private func reportFile(_ slot: UUID) -> URL { directory.appendingPathComponent(slot.uuidString + ".report") }
    private func commandFile(_ slot: UUID) -> URL { directory.appendingPathComponent(slot.uuidString + ".command") }

    func renew(generation: UUID, at now: Date) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        guard let _: Bool = try locked({
            try write(Lease(generation: generation, expires: now.addingTimeInterval(Self.leaseLifetime)), to: leaseFile)
            return true
        }) else { throw CocoaError(.fileWriteNoPermission) }
    }

    func close(generation: UUID) {
        _ = locked {
            guard read(Lease.self, from: leaseFile)?.generation == generation else { return }
            clearContents()
        }
    }

    /// Each Safari profile has one inbox slot. A nil report invalidates that profile's current playback.
    func exchange(_ report: BrowserExchange, profile: UUID?, at now: Date) -> BrowserReply {
        locked { exchangeLocked(report, profile: profile, at: now) } ?? BrowserReply()
    }

    private func exchangeLocked(_ report: BrowserExchange, profile: UUID?, at now: Date) -> BrowserReply {
        guard let lease = read(Lease.self, from: leaseFile) else { return BrowserReply() }
        guard lease.expires > now else {
            clearContents()
            return BrowserReply()
        }
        guard let sequence = report.sequence, sequence <= 9_007_199_254_740_991,
              report.isRecent(at: now), report.media?.valid ?? true,
              lease.expires.timeIntervalSince(now) <= Self.leaseLifetime else { return BrowserReply() }
        let slot = profile ?? UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
        let inbox = reportFile(slot)
        let previous = read(Sample.self, from: inbox)
        if let previous, previous.generation == lease.generation {
            if let olderTime = previous.report.sentAt, let sentAt = report.sentAt, sentAt < olderTime {
                return BrowserReply()
            }
            if previous.report.instance == report.instance,
               let olderSequence = previous.report.sequence, sequence <= olderSequence {
                return BrowserReply()
            }
        }
        if previous == nil, files().filter({ $0.pathExtension == "report" }).count >= Self.maximumSlots {
            return BrowserReply()
        }
        do { try write(Sample(generation: lease.generation, received: now, report: report), to: inbox) }
        catch { return BrowserReply() }

        let outbox = commandFile(slot)
        guard let command = read(Command.self, from: outbox) else { return BrowserReply() }
        try? FileManager.default.removeItem(at: outbox)
        guard command.generation == lease.generation, command.instance == report.instance,
              command.validUntil >= now, command.instruction.id == report.media?.id else { return BrowserReply() }
        return BrowserReply(command: command.instruction)
    }

    func samples(generation: UUID, at now: Date) -> [(slot: UUID, sample: Sample)] {
        locked {
            files().filter { $0.pathExtension == "report" }.prefix(Self.maximumSlots).compactMap { file in
                guard let slot = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      let sample = read(Sample.self, from: file) else { return nil }
                let age = now.timeIntervalSince(sample.received)
                if age > 10 || sample.generation != generation {
                    try? FileManager.default.removeItem(at: file)
                    return nil
                }
                guard age >= 0 else { return nil }
                return (slot, sample)
            }
        } ?? []
    }

    func deliver(_ instruction: BrowserInstruction, slot: UUID, sample: Sample, at now: Date) {
        _ = locked {
            guard let lease = read(Lease.self, from: leaseFile), lease.generation == sample.generation, lease.expires > now,
                  let current = read(Sample.self, from: reportFile(slot)), current.generation == lease.generation,
                  current.report.instance == sample.report.instance, current.report.media?.id == instruction.id,
                  !waitingForDelivery(slot: slot, sample: current, at: now) else { return }
            let command = Command(generation: sample.generation, instance: sample.report.instance,
                                  validUntil: now.addingTimeInterval(2.5), instruction: instruction)
            try? write(command, to: commandFile(slot))
        }
    }

    func waitingForDelivery(slot: UUID, sample: Sample, at now: Date) -> Bool {
        guard let command = read(Command.self, from: commandFile(slot)) else { return false }
        return command.generation == sample.generation && command.instance == sample.report.instance &&
            command.validUntil >= now && command.instruction.id == sample.report.media?.id
    }

    private func locked<Result>(_ operation: () throws -> Result) rethrows -> Result? {
        let lock = open(directory.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return nil }
        defer { Darwin.close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { return nil }
        return try operation()
    }

    private func clearContents() {
        try? FileManager.default.removeItem(at: leaseFile)
        for file in files() where file.pathExtension == "report" || file.pathExtension == "command" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func files() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles])) ?? []
    }

    private func read<Value: Decodable>(_ type: Value.Type, from file: URL) -> Value? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.messageLimit + 1), data.count <= Self.messageLimit else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func write<Value: Encodable>(_ value: Value, to file: URL) throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= Self.messageLimit else { throw CocoaError(.fileWriteInapplicableStringEncoding) }
        try data.write(to: file, options: .atomic)
    }
}
