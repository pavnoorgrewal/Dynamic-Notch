import AppKit
import Carbon

struct MusicAppleEvents {
    private let target: NSAppleEventDescriptor

    private init?() {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: MediaSource.music.bundleID).first
        else { return nil }
        target = NSAppleEventDescriptor(processIdentifier: app.processIdentifier)
    }

    static func send(_ command: MediaCommand) -> Int32 {
        guard let music = Self() else { return Int32(procNotFound) }
        // The event names and property codes are defined in Music's installed scripting dictionary.
        let event: String = switch command {
        case .toggle: "PlPs"
        case .previous: "Prev"
        case .next: "Next"
        }
        do {
            _ = try music.sendEvent(suite: code("hook"), eventID: code(event), timeout: 2)
            return 0
        } catch {
            return Int32(clamping: (error as NSError).code)
        }
    }

    static func sample() -> (Int32, String) {
        guard let music = Self() else { return (0, "STOPPED") }
        do {
            let state = try music.property("pPlS").enumCodeValue
            if state == code("kPSS") { return (0, "STOPPED") }
            guard state == code("kPSP") || state == code("kPSp") else { return (0, "RETRY") }
            let track = try music.property("pTrk")
            let title = try music.property("pnam", in: track).stringValue ?? ""
            guard !title.isEmpty else { return (0, "RETRY") }

            // Music can answer state and track requests while a position or optional property times out.
            let missing = "missing value"
            let id: String
            do {
                id = try music.property("pPIS", in: track, timeout: 0.35).stringValue ?? missing
            } catch let error as NSError where error.code == Int(errAENoSuchObject) {
                id = missing
            }
            let artist = try music.optionalProperty("pArt", in: track)?.stringValue ?? missing
            let duration = try music.optionalProperty("pDur", in: track).map { String($0.doubleValue) } ?? missing
            let position = try music.optionalProperty("pPos").map { String($0.doubleValue) } ?? missing
            let album = try music.optionalProperty("pAlb", in: track)?.stringValue ?? missing
            var fields = [state == code("kPSP") ? "playing" : "paused", title, artist, position, duration, id, "", album]

            if let shuffle = try music.optionalProperty("pShE"),
               let repeatCode = try music.optionalProperty("pRpt")?.enumCodeValue,
               let repeatMode = [code("kRpO"): "off", code("kRp1"): "one", code("kAll"): "all"][repeatCode],
               let favorite = try music.optionalProperty("pLov", in: track) {
                fields.append(contentsOf: [String(shuffle.booleanValue), repeatMode, String(favorite.booleanValue)])
            }

            let currentTrack = try music.property("pTrk")
            let currentState = try music.property("pPlS").enumCodeValue
            guard currentTrack.descriptorType == track.descriptorType, currentTrack.data == track.data,
                  currentState == state else { return (0, "RETRY") }
            return (0, fields.joined(separator: "\u{1E}"))
        } catch {
            return (Int32(clamping: (error as NSError).code), "")
        }
    }

    private func optionalProperty(_ key: String, in container: NSAppleEventDescriptor = .null()) throws -> NSAppleEventDescriptor? {
        do {
            let descriptor = try property(key, in: container, timeout: 0.20)
            guard descriptor.descriptorType != DescType(typeType) ||
                    descriptor.typeCodeValue != Self.code("msng") else { return nil }
            return descriptor
        } catch {
            let status = (error as NSError).code
            if status == Int(errAEEventNotPermitted) || status == Int(errAEEventWouldRequireUserConsent) { throw error }
            return nil
        }
    }

    private func property(_ key: String, in container: NSAppleEventDescriptor = .null(),
                          timeout: TimeInterval = 0.65) throws -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(cProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: DescType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(NSAppleEventDescriptor(typeCode: Self.code(key)), forKeyword: AEKeyword(keyAEKeyData))
        guard let object = record.coerce(toDescriptorType: DescType(typeObjectSpecifier)),
              let result = try sendEvent(suite: AEEventClass(kAECoreSuite), eventID: AEEventID(kAEGetData),
                                         object: object, timeout: timeout) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errAECoercionFail))
        }
        return result
    }

    private func sendEvent(suite: AEEventClass, eventID: AEEventID, object: NSAppleEventDescriptor? = nil,
                           timeout: TimeInterval) throws -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(eventClass: suite, eventID: eventID, targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let object { event.setParam(object, forKeyword: AEKeyword(keyDirectObject)) }
        let noPrompt = NSAppleEventDescriptor.SendOptions(rawValue: UInt(kAEDoNotPromptForUserConsent))
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract, noPrompt], timeout: timeout)
        if let status = reply.paramDescriptor(forKeyword: AEKeyword(keyErrorNumber))?.int32Value, status != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return reply.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))
    }

    private static func code(_ literal: String) -> UInt32 {
        literal.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}
