import SwiftUI

/// Settings › Models › Voice: where to put Poki on the Action Button, in Control Center and on the Lock Screen.
struct ActionButtonSection: View {
    var body: some View {
        Section {
            Label {
                Text("Settings › Action Button › Shortcut › xiavis Anytime", tableName: "Entry")
            } icon: {
                Image(systemName: "button.programmable")
            }
        } header: {
            Group {
                Text("Action Button", tableName: "Entry")
            }
            .settingsHeader()
        } footer: {
            Group {
                Text("Press and hold the Action button to talk with xiavis without leaving the current app. Press and hold it again to end the conversation. Use Talk to xiavis in Controls to open the app, or Ask xiavis to prefill a question. Talk to xiavis is also available in Control Center and on the Lock Screen.", tableName: "Entry")
            }
            .settingsFooter()
        }
    }
}
