import LidAwakeCore
import LidAwakeShared
import SwiftUI

/// The Agents pane's first section: Connect or Disconnect each agent's hooks, which tell Dead Awake
/// when the agent works, waits for the user or is done.
struct AgentHooksSection: View {
    @ObservedObject var hooks: AgentHooks

    var body: some View {
        Section {
            ForEach(HookAgent.allCases, id: \.self) { agent in
                row(agent)
            }
        } header: {
            Text("Agent hooks")
        } footer: {
            Text("Hooks tell Dead Awake when an agent works, waits for you or is done. They pass on no prompt, question or output.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func row(_ agent: HookAgent) -> some View {
        let state = hooks.state(agent)
        let name = agent.displayName
        return LabeledContent {
            HStack(spacing: 8) {
                // Out of date hooks still run the moved tool's path, so they can be updated or removed.
                if state != .connected {
                    Button("Connect") { hooks.connect(agent) }
                        .accessibilityLabel(Text("Connect \(name)"))
                }
                if state == .connected || state == .outdated {
                    Button("Disconnect") { hooks.disconnect(agent) }
                        .accessibilityLabel(Text("Disconnect \(name)"))
                }
            }
        } label: {
            Text(verbatim: name)
            detail(agent, state: state)
        }
    }

    private func detail(_ agent: HookAgent, state: AgentHooks.State) -> Text {
        switch state {
        case .notConnected:
            return Text("Not connected")
        case .connected:
            // Codex runs a new hook only once the user has trusted it.
            return agent == .codex ? Text("Connected. Approve the hooks once in Codex with /hooks.") : Text("Connected")
        case .outdated:
            return marked("exclamationmark.triangle.fill", .orange, Text("Out of date. Connect again to update the hooks."))
        case .failed(let message):
            return marked("exclamationmark.octagon.fill", .red, Text(verbatim: message))
        }
    }

    /// The symbol and colour the menu bar window's banners use for the same kind of message.
    private func marked(_ symbol: String, _ color: Color, _ text: Text) -> Text {
        Text(Image(systemName: symbol)).foregroundColor(color) + Text(verbatim: " ") + text
    }
}
