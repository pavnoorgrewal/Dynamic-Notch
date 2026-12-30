import AppKit
import Carbon

enum MusicAppleEvents {
    static func send(_ command: MediaCommand) -> Int32 {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: MediaSource.music.bundleID).first
        else { return Int32(procNotFound) }
        // Music's installed scripting dictionary defines these transport events in the 'hook' suite.
        let eventID: AEEventID = switch command {
        case .toggle: 0x506C5073 // 'PlPs'
        case .previous: 0x50726576 // 'Prev'
        case .next: 0x4E657874 // 'Next'
        }
        let target = NSAppleEventDescriptor(processIdentifier: app.processIdentifier)
        let event = NSAppleEventDescriptor(eventClass: 0x686F6F6B, eventID: eventID, targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        let noPrompt = NSAppleEventDescriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent))
        do {
            let reply = try event.sendEvent(options: [.waitForReply, .neverInteract, noPrompt], timeout: 2)
            return reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value ?? 0
        } catch {
            return Int32(clamping: (error as NSError).code)
        }
    }
}
