import AppKit
import AuthenticationServices
import CryptoKit
import Security
import SwiftUI

struct SpotifyQueueResponse: Decodable, Equatable {
    struct Entry: Decodable, Equatable {
        struct Artist: Decodable, Equatable { let name: String }
        struct Picture: Decodable, Equatable { let url: URL }
        struct Album: Decodable, Equatable { let images: [Picture]? }
        struct Show: Decodable, Equatable { let publisher: String? }
        let name: String?
        let artists: [Artist]?
        let album: Album?
        let images: [Picture]?
        let show: Show?

        var title: String { name ?? "Unavailable item" }
        var artist: String { artists?.map(\.name).joined(separator: ", ") ?? show?.publisher ?? "" }
        var artwork: URL? {
            let candidate = album?.images?.last?.url ?? images?.last?.url
            guard candidate?.scheme == "https", let host = candidate?.host()?.lowercased(),
                  host == "i.scdn.co" || host.hasSuffix(".scdn.co") || host == "mosaic.scdn.co" else { return nil }
            return candidate
        }
    }
    let currentlyPlaying: Entry?
    let queue: [Entry?]
}

enum SpotifyConnectionError: LocalizedError {
    case random, invalidRedirect, denied, browser, server(Int), disconnected

    var errorDescription: String? {
        switch self {
        case .random: "Couldn’t start a secure sign-in."
        case .invalidRedirect: "Spotify returned an invalid sign-in response."
        case .denied: "Spotify access was declined."
        case .browser: "Couldn’t open the Spotify sign-in window."
        case .server(401): "Spotify authorization expired. Connect again."
        case .server(403): "Spotify denied queue access. Check your developer app and account access."
        case .server(429): "Spotify rate limited the queue. Try again shortly."
        case .server: "Spotify couldn’t load the queue."
        case .disconnected: "Connect Spotify to see its live queue."
        }
    }
}

enum SpotifyAuthorization {
    static let callbackScheme = "dynamicnotch-spotify"
    static let redirect = callbackScheme + "://callback"

    static func code(from url: URL, state: String) throws -> String {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == callbackScheme, components.host == "callback", components.path.isEmpty,
              components.user == nil, components.password == nil, components.port == nil,
              let query = components.queryItems,
              query.filter({ $0.name == "state" }).map(\.value) == [state] else {
            throw SpotifyConnectionError.invalidRedirect
        }
        if query.contains(where: { $0.name == "error" }) { throw SpotifyConnectionError.denied }
        let codes = query.filter { $0.name == "code" }
        guard codes.count == 1, let code = codes.first?.value, !code.isEmpty else {
            throw SpotifyConnectionError.invalidRedirect
        }
        return code
    }

    static func nonce() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw SpotifyConnectionError.random }
        return base64URL(Data(bytes))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func form(_ fields: [(String, String)]) -> Data {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return Data(fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: safe) ?? "")
        }.joined(separator: "&").utf8)
    }
}

