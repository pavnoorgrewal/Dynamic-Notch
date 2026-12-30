import XCTest
@testable import DynamicNotch

final class SafariMediaTests: XCTestCase {
    func testMailboxRequiresLeaseAndKeepsReportsAndCommandsBoundToTheProfileAndTrack() throws {
        let mailbox = try makeMailbox()
        let now = Date.now
        let generation = UUID()
        let instance = UUID()
        let firstProfile = UUID()
        let secondProfile = UUID()
        let media = track()
        let report = BrowserExchange(instance: instance, media: media, sequence: 1, sentAt: now.timeIntervalSince1970 * 1000)

        XCTAssertNil(mailbox.exchange(report, profile: firstProfile, at: now).command)
        XCTAssertTrue(mailbox.samples(generation: generation, at: now).isEmpty)

        try mailbox.renew(generation: generation, at: now)
        _ = mailbox.exchange(report, profile: firstProfile, at: now)
        let first = try XCTUnwrap(mailbox.samples(generation: generation, at: now).first)
        XCTAssertEqual(first.slot, firstProfile)
        XCTAssertEqual(first.sample.report.media, media)

        let command = BrowserInstruction(id: media.id, action: .seek, position: 29, request: UUID())
        mailbox.deliver(command, slot: first.slot, sample: first.sample, at: now)
        let heartbeat = BrowserExchange(instance: instance, media: media, sequence: 2, sentAt: now.timeIntervalSince1970 * 1000)
        XCTAssertNil(mailbox.exchange(heartbeat, profile: secondProfile, at: now).command)
        XCTAssertNil(mailbox.exchange(report, profile: firstProfile, at: now).command)
        XCTAssertEqual(mailbox.exchange(heartbeat, profile: firstProfile, at: now).command, command)
        XCTAssertNil(mailbox.exchange(heartbeat, profile: firstProfile, at: now).command)

        mailbox.deliver(command, slot: first.slot, sample: first.sample, at: now)
        let changed = BrowserExchange(instance: instance, media: track(), sequence: 3, sentAt: now.timeIntervalSince1970 * 1000)
        XCTAssertNil(mailbox.exchange(changed, profile: firstProfile, at: now).command)
        let revoked = BrowserExchange(instance: instance, media: nil, sequence: 4, sentAt: now.timeIntervalSince1970 * 1000)
        _ = mailbox.exchange(revoked, profile: firstProfile, at: now)
        let slots = mailbox.samples(generation: generation, at: now)
        XCTAssertNil(slots.first { $0.slot == firstProfile }?.sample.report.media)
        XCTAssertEqual(slots.first { $0.slot == secondProfile }?.sample.report.media, media)
    }

    func testExpiredOrReplacedLeaseRejectsPriorCommandsAndData() throws {
        let mailbox = try makeMailbox()
        let now = Date.now
        let generation = UUID()
        let profile = UUID()
        let instance = UUID()
        let media = track()
        let report = BrowserExchange(instance: instance, media: media, sequence: 1, sentAt: now.timeIntervalSince1970 * 1000)
        try mailbox.renew(generation: generation, at: now)
        _ = mailbox.exchange(report, profile: profile, at: now)
        let old = try XCTUnwrap(mailbox.samples(generation: generation, at: now).first)
        let command = BrowserInstruction(id: media.id, action: .toggle, position: nil, request: UUID())
        mailbox.deliver(command, slot: profile, sample: old.sample, at: now)
        XCTAssertNil(mailbox.exchange(.init(instance: instance, media: media, sequence: 2, sentAt: now.timeIntervalSince1970 * 1000),
                                      profile: profile, at: now + 5).command)

        let replacement = UUID()
        try mailbox.renew(generation: replacement, at: now + 5)
        XCTAssertTrue(mailbox.samples(generation: replacement, at: now + 5).isEmpty)
        XCTAssertNil(mailbox.exchange(report, profile: profile, at: now + 5).command)
        XCTAssertTrue(mailbox.samples(generation: replacement, at: now + 5).isEmpty)
        let newTime = now + 5
        let restarted = BrowserExchange(instance: UUID(), media: media, sequence: 1,
                                        sentAt: newTime.timeIntervalSince1970 * 1000)
        XCTAssertNil(mailbox.exchange(restarted, profile: profile, at: newTime).command)
        mailbox.close(generation: generation)
        XCTAssertEqual(mailbox.samples(generation: replacement, at: now + 5).count, 1)
        mailbox.close(generation: replacement)
        XCTAssertTrue(mailbox.samples(generation: replacement, at: now + 5).isEmpty)
    }

    @MainActor
    func testSafariDoesNotReuseAppleEventsOptInAndAcceptsNewWorkerSequence() throws {
        let name = "Notch.SafariMailbox." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "Notch.safariMedia")
        let store = MediaStore(defaults: defaults, running: { $0 == .safari }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let media = track()
        let instance = UUID()
        let producer = UUID()
        let now = Date.now
        let first = BrowserPacket(source: .safari, report: .init(instance: instance, media: media, sequence: 5, producer: producer))
        store.receiveBrowser(first, at: now)
        XCTAssertNil(store.track)

        defaults.set(true, forKey: "Notch.safariWebMedia")
        store.receiveBrowser(first, at: now)
        XCTAssertEqual(store.source, .safari)
        XCTAssertEqual(store.track?.id, media.id.uuidString)
        XCTAssertTrue(store.supports(.next))
        XCTAssertFalse(store.supports(.previous))

        let revised = track()
        let restarted = BrowserPacket(source: .safari, report: .init(instance: instance, media: revised, sequence: 1,
                                                                      producer: UUID()))
        store.receiveBrowser(restarted, at: now + 0.25)
        store.receiveBrowser(first, at: now)
        XCTAssertEqual(store.track?.id, revised.id.uuidString)
        defaults.set(false, forKey: "Notch.safariWebMedia")
        store.refresh()
        XCTAssertNil(store.track)
    }

    private func track() -> BrowserPlayback {
        BrowserPlayback(id: UUID(), title: "Fixture", artist: "Channel", album: "", artwork: nil,
                        playing: true, position: 14, duration: 120, rate: 1, seek: true, next: true)
    }

    private func makeMailbox() throws -> SafariMailbox {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return SafariMailbox(directory: folder)
    }
}
