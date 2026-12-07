import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// A block of Backtape in words a person can read: a title and a few sentences.
struct BacktapeNote: Hashable, Sendable {
    var title: String
    var body: String
}

/// Writes a block's note with Apple's on-device model (the owner, 2026-11-14: where Apple
/// Intelligence is on the iPhone, use it). The text never leaves the phone. Without it, nothing is
/// written and the page shows the screen titles as before. No model is downloaded.
enum BacktapeWriter {
    /// Apple's own model, where Apple Intelligence is on the iPhone.
    static var apple: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    /// The model picked under Settings › Models › Senses: Apple's first, the downloaded one where
    /// Apple's is missing, unless the owner picked otherwise or turned it off.
    @MainActor
    static var available: Bool { testModel != nil || SensesLocalModel.current != nil }

    /// Tests only: stands in for the model on this iPhone, so a test can see what it is asked.
    @MainActor static var testModel: ((_ text: String, _ instructions: String) -> String?)?

    @MainActor
    static func write(_ entries: [HistoryEntry], period: String = "10 minutes") async -> BacktapeNote? {
        // Reads past the time limit keep no text: there is nothing to describe in them.
        let entries = entries.filter { $0.by == nil && (!$0.text.isEmpty || !$0.title.isEmpty) }
        guard !entries.isEmpty else { return nil }
        let facts = XiaHistoryFacts.extract(entries.flatMap { [$0.title, $0.text] })
        guard available else {
            let title = facts.topics.isEmpty ? "已记录的页面与通知" : facts.topics.joined(separator: "、")
            let body = (facts.fields.map { "\($0.kind) \($0.value)" } + facts.leads).joined(separator: " · ")
            return BacktapeNote(title: title, body: body)
        }
        // The models' windows are small: up to 14 reads spread evenly over the time, the start of
        // each, about 3,000 characters in all.
        let take = min(entries.count, 14)
        let room = max(160, 3000 / take - 40)
        let long = entries.count > 1 && (entries.last!.at.timeIntervalSince(entries.first!.at)).magnitude > 20 * 3600
        var text = ""
        for index in 0..<take {
            let entry = entries[index * entries.count / take]
            let time = entry.at.formatted(date: long ? .abbreviated : .omitted, time: .shortened)
            let source = entry.source == "notification" ? "notification" : "observed screen"
            text += "[\(time)] [\(source)] \(HistoryNames.app(entry.app)) \(entry.title.prefix(100))\n\(entry.text.prefix(room))\n\n"
        }
        let language = Locale(identifier: "en").localizedString(forIdentifier: AppLocalization.locale.identifier) ?? "English"
        let instructions = """
        Summarize facts supported by the observed screen and received notifications during \(period). \
        Write in \(language). First line: a title of at most 8 words. Then up to three plain sentences. \
        Attribute each fact to its source. A notification is evidence of receipt, not of opening an app or \
        completing an action. Separate tentative follow-up leads from confirmed facts. Preserve uncertainty. \
        Omit buttons, menus and activity inferred from their presence. No lists, headings, or quotation marks.
        """
        guard let answer = await answer(to: text, instructions: instructions) else { return nil }
        let lines = answer.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*\"“” ").union(.whitespaces)) }
            .filter { !$0.isEmpty }
        guard let title = lines.first else { return nil }
        return BacktapeNote(title: String(title.prefix(90)), body: lines.dropFirst().joined(separator: " "))
    }

    /// One answer from the model on this iPhone, for Senses' other uses (SensesMemories,
    /// SensesSuggestions, SensesContext). Nil without Apple Intelligence: nothing is downloaded and
    /// nothing is sent anywhere.
    @MainActor
    static func ask(_ text: String, instructions: String) async -> String? {
        if let testModel { return testModel(text, instructions) }
        guard available else { return nil }
        return await answer(to: text, instructions: instructions)
    }

    @MainActor
    private static func answer(to text: String, instructions: String) async -> String? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), SensesLocalModel.current == .apple {
            do {
                let session = LanguageModelSession(instructions: instructions)
                return try await session.respond(to: text).content
            } catch {
                AppLog.shared.add("history", "summary failed: \(error.localizedDescription)")
                return nil
            }
        }
        #endif
        guard case .downloaded = SensesLocalModel.current else { return nil }
        return await BacktapeModel.shared.respond(to: text, instructions: instructions)
    }
}
