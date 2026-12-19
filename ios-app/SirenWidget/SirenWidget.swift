import AppIntents
import SwiftUI
import WidgetKit

nonisolated struct WarmupEntry: TimelineEntry {
    struct Item: Hashable {
        var id: String
        var name: String
        var minutes: Int
    }
    var date: Date
    var items: [Item]
}

nonisolated struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> WarmupEntry {
        WarmupEntry(date: .now, items: [.init(id: "", name: "Quick", minutes: 5), .init(id: "", name: "Giggable", minutes: 10),
                                        .init(id: "", name: "Full", minutes: 21)])
    }

    func getSnapshot(in context: Context, completion: @escaping (WarmupEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WarmupEntry>) -> Void) {
        // The app reloads the widget whenever routines change, so no schedule is needed.
        completion(Timeline(entries: [entry()], policy: .never))
    }

    private func entry() -> WarmupEntry {
        guard let snap = LibraryStore.readSnapshot() else { return WarmupEntry(date: .now, items: []) }
        let exercises = Dictionary(snap.exercises.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let live = snap.routines.filter { $0.deletedAt == nil }.sorted { ($0.sort, $0.name) < ($1.sort, $1.name) }
        let pinned = live.filter(\.widgetPinned)
        let items = (pinned.isEmpty ? live : pinned).prefix(4).map { r in
            WarmupEntry.Item(id: r.id, name: r.name, minutes: max(1, Int((Estimate.routineSeconds(r, exercises: exercises) / 60).rounded())))
        }
        return WarmupEntry(date: .now, items: Array(items))
    }
}

private let pink = Color(red: 0xE0 / 255, green: 0x45 / 255, blue: 0x7B / 255)

struct WarmupWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WarmupEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            if let first = entry.items.first {
                Button(intent: StartRoutineIntent(routineID: first.id)) {
                    Image(systemName: "music.mic").font(.title2)
                }
                .buttonStyle(.plain)
                .widgetAccentable()
            }
        case .accessoryRectangular:
            if let first = entry.items.first {
                Button(intent: StartRoutineIntent(routineID: first.id)) {
                    VStack(alignment: .leading) {
                        Label("Warm up", systemImage: "music.mic").font(.headline)
                        Text("\(first.name) · \(first.minutes) min")
                    }
                }
                .buttonStyle(.plain)
            }
        case .systemSmall:
            small
        default:
            list
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Warm up").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if let first = entry.items.first {
                Button(intent: StartRoutineIntent(routineID: first.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Image(systemName: "play.circle.fill").font(.system(size: 44)).foregroundStyle(pink)
                        Text(first.name).font(.headline).lineLimit(1)
                        Text("\(first.minutes) min").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text("Open Siren to set up warm-ups.").font(.caption)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Warm up").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(entry.items.prefix(family == .systemLarge ? 4 : 3), id: \.self) { item in
                Button(intent: StartRoutineIntent(routineID: item.id)) {
                    HStack {
                        Image(systemName: "play.fill").foregroundStyle(pink)
                        Text(item.name).font(.headline).lineLimit(1)
                        Spacer()
                        Text("\(item.minutes) min").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(.fill.tertiary, in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            if entry.items.isEmpty { Text("Open Siren to set up warm-ups.").font(.caption) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct WarmupWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "warmups", provider: Provider()) { entry in
            WarmupWidgetView(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Warm-ups")
        .description("Start a warm-up with one tap. It plays without opening the app.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct SirenWidgets: WidgetBundle {
    var body: some Widget {
        WarmupWidget()
    }
}
