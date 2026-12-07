import Foundation

enum XiaTodayCommand {
    enum Outcome: Equatable {
        case invalidTitle
        case created(String)
        case storageUnavailable
    }

    /// A typed or dictated command sent from the composer, with a title that needs no model.
    @MainActor
    static func apply(_ text: String, to store: XiaTodayStore) -> Outcome? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["添加待办：", "添加待办:", "添加待办，", "添加待办,", "add a to-do:", "add a todo:"]
        guard let prefix = prefixes.first(where: { text.lowercased().hasPrefix($0) }) else { return nil }
        let title = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...280).contains(title.count) else { return .invalidTitle }
        do {
            let item = try store.add(title: title)
            return .created(item.title)
        } catch {
            return .storageUnavailable
        }
    }
}