private final class SpotifyNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class SpotifyQueue: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var connected = false
    @Published private(set) var connecting = false
    @Published private(set) var loading = false
    @Published private(set) var response: SpotifyQueueResponse?
    @Published private(set) var message: String?
    @Published var clientID: String { didSet { defaults.set(clientID, forKey: "Media.spotifyClientID") } }

    private struct Token: Decodable {
        let accessToken: String
        let expiresIn: Int
        let refreshToken: String?
    }

    private let defaults: UserDefaults
    private var web: ASWebAuthenticationSession?
    private var webAnchor: ASPresentationAnchor?
    private var accessToken: String?
    private var refreshToken: String?
    private var expires = Date.distantPast
    private var retryAfter = Date.distantPast
    private var generation = UUID()
    private var authorizedClientID = ""
    private let session = URLSession(configuration: .ephemeral, delegate: SpotifyNoRedirects(), delegateQueue: nil)

    init(defaults: UserDefaults) {
        self.defaults = defaults
        clientID = defaults.string(forKey: "Media.spotifyClientID") ?? ""
    }

    func connect() {
        let client = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !client.isEmpty, client.utf8.count <= 64, !connecting else { return }
        disconnect()
        guard let anchor = NSApp.keyWindow ?? NSApp.windows.first(where: \.isVisible) else {
            message = SpotifyConnectionError.browser.localizedDescription
            return
        }
        do {
            let verifier = try SpotifyAuthorization.nonce()
            let state = try SpotifyAuthorization.nonce()
            var address = URLComponents(string: "https://accounts.spotify.com/authorize")!
            address.queryItems = [
                .init(name: "client_id", value: client), .init(name: "response_type", value: "code"),
                .init(name: "redirect_uri", value: SpotifyAuthorization.redirect),
                .init(name: "scope", value: "user-read-playback-state"),
                .init(name: "code_challenge_method", value: "S256"),
                .init(name: "code_challenge", value: SpotifyAuthorization.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))),
                .init(name: "state", value: state)
            ]
            guard let url = address.url else { throw SpotifyConnectionError.browser }
            let attempt = generation
            connecting = true
            webAnchor = anchor
            let signIn = ASWebAuthenticationSession(url: url, callbackURLScheme: SpotifyAuthorization.callbackScheme) { [weak self] callback, error in
                Task { @MainActor in
                    guard let self, self.generation == attempt else { return }
                    defer {
                        if self.generation == attempt {
                            self.web = nil
                            self.webAnchor = nil
                            self.connecting = false
                        }
                    }
                    do {
                        if let error { throw error }
                        guard let callback else { throw SpotifyConnectionError.invalidRedirect }
                        let code = try SpotifyAuthorization.code(from: callback, state: state)
                        let token = try await self.exchange([
                            ("grant_type", "authorization_code"), ("code", code),
                            ("redirect_uri", SpotifyAuthorization.redirect), ("client_id", client), ("code_verifier", verifier)
                        ])
                        guard self.generation == attempt else { return }
                        self.install(token)
                        self.authorizedClientID = client
                        self.connected = true
                        await self.reload()
                    } catch {
                        if self.generation == attempt { self.message = error.localizedDescription }
                    }
                }
            }
            signIn.presentationContextProvider = self
            web = signIn
            if !signIn.start() { throw SpotifyConnectionError.browser }
        } catch {
            connecting = false
            web = nil
            webAnchor = nil
            message = error.localizedDescription
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        webAnchor ?? ASPresentationAnchor()
    }

    func disconnect() {
        generation = UUID()
        web?.cancel()
        web = nil
        webAnchor = nil
        connected = false
        connecting = false
        loading = false
        response = nil
        accessToken = nil
        refreshToken = nil
        authorizedClientID = ""
        retryAfter = .distantPast
        message = nil
    }

    func reload() async {
        guard connected, !loading, retryAfter <= .now else { return }
        let attempt = generation
        loading = true
        defer { if attempt == generation { loading = false } }
        do {
            let bearer = try await usableToken(attempt: attempt)
            guard attempt == generation else { return }
            var request = URLRequest(url: URL(string: "https://api.spotify.com/v1/me/player/queue")!, timeoutInterval: 10)
            request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
            let (data, rawResponse) = try await session.data(for: request)
            guard !Task.isCancelled, attempt == generation else { return }
            let http = rawResponse as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            if status == 403 { retryAfter = .now.addingTimeInterval(60) }
            if status == 429 {
                retryAfter = .now.addingTimeInterval(max(5, Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30))
            }
            if status == 401 {
                disconnect()
                message = SpotifyConnectionError.server(401).localizedDescription
                return
            }
            guard status == 200 else { throw SpotifyConnectionError.server(status) }
            let decoder = JSONDecoder()
            decoder.keyDecodingStrategy = .convertFromSnakeCase
            response = try decoder.decode(SpotifyQueueResponse.self, from: data)
            message = nil
        } catch {
            if !Task.isCancelled, attempt == generation {
                message = error.localizedDescription
            }
        }
    }

    private func usableToken(attempt: UUID) async throws -> String {
        if let accessToken, expires.timeIntervalSinceNow > 30 { return accessToken }
        guard let refreshToken else { throw SpotifyConnectionError.disconnected }
        let token = try await exchange([("grant_type", "refresh_token"), ("refresh_token", refreshToken),
                                        ("client_id", authorizedClientID)])
        guard attempt == generation else { throw CancellationError() }
        install(token)
        return token.accessToken
    }

    private func exchange(_ values: [(String, String)]) async throws -> Token {
        var request = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = SpotifyAuthorization.form(values)
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw SpotifyConnectionError.server(status) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Token.self, from: data)
    }

    private func install(_ token: Token) {
        accessToken = token.accessToken
        expires = .now.addingTimeInterval(Double(token.expiresIn))
        refreshToken = token.refreshToken ?? refreshToken
    }
}

