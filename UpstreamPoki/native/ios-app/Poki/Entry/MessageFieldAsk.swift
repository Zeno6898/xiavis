import Foundation
import Observation

/// A system entry asked for the message field with the keyboard up. ChatView takes it once it is on
/// screen, so a cold launch, where the chat appears after the request, goes the same way as Poki in front.
@MainActor
@Observable
final class MessageFieldAsk {
    static let shared = MessageFieldAsk()
    private(set) var pending: UUID?
    private var text = ""

    func ask(prefill: String = "") {
        text = prefill
        pending = UUID()
    }

    func take() -> String? {
        guard pending != nil else { return nil }
        defer { pending = nil; text = "" }
        return text
    }
}
