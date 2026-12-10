import SwiftUI
import VivoTWSWidgetData
import WidgetKit

private struct EarbudEntry: TimelineEntry {
    let date: Date
    let status: WidgetStatus?
}

private struct EarbudProvider: TimelineProvider {
    func placeholder(in context: Context) -> EarbudEntry {
        EarbudEntry(date: .now, status: WidgetStatus(connected: true, mode: "降噪", left: 82, right: 80))
    }

    func getSnapshot(in context: Context, completion: @escaping (EarbudEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<EarbudEntry>) -> Void) {
        completion(Timeline(entries: [currentEntry()], policy: .never))
    }

    private func currentEntry() -> EarbudEntry {
        let snapshot = WidgetStore.read()
        return EarbudEntry(date: snapshot?.date ?? .now, status: snapshot?.status)
    }
}

@main
struct VivoTWSWidgetBundle: WidgetBundle {
    var body: some Widget {
        VivoTWSWidget()
    }
}

private struct VivoTWSWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetStore.kind, provider: EarbudProvider()) { entry in
            EarbudWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(WidgetStore.controlURL)
        }
        .configurationDisplayName("Vivo TWS")
        .description("查看 Air3 Pro 双耳电量和降噪状态。点按降噪、关闭或通透直接切换。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct EarbudWidgetView: View {
    let entry: EarbudEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(family == .systemMedium ? "Vivo TWS Air3 Pro" : "Vivo TWS", systemImage: "earbuds")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 2)

            if let status = entry.status, status.connected {
                Text(status.mode ?? "模式未知").font(.headline).lineLimit(1)
                HStack(spacing: 8) {
                    battery("左", status.left)
                    battery("右", status.right)
                    if family == .systemMedium {
                        Spacer(minLength: 0)
                        Text(entry.date, style: .time).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                modeButtons(current: status.mode)
            } else {
                Text("控制未连接").font(.headline)
                Text("点按打开控制").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func modeButtons(current: String?) -> some View {
        HStack(spacing: 3) {
            ForEach(WidgetMode.allCases, id: \.self) { mode in
                let selected = current == mode.title
                Button(intent: WidgetNoiseModeIntent(mode: mode.rawValue)) {
                    tabLabel(mode, selected: selected)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func tabLabel(_ mode: WidgetMode, selected: Bool) -> some View {
        VStack(spacing: 3) {
            Text(mode.title)
                .font(.caption2.weight(selected ? .bold : .medium))
            Capsule()
                .fill(selected ? Color.primary : Color.clear)
                .frame(width: 12, height: 2)
        }
        .foregroundStyle(selected ? .primary : .secondary)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func battery(_ title: String, _ value: Int?) -> some View {
        HStack(spacing: 2) {
            Text(title).foregroundStyle(.secondary)
            Text(value.map { "\($0)%" } ?? "—").fontWeight(.medium).monospacedDigit()
        }
        .font(.caption2)
        .accessibilityElement(children: .combine)
    }
}
