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
        WarmupEntry(date: .now, items: [.init(id: "", name: "Quick", minutes: 5), .init(id: "", name: "Aggressive", minutes: 10),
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

/// The app's black-figure colours: clay ground, glaze-black figures, cream text.
private enum Vase {
    static let clay = Color(red: 0xD9 / 255, green: 0xA0 / 255, blue: 0x60 / 255)
    static let glaze = Color(red: 0x1A / 255, green: 0x16 / 255, blue: 0x12 / 255)
    static let groundSecondary = Color(red: 0x4A / 255, green: 0x2E / 255, blue: 0x14 / 255)
    static let cream = Color(red: 0xF4 / 255, green: 0xEA / 255, blue: 0xD8 / 255)
    static let secondary = Color(red: 0xCD / 255, green: 0xA5 / 255, blue: 0x7A / 255)
    static let brightClay = Color(red: 0xF2 / 255, green: 0xB5 / 255, blue: 0x6A / 255)
}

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
            Text("Warm up").font(.caption.weight(.semibold)).foregroundStyle(Vase.groundSecondary)
            if let first = entry.items.first {
                Button(intent: StartRoutineIntent(routineID: first.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Vase.brightClay)
                            .frame(width: 44, height: 44)
                            .background(Vase.glaze, in: Circle())
                        Text(first.name).font(.headline).lineLimit(1).foregroundStyle(Vase.glaze)
                        Text("\(first.minutes) min").font(.caption).foregroundStyle(Vase.groundSecondary)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text("Open Ziren to set up warm-ups.").font(.caption).foregroundStyle(Vase.glaze)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Warm up").font(.caption.weight(.semibold)).foregroundStyle(Vase.groundSecondary)
            ForEach(entry.items.prefix(family == .systemLarge ? 4 : 3), id: \.self) { item in
                Button(intent: StartRoutineIntent(routineID: item.id)) {
                    HStack {
                        Image(systemName: "play.fill").foregroundStyle(Vase.brightClay)
                        Text(item.name).font(.headline).lineLimit(1).foregroundStyle(Vase.cream)
                        Spacer()
                        Text("\(item.minutes) min").font(.subheadline).foregroundStyle(Vase.secondary)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .background(Vase.glaze, in: .rect(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            }
            if entry.items.isEmpty { Text("Open Ziren to set up warm-ups.").font(.caption).foregroundStyle(Vase.glaze) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct WarmupWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "warmups", provider: Provider()) { entry in
            WarmupWidgetView(entry: entry).containerBackground(Vase.clay, for: .widget)
        }
        .configurationDisplayName("Warm-ups")
        .description("Start a warm-up with one tap. It plays without opening the app.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct ZirenWidgets: WidgetBundle {
    var body: some Widget {
        WarmupWidget()
    }
}
