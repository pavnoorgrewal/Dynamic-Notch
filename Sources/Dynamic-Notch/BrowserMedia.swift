import Foundation
import Darwin

struct BrowserPacket: Codable {
    let source: MediaSource
    let report: BrowserExchange
}

enum BrowserWire {
    static let limit = 16 * 1024

    static func readFrame(_ descriptor: Int32) -> Data? {
        guard let header = read(descriptor, count: 4) else { return nil }
        let count = header.enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
        guard (1...limit).contains(count) else { return nil }
        return read(descriptor, count: count)
    }

    static func writeFrame(_ data: Data, to descriptor: Int32) -> Bool {
        guard (1...limit).contains(data.count) else { return false }
        var size = UInt32(data.count).littleEndian
        return withUnsafeBytes(of: &size) { write($0, to: descriptor) } &&
            data.withUnsafeBytes { write($0, to: descriptor) }
    }

    private static func read(_ descriptor: Int32, count: Int) -> Data? {
        var data = Data(count: count)
        let complete = data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            var offset = 0
            while offset < count {
                let result = Darwin.read(descriptor, buffer.baseAddress! + offset, count - offset)
                if result < 0 && errno == EINTR { continue }
                guard result > 0 else { return false }
                offset += result
            }
            return true
        }
        return complete ? data : nil
    }

    private static func write(_ buffer: UnsafeRawBufferPointer, to descriptor: Int32) -> Bool {
        var offset = 0
        while offset < buffer.count {
            let result = Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
            if result < 0 && errno == EINTR { continue }
            guard result > 0 else { return false }
            offset += result
        }
        return true
    }
}

final class BrowserSocket {
    private var reader: DispatchSourceRead?
    private let io = DispatchQueue(label: "local.cove.notch.media", qos: .utility)

