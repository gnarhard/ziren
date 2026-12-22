import SwiftUI

/// Discover: every pack singers share, newest first. Everyone sees the same
/// page, so your own packs are in the list like any other, and nothing marks
/// them. Only singers you blocked are missing.
struct DiscoverView: View {
    @Environment(API.self) private var api
    private let blocked = BlockedSingers.shared
    @State private var packs: [DiscoverPack]?
    @State private var problem: String?
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Discover").font(Theme.title(34)).foregroundStyle(Theme.onGround).accessibilityAddTraits(.isHeader)
                    Text("Packs from singers on Ziren").font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
                }
                .clayRow(top: 8, bottom: 8)
                if let problem {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Discover didn't load").font(Theme.body(16, .bold)).foregroundStyle(Theme.text)
                        Text(problem).font(Theme.body(13)).foregroundStyle(Theme.secondary)
                        Button("Try again") { Task { await load() } }.buttonStyle(QuietButtonStyle())
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .card(radius: 16)
                    .clayRow()
                }
                if let packs = packs.map(blocked.visible) {
                    ForEach(packs) { p in
                        Button { path.append(p.id) } label: { DiscoverRow(pack: p) }
                            .buttonStyle(.plain)
                            .clayRow(top: 5, bottom: 5)
                    }
                    if packs.isEmpty, problem == nil, self.packs?.isEmpty == false {
                        Text("Nothing to show: you blocked every singer who shares a pack. You can unblock them in Settings.")
                            .font(Theme.body(15)).foregroundStyle(Theme.tertiary).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .card(radius: 18, padding: 20)
                            .clayRow(top: 7, bottom: 7)
                    } else if packs.isEmpty, problem == nil {
                        Text("No one has shared a pack yet. To share one of yours, open it in Packs, tap Edit, and turn on Share in Discover.")
                            .font(Theme.body(15)).foregroundStyle(Theme.tertiary).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .card(radius: 18, padding: 20)
                            .clayRow(top: 7, bottom: 7)
                    }
                } else if problem == nil {
                    ProgressView().tint(Theme.onGround)
                        .frame(maxWidth: .infinity, minHeight: 120)
                        .accessibilityLabel("Loading packs")
                        .clayRow()
                }
            }
            .clayList()
            .refreshable { await load() }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                if let p = packs?.first(where: { $0.id == id }) { DiscoverPackView(pack: p) { block(p) } }
            }
        }
        .task { await load() }
        #if DEBUG
        // -ZirenOpenDiscover YES opens the first pack, for screenshots.
        .onChange(of: packs) { old, new in
            if old == nil, UserDefaults.standard.bool(forKey: "ZirenOpenDiscover"), let id = new?.first?.id { path = [id] }
        }
        #endif
    }

    /// Hides the singer's packs at once, and tells the moderator which pack it was.
    private func block(_ p: DiscoverPack) {
        path = []
        blocked.block(p)
        Task { try? await api.report(pack: p.id, .blocked) }
    }

    private func load() async {
        do {
            let fresh = try await api.discover()
            // Don't pull a pack out from under someone reading it.
            if let open = path.first, let kept = packs?.first(where: { $0.id == open }), !fresh.contains(where: { $0.id == open }) {
                packs = fresh + [kept]
            } else {
                packs = fresh
            }
            problem = nil
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return }
            problem = (error as? API.Failure)?.message ?? "Check your connection. Your own warm-ups play without one."
        }
    }
}

private extension DiscoverPack {
    var by: String { "by \(ownerName ?? "a singer")" }

    /// The pack as a library of its own, held in memory, so the app's
    /// friezes and time estimates read it the way they read the singer's.
    @MainActor var library: LibraryStore {
        LibraryStore(url: nil, seed: Library(version: 0, packs: [], routines: routines, exercises: exercises))
    }
}

private struct PackIcon: View {
    var color: String?
    var size: CGFloat

    var body: some View {
        Image(systemName: "folder.fill")
            .font(.system(size: size * 0.42))
            .foregroundStyle(Theme.ink)
            .frame(width: size, height: size)
            .background(PackColors.color(color) ?? Theme.restingRidge, in: RoundedRectangle(cornerRadius: size / 4))
            .accessibilityHidden(true)
    }
}

private struct DiscoverRow: View {
    var pack: DiscoverPack

    var body: some View {
        HStack(spacing: 12) {
            PackIcon(color: pack.color, size: 48)
            VStack(alignment: .leading, spacing: 1) {
                Text(pack.name).font(Theme.body(16, .bold, relativeTo: .headline)).lineLimit(1)
                Text(pack.by).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.tertiary).lineLimit(1)
                Text(PackRow.meta(pack.routines, store: pack.library)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.secondary)
        }
        .card(radius: 16)
        .contentShape(Rectangle())
    }
}

/// A shared pack: its routines, each with the exercises it plays.
private struct DiscoverPackView: View {
    var pack: DiscoverPack
    var block: () -> Void
    @State private var store: LibraryStore

