import SwiftUI

/// "Updated 5 min ago" under a pack, routine or exercise name. Re-reads the
/// clock each minute, so the words don't go stale on an open screen.
struct UpdatedLine: View {
    var date: Date
    var color: Color = Theme.groundSecondary

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            Text(Self.label(date, now: context.date))
                .font(Theme.mono(12, relativeTo: .caption))
                .foregroundStyle(color)
        }
    }

    static func label(_ date: Date, now: Date = .now) -> String {
        let age = now.timeIntervalSince(date)
        if age < 60 { return "Updated just now" }
        if age < 7 * 86_400 {
            let f = RelativeDateTimeFormatter()
            f.unitsStyle = .short
            return "Updated \(f.localizedString(for: date, relativeTo: now))"
        }
        let sameYear = Calendar.current.isDate(date, equalTo: now, toGranularity: .year)
        return "Updated \(date.formatted(sameYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year()))"
    }
}
