import SwiftUI
import VivoTWSCore

struct ControlPanel: View {
    let model: MenuModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("vivo TWS Air3 Pro").font(.title2.bold())
                Text(model.busy && model.phase == .connected ? "正在与耳机通信…" : model.phase.text)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 24) {
                LabeledContent("左耳", value: percent(model.battery?.left))
                LabeledContent("右耳", value: percent(model.battery?.right))
            }
            .monospacedDigit()

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("降噪模式").font(.headline)
                HStack(spacing: 8) {
                    modeButton(.on, icon: "waveform.badge.minus")
                    modeButton(.off, icon: "circle")
                    modeButton(.transparency, icon: "ear")
                }
                .disabled(model.phase != .connected || model.busy)
            }

            if let message = model.message {
                Text(message).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !model.choices.isEmpty {
                Menu("选择耳机") {
                    ForEach(model.choices) { device in
                        Button("\(device.name) · \(device.id.uuidString.suffix(6))") { model.choose(device) }
                    }
                }
            }

            HStack {
                if model.phase == .connected {
                    Button("刷新") { model.refresh() }.disabled(model.busy)
                }
                Button("重新连接") { model.reconnect() }
                    .disabled(model.phase == .connected && model.busy)
                Spacer()
                Menu("更多") {
                    LoginControls()
                    Divider()
                    Button("退出 Vivo TWS") { NSApplication.shared.terminate(nil) }
                        .keyboardShortcut("q")
                }
                .fixedSize()
            }
        }
        .padding(20)
        .frame(width: 350, alignment: .leading)
    }

    private func modeButton(_ mode: ANCMode, icon: String) -> some View {
        let selected = model.mode == mode
        return Button {
            model.setMode(mode)
        } label: {
            VStack(spacing: 5) {
                Image(systemName: selected ? "checkmark.circle.fill" : icon)
                    .font(.system(size: 17))
                Text(mode.title)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
        }
        .buttonStyle(.bordered)
        .tint(selected ? .accentColor : .secondary)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