struct SpotifyQueuePanel: View {
    @ObservedObject var store: SpotifyQueue
    let openPlayer: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !store.connected {
                Text("Spotify live queue").font(.system(size: 12, weight: .semibold))
                Text("Enter the Client ID from your Spotify developer app.").font(.caption2).foregroundStyle(muted)
                TextField("Spotify Client ID", text: $store.clientID).textFieldStyle(.roundedBorder)
                HStack {
                    Action(store.connecting ? "Connecting…" : "Connect Spotify", icon: "link", action: store.connect)
                        .disabled(store.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.connecting)
                    if store.connecting { Button("Cancel", action: store.disconnect).buttonStyle(.borderless) }
                    Spacer()
                    Button("Open Spotify", action: openPlayer).buttonStyle(.borderless)
                }
                Text("Redirect URI  \(SpotifyAuthorization.redirect)").font(.caption2).foregroundStyle(muted).textSelection(.enabled)
            } else {
                HStack {
                    Text("Reorder in Spotify").font(.caption).foregroundStyle(muted)
                    Spacer()
                    IconAction("Refresh Spotify queue", icon: "arrow.clockwise") { Task { await store.reload() } }
                    Button("Open Spotify", action: openPlayer).buttonStyle(.borderless)
                    IconAction("Disconnect Spotify queue", icon: "xmark.circle", action: store.disconnect)
                }
                if let response = store.response {
                    if let now = response.currentlyPlaying {
                        row(now, status: "Now")
                    }
                    if response.queue.isEmpty { Text("No upcoming tracks").font(.caption).foregroundStyle(muted) }
                    else {
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(Array(response.queue.prefix(100).enumerated()), id: \.offset) { index, item in
                                    if let item { row(item, status: "\(index + 1)") }
                                }
                            }
                        }
                    }
                } else if store.loading { ProgressView().controlSize(.small) }
            }
            if let message = store.message { Text(message).font(.caption2).foregroundStyle(peach) }
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).coveCard()
        .task(id: store.connected) {
            while store.connected && !Task.isCancelled {
                await store.reload()
                do { try await Task.sleep(for: .seconds(6)) }
                catch { return }
            }
        }
    }

    private func row(_ entry: SpotifyQueueResponse.Entry, status: String) -> some View {
        HStack(spacing: 6) {
            Text(status).font(.caption2.monospacedDigit()).foregroundStyle(muted).frame(width: 25)
            AsyncImage(url: entry.artwork) { image in image.resizable().scaledToFill() } placeholder: {
                Image(systemName: "music.note").foregroundStyle(muted)
            }.frame(width: 20, height: 20).clipShape(RoundedRectangle(cornerRadius: 3))
            Text(entry.title).lineLimit(1)
            Spacer()
            Text(entry.artist).foregroundStyle(muted).lineLimit(1)
        }.font(.system(size: 10)).padding(2).coveCard()
    }
}
