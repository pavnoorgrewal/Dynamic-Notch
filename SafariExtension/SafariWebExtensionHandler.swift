import SafariServices

@objc(SafariWebExtensionHandler)
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let input = context.inputItems.first as? NSExtensionItem
        var reply = BrowserReply()
        if let message = input?.userInfo?[SFExtensionMessageKey] as? String,
           message.utf8.count <= SafariMailbox.messageLimit,
           let report = try? JSONDecoder().decode(BrowserExchange.self, from: Data(message.utf8)),
           let mailbox = SafariMailbox.configured {
            let profile = input?.userInfo?[SFExtensionProfileKey] as? UUID
            reply = mailbox.exchange(report, profile: profile, at: .now)
        }
        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: (try? JSONEncoder().encode(reply)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }
}
