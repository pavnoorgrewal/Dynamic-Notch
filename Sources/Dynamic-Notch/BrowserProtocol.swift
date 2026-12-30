import Foundation

struct BrowserPlayback: Codable, Equatable {
    let id: UUID
    let title: String
    let artist: String
    let album: String
    let artwork: String?
    let playing: Bool
    let position: Double
    let duration: Double?
    let rate: Double
    let seek: Bool
    var previous: Bool? = nil
    var next: Bool? = nil

    // Only image bytes already present in the page can be shared. Old extensions send URLs.
    var thumbnailData: Data? {
        guard let artwork else { return nil }
        let headers = ["data:image/png;base64,", "data:image/jpeg;base64,", "data:image/webp;base64,"]
        guard artwork.utf8.count <= 8192, let header = headers.first(where: { artwork.hasPrefix($0) }) else { return nil }
        return Data(base64Encoded: String(artwork.dropFirst(header.count)))
    }

    var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        [title, artist, album].allSatisfy { $0.utf8.count <= 1024 } &&
        (artwork?.utf8.count ?? 0) <= 8192 &&
        position.isFinite && position >= 0 && rate.isFinite && (0...16).contains(rate) &&
        (duration.map { $0.isFinite && $0 > 0 && $0 <= 864_000 } ?? true)
    }
}

struct BrowserInstruction: Codable, Equatable {
    enum Action: String, Codable {
        case toggle = "playpause"
        case seek, focus, previous, next
    }

    let id: UUID
    let action: Action
    let position: Double?
    var request: UUID? = nil
}

struct BrowserExchange: Codable {
    let instance: UUID
    let media: BrowserPlayback?
    var sequence: UInt64? = nil
    var sentAt: Double? = nil
    var producer: UUID? = nil
    var receipt: BrowserReceipt? = nil

    func isRecent(at now: Date) -> Bool {
        guard let sentAt, sentAt.isFinite else { return false }
        let age = now.timeIntervalSince1970 - sentAt / 1000
        return (-0.25...4).contains(age)
    }
}

struct BrowserReceipt: Codable {
    let request: UUID
    let id: UUID
    let applied: Bool
}

struct BrowserReply: Codable {
    var command: BrowserInstruction? = nil
}
