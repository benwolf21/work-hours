#if os(macOS)
import SwiftUI

/// The Work page's line on the Mac: the next shift, when to leave, and how you get there.
struct WorkNextShiftLine: View {
    @State private var mode = CommuteETAEngine.shared.preferredTravelMode
    @State private var words = ""

    var body: some View {
        HStack(spacing: 8) {
            if !words.isEmpty {
                Text(words).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Picker("Getting to work", selection: $mode) {
                ForEach(CommuteTravelMode.allCases) { Text($0.rawValue.capitalized).tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).controlSize(.small).fixedSize()
            .help("How you get to work. The leave-by time follows it.")
        }
        .task { await refresh() }
        .onChange(of: mode) { _, now in
            CommuteETAEngine.shared.preferredTravelMode = now
            Task { await refresh() }
        }
    }

    @MainActor private func refresh() async {
        await NextShiftCountdownManager.shared.reconcile(workHourEntries: WorkJobs.allEntries())
        let manager = NextShiftCountdownManager.shared
        words = Self.words(workplace: manager.nextShift?.workplaceName, start: manager.nextShift?.shiftStart, leaveBy: manager.departureTime)
    }

    nonisolated static func words(workplace: String?, start: Date?, leaveBy: Date?, timeZone: TimeZone = .current) -> String {
        guard let workplace, let start else { return "" }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = timeZone
        clock.dateFormat = "h:mm a"
        let leave = leaveBy.map { " · leave by \(clock.string(from: $0))" } ?? ""
        return "Next shift at \(workplace) starts \(clock.string(from: start))\(leave)"
    }
}
#endif
