import Foundation

/// An overlap is only a hint for displaying consecutive captures. Keep all source lines intact.
enum XiaChatBoundary {
    private static let genericTitles = Set([
        "zalo", "wechat", "weixin", "微信", "聊天", "消息", "微信聊天", "聊天记录",
        "chat", "chats", "messages", "tin nhắn", "联系人", "contacts", "danh bạ"
    ])

    // A list title and its unread badge do not identify a conversation.
    static func isGenericTitle(_ title: String) -> Bool {
        let name = title.lowercased()
            .replacingOccurrences(of: #"\s*[（(]\s*\d+\+?\s*[）)]\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || genericTitles.contains(name)
    }

    static func leadingOverlap(_ previous: HistoryEntry, _ current: HistoryEntry) -> Int {
        let interval = current.at.timeIntervalSince(previous.at)
        let title = previous.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard previous.source == "screen", current.source == "screen",
              previous.app.caseInsensitiveCompare(current.app) == .orderedSame,
              XiaInvitation.chatApps.contains(current.app.lowercased()),
              (0...300).contains(interval), !isGenericTitle(title),
              title == current.title.trimmingCharacters(in: .whitespacesAndNewlines) else { return 0 }
        // Split CRLF as a single newline. Keep blank lines so the count refers to the raw page.
        func lines(_ value: String) -> [String] {
            value.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        let prior = lines(previous.text)
        let next = lines(current.text)
        let limit = min(prior.count, next.count, 40)
        guard limit >= 2 else { return 0 }
        for count in (2...limit).reversed() {
            let prefix = next.prefix(count)
            guard prior.suffix(count).elementsEqual(prefix) else { continue }
            let substantial = Set(prefix.filter { $0.count >= 12 && $0 != title })
            return substantial.count >= 2 ? count : 0
        }
        return 0
    }
}