    static func directory() -> URL? {
        let length = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buffer, length) == length else { return nil }
        let path = String(cString: buffer)
        let directory = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent("dn-media", isDirectory: true)
        if mkdir(directory.path, 0o700) != 0 && errno != EEXIST { return nil }
        var info = stat()
        guard lstat(directory.path, &info) == 0, info.st_uid == getuid(),
              info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o077 == 0 else { return nil }
        return directory
    }

    private static func address(_ directory: URL) -> sockaddr_un? {
        let path = directory.appendingPathComponent("media.sock").path
        var value = sockaddr_un()
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: value.sun_path) else { return nil }
        value.sun_family = sa_family_t(AF_UNIX)
        value.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &value.sun_path) { destination in
            destination.copyBytes(from: bytes.map(UInt8.init(bitPattern:)))
        }
        return value
    }

    private static func authorizedPeer(_ descriptor: Int32) -> Bool {
        var uid = uid_t()
        var gid = gid_t()
        return getpeereid(descriptor, &uid, &gid) == 0 && uid == getuid()
    }

    private static func limitIO(_ descriptor: Int32) {
        var opt: Int32 = 1
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &opt, socklen_t(MemoryLayout.size(ofValue: opt)))
        setsockopt(descriptor, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
        setsockopt(descriptor, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
    }

    func start(_ handle: @escaping (BrowserPacket) -> BrowserReply) {
        guard reader == nil, let directory = Self.directory(), var address = Self.address(directory) else { return }
        let lock = open(directory.appendingPathComponent("owner").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { return }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { Darwin.close(lock); return }

        let path = directory.appendingPathComponent("media.sock").path
        var info = stat()
        if lstat(path, &info) == 0 {
            guard info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFSOCK, unlink(path) == 0 else {
                Darwin.close(lock)
                return
            }
        }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { Darwin.close(lock); return }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(descriptor, 8) == 0 else {
            Darwin.close(descriptor)
            Darwin.close(lock)
            return
        }
        chmod(path, 0o600)
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: io)
        source.setEventHandler {
            let client = accept(descriptor, nil, nil)
            guard client >= 0 else { return }
            defer { Darwin.close(client) }
            guard Self.authorizedPeer(client) else { return }
            _ = fcntl(client, F_SETFL, 0)
            Self.limitIO(client)
            guard let request = BrowserWire.readFrame(client),
                  let packet = try? JSONDecoder().decode(BrowserPacket.self, from: request),
                  packet.source.extensionBrowser,
                  packet.report.media?.valid ?? true else { return }
            let reply = DispatchQueue.main.sync { handle(packet) }
            if let data = try? JSONEncoder().encode(reply) { _ = BrowserWire.writeFrame(data, to: client) }
        }
        source.setCancelHandler {
            unlink(path)
            Darwin.close(descriptor)
            Darwin.close(lock)
        }
        reader = source
        source.resume()
    }

    deinit { reader?.cancel() }

    static func request(_ packet: BrowserPacket) -> BrowserReply? {
        guard let directory = directory(), var address = address(directory),
              let data = try? JSONEncoder().encode(packet) else { return nil }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        defer { Darwin.close(descriptor) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0, authorizedPeer(descriptor) else { return nil }
        limitIO(descriptor)
        guard BrowserWire.writeFrame(data, to: descriptor), let reply = BrowserWire.readFrame(descriptor) else { return nil }
        return try? JSONDecoder().decode(BrowserReply.self, from: reply)
    }

    static func runHost(_ arguments: [String]) {
        guard arguments.count >= 3, let source = MediaSource(rawValue: arguments[2]), source.extensionBrowser else { return }
        let origin = arguments.dropFirst(3)
        if source == .firefox {
            guard origin.contains(BrowserInstall.firefoxID) else { return }
        } else {
            guard let origin = origin.first, BrowserInstall.chromiumOrigins(for: source).contains(origin.hasSuffix("/") ? origin : origin + "/")
            else { return }
        }
        while let data = BrowserWire.readFrame(STDIN_FILENO) {
            guard let report = try? JSONDecoder().decode(BrowserExchange.self, from: data), report.media?.valid ?? true else { return }
            let reply = request(BrowserPacket(source: source, report: report)) ?? BrowserReply()
            guard let response = try? JSONEncoder().encode(reply), BrowserWire.writeFrame(response, to: STDOUT_FILENO) else { return }
        }
    }
}

enum BrowserInstall {
    static let hostName = "local.cove.notch.media"
    static let firefoxID = "browser-media@dynamicnotch.local"

    static var resources: URL? { Bundle.main.resourceURL?.appendingPathComponent("Browser Extension") }
    static var chromiumID: String? {
        guard let resources, let value = try? String(contentsOf: resources.appendingPathComponent("chromium-id.txt"), encoding: .utf8) else { return nil }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func storeID(for source: MediaSource) -> String? {
        let key: String
        switch source {
        case .chrome: key = "DynamicNotchChromeStoreID"
        case .edge: key = "DynamicNotchEdgeStoreID"
        default: return nil
        }
        guard let id = Bundle.main.object(forInfoDictionaryKey: key) as? String, isChromiumID(id) else { return nil }
        return id
    }

    private static func isChromiumID(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { (97...112).contains($0) }
    }

    static func chromiumOrigins(for source: MediaSource) -> [String] {
        guard source == .chrome || source == .edge else { return [] }
        let legacy = chromiumID.flatMap { isChromiumID($0) ? $0 : nil }
        let store = storeID(for: source)
        return [legacy, store].compactMap { $0 }.reduce(into: []) { origins, id in
            let origin = "chrome-extension://\(id)/"
            if !origins.contains(origin) { origins.append(origin) }
        }
    }

    static func storeURL(for source: MediaSource) -> URL? {
        switch source {
        case .chrome:
            return storeID(for: source).flatMap { URL(string: "https://chromewebstore.google.com/detail/\($0)") }
        case .edge:
            return storeID(for: source).flatMap { URL(string: "https://microsoftedge.microsoft.com/addons/detail/dynamic-notch-browser-media/\($0)") }
        case .firefox:
            guard let slug = Bundle.main.object(forInfoDictionaryKey: "DynamicNotchFirefoxListing") as? String,
                  slug.range(of: #"\A[a-z0-9-]{1,80}\z"#, options: .regularExpression) != nil else { return nil }
            return URL(string: "https://addons.mozilla.org/firefox/addon/\(slug)/")
        default: return nil
        }
    }

    private static func manifestFolder(for source: MediaSource) -> URL? {
        let relative: String
        switch source {
        case .chrome: relative = "Google/Chrome/NativeMessagingHosts"
        case .edge: relative = "Microsoft Edge/NativeMessagingHosts"
        case .firefox: relative = "Mozilla/NativeMessagingHosts"
        default: return nil
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            .appendingPathComponent(relative, isDirectory: true)
    }

    static func manifestURL(for source: MediaSource) -> URL? {
        manifestFolder(for: source)?.appendingPathComponent(hostName + ".json")
    }

    static func install(for source: MediaSource) throws {
        guard let resources, let folder = manifestFolder(for: source), let manifest = manifestURL(for: source)
        else { throw CocoaError(.fileNoSuchFile) }
        let launcher = resources.appendingPathComponent("host-" + source.bundleID)
        guard FileManager.default.isExecutableFile(atPath: launcher.path) else { throw CocoaError(.fileNoSuchFile) }
        var fields: [String: Any] = ["name": hostName, "description": "Dynamic Notch Browser Media",
                                     "type": "stdio", "path": launcher.path]
        if source == .firefox { fields["allowed_extensions"] = [firefoxID] }
        else {
            let origins = chromiumOrigins(for: source)
            guard !origins.isEmpty else { throw CocoaError(.fileNoSuchFile) }
            fields["allowed_origins"] = origins
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: manifest, options: .atomic)
    }
}
