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
    @ViewBuilder
    func liveWorkShiftTile() -> some View {
        if isClockedIn, let startedAt = clockedInStartDate {
            TimelineView(.periodic(from: Date(), by: 1)) { timeline in
                liveWorkShiftTileContent(startedAt: startedAt, now: timeline.date)
            }
        }
    }

    @ViewBuilder
    func liveWorkShiftTileContent(startedAt: Date, now: Date) -> some View {
        let workedSeconds = liveWorkedSeconds(now: now)
        let workedMinutes = Int(workedSeconds / 60)
        let grossPay = (workedSeconds / 3600.0) * hourlyRate
        let liveBorder = isLiveShiftOnBreak ? Color.orange : Color.red

        VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(liveBorder.opacity(0.82))
                        .frame(width: 6, height: 6)

                    Capsule()
                        .fill(liveBorder.opacity(0.58))
                        .frame(maxWidth: .infinity, minHeight: 4, maxHeight: 4)
                }

                HStack {
                    Text(isLiveShiftOnBreak ? "ON BREAK" : "LIVE")
                        .font(adaptiveFont(10, weight: .bold, theme: theme))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(isLiveShiftOnBreak ? Color.orange : Color.red)
                        .clipShape(Capsule())

                    Spacer()
                }

                VStack(spacing: 1) {
                    Text(shortWeekdayText(startedAt))
                        .font(.system(size: 11, weight: .regular))
                        .foregroundColor(liveBorder.opacity(0.95))
                        .lineLimit(1)
                        .minimumScaleFactor(0.58)

                    Text(shortDateText(startedAt))
                        .font(adaptiveFont(10, weight: .regular, theme: theme))
                        .foregroundColor(theme.secondaryText(0.55))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .center)

                Text("\(startedAt.formatted(date: .omitted, time: .shortened)) – Live")
                    .font(wolfFont(10, weight: .regular))
                    .foregroundColor(theme.secondaryText(0.62))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(maxWidth: .infinity, alignment: .center)

                Text("Paid \(timeText(workedMinutes))")
                    .font(scaledFont(15, weight: .regular))
                    .foregroundColor(theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity, alignment: .center)

                VStack(spacing: 1) {
                    Text(estimatedNetPayText(for: grossPay))
                        .font(scaledFont(15, weight: .regular))
                        .foregroundColor(theme.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)

                    Text("Gross \(moneyText(grossPay))")
                        .font(scaledFont(10, weight: .regular))
                        .foregroundColor(theme.secondaryText(0.52))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .frame(maxWidth: .infinity, alignment: .center)

                Text(isLiveShiftOnBreak ? "☕ On break • pay paused" : "🔴 Live • pay counting")
                    .font(adaptiveFont(11, weight: .regular, theme: theme))
                    .foregroundColor(theme.main.opacity(0.85))
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            .frame(height: 128, alignment: .top)
            .padding(8)
            .background(liveBorder.opacity(0.055))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(liveBorder.opacity(0.45), lineWidth: 1.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(theme.isLight ? 0.04 : 0.12), radius: 8, x: 0, y: 2)
            // Same green "happening today" glow convention as the Saved Shifts list/calendar tiles
            // (see workShiftListRow/calendarDayTile) — this tile is always today's shift by
            // definition (it only renders while isClockedIn), so the glow is unconditional here.
            .shadow(color: Color.green.opacity(0.4), radius: 6)
    }

    @ViewBuilder
    func workShiftTile(_ entry: WorkHourEntry, isLarge: Bool = false) -> some View {
        let isNewlySaved = newlySavedShiftDate.map { abs(entry.date.timeIntervalSince($0)) < 2 } ?? false
        let entryPaidMinutes = paidMinutes(for: entry)
        let tileDateHeaderFont: Font = isLarge ? wolfFont(22, weight: .bold) : .system(size: 11, weight: .regular)
        let isLightThemeWithBirds = theme.isLight
        let isLightThemeNoBirds = theme.isLight
        let isBasicLightLike = theme.isLight
        let isToday = Calendar.current.isDateInToday(entry.date)
        // Broken out of the modifier chain below — the Swift 6.6-toolchain type checker (Xcode 26.6)
        // started timing out on this view ("unable to type-check this expression in reasonable time")
        // with these ternaries written inline across `.background`/`.overlay`/`.shadow`; pre-computing
        // them as plain, explicitly-typed locals is the standard fix and changes no behavior.
        let isEditingThisEntry = editingShiftEntry?.id == entry.id
        let tileBackgroundColor: Color = isNewlySaved
            ? theme.accent.opacity(0.17)
            : (isEditingThisEntry ? theme.accent.opacity(0.11) : theme.main.opacity(isLightThemeNoBirds ? 0.06 : 0.055))
        let tileStrokeColor: Color = isNewlySaved ? theme.accent.opacity(0.78) : theme.accent.opacity(isEditingThisEntry ? 0.42 : 0.14)
        let tileStrokeWidth: CGFloat = (isNewlySaved || isEditingThisEntry) ? 1.5 : 1
        let tileShadowColor: Color = isNewlySaved ? theme.accent.opacity(0.38) : Color.black.opacity(isBasicLightLike ? 0.04 : 0.12)
        let tileShadowRadius: CGFloat = isNewlySaved ? 18 : 8
        let tileShadowYOffset: CGFloat = isNewlySaved ? 5 : 2
        let tileScaleAmount: CGFloat = isNewlySaved ? 1.055 : 1.0
        let tileRotationDegrees: Double = isNewlySaved ? -1.2 : 0

        ZStack(alignment: .topTrailing) {
            if isToday {
                Text("TODAY")
                    .font(.system(size: 10, weight: .black))
                    .tracking(0.8)
                    .foregroundColor(theme.buttonText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(theme.accent)
                    .clipShape(Capsule())
                    .shadow(color: theme.accent.opacity(0.5), radius: 4, x: 0, y: 2)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .zIndex(2)
            }

            if isNewlySaved {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(theme.accent.opacity(0.18))
                    .blur(radius: 5)
                    .scaleEffect(1.12)
                    .transition(.scale.combined(with: .opacity))

                VStack {
                    HStack {
                        Text("✦")
                            .font(adaptiveFont(14, weight: .regular, theme: theme))
                            .foregroundColor(theme.accent)
                        Spacer()
                        Text("✨")
                            .font(adaptiveFont(16, weight: .regular, theme: theme))
                    }
                    Spacer()
                    HStack {
                        Text("✨")
                            .font(adaptiveFont(14, weight: .regular, theme: theme))
                        Spacer()
                        Text("✦")
                            .font(adaptiveFont(13, weight: .regular, theme: theme))
                            .foregroundColor(Color.green.opacity(0.9))
                    }
                }
                .padding(6)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            VStack(alignment: .leading, spacing: 3) {
            Capsule()
                .fill(editingShiftEntry?.id == entry.id ? theme.accent : tileColor(for: entry).opacity(0.72))
                .frame(maxWidth: .infinity, minHeight: editingShiftEntry?.id == entry.id ? 6 : 4, maxHeight: editingShiftEntry?.id == entry.id ? 6 : 4)

            if editingShiftEntry?.id == entry.id {
                Text("EDITING")
                    .font(adaptiveFont(10, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent)
                    .tracking(0.8)
                    .padding(.vertical, 3)
                    .padding(.horizontal, 7)
                    .background(theme.accent.opacity(0.12))
                    .clipShape(Capsule())
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            VStack(spacing: isLarge ? 4 : 1) {
                Text(isLarge ? fullWorkDateText(entry.date) : shortWeekdayText(entry.date))
                    .font(tileDateHeaderFont)
                    .foregroundColor(tileColor(for: entry).opacity(0.95))
                    .lineLimit(1)
                    .minimumScaleFactor(0.58)

                if !isLarge {
                    Text(shortDateText(entry.date))
                        .font(adaptiveFont(10, weight: .regular, theme: theme))
                        .foregroundColor(isLightThemeWithBirds ? Color.black.opacity(0.55) : Color.white.opacity(0.55))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            if isLarge {
                VStack(spacing: 2) {
                    Text(estimatedNetPayText(for: Double(entryPaidMinutes) / 60.0 * hourlyRate))
                        .font(.system(size: 40, weight: .black))
                        .foregroundColor(.green)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)

                    Text("Gross \(moneyText(Double(entryPaidMinutes) / 60.0 * hourlyRate)) • \(timeText(entryPaidMinutes)) paid")
                        .font(wolfFont(11, weight: .regular))
                        .foregroundColor(theme.accent.opacity(0.65))
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)
            }

            if !isLarge {
                Text(displayedShiftRange(for: entry) ?? "Start/end not saved")
                    .font(adaptiveFont(10, weight: .regular, theme: theme))
                    .foregroundColor(displayedShiftRange(for: entry) == nil ? theme.accent.opacity(0.58) : (isLightThemeWithBirds ? Color.black.opacity(0.62) : Color.white.opacity(0.62)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            if isLarge {
                VStack(alignment: .leading, spacing: 11) {
                    largeShiftDetailLine("Shift", value: displayedShiftRange(for: entry) ?? "Start/end not saved", icon: "clock")

                    if let breakStart = breakStartText(for: entry) {
                        largeShiftDetailLine("Break start", value: breakStart, icon: "cup.and.saucer")
                    }

                    if let breakEnd = breakEndText(for: entry) {
                        largeShiftDetailLine("Break end", value: breakEnd, icon: "clock.badge.checkmark")
                    }

                    if let unpaidBreak = displayedUnpaidBreakText(for: entry) {
                        largeShiftDetailLine("Unpaid break", value: "Deducted \(unpaidBreak)", icon: "minus.circle")
                    } else {
                        largeShiftDetailLine("Unpaid break", value: "No break was taken in this shift", icon: "minus.circle")
                    }

                    largeShiftDetailLine("Paid duration", value: timeText(entryPaidMinutes), icon: "hourglass")

                    if let note = cleanWorkNote(entry.note), !note.isEmpty {
                        largeShiftNotesBlock(note)
                    }
                }
                .padding(.top, 12)
            }

            if !isLarge {
                Text(timeText(entryPaidMinutes))
                    .font(scaledFont(15, weight: .regular))
                    .foregroundColor(theme.accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity, alignment: .center)
            }

            if !isLarge {
                VStack(spacing: 1) {
                    Text(estimatedNetPayText(for: Double(entryPaidMinutes) / 60.0 * hourlyRate))
                        .font(scaledFont(15, weight: .regular))
                        .foregroundColor(theme.accent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)

                    Text("Gross \(moneyText(Double(entryPaidMinutes) / 60.0 * hourlyRate))")
                        .font(scaledFont(10, weight: .regular))
                        .foregroundColor(isLightThemeNoBirds ? Color.black.opacity(0.52) : Color.white.opacity(0.52))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }

            if !isLarge {
                Spacer(minLength: 0)
            }

            if isNewlySaved {
                Text("SAVED ✨")
                    .font(adaptiveFont(10, weight: .black, theme: theme))
                    .foregroundColor(theme.buttonText)
                    .tracking(0.8)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 7)
                    .background(theme.accent.opacity(0.95))
                    .clipShape(Capsule())
                    .frame(maxWidth: .infinity, alignment: .center)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        }
        .frame(minHeight: isLarge ? 360 : nil, alignment: .top)
        .frame(height: isLarge ? nil : 128)
        .contentShape(Rectangle())
        .onTapGesture {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            toggleEditingShift(entry)
        }
        .padding(isLarge ? 18 : 8)
        .background(tileBackgroundColor)
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(tileStrokeColor, lineWidth: tileStrokeWidth)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: tileShadowColor, radius: tileShadowRadius, x: 0, y: tileShadowYOffset)
        .scaleEffect(tileScaleAmount)
        .rotationEffect(.degrees(tileRotationDegrees))
        .animation(.spring(response: 0.34, dampingFraction: 0.58), value: isNewlySaved)
        .animation(.spring(response: 0.22, dampingFraction: 0.8), value: entries.count)
        .contextMenu {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                toggleEditingShift(entry)
            } label: {
                Label(editingShiftEntry?.id == entry.id ? "Stop Editing" : "Edit Shift", systemImage: editingShiftEntry?.id == entry.id ? "xmark.circle" : "pencil")
            }

            Button(role: .destructive) {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onDeleteEntry(entry)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                toggleEditingShift(entry)
            } label: {
                Label(editingShiftEntry?.id == entry.id ? "Stop Editing" : "Edit Shift", systemImage: editingShiftEntry?.id == entry.id ? "xmark.circle" : "pencil")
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
    
    @ViewBuilder
    func aiScheduleImportButton() -> some View {
        Menu {
            #if os(macOS)
            Button {
                showSchedulePDFImporter = true
            } label: {
                Label("Import Schedule PDF or Image…", systemImage: "doc.badge.plus")
            }
            #endif
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showSchedulePhotoPicker = true
            } label: {
                Label("Import from Camera Roll", systemImage: "photo")
            }

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if isCameraAvailable {
                    showScheduleCamera = true
                } else {
                    payrollImportStatus = "Camera isn't available on this device."
                }
            } label: {
                Label("Take Photo of Schedule", systemImage: "camera.fill")
            }

        } label: {
            aiScheduleImportButtonLabel()
        }
        .buttonStyle(.plain)
        .disabled(isImportingSchedule)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .background(aiScheduleImportButtonBackground())
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(theme.accent.opacity(0.16), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(alignment: .center) {
            if isImportingSchedule {
                HStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    Text(payrollImportStatus)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 68)
                .background(Color.black.opacity(0.72))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isImportingSchedule)
    }

    @ViewBuilder
    func aiScheduleImportButtonBackground() -> some View {
        theme.main.opacity(0.15)
    }

    @ViewBuilder
    func premiumShimmerText(_ text: String, font: Font, tracking: CGFloat = 0, colors: [Color] = [Color.cyan, Color.purple, Color.cyan]) -> some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { timeline in
            let shimmerDuration = 2.4
            let shimmerPhase = timeline.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: shimmerDuration) / shimmerDuration

            Text(text)
                .font(font)
                .tracking(tracking)
                .foregroundStyle(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .overlay {
                    GeometryReader { proxy in
                        LinearGradient(
                            colors: [Color.white.opacity(0.0), Color.white.opacity(0.95), Color.white.opacity(0.0)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: max(proxy.size.width * 0.5, 26))
                        .offset(x: -proxy.size.width * 0.6 + proxy.size.width * 1.7 * shimmerPhase)
                    }
                    .mask(
                        Text(text)
                            .font(font)
                            .tracking(tracking)
                    )
                }
        }
    }

    @ViewBuilder
    func aiScheduleImportButtonLabel() -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color.cyan, Color.purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 32, height: 32)

                Image(systemName: "sparkles")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 2) {
                premiumShimmerText("AI IMPORT", font: .system(size: 12, weight: .black), tracking: 0.4)

                Text("PDF • Photo • Camera")
                    .font(.system(size: 10, weight: .regular))
                    .foregroundColor(.white.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right.circle.fill")
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(
                    LinearGradient(colors: [Color.cyan, Color.purple], startPoint: .top, endPoint: .bottom)
                )
        }
        .padding(10)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    func workManualShiftSection() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(WolfAnimation.standard) {
                    showWorkShiftDetails.toggle()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        onRequestScroll(showWorkShiftDetails ? "work-add-shift" : "app-header")
                    }
                }

                if showWorkShiftDetails {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        onRequestScroll("work-add-shift")
                    }
                }
            } label: {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label(isEditingShiftForm ? L("work.edit_shift") : L("navigation.item.work_addshift"), systemImage: isEditingShiftForm ? "pencil" : "plus")
                            .font(adaptiveFont(15, weight: .regular, theme: theme))
                            .foregroundColor(theme.main)

                        Text(showWorkShiftDetails ? "Click to close." : "Click to enter a shift manually.")
                            .font(adaptiveFont(11, weight: .regular, theme: theme))
                            .foregroundColor(theme.accent.opacity(0.72))
                    }

                    Spacer()
                    if showWorkShiftDetails {
                        Image(systemName: "xmark")
                            .font(adaptiveFont(12, weight: .regular, theme: theme))
                            .foregroundColor(theme.accent.opacity(0.82))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(theme.main.opacity(0.055))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(theme.accent.opacity(0.16), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .id("work-add-shift")
    }

    @ViewBuilder
    func quickEndTimeButton(_ title: String, minutes: Int) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                let proposedEnd = Calendar.current.date(byAdding: .minute, value: minutes, to: endTime) ?? endTime
                let minimumEnd = Calendar.current.date(byAdding: .minute, value: 15, to: startTime) ?? startTime
                endTime = max(proposedEnd, minimumEnd)
            }
        } label: {
            Text(title)
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(theme.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .padding(.horizontal, 5)
                .background(theme.main.opacity(0.06))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func quickStartTimeButton(_ title: String, minutes: Int) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                let proposedStart = Calendar.current.date(byAdding: .minute, value: minutes, to: startTime) ?? startTime
                let maximumStart = Calendar.current.date(byAdding: .minute, value: -15, to: endTime) ?? endTime
                startTime = min(proposedStart, maximumStart)
            }
        } label: {
            Text(title)
                .font(adaptiveFont(10, weight: .regular, theme: theme))
                .foregroundColor(theme.accent)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .padding(.horizontal, 5)
                .background(theme.main.opacity(0.06))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func workManualShiftDetails() -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showWorkDatePicker = true
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Work date")
                        .font(adaptiveFont(13, weight: .regular, theme: theme))
                        .foregroundColor(theme.primaryText)

                    Text(weekdayText(dateInput))
                        .font(adaptiveFont(11, weight: .regular, theme: theme))
                        .foregroundColor(theme.accent.opacity(0.85))
                }

                Spacer()

                Text(dateInput.formatted(date: .abbreviated, time: .omitted))
                    .font(wolfFont(14, weight: .regular))
                    .foregroundColor(theme.main)

                Image(systemName: "calendar")
                    .font(adaptiveFont(14, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent)
            }
            .padding(10)
            .background(theme.isLight ? Color.black.opacity(0.06) : Color.black.opacity(0.18))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)

        RadialTimeRangePicker(startTime: $startTime, endTime: $endTime, theme: theme)
            .padding(.vertical, 4)

        VStack(alignment: .leading, spacing: 10) {

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("Break Start")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(theme.primaryText)
                        Spacer(minLength: 0)
                        DatePicker(
                            "",
                            selection: Binding(
                                get: { breakStartTime },
                                set: { newValue in
                                    breakStartTime = newValue
                                    manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                                }
                            ),
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .tint(theme.accent)
                    }

                    HStack(spacing: 3) {
                        Button("−1h") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            breakStartTime = Calendar.current.date(byAdding: .minute, value: -60, to: breakStartTime) ?? breakStartTime
                            manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                        }
                        Button("−30m") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            breakStartTime = Calendar.current.date(byAdding: .minute, value: -30, to: breakStartTime) ?? breakStartTime
                            manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                        }
                        Button("+30m") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            breakStartTime = Calendar.current.date(byAdding: .minute, value: 30, to: breakStartTime) ?? breakStartTime
                            manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                        }
                        Button("+1h") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            breakStartTime = Calendar.current.date(byAdding: .minute, value: 60, to: breakStartTime) ?? breakStartTime
                            manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                        }
                    }
                    .font(.system(size: 7, weight: .regular))
                    .buttonStyle(.borderless)
                    .tint(theme.accent)
                    .frame(maxWidth: 142, alignment: .trailing)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)

                VStack(alignment: .trailing, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("Break End")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(theme.primaryText)
                        Spacer(minLength: 0)
                        DatePicker(
                            "",
                            selection: Binding(
                                get: { breakEndTime },
                                set: { newValue in
                                    breakEndTime = newValue
                                    manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                                }
                            ),
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .tint(theme.accent)
                    }

                    HStack(spacing: 3) {
                        Button("−1h") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            breakEndTime = Calendar.current.date(byAdding: .minute, value: -60, to: breakEndTime) ?? breakEndTime
                            manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                        }
                        Button("−30m") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            breakEndTime = Calendar.current.date(byAdding: .minute, value: -30, to: breakEndTime) ?? breakEndTime
                            manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                        }
                        Button("+30m") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            breakEndTime = Calendar.current.date(byAdding: .minute, value: 30, to: breakEndTime) ?? breakEndTime
                            manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                        }
                        Button("+1h") {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            breakEndTime = Calendar.current.date(byAdding: .minute, value: 60, to: breakEndTime) ?? breakEndTime
                            manualBreakMinutes = max(Int(breakEndTime.timeIntervalSince(breakStartTime) / 60), 0)
                        }
                    }
                    .font(.system(size: 7, weight: .regular))
                    .buttonStyle(.borderless)
                    .tint(theme.accent)
                    .frame(maxWidth: 142, alignment: .trailing)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }

        Toggle(isOn: $subtractThirtyMinuteBreak) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Subtract unpaid break")
                    .font(adaptiveFont(14, weight: .regular, theme: theme))
                    .foregroundColor(theme.primaryText)
                Text("Manual save removes \(manualBreakMinutes)m from paid time when the shift is over 5 hours.")
                    .font(wolfFont(11, weight: .regular))
                    .foregroundColor(theme.secondaryText(0.55))
            }
        }
        .tint(theme.accent)
        .padding(10)
        .background(theme.main.opacity(0.07))
        .cornerRadius(12)

        TextField("Optional note, like Morning opening shift", text: $noteInput)
            .padding()
            .background(theme.isLight ? Color.black.opacity(0.06) : Color.black.opacity(0.18))
            .foregroundColor(theme.primaryText)
            .cornerRadius(12)

        HStack(alignment: .center) {
            Text("\(calculatedShiftText) • \(shiftRangeText(start: startTime, end: endTime))")
                .font(adaptiveFont(11, weight: .regular, theme: theme))
                .foregroundColor(theme.accent.opacity(0.78))
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Spacer()

            if isEditingShiftForm {
                Button("Add Mode") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    startNewShiftForm()
                }
                .buttonStyle(NeonButtonStyle(primary: false, theme: theme))
            }

            Button("Reset") {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                resetShiftFormInputs()
            }
            .buttonStyle(NeonButtonStyle(primary: false, theme: theme))
        }
    }

    func saveShiftFormEntry() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        hoursInput = String(calculatedShiftMinutes / 60)
        minutesInput = String(calculatedShiftMinutes % 60)
        let existingNote = cleanWorkNote(noteInput) ?? ""
        let rangeLine = "SHIFT_RANGE:\(shiftRangeText(start: startTime, end: endTime))"
        let breakRangeLine = subtractThirtyMinuteBreak && manualBreakMinutes > 0 ? "BREAK_RANGE:\(shiftRangeText(start: breakStartTime, end: breakEndTime))" : nil
        let unpaidBreakLine = subtractThirtyMinuteBreak && manualBreakMinutes > 0 ? "UNPAID_BREAK:\(manualBreakMinutes)m" : nil
        noteInput = [rangeLine, breakRangeLine, unpaidBreakLine, existingNote.isEmpty ? nil : existingNote]
            .compactMap { $0 }
            .joined(separator: "\n")
        if let editingShiftEntry {
            ScheduledShiftStore.shared.removeUpcoming(onSameDayAs: editingShiftEntry.date, jobID: jobID)
            onDeleteEntry(editingShiftEntry)
        }

        // Checked before `onAdd()` mutates the saved shifts — `entries` is this view's own snapshot,
        // so "previous longest" here means "longest shift on record before this save." Requiring
        // `previousLongestMinutes > 0` means a person's very first-ever shift is never announced as a
        // "record" — that's just the first data point, not a discovery.
        let previousLongestMinutes = entries.map { paidMinutes(for: $0) }.max() ?? 0
        let thisShiftMinutes = calculatedShiftMinutes
        let isNewLongestShift = previousLongestMinutes > 0 && thisShiftMinutes > previousLongestMinutes

        let calendar = Calendar.current
        func onShiftDay(_ time: Date) -> Date {
            let parts = calendar.dateComponents([.hour, .minute], from: time)
            return calendar.date(bySettingHour: parts.hour ?? 0, minute: parts.minute ?? 0, second: 0, of: dateInput) ?? time
        }
        let plannedStart = onShiftDay(startTime)
        var plannedEnd = onShiftDay(endTime)
        if plannedEnd <= plannedStart {
            plannedEnd = calendar.date(byAdding: .day, value: 1, to: plannedEnd) ?? plannedEnd
        }

        // Schedule notifications for manual shift start/end time
        scheduleShiftStartReminders(for: plannedStart)
        scheduleForgotClockOutReminder(for: plannedEnd)
        scheduleShiftEndingReminder(for: plannedEnd)
        onAdd()

        // Only OCR-imported shifts (`confirmScheduleImport`/`onboardingCommitSchedule`) used to write
        // into `ScheduledShiftStore` — a manually-added future shift never became eligible for
        // Automatic Clock In or the Next Shift Live Activity countdown, even though both read from
        // this store. Matching the OCR path exactly closes that gap; only for genuinely future shifts,
        // so logging an already-past shift by hand doesn't create a stale "upcoming" entry.
        if plannedStart > Date() {
            ScheduledShiftStore.shared.add(date: dateInput, plannedStart: plannedStart, plannedEnd: plannedEnd, jobID: jobID)
        }

        // No dedicated LifeEvent subtype existed for a manual shift save distinct from clock-out/
        // schedule-import (both of which share this same `onAdd()` closure) — added here, scoped to
        // this function only, so it can't double-fire alongside those other two paths.
        let event = LifeEventStore.shared.record(.work, subtype: "shift_saved", title: "Shift saved")

        // Great Sage reacts to discoveries, not actions — saving a shift is routine (manual,
        // silent by default per `GreatSageCinematicQueue.shouldManifest`). A new longest shift IS a
        // real discovery, so that case still gets a genuine Voice of the World announcement.
        if isNewLongestShift {
            GreatSageCinematicQueue.shared.enqueue(.voiceOfTheWorld(
                .recordEstablished,
                subtitle: "Longest shift: \(timeText(thisShiftMinutes))",
                relatedLifeEventID: event.id,
                sourceFeature: "work"
            ))
        } else {
            GreatSageCinematicQueue.shared.enqueue(GreatSageCinematicEvent(
                type: .shiftSaved, presentationScale: .compact,
                topLabel: GreatSageCinematicLineSelector.select(.shiftSaved),
                mainText: "シフト保存", circleText: "Quart enregistré.",
                severity: .positive, relatedLifeEventID: event.id, sourceFeature: "work",
                inputSource: .manual
            ))
        }

        resetShiftFormInputs()
    }
    @ViewBuilder
    func unifiedShiftsHeader() -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(WolfAnimation.layout) {
                    showShiftsSection.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "list.bullet")
                                .font(adaptiveFont(16, weight: .regular, theme: theme))
                                .foregroundColor(theme.main)

                            Text("Shifts")
                                .font(adaptiveFont(16, weight: .regular, theme: theme))
                                .foregroundColor(theme.main)
                        }

                        Text(showShiftsSection ? "Click to hide." : "Clock in, add or review shifts.")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(theme.accent.opacity(0.7))
                            .lineLimit(1)
                    }

                    Image(systemName: showShiftsSection ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(theme.accent.opacity(0.6))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(WolfAnimation.standard) {
                    showWorkShiftsList.toggle()
                }
            } label: {
                Text("\(entries.count) logged")
                    .font(wolfFont(11, weight: .regular))
                    .foregroundColor(theme.accent)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .background(theme.accent.opacity(0.12))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // Sits directly under `unifiedShiftsHeader()` (below the "N logged" pill) rather than as an
    // unlabeled icon inline with it — the user couldn't tell what the lone +/- icon did there.
    @ViewBuilder
    func unifiedShiftsAddRow() -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(WolfAnimation.standard) {
                showShiftsQuickActions.toggle()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: showShiftsQuickActions ? "minus.circle.fill" : "plus.circle.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(theme.accent)

                Text("Add a Shift or AI Import from Schedule")
                    .font(adaptiveFont(11, weight: .regular, theme: theme))
                    .foregroundColor(theme.accent.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }


    @ViewBuilder
    func unifiedShiftsSection() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            unifiedShiftsHeader()

            if showShiftsSection {
                unifiedShiftsAddRow()

                if showShiftsQuickActions {
                    HStack(alignment: .top, spacing: 10) {
                        aiScheduleImportButton()
                            .frame(maxWidth: .infinity)

                        workManualShiftSection()
                            .frame(maxWidth: .infinity)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                AnyView(liveShiftTimerSection())

                AnyView(workShiftsSection())
            }
        }
        .padding(11)
        .background(theme.cardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(theme.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

}
