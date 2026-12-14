import Foundation
import SwiftUI
import PhotosUI
#if canImport(HealthKit) && !os(macOS)
import HealthKit
#elseif canImport(AppKit)
import AppKit
#endif
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif
import UserNotifications
import WidgetKit
import CoreText
import UniformTypeIdentifiers
#if canImport(ActivityKit) && !os(macOS)
import ActivityKit
#elseif canImport(AppKit)
import AppKit
#endif
import CoreTransferable

extension WorkHoursPanel {
    struct ShiftDayGroup {
        let date: Date
        var entries: [WorkHourEntry]
    }

    /// Same content behind both the tile-view and list-view shift cards' long-press menu — mobile
    /// "long press acts like right-click" for the shift's own row-level actions, beyond the always-
    /// visible swipe actions (Edit/Delete) that were already there.
    @ViewBuilder
    func shiftContextMenuContent(_ entry: WorkHourEntry) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            toggleEditingShift(entry)
        } label: {
            Label("Edit Shift", systemImage: "pencil")
        }

        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            duplicateShift(entry)
        } label: {
            Label("Duplicate Shift", systemImage: "plus.square.on.square")
        }

        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            toggleEditingShift(entry)
        } label: {
            Label("Add Note", systemImage: "note.text.badge.plus")
        }

        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onNavigateToSection("arrivalProof")
        } label: {
            Label("View Arrival Proof", systemImage: "location.fill")
        }

        Divider()

        Button(role: .destructive) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onDeleteEntry(entry)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    /// Copies date/hours/minutes/note (including the encoded SHIFT_RANGE/BREAK_RANGE lines, so the
    /// duplicate keeps the same displayed time range) into the manual-entry form fields and saves —
    /// same path a person typing the same shift in by hand would take, just pre-filled.
    func duplicateShift(_ entry: WorkHourEntry) {
        dateInput = entry.date
        hoursInput = String(entry.hours)
        minutesInput = String(entry.minutes)
        noteInput = entry.note ?? ""
        onAdd()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    func groupedShiftsByDay(_ entries: [WorkHourEntry]) -> [ShiftDayGroup] {
        var groups: [ShiftDayGroup] = []
        let calendar = Calendar.current
        for entry in entries {
            if let lastIndex = groups.indices.last, calendar.isDate(groups[lastIndex].date, inSameDayAs: entry.date) {
                groups[lastIndex].entries.append(entry)
            } else {
                groups.append(ShiftDayGroup(date: entry.date, entries: [entry]))
            }
        }
        return groups
    }

    @ViewBuilder
    func weekdayHeaderView(for date: Date) -> some View {
        HStack(spacing: 6) {
            Text(date.formatted(.dateTime.weekday(.wide)))
                .font(adaptiveFont(11, weight: .bold, theme: theme))
                .foregroundColor(theme.main)

            Text(shortDateText(date))
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.6))

            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    func quickStatChip(icon: String, title: String, value: String) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9))
                Text(title)
                    .font(adaptiveFont(10, weight: .bold, theme: theme))
                    .tracking(0.4)
            }
            .foregroundColor(theme.accent.opacity(0.7))

            Text(value)
                .font(wolfFont(13, weight: .bold))
                .foregroundColor(theme.main)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(minWidth: 66)
        .padding(.vertical, 7)
        .padding(.horizontal, 10)
        .harvestInnerTile(theme, corner: 11)
    }

    @ViewBuilder
    func workShiftQuickStatsRow() -> some View {
        let shifts = sortedWorkShiftEntries
        if shifts.isEmpty {
            Text("No stats for this filter yet")
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.62))
        } else {
            let totalMinutes = shifts.reduce(0) { $0 + paidMinutes(for: $1) }
            let totalGross = Double(totalMinutes) / 60.0 * hourlyRate
            let paid = shifts.map { paidMinutes(for: $0) }
            let averageMinutes = paid.reduce(0, +) / paid.count
            let bestGross = shifts.map { Double(paidMinutes(for: $0)) / 60.0 * hourlyRate }.max() ?? 0

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    quickStatChip(icon: "number", title: "SHIFTS", value: "\(shifts.count)")
                    quickStatChip(icon: "clock", title: "TOTAL", value: timeText(totalMinutes))
                    quickStatChip(icon: "dollarsign.circle", title: "NET", value: estimatedNetPayText(for: totalGross))
                    quickStatChip(icon: "chart.bar", title: "AVG", value: timeText(averageMinutes))
                    quickStatChip(icon: "star.fill", title: "BEST", value: estimatedNetPayText(for: bestGross))
                }
            }
        }
    }

    @ViewBuilder
    func workShiftOrganizerControls() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(theme.accent.opacity(0.6))

                TextField("Search notes, dates, or weekday", text: $workShiftSearchText)
                    .font(wolfFont(11, weight: .regular))
                    .foregroundColor(theme.main)

                if !workShiftSearchText.isEmpty {
                    Button {
                        workShiftSearchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundColor(theme.accent.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .harvestInnerTile(theme, corner: 12)

            HStack(spacing: 8) {
                Menu {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        workShiftViewMode = "tile"
                    } label: {
                        Label("Tile", systemImage: "square.grid.2x2")
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        workShiftViewMode = "list"
                    } label: {
                        Label("List", systemImage: "list.bullet")
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        workShiftViewMode = "compact"
                    } label: {
                        Label("Compact", systemImage: "text.justify")
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        workShiftViewMode = "large"
                    } label: {
                        Label("Large", systemImage: "rectangle.portrait")
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        workShiftViewMode = "calendar"
                    } label: {
                        Label("Calendar", systemImage: "calendar")
                    }
                } label: {
                    organizerMenuButtonLabel(icon: workShiftViewIcon, caption: "VIEW", value: workShiftViewLabel)
                }

                Menu {
                    Picker("Sort", selection: $workShiftSortMode) {
                        Text("Newest").tag("newest")
                        Text("Oldest").tag("oldest")
                        Text("Shortest").tag("shortest")
                        Text("Longest").tag("longest")
                        Text("Weekday").tag("weekday")
                        Text("Highest pay").tag("highestPay")
                        Text("Lowest pay").tag("lowestPay")
                    }
                } label: {
                    organizerMenuButtonLabel(icon: "arrow.up.arrow.down", caption: "SORT", value: workShiftSortLabel)
                }

                Menu {
                    Picker("Filter", selection: $workShiftDateFilter) {
                        Text("Last 4 Added").tag("recent4")
                        Text("All").tag("all")
                        Text("Today").tag("today")
                        Text("7 days").tag("week")
                        Text("14 days").tag("fourteen")
                        Text("30 days").tag("month")
                        Text("Paycheck Window").tag("paycheck")
                        Text("Date").tag("date")
                        Text("Range").tag("range")
                    }
                } label: {
                    organizerMenuButtonLabel(icon: "line.3.horizontal.decrease.circle", caption: "FILTER", value: workShiftDateFilterLabel)
                }
            }

            if workShiftDateFilter == "date" {
                DatePicker("Jump to date", selection: $workShiftSearchDate, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .font(adaptiveFont(10, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent.opacity(0.78))
                    .tint(theme.accent)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .harvestInnerTile(theme, corner: 11)
            }

            if workShiftDateFilter == "range" {
                HStack(spacing: 10) {
                    DatePicker("From", selection: $workShiftRangeStartDate, displayedComponents: .date)
                        .datePickerStyle(.compact)

                    DatePicker("To", selection: $workShiftRangeEndDate, displayedComponents: .date)
                        .datePickerStyle(.compact)
                }
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .tint(theme.accent)
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .harvestInnerTile(theme, corner: 11)
            }


            HStack(spacing: 8) {
                Label(workShiftOrganizerStatusText, systemImage: "chart.bar.xaxis")
                    .font(adaptiveFont(10, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)

                Spacer(minLength: 4)

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                        workShiftDateFilter = "recent4"
                        workShiftSearchDate = Date()
                        workShiftSortMode = "newest"
                    }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(theme.accent.opacity(hasActiveShiftFilters ? 0.85 : 0.3))
                        .padding(6)
                        .background(theme.accent.opacity(0.10))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!hasActiveShiftFilters)
                .accessibilityLabel("Reset sort and filters")
            }
            .padding(.horizontal, 2)

            workShiftQuickStatsRow()
        }
    }

    var hasActiveShiftFilters: Bool {
        workShiftDateFilter != "recent4" || workShiftSortMode != "newest"
    }

    @ViewBuilder
    func organizerMenuButtonLabel(icon: String, caption: String, value: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(theme.accent)

            Text(caption)
                .font(adaptiveFont(10, weight: .black, theme: theme))
                .tracking(0.6)
                .foregroundColor(theme.accent.opacity(0.55))

            Text(value)
                .font(wolfFont(11, weight: .semibold))
                .foregroundColor(theme.main)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .harvestInnerTile(theme, corner: 12)
    }

    @ViewBuilder
    func workShiftViewButton(title: String, icon: String, mode: String) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                workShiftViewMode = mode
            }
        } label: {
            Label(title, systemImage: icon)
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(workShiftViewMode == mode ? theme.bg : theme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background(workShiftViewMode == mode ? theme.accent : theme.accent.opacity(0.10))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func workShiftMenuLabel(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Label(title, systemImage: icon)
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .lineLimit(1)

            Spacer(minLength: 0)

            Text(value)
                .font(wolfFont(10, weight: .regular))
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Image(systemName: "chevron.down")
                .font(adaptiveFont(9, weight: .regular, theme: theme))
        }
        .foregroundColor(theme.accent)
        .padding(.vertical, 8)
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity)
        .harvestInnerTile(theme, corner: 12)
    }

    @ViewBuilder
    func workShiftCompactRow(_ entry: WorkHourEntry) -> some View {
        let grossPay = Double(paidMinutes(for: entry)) / 60.0 * hourlyRate
        let isToday = Calendar.current.isDateInToday(entry.date)

        HStack(spacing: 8) {
            Text(shortDateText(entry.date))
                .font(adaptiveFont(11, weight: .regular, theme: theme))
                .foregroundColor(theme.main)
                .frame(width: 58, alignment: .leading)
                .lineLimit(1)

            Text(shortWeekdayText(entry.date))
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.78))
                .frame(width: 36, alignment: .leading)
                .lineLimit(1)

            if let breakRange = displayedBreakRange(for: entry) {
                Text("Break \(breakRange)")
                    .font(adaptiveFont(10, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent.opacity(0.62))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            if let unpaidBreak = displayedUnpaidBreakText(for: entry) {
                Text("Unpaid −\(unpaidBreak)")
                    .font(adaptiveFont(10, weight: .regular, theme: theme))
                    .foregroundColor(Color.orange.opacity(0.82))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            Text(timeText(paidMinutes(for: entry)))
                .font(wolfFont(11, weight: .regular, design: .monospaced))
                .foregroundColor(theme.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)

            Text(estimatedNetPayText(for: grossPay))
                .font(adaptiveFont(11, weight: .bold, theme: theme))
                .foregroundColor(.green)
                .frame(width: 68, alignment: .trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 9)
        .background(
            editingShiftEntry?.id == entry.id ? theme.accent.opacity(0.11)
                : (isToday ? Color.green.opacity(0.14) : theme.main.opacity(theme.isLight ? 0.055 : 0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(
                    editingShiftEntry?.id == entry.id ? theme.accent.opacity(0.38)
                        : (isToday ? Color.green.opacity(0.6) : theme.accent.opacity(0.11)),
                    lineWidth: editingShiftEntry?.id == entry.id || isToday ? 1.5 : 1
                )
        )
        .shadow(color: isToday ? Color.green.opacity(0.4) : .clear, radius: isToday ? 6 : 0)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            toggleEditingShift(entry)
        }
        .contextMenu {
            shiftContextMenuContent(entry)
        }
    }


    @ViewBuilder
    func workShiftListRow(_ entry: WorkHourEntry) -> some View {
        let isNewlySaved = newlySavedShiftDate.map { abs(entry.date.timeIntervalSince($0)) < 2 } ?? false
        let isToday = Calendar.current.isDateInToday(entry.date)
        let isEditingThis = editingShiftEntry?.id == entry.id
        let grossPay = Double(paidMinutes(for: entry)) / 60.0 * hourlyRate

        // Broken into named values (rather than inline in the view tree below) specifically to keep
        // the compiler's type-checker fast — this function previously hit "unable to type-check this
        // expression in reasonable time" once a 4th nested nested nested `?:` case (today) was added
        // to `.background`/`.stroke` inline.
        let rowBackgroundColor: Color = {
            if isNewlySaved { return theme.accent.opacity(0.14) }
            if isEditingThis { return theme.accent.opacity(0.11) }
            if isToday { return Color.green.opacity(0.13) }
            return theme.main.opacity(theme.isLight ? 0.06 : 0.055)
        }()
        let rowStrokeColor: Color = {
            if isNewlySaved { return theme.accent.opacity(0.72) }
            if isEditingThis { return theme.accent.opacity(0.42) }
            if isToday { return Color.green.opacity(0.6) }
            return theme.accent.opacity(0.14)
        }()
        let rowStrokeWidth: CGFloat = (isNewlySaved || isEditingThis || isToday) ? 1.5 : 1
        let rowGlowColor: Color = (isToday && !isNewlySaved) ? Color.green.opacity(0.4) : .clear
        let rowGlowRadius: CGFloat = (isToday && !isNewlySaved) ? 6 : 0

        let leadingBarColor: Color = isEditingThis ? theme.accent : (isToday ? Color.green : tileColor(for: entry).opacity(0.72))

        HStack(alignment: .center, spacing: 10) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(leadingBarColor)
                .frame(width: 5)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(shortWeekdayText(entry.date)), \(shortDateText(entry.date))")
                        .font(adaptiveFont(13, weight: .regular, theme: theme))
                        .foregroundColor(theme.main)
                        .lineLimit(1)

                    if isToday {
                        Text("TODAY")
                            .font(adaptiveFont(10, weight: .bold, theme: theme))
                            .foregroundColor(.white)
                            .tracking(0.7)
                            .padding(.vertical, 2)
                            .padding(.horizontal, 6)
                            .background(Color.green.opacity(0.85))
                            .clipShape(Capsule())
                    }

                    if isEditingThis {
                        Text("EDITING")
                            .font(adaptiveFont(10, weight: .regular, theme: theme))
                            .foregroundColor(theme.accent)
                            .tracking(0.7)
                            .padding(.vertical, 2)
                            .padding(.horizontal, 6)
                            .background(theme.accent.opacity(0.12))
                            .clipShape(Capsule())
                    }

                    if isNewlySaved {
                        Text("SAVED ✨")
                            .font(adaptiveFont(10, weight: .bold, theme: theme))
                            .foregroundColor(theme.buttonText)
                            .tracking(0.6)
                            .padding(.vertical, 2)
                            .padding(.horizontal, 6)
                            .background(theme.accent.opacity(0.95))
                            .clipShape(Capsule())
                    }
                }

                Text(displayedShiftRange(for: entry) ?? "Start/end not saved")
                    .font(adaptiveFont(11, weight: .regular, theme: theme))
                    .foregroundColor(theme.secondaryText(0.62))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)

                if let unpaidBreak = displayedUnpaidBreakText(for: entry) {
                    Text("Unpaid break deducted: \(unpaidBreak)")
                        .font(adaptiveFont(10, weight: .regular, theme: theme))
                        .foregroundColor(Color.orange.opacity(0.82))
                        .lineLimit(1)
                }

                if let note = cleanWorkNote(entry.note), !note.isEmpty {
                    Text(note)
                        .font(adaptiveFont(10, weight: .regular, theme: theme))
                        .foregroundColor(theme.accent.opacity(0.72))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            VStack(alignment: .trailing, spacing: 3) {
                Text(timeText(paidMinutes(for: entry)))
                    .font(wolfFont(13, weight: .regular))
                    .foregroundColor(theme.accent)
                    .lineLimit(1)

                Text(estimatedNetPayText(for: grossPay))
                    .font(adaptiveFont(13, weight: .bold, theme: theme))
                    .foregroundColor(.green)
                    .lineLimit(1)

                Text("Gross \(moneyText(grossPay))")
                    .font(wolfFont(10, weight: .regular))
                    .foregroundColor(theme.secondaryText(0.52))
                    .lineLimit(1)
            }
        }
        .frame(minHeight: 62)
        .padding(9)
        .contentShape(Rectangle())
        .background(rowBackgroundColor)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(rowStrokeColor, lineWidth: rowStrokeWidth)
        )
        .shadow(color: rowGlowColor, radius: rowGlowRadius)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            toggleEditingShift(entry)
        }
        .contextMenu {
            shiftContextMenuContent(entry)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                toggleEditingShift(entry)
            } label: {
                Label("Edit Shift", systemImage: "pencil")
            }
            .tint(theme.accent)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onDeleteEntry(entry)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    func fullWorkDateText(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())
    }

    @ViewBuilder
    func largeShiftDetailLine(_ title: String, value: String, icon: String) -> some View {
        let emphasized = title == "Paid duration" || title == "Duration" || title == "Net pay" || title == "Gross pay"

        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(adaptiveFont(14, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.78))
                .frame(width: 20)

            Text(title)
                .font(adaptiveFont(20, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.76))
                .frame(width: 120, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.65)

            Text(value)
                .font(
                    .system(
                        size: emphasized ? 21 : 18,
                        weight: emphasized ? .bold : .regular,
                        design: title == "Paid duration" || title == "Duration" ? .monospaced : .rounded
                    )
                )
                .foregroundColor(theme.main.opacity(0.94))
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder
    func largeShiftNotesBlock(_ note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "note.text")
                    .font(adaptiveFont(14, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent.opacity(0.78))
                    .frame(width: 20)

                Text("Notes")
                    .font(adaptiveFont(20, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent.opacity(0.76))
            }

            Text(note)
                .font(.system(size: 16, weight: .regular))
                .foregroundColor(theme.main.opacity(0.9))
                .lineLimit(20)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 30)
        }
    }

    func displayedBreakRange(for entry: WorkHourEntry) -> String? {
        guard let note = entry.note else { return nil }

        let lines = note
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        for line in lines {
            if line.hasPrefix("BREAK_RANGE:") {
                let value = line.replacingOccurrences(of: "BREAK_RANGE:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }

            if line.hasPrefix("BREAK_TIME:") {
                let value = line.replacingOccurrences(of: "BREAK_TIME:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }

            if line.hasPrefix("BREAK:") {
                let value = line.replacingOccurrences(of: "BREAK:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                return value.isEmpty ? nil : value
            }
        }

        return nil
    }

    func displayedUnpaidBreakText(for entry: WorkHourEntry) -> String? {
        guard let note = entry.note else { return nil }

        let lines = note
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        for line in lines where line.hasPrefix("UNPAID_BREAK:") {
            let value = line
                .replacingOccurrences(of: "UNPAID_BREAK:", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            return value.isEmpty ? nil : value
        }

        return nil
    }

    // Extract break start text from break range
    func breakStartText(for entry: WorkHourEntry) -> String? {
        guard let range = displayedBreakRange(for: entry) else { return nil }
        let separators = ["–", "-", "→", "to"]

        for separator in separators {
            if range.contains(separator) {
                let parts = range.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                return parts.first?.isEmpty == false ? parts.first : nil
            }
        }

        return range.isEmpty ? nil : range
    }

    // Extract break end text from break range
    func breakEndText(for entry: WorkHourEntry) -> String? {
        guard let range = displayedBreakRange(for: entry) else { return nil }
        let separators = ["–", "-", "→", "to"]

        for separator in separators {
            if range.contains(separator) {
                let parts = range.components(separatedBy: separator).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                return parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil
            }
        }

        return nil
    }

    func breakMinutesFromSavedRange(for entry: WorkHourEntry) -> Int {
        guard let startText = breakStartText(for: entry), let endText = breakEndText(for: entry) else { return 0 }

        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short

        guard let parsedStart = formatter.date(from: startText), let parsedEnd = formatter.date(from: endText) else { return 0 }

        let calendar = Calendar.current
        let startParts = calendar.dateComponents([.hour, .minute], from: parsedStart)
        let endParts = calendar.dateComponents([.hour, .minute], from: parsedEnd)

        guard let start = calendar.date(
            bySettingHour: startParts.hour ?? 0,
            minute: startParts.minute ?? 0,
            second: 0,
            of: entry.date
        ), let end = calendar.date(
            bySettingHour: endParts.hour ?? 0,
            minute: endParts.minute ?? 0,
            second: 0,
            of: entry.date
        ) else { return 0 }

        let adjustedEnd = end < start ? calendar.date(byAdding: .day, value: 1, to: end) ?? end : end
        return max(Int(adjustedEnd.timeIntervalSince(start) / 60), 0)
    }

    func paidMinutes(for entry: WorkHourEntry) -> Int {
        max(entry.totalMinutes - breakMinutesFromSavedRange(for: entry), 0)
    }

    func tileColor(for entry: WorkHourEntry) -> Color {
        switch Calendar.current.component(.weekday, from: entry.date) {
        case 2: // Monday
            return .blue
        case 3: // Tuesday
            return .green
        case 4: // Wednesday
            return .orange
        case 5: // Thursday
            return .purple
        case 6: // Friday
            return .red
        case 7: // Saturday
            return .pink
        case 1: // Sunday
            return .cyan
        default:
            return theme.accent
        }
    }

    func startOfMonth(_ date: Date) -> Date {
        let calendar = Calendar.current
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps) ?? date
    }

    func monthsWithShiftData() -> [Date] {
        var months = Set(sortedWorkShiftEntries.map { startOfMonth($0.date) })
        months.insert(startOfMonth(Date()))
        return months.sorted { $0 < $1 }
    }

    func calendarGridDates(for monthStart: Date) -> [[Date?]] {
        let calendar = Calendar.current
        guard let daysRange = calendar.range(of: .day, in: .month, for: monthStart) else { return [] }
        let numDays = daysRange.count

        var rows: [[Date?]] = []
        var currentRow: [Date?] = Array(repeating: nil, count: 7)
        var rowStarted = false

        for day in 1...numDays {
            var comps = calendar.dateComponents([.year, .month], from: monthStart)
            comps.day = day
            guard let date = calendar.date(from: comps) else { continue }
            let weekday = calendar.component(.weekday, from: date)
            let col = weekday - 1

            if col == 0 && rowStarted {
                rows.append(currentRow)
                currentRow = Array(repeating: nil, count: 7)
            }
            currentRow[col] = date
            rowStarted = true
        }
        if rowStarted {
            rows.append(currentRow)
        }
        return rows
    }

    @ViewBuilder
    func calendarDayTile(_ entry: WorkHourEntry) -> some View {
        let entryPaidMinutes = paidMinutes(for: entry)
        let isToday = Calendar.current.isDateInToday(entry.date)

        VStack(spacing: 1) {
            Text("\(Calendar.current.component(.day, from: entry.date))")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(isToday ? .white : theme.main)

            Text(estimatedNetPayText(for: Double(entryPaidMinutes) / 60.0 * hourlyRate))
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(isToday ? .white : .green)
                .lineLimit(1)
                .minimumScaleFactor(0.5)

            Text(timeText(entryPaidMinutes))
                .font(.system(size: 10, weight: .regular))
                .foregroundColor(isToday ? .white.opacity(0.85) : theme.accent.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .frame(maxWidth: .infinity, minHeight: 54)
        .padding(.vertical, 5)
        .padding(.horizontal, 1)
        .background(isToday ? Color.green : tileColor(for: entry).opacity(0.16))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isToday ? Color.green.opacity(0.8) : tileColor(for: entry).opacity(0.5), lineWidth: isToday ? 1.5 : 1)
        )
        .shadow(color: isToday ? Color.green.opacity(0.5) : .clear, radius: isToday ? 6 : 0)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            toggleEditingShift(entry)
        }
    }

    @ViewBuilder
    func calendarEmptyDayCell(_ date: Date) -> some View {
        let isToday = Calendar.current.isDateInToday(date)
        let weekday = Calendar.current.component(.weekday, from: date)
        let isWeekend = weekday == 1 || weekday == 7

        Text("\(Calendar.current.component(.day, from: date))")
            .font(.system(size: 10, weight: .regular))
            .foregroundColor(isToday ? theme.accent : (isWeekend ? theme.main.opacity(0.22) : theme.main.opacity(0.32)))
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(isToday ? theme.accent.opacity(0.14) : theme.main.opacity(0.03))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(theme.accent.opacity(isToday ? 0.3 : 0.08), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    func savedShiftsCalendarMonthPage(_ month: Date) -> some View {
        let rows = calendarGridDates(for: month)

        VStack(alignment: .leading, spacing: 8) {
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(adaptiveFont(16, weight: .bold, theme: theme))
                .foregroundColor(theme.main)
                .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 3) {
                ForEach(["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(theme.accent.opacity(0.6))
                        .frame(maxWidth: .infinity)
                }
            }

            ForEach(rows.indices, id: \.self) { rowIndex in
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { col in
                        if let date = rows[rowIndex][col] {
                            if let entry = entries.first(where: { Calendar.current.isDate($0.date, inSameDayAs: date) }) {
                                calendarDayTile(entry)
                            } else {
                                calendarEmptyDayCell(date)
                            }
                        } else {
                            Color.clear.frame(maxWidth: .infinity, minHeight: 54)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    func savedShiftsCalendarPager() -> some View {
        let months = monthsWithShiftData()

        VStack(alignment: .leading, spacing: 6) {
            if isClockedIn {
                liveWorkShiftTile()
            }

            TabView(selection: $selectedShiftCalendarMonth) {
                ForEach(months, id: \.self) { month in
                    savedShiftsCalendarMonthPage(month)
                        .tag(month)
                }
            }
            .tabViewStyle(.automatic)
            .frame(height: 400)
        }
        .onAppear {
            if !months.contains(selectedShiftCalendarMonth) {
                selectedShiftCalendarMonth = startOfMonth(Date())
            }
        }
    }

    @ViewBuilder
    func workShiftEntriesContent() -> some View {
        if sortedWorkShiftEntries.isEmpty && !isClockedIn && entries.isEmpty {
            WolfEmptyState(
                icon: "briefcase",
                title: L("empty_states.no_shifts.title"),
                subtitle: L("empty_states.no_shifts.subtitle"),
                actionTitle: L("empty_states.no_shifts.action"),
                theme: theme,
                action: {
                    WolfHaptics.impact(.light)
                    showWorkShiftDetails = true
                },
                secondaryActionTitle: "AI Import",
                secondaryAction: {
                    WolfHaptics.impact(.light)
                    showSchedulePhotoPicker = true
                }
            )
        } else if sortedWorkShiftEntries.isEmpty && !isClockedIn {
            Text("No shifts match this filter.")
                .font(adaptiveFont(12, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.72))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(theme.bg)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if workShiftViewMode == "list" {
            VStack(alignment: .leading, spacing: 7) {
                liveWorkShiftTile()

                ForEach(groupedShiftsByDay(sortedWorkShiftEntries), id: \.date) { group in
                    VStack(alignment: .leading, spacing: 6) {
                        weekdayHeaderView(for: group.date)
                        ForEach(group.entries) { entry in
                            workShiftListRow(entry)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
            }
        } else if workShiftViewMode == "compact" {
            VStack(spacing: 5) {
                liveWorkShiftTile()

                ForEach(sortedWorkShiftEntries) { entry in
                    workShiftCompactRow(entry)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        } else if workShiftViewMode == "large" {
            TabView {
                if isClockedIn {
                    liveWorkShiftTile()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }

                ForEach(sortedWorkShiftEntries) { entry in
                    workShiftTile(entry, isLarge: true)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                }
            }
            .tabViewStyle(.automatic)
            .frame(height: 430)
        } else if workShiftViewMode == "calendar" {
            savedShiftsCalendarPager()
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 7)], spacing: 7) {
                liveWorkShiftTile()

                ForEach(sortedWorkShiftEntries) { entry in
                    workShiftTile(entry)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
        }
    }

    @ViewBuilder
    func workShiftsSection() -> some View {
        if !entries.isEmpty || isClockedIn {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(WolfAnimation.standard) {
                        showWorkShiftsList.toggle()
                    }

                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        onRequestScroll(showWorkShiftsList ? "work-saved-shifts" : "app-header")
                    }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Label(L("navigation.item.work_saved"), systemImage: "folder")
                                .font(adaptiveFont(16, weight: .regular, theme: theme))
                                .foregroundColor(theme.main)
                                .lineLimit(1)

                            Text(showWorkShiftsList ? "Click to hide saved shift tiles." : "Review, edit, or delete logged shifts.")
                                .font(adaptiveFont(10, weight: .regular, theme: theme))
                                .foregroundColor(theme.accent.opacity(0.72))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }

                        Spacer()

                        Text(entries.isEmpty ? (isClockedIn ? "Live now" : "0 days tracked") : "\((Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: entries.map { $0.date }.min() ?? Date()), to: Calendar.current.startOfDay(for: Date())).day ?? 0) + 1) days tracked")
                            .font(wolfFont(10, weight: .regular))
                            .foregroundColor(theme.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.72)
                            .padding(.vertical, 4)
                            .padding(.horizontal, 8)
                            .background(theme.accent.opacity(0.10))
                            .clipShape(Capsule())

                        Image(systemName: showWorkShiftsList ? "chevron.up" : "chevron.down")
                            .font(adaptiveFont(12, weight: .regular, theme: theme))
                            .foregroundColor(theme.accent)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showWorkShiftsList {
                VStack(alignment: .leading, spacing: 8) {
                    // The organizer (sort / filter / export) exists ONLY in Overview's card —
                    // the Shifts tab always shows every saved tile with no controls
                    // (user-requested), so the whole reveal block is skipped there.
                    if workHubSection != "shifts" {
                    // Small reveal toggle instead of always showing the search bar, view/sort/filter
                    // menus, and reset row up front — that block pushed the actual saved shifts below
                    // the fold. Collapsed by default so the shift list itself is visible immediately.
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(WolfAnimation.standard) {
                            showShiftsOrganizerControls.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "line.3.horizontal.decrease.circle")
                                .font(.system(size: 12, weight: .semibold))

                            Text(showShiftsOrganizerControls ? "Hide Sort, Filter & Export" : "Sort, Filter & Export")
                                .font(adaptiveFont(10, weight: .regular, theme: theme))
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)

                            Spacer(minLength: 0)

                            Image(systemName: showShiftsOrganizerControls ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundColor(theme.accent.opacity(0.8))
                        .padding(.vertical, 7)
                        .padding(.horizontal, 9)
                        .harvestInnerTile(theme, corner: 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if showShiftsOrganizerControls {
                    workShiftOrganizerControls()

                    if !sortedWorkShiftEntries.isEmpty {
                        ShareLink(
                            item: shiftsCSVExportDocument,
                            preview: SharePreview("Wolf Shifts.csv")
                        ) {
                            Label("Export Shifts as CSV", systemImage: "square.and.arrow.up")
                                .font(adaptiveFont(11, weight: .regular, theme: theme))
                                .foregroundColor(theme.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 8)
                                .padding(.horizontal, 9)
                                .harvestInnerTile(theme, corner: 12)
                        }
                        .simultaneousGesture(TapGesture().onEnded {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        })
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showShiftsCSVImporter = true
                    } label: {
                        Label("Import Shifts from CSV", systemImage: "square.and.arrow.down")
                            .font(adaptiveFont(11, weight: .regular, theme: theme))
                            .foregroundColor(theme.accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 9)
                            .harvestInnerTile(theme, corner: 12)
                    }
                    .buttonStyle(.plain)
                    }
                    }

                    if isInOvertimeThisWeek {
                        Label(overtimeSummaryText, systemImage: "bolt.fill")
                            .font(adaptiveFont(11, weight: .bold, theme: theme))
                            .foregroundColor(.orange)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 9)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        if isClockedIn, let startedAt = clockedInStartDate {
                            Text("🔴 Live shift in progress • Started \(startedAt.formatted(date: .omitted, time: .shortened))")
                                .font(wolfFont(12, weight: .bold))
                                .foregroundColor(.red)
                                .padding(.bottom, 2)
                        }

                        AnyView(workShiftEntriesContent())
                            .animation(WolfAnimation.quick, value: workShiftViewMode)
                            .animation(WolfAnimation.quick, value: workShiftSortMode)
                            .animation(WolfAnimation.quick, value: workShiftDateFilter)
                            .animation(WolfAnimation.quick, value: sortedWorkShiftEntries.map(\.id))
                    }
                }
                }
            }
            .padding(10)
            .background(theme.cardBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(theme.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .id("work-saved-shifts")
        }
    }

}