    init(pack: DiscoverPack, block: @escaping () -> Void) {
        self.pack = pack
        self.block = block
        _store = State(initialValue: pack.library)
    }

    var body: some View {
        List {
            HStack(spacing: 14) {
                PackIcon(color: pack.color, size: 64)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pack.name).font(Theme.title(32)).lineLimit(2).accessibilityAddTraits(.isHeader)
                    Text(pack.by).font(Theme.body(13, relativeTo: .footnote)).foregroundStyle(Theme.groundSecondary)
                    Text(PackRow.meta(pack.routines, store: store)).font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.groundSecondary)
                }
            }
            .clayRow(top: 16, bottom: 9)
            ForEach(pack.routines) { r in routine(r).clayRow(top: 7, bottom: 7) }
            ReportPack(id: pack.id).clayRow(top: 16, bottom: 5)
            ConfirmingDeleteButton(title: "Block singer", question: "Block \(pack.ownerName ?? "this singer")?",
                                   detail: "Hides all their packs on this phone and reports this one.", confirm: "Block", action: block)
                .clayRow(top: 5, bottom: 16)
        }
        .clayList()
        .foregroundStyle(Theme.onGround)
        .navigationBarTitleDisplayMode(.inline)
        .figureBackButton()
    }

    private func routine(_ r: Routine) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { g in
                FriezeThumbnail(routine: r, store: store, size: CGSize(width: g.size.width, height: 84), style: .hero)
            }
            .frame(height: 84)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.name).font(Theme.body(18, .heavy, relativeTo: .title3)).foregroundStyle(Theme.text)
                Text("\(Estimate.label(store.seconds(r))) · \(r.steps.count == 1 ? "1 exercise" : "\(r.steps.count) exercises")")
                    .font(Theme.mono(12, relativeTo: .caption)).foregroundStyle(Theme.secondary)
                if let d = r.description {
                    Text(d).font(Theme.body(13, relativeTo: .footnote)).foregroundStyle(Theme.tertiary)
                }
            }
            ForEach(Array(r.steps.enumerated()), id: \.offset) { i, s in
                if let e = store.exercise(s.exerciseID) {
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    HStack(spacing: 12) {
                        Text("\(i + 1)").font(Theme.mono(13, relativeTo: .footnote)).foregroundStyle(Theme.secondary).frame(minWidth: 20)
                        ExerciseThumbnail(exercise: e, size: CGSize(width: 52, height: 38))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(e.name).font(Theme.body(15, .semibold)).foregroundStyle(Theme.text)
                            if let about = e.instructions?.text ?? (e.cue.text.isEmpty ? nil : e.cue.text) {
                                Text(about).font(Theme.body(12, relativeTo: .caption)).foregroundStyle(Theme.tertiary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .card(radius: 18)
    }
}

/// Reports a pack in place: the button opens into the reasons, and the
/// chosen one into thanks or what went wrong.
private struct ReportPack: View {
    var id: String
    @Environment(API.self) private var api
    @State private var step = Step.button
    @State private var problem: String?

    private enum Step { case button, asking, sending, sent }

    private static let reasons: [(API.ReportReason, String)] = [
        (.offensive, "It's offensive"), (.harmful, "It could hurt a voice"), (.spam, "It's spam"), (.copied, "It's copied from someone"),
    ]

    var body: some View {
        Group {
            switch step {
            case .button:
                Button { step = .asking } label: { Text("Report pack").frame(maxWidth: .infinity, minHeight: 52) }
                    .buttonStyle(QuietButtonStyle(radius: 14))
            case .asking, .sending:
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("What's wrong with it?").font(Theme.body(16, .bold)).foregroundStyle(Theme.text)
                        Spacer(minLength: 8)
                        Button("Cancel") { step = .button; problem = nil }.buttonStyle(QuietButtonStyle())
                    }
                    ForEach(Self.reasons, id: \.0) { reason, label in
                        Button { send(reason) } label: { Text(label).frame(maxWidth: .infinity, alignment: .leading) }
                            .buttonStyle(QuietButtonStyle())
                    }
                    if let problem {
                        Text(problem).font(Theme.body(13)).foregroundStyle(Theme.coral)
                    }
                }
                .disabled(step == .sending)
                .opacity(step == .sending ? 0.45 : 1)
                .card(radius: 16)
            case .sent:
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reported").font(Theme.body(16, .bold)).foregroundStyle(Theme.text)
                    Text("Thanks. We'll look at this pack and take it down if it breaks the rules.")
                        .font(Theme.body(13)).foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .card(radius: 16)
            }
        }
        .animation(.snappy(duration: 0.2), value: step)
        #if DEBUG
        .onAppear { if UserDefaults.standard.bool(forKey: "ZirenReportPack"), step == .button { step = .asking } }
        #endif
    }

    private func send(_ reason: API.ReportReason) {
        step = .sending
        problem = nil
        Task {
            do {
                try await api.report(pack: id, reason)
                step = .sent
            } catch {
                problem = (error as? API.Failure)?.message ?? "The report wasn't sent. Check your connection and try again."
                step = .asking
            }
        }
    }
}
