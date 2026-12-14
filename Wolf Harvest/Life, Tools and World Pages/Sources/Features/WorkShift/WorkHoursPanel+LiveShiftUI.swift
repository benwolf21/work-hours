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
    private var automaticClockInTitle: String {
        #if os(macOS)
        return "Automatic clock-in runs on your iPhone"
        #else
        return MeaningfulPlaceStore.shared.places.contains { $0.category == .work }
            ? "Automatic Clock In is set up"
            : "Set up Automatic Clock In"
        #endif
    }

    @ViewBuilder
    func liveShiftBigRow(title: String, value: String, color: Color) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .tracking(0.7)
                .foregroundColor(theme.accent.opacity(0.6))

            Spacer()

            Text(value)
                .font(.system(size: 26, weight: .heavy))
                .foregroundColor(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .harvestInnerTile(theme, corner: 14)
    }

    @ViewBuilder
    func liveShiftProgressBar(progress: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(theme.accent.opacity(0.12))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [theme.accent, theme.accent.opacity(0.65)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(proxy.size.width * progress, 8))
                    .animation(.easeInOut(duration: 0.6), value: progress)
            }
        }
        .frame(height: 10)
    }

    @ViewBuilder
    func liveShiftMilestoneBanner() -> some View {
        HStack(spacing: 10) {
            Text(liveMilestoneBannerIcon)
                .font(scaledFont(22, weight: .regular))

            VStack(alignment: .leading, spacing: 2) {
                Text("Achievement Unlocked")
                    .font(scaledFont(10, weight: .black))
                    .tracking(0.8)
                    .foregroundColor(theme.accent.opacity(0.78))
                Text(liveMilestoneBannerText)
                    .font(scaledFont(15, weight: .black))
                    .foregroundColor(theme.primaryText)
            }

            Spacer(minLength: 0)

            Text("+1")
                .font(scaledFont(12, weight: .black))
                .foregroundColor(theme.accent)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(theme.accent.opacity(0.13))
                .clipShape(Capsule())
        }
        .padding(11)
        .background(theme.main.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(theme.accent.opacity(0.22), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .scaleEffect(showLiveMilestoneBanner ? 1.0 : 0.96)
    }

    @ViewBuilder
    func rewardPopupHeader() -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Congratulations 🎉")
                    .font(scaledFont(26, weight: .black))
                    .foregroundColor(theme.primaryText)
                Text("You completed your shift • saved successfully")
                    .font(scaledFont(12, weight: .regular))
                    .foregroundColor(.green)
            }

            Spacer()

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                    showClockOutRewardPopup = false
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(scaledFont(24, weight: .regular))
                    .foregroundColor(theme.accent.opacity(0.82))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }

    @ViewBuilder
    func rewardPopupHeroPay(_ reward: LiveShiftReward) -> some View {
        VStack(spacing: 2) {
            Text("NET PAY EARNED")
                .font(scaledFont(10, weight: .black))
                .tracking(1.0)
                .foregroundColor(theme.accent.opacity(0.65))

            Text(moneyText(displayedRewardNetPay))
                .font(scaledFont(48, weight: .black))
                .foregroundColor(.green)
                .contentTransition(.numericText(value: displayedRewardNetPay))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .onAppear {
            displayedRewardNetPay = 0
            withAnimation(.easeOut(duration: 1.6)) {
                displayedRewardNetPay = reward.netPay
            }
        }
    }

    @ViewBuilder
    func rewardPopupNarrative(_ reward: LiveShiftReward) -> some View {
        Text(liveShiftRewardNarrativeText(reward))
            .font(scaledFont(14, weight: .regular))
            .foregroundColor(theme.accent.opacity(0.86))
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    func rewardPopupMetricRows(_ reward: LiveShiftReward) -> some View {
        HStack(spacing: 8) {
            liveShiftRewardMetric("Net", moneyText(reward.netPay), color: .green)
            liveShiftRewardMetric("Gross", moneyText(reward.grossPay), color: theme.main)
        }

        HStack(spacing: 8) {
            liveShiftRewardMetric("Worked", liveDurationText(reward.workedSeconds), color: theme.main)
            liveShiftRewardMetric("Break", liveDurationText(reward.breakSeconds), color: .orange)
        }
    }

    @ViewBuilder
    func rewardPopupTimeline(_ reward: LiveShiftReward) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            liveShiftRewardRow("Started", reward.started.formatted(date: .omitted, time: .shortened))
            liveShiftRewardRow("Clocked out", reward.clockedOut.formatted(date: .omitted, time: .shortened))
            liveShiftRewardRow("Scheduled end", reward.scheduledEnd.formatted(date: .omitted, time: .shortened))
            liveShiftRewardRow("Result", liveShiftRewardTimingText(reward))

            if let breakStart = reward.breakStart, let breakEnd = reward.breakEnd {
                liveShiftRewardRow("Break started", breakStart.formatted(date: .omitted, time: .shortened))
                liveShiftRewardRow("Break ended", breakEnd.formatted(date: .omitted, time: .shortened))
                liveShiftRewardRow("Before break", liveDurationText(reward.workedBeforeBreakSeconds))
                liveShiftRewardRow("After break", liveDurationText(reward.workedAfterBreakSeconds))
            }

            liveShiftRewardRow("Final progress", rewardFinalProgressText(reward))
        }
        .padding(10)
        .harvestInnerTile(theme, corner: 16)
    }

    func rewardFinalProgressText(_ reward: LiveShiftReward) -> String {
        let totalSeconds = max(reward.scheduledEnd.timeIntervalSince(reward.started), 60)
        let progress = min(max(reward.workedSeconds / totalSeconds, 0), 1)
        return "\(Int(progress * 100))%"
    }

    @ViewBuilder
    func rewardPopupAchievements(_ reward: LiveShiftReward) -> some View {
        if !reward.completedMilestones.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("ACHIEVEMENTS UNLOCKED")
                    .font(scaledFont(10, weight: .black))
                    .tracking(0.8)
                    .foregroundColor(theme.accent.opacity(0.7))

                WolfFlowLayout(spacing: 6) {
                    ForEach(reward.completedMilestones, id: \.self) { milestone in
                        Text("\(milestone.icon) \(milestone.title)")
                            .font(scaledFont(11, weight: .bold))
                            .foregroundColor(theme.accent)
                            .padding(.vertical, 5)
                            .padding(.horizontal, 9)
                            .background(theme.accent.opacity(0.14))
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(10)
            .harvestInnerTile(theme, corner: 16)
        }
    }

    func liveShiftRewardPopup(_ reward: LiveShiftReward) -> some View {
        ScrollView {
        VStack(spacing: 12) {
            rewardPopupHeader()

            rewardPopupHeroPay(reward)

            rewardPopupNarrative(reward)

            rewardPopupMetricRows(reward)

            rewardPopupTimeline(reward)

            rewardPopupAchievements(reward)
        }
        .padding(14)
        // Was `.ultraThinMaterial` — this popup's text is colored via `theme.primaryText`/`theme.main`
        // (theme-driven), but the material's actual rendered brightness tracks the device's
        // Light/Dark Mode (system-driven). A solid `theme.popupBackground` keeps the two consistent
        // regardless of which theme is active or what Light/Dark Mode the device is in.
        .background(theme.popupBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(theme.accent.opacity(0.28), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color.black.opacity(0.22), radius: 18, x: 0, y: 10)
        .padding(8)
        }
    }

    @ViewBuilder
    func liveShiftRewardMetric(_ title: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(scaledFont(10, weight: .black))
                .tracking(0.6)
                .foregroundColor(theme.accent.opacity(0.72))
            Text(value)
                .font(scaledFont(19, weight: .black))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .harvestInnerTile(theme, corner: 14)
    }

    @ViewBuilder
    func liveShiftRewardRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title)
                .font(scaledFont(11, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.76))
                .frame(width: 96, alignment: .leading)
            Text(value.isEmpty ? "--" : value)
                .font(scaledFont(11, weight: .regular))
                .foregroundColor(theme.primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func liveShiftRewardTimingText(_ reward: LiveShiftReward) -> String {
        let difference = reward.clockedOut.timeIntervalSince(reward.scheduledEnd)
        let absolute = abs(difference)
        if absolute < 60 { return "On time" }
        if difference < 0 { return "Left \(liveDurationText(absolute)) early" }
        return "Worked \(liveDurationText(absolute)) overtime"
    }

    func liveShiftRewardTimingNarrative(_ reward: LiveShiftReward) -> String {
        let difference = reward.clockedOut.timeIntervalSince(reward.scheduledEnd)
        let absolute = abs(difference)
        if absolute < 60 { return "You clocked out right on time." }
        if difference < 0 { return "You left \(liveDurationText(absolute)) early." }
        return "You worked \(liveDurationText(absolute)) overtime."
    }

    func liveShiftRewardNarrativeText(_ reward: LiveShiftReward) -> String {
        var lines: [String] = []
        lines.append("You worked \(liveDurationText(reward.workedSeconds)) today and earned \(moneyText(reward.netPay)) net.")
        lines.append("You started at \(reward.started.formatted(date: .omitted, time: .shortened)).")

        if let breakStart = reward.breakStart, let breakEnd = reward.breakEnd {
            lines.append("You took your break after \(liveDurationText(reward.workedBeforeBreakSeconds)) of work.")
            lines.append("Your break lasted \(liveDurationText(reward.breakSeconds)).")
            lines.append("You came back from break at \(breakEnd.formatted(date: .omitted, time: .shortened)).")
            lines.append("You worked another \(liveDurationText(reward.workedAfterBreakSeconds)) after break.")
            _ = breakStart
        }

        lines.append("You clocked out at \(reward.clockedOut.formatted(date: .omitted, time: .shortened)).")
        lines.append("")
        lines.append("Scheduled end time: \(reward.scheduledEnd.formatted(date: .omitted, time: .shortened))")
        lines.append("")
        lines.append(liveShiftRewardTimingNarrative(reward))

        return lines.joined(separator: "\n")
    }
    func liveShiftTimerSection() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(WolfAnimation.standard) {
                    showLiveShiftTimer.toggle()
                }

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    onRequestScroll(showLiveShiftTimer ? "work-live-shift" : "app-header")
                }
            } label: {
                // `TimelineView`-driven rather than a new `@State` + `repeatForever`, matching this
                // function's own existing shimmer technique — a real "you've arrived, don't forget
                // to clock in" cue, not decoration for its own sake (see `hasArrivedAtWorkAwaitingClockIn`).
                TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { timeline in
                    let pulsePhase = hasArrivedAtWorkAwaitingClockIn
                        ? (sin(timeline.date.timeIntervalSinceReferenceDate * 2.4) + 1) / 2
                        : 0

                    ZStack(alignment: .center) {
                    VStack(alignment: .center, spacing: 2) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(isClockedIn ? Color.red.opacity(0.95) : theme.accent.opacity(0.45))
                                .frame(width: 9, height: 9)
                                .shadow(color: Color.red.opacity(isClockedIn ? 0.65 : 0.0), radius: isClockedIn ? 7 : 0)

                            TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { timeline in
                                let shimmerDuration = 3.2
                                let shimmerPhase = timeline.date.timeIntervalSinceReferenceDate
                                    .truncatingRemainder(dividingBy: shimmerDuration) / shimmerDuration

                                Text("Live Shift ™")
                                    .font(liveShiftFont(17))
                                    .foregroundColor(theme.main.opacity(0.92))
                                    .tracking(1.4)
                                    .overlay {
                                        GeometryReader { proxy in
                                            LinearGradient(
                                                colors: [
                                                    Color.white.opacity(0.0),
                                                    Color.white.opacity(theme.isLight ? 0.96 : 1.0),
                                                    Color.white.opacity(theme.isLight ? 0.72 : 0.82),
                                                    Color.white.opacity(0.0)
                                                ],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                            .frame(width: max(proxy.size.width * 0.62, 34))
                                            .offset(x: -proxy.size.width * 0.70 + proxy.size.width * 1.90 * shimmerPhase)
                                        }
                                        .mask(
                                            Text("Live Shift ™")
                                                .font(liveShiftFont(17))
                                                .tracking(1.4)
                                        )
                                    }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .center)

                        TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { timeline in
                            let subtitleShimmerDuration = 3.8
                            let subtitleShimmerPhase = timeline.date.timeIntervalSinceReferenceDate
                                .truncatingRemainder(dividingBy: subtitleShimmerDuration) / subtitleShimmerDuration
                            let subtitleText = showLiveShiftTimer ? "Live clock, break timer, pay estimate, and countdown." : "Open your shift clock, countdown, and break tracker."

                            Text(subtitleText)
                                .font(adaptiveFont(10, weight: .regular, theme: theme))
                                .foregroundColor(theme.accent.opacity(0.78))
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .overlay {
                                    GeometryReader { proxy in
                                        LinearGradient(
                                            colors: [
                                                Color.white.opacity(0.0),
                                                Color.white.opacity(theme.isLight ? 0.78 : 0.90),
                                                Color.white.opacity(theme.isLight ? 0.56 : 0.68),
                                                Color.white.opacity(0.0)
                                            ],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                        .frame(width: max(proxy.size.width * 0.46, 32))
                                        .offset(x: -proxy.size.width * 0.62 + proxy.size.width * 1.78 * subtitleShimmerPhase)
                                    }
                                    // The mask must be a pixel-identical twin of the visible text
                                    // (same 9pt font, same line limit/scale, same centered frame) —
                                    // it was 11pt and un-centered, so the shine band landed beside
                                    // the glyphs instead of on them.
                                    .mask(
                                        Text(subtitleText)
                                            .font(adaptiveFont(10, weight: .regular, theme: theme))
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.6)
                                            .frame(maxWidth: .infinity, alignment: .center)
                                    )
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .center)

                    HStack {
                        Spacer()

                        Image(systemName: showLiveShiftTimer ? "chevron.up" : "chevron.down")
                            .foregroundColor(theme.accent)
                    }
                    }
                    .contentShape(Rectangle())
                    .scaleEffect(1.0 + pulsePhase * 0.02)
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                ZStack {
                    if WolfVisualMode.current == .native {
                        Color(.secondarySystemFill).opacity(isClockedIn ? 0.9 : 0.6)
                    } else {
                        LinearGradient(
                            colors: [
                                theme.accent.opacity(showLiveShiftTimer ? 0.20 : 0.14),
                                theme.main.opacity(showLiveShiftTimer ? 0.10 : 0.06),
                                Color.red.opacity(isClockedIn ? 0.16 : 0.05)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        if isClockedIn {
                            Circle()
                                .fill(Color.red.opacity(0.18))
                                .frame(width: 120, height: 120)
                                .blur(radius: 28)
                                .offset(x: -58, y: -26)

                            Circle()
                                .fill(theme.accent.opacity(0.13))
                                .frame(width: 90, height: 90)
                                .blur(radius: 24)
                                .offset(x: 72, y: 24)
                        }
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 17, style: .continuous)
                    .stroke(theme.accent.opacity(WolfVisualMode.current == .native ? 0.16 : (showLiveShiftTimer ? 0.30 : 0.20)), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
            .shadow(
                color: theme.accent.opacity(WolfVisualMode.current == .native ? 0 : (showLiveShiftTimer ? 0.13 : 0.07)),
                radius: WolfVisualMode.current == .native ? 0 : (showLiveShiftTimer ? 10 : 5),
                x: 0, y: WolfVisualMode.current == .native ? 0 : 5
            )
            .animation(.easeInOut(duration: 0.25), value: showLiveShiftTimer)
            .animation(.easeInOut(duration: 0.25), value: isClockedIn)

            // Your traveler keeps you company on the clock — the same character walking Wolf World
            // shows up here cheering. Small thing; makes the app feel like ONE world.
            if isClockedIn {
                companionCheerChip
            }

            if showLiveShiftTimer {
                liveShiftTimerCard()
            }
        }
        .padding(11)
        .background(
            LinearGradient(
                colors: [theme.main.opacity(0.08), theme.accent.opacity(0.055)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(theme.accent.opacity(0.16), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .id("work-live-shift")
    }
    @ViewBuilder
    func liveShiftBreakEntitlementBadge() -> some View {
        if let entitlement = liveShiftBreakEntitlement, entitlement != .none {
            HStack(spacing: 6) {
                Image(systemName: entitlement.icon)
                    .font(.system(size: 11, weight: .semibold))
                Text("This shift qualifies for a \(entitlement.label.lowercased())")
                    .font(adaptiveFont(11, weight: .medium, theme: theme))
            }
            .foregroundColor(entitlement.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(entitlement.color.opacity(0.12))
            .clipShape(Capsule())
        }
    }

    @ViewBuilder
    func liveShiftInlineBreakControl() -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            toggleLiveBreak()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isLiveShiftOnBreak ? "play.fill" : "pause.fill")

                VStack(spacing: 2) {
                    Text(isLiveShiftOnBreak ? "BACK FROM BREAK" : "START BREAK")
                    Text(isLiveShiftOnBreak ? "Resume paid time" : "Pause paid time")
                        .font(adaptiveFont(10, weight: .regular, theme: theme))
                        .opacity(0.78)
                }
            }
            .font(adaptiveFont(14, weight: .bold, theme: theme))
            .foregroundColor(isLiveShiftOnBreak ? .green : .orange)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background((isLiveShiftOnBreak ? Color.green : Color.orange).opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    func liveShiftTimerCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if isClockedIn {
                TimelineView(.periodic(from: .now, by: 1.0 / 30.0)) { timeline in
                    let now = timeline.date
                    let worked = liveWorkedSeconds(now: now)
                    let grossPay = liveCurrentGrossPay(now: now)
                    let timeLeft = max(liveShiftEndDate.timeIntervalSince(now), 0)
                    let progress = liveShiftProgress(now: now)

                    VStack(alignment: .leading, spacing: 14) {
                        VStack(spacing: 2) {
                            Text("EARNED SO FAR")
                                .font(.system(size: 11, weight: .black))
                                .tracking(1.1)
                                .foregroundColor(theme.accent.opacity(0.6))

                            Text(moneyText(grossPay))
                                .font(.system(size: 46, weight: .black))
                                .foregroundColor(.green)
                                .monospacedDigit()
                                .minimumScaleFactor(0.5)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)

                        VStack(spacing: 8) {
                            liveShiftBigRow(title: "TIME WORKED", value: liveDurationText(worked), color: theme.main)
                            liveShiftBigRow(title: "TIME LEFT", value: timeLeft > 0 ? liveDurationText(timeLeft) : "Done", color: theme.accent)
                        }

                        liveShiftProgressBar(progress: progress)

                        Text(liveShiftCheckpointText(timeLeft: timeLeft, progress: progress))
                            .font(scaledFont(11, weight: .regular))
                            .foregroundColor(theme.accent.opacity(0.72))

                        liveShiftBreakEntitlementBadge()
                        liveShiftInlineBreakControl()

                        HStack(spacing: 10) {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showLiveShiftEditor = true
                            } label: {
                                Label("Edit Shift", systemImage: "pencil")
                                    .font(scaledFont(11, weight: .bold))
                                    .foregroundColor(theme.accent)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .harvestInnerTile(theme, corner: 12)
                            }
                            .buttonStyle(.plain)

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showDiscardShiftConfirmation = true
                            } label: {
                                Label("Discard", systemImage: "trash")
                                    .font(scaledFont(11, weight: .bold))
                                    .foregroundColor(.red)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(Color.red.opacity(0.10))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .onChange(of: Int(now.timeIntervalSince1970)) { _, _ in
                        triggerLiveMilestoneIfNeeded(latestLiveMilestone(now: now))
                        updateLiveActivity(now: now)
                    }
                }
            }

            if !isClockedIn {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showWorkLocationSetup = true
                } label: {
                    Label(
                        automaticClockInTitle,
                        systemImage: "location.fill"
                    )
                    .font(scaledFont(11, weight: .semibold))
                    .foregroundColor(theme.accent.opacity(0.85))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .center)

                if let next = nextScheduledShift {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        #if os(macOS)
                        Text("Your next scheduled shift is \(relativeDayAndTimeText(for: next.start)) — in \(relativeCountdownText(until: next.start, from: timeline.date)). Use Clock In on this Mac, or automatic clock-in on your iPhone.")
                            .font(scaledFont(11, weight: .medium))
                            .foregroundColor(theme.accent.opacity(0.78))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .center)
                        #else
                        Text("Live shift will automatically start for your next scheduled shift \(relativeDayAndTimeText(for: next.start)) — in \(relativeCountdownText(until: next.start, from: timeline.date)).")
                            .font(scaledFont(11, weight: .medium))
                            .foregroundColor(theme.accent.opacity(0.78))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .center)
                        #endif
                    }
                }
            }

            Button {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                if isClockedIn {
                    liveClockOut()
                } else {
                    liveClockIn()
                }
            } label: {
                Text(isClockedIn ? "CLOCK OUT" : "CLOCK IN")
                    .font(adaptiveFont(22, weight: .black, theme: theme))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .background(isClockedIn ? Color.red.opacity(0.90) : Color.red.opacity(0.78))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .harvestInnerTile(theme, corner: 18)
    }

    @ViewBuilder
    func liveShiftEditorSheet() -> some View {
        NavigationStack {
            Form {
                if isClockedIn {
                    Section("Shift Times") {
                        DatePicker(
                            "Start Time",
                            selection: Binding(
                                get: { clockedInStartDate ?? Date() },
                                set: { setLiveShiftStartDate($0) }
                            ),
                            in: ...Date(),
                            displayedComponents: [.date, .hourAndMinute]
                        )

                        DatePicker(
                            "Planned End",
                            selection: Binding(
                                get: { liveShiftEndDate },
                                set: { setLiveShiftEndDate($0) }
                            ),
                            displayedComponents: [.date, .hourAndMinute]
                        )
                    }

                    if isLiveShiftOnBreak {
                        Section("Current Break") {
                            DatePicker(
                                "Break Started",
                                selection: Binding(
                                    get: { breakStartedAt ?? Date() },
                                    set: { setLiveBreakStartDate($0) }
                                ),
                                in: (clockedInStartDate ?? Date())...Date(),
                                displayedComponents: [.date, .hourAndMinute]
                            )
                        }
                    } else if let breakStart = lastCompletedBreakStart, let breakEnd = lastCompletedBreakEnd {
                        Section("Break") {
                            DatePicker(
                                "Break Started",
                                selection: Binding(
                                    get: { breakStart },
                                    set: { setLiveBreakStartDate($0) }
                                ),
                                displayedComponents: [.date, .hourAndMinute]
                            )

                            DatePicker(
                                "Break Ended",
                                selection: Binding(
                                    get: { breakEnd },
                                    set: { setLiveBreakEndDate($0) }
                                ),
                                displayedComponents: [.date, .hourAndMinute]
                            )

                            Button(role: .destructive) {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                removeManualBreak()
                            } label: {
                                Label("Remove Break", systemImage: "trash")
                            }
                        }
                    } else {
                        Section("Break") {
                            if showAddManualBreakFields {
                                DatePicker(
                                    "Break Started",
                                    selection: $draftManualBreakStart,
                                    in: (clockedInStartDate ?? Date())...Date(),
                                    displayedComponents: [.date, .hourAndMinute]
                                )

                                DatePicker(
                                    "Break Ended",
                                    selection: $draftManualBreakEnd,
                                    in: (clockedInStartDate ?? Date())...Date(),
                                    displayedComponents: [.date, .hourAndMinute]
                                )

                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    addManualBreak(start: draftManualBreakStart, end: draftManualBreakEnd)
                                    showAddManualBreakFields = false
                                } label: {
                                    Label("Save Break", systemImage: "checkmark")
                                }
                            } else {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    let now = Date()
                                    draftManualBreakStart = now.addingTimeInterval(-15 * 60)
                                    draftManualBreakEnd = now
                                    showAddManualBreakFields = true
                                } label: {
                                    Label("Add a Break", systemImage: "plus")
                                }
                            }
                        }
                    }

                    Section("Live Recalculation") {
                        TimelineView(.periodic(from: Date(), by: 1)) { timeline in
                            let worked = liveWorkedSeconds(now: timeline.date)
                            let pay = liveCurrentGrossPay(now: timeline.date)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Worked: \(liveDurationText(worked))")
                                Text("Pay so far: \(moneyText(pay))")
                                    .foregroundColor(.green)
                            }
                            .font(wolfFont(13, weight: .regular))
                        }
                    }

                    Section {
                        Button(role: .destructive) {
                            showLiveShiftEditor = false
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                                showDiscardShiftConfirmation = true
                            }
                        } label: {
                            Label("Discard This Shift", systemImage: "trash")
                        }
                    }
                } else {
                    Text("No live shift is running.")
                        .foregroundColor(.secondary)
                }
            }
            .navigationTitle("Edit Live Shift")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        showLiveShiftEditor = false
                    }
                }
            }
        }
    }

    @ViewBuilder
    func scheduleImportReviewSheet() -> some View {
        NavigationStack {
            Group {
                if pendingScheduleImportShifts.isEmpty {
                    scheduleReviewEmptyState()
                } else {
                    List {
                        Section {
                            scheduleReviewSummaryCard()
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }

                        if !scheduleImportWarnings.isEmpty {
                            Section {
                                ForEach(scheduleImportWarnings, id: \.self) { warning in
                                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                                        .font(.system(size: 12.5, weight: .regular))
                                        .foregroundColor(.orange)
                                }
                            } header: {
                                Text("Warnings")
                            }
                        }

                        Section {
                            ForEach(pendingScheduleImportShifts) { shift in
                                scheduleReviewShiftRow(shift)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        Button(role: .destructive) {
                                            removeImportedShift(shift)
                                        } label: {
                                            Label("Remove", systemImage: "trash")
                                        }
                                    }
                                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                        Button {
                                            beginEditingImportedShift(shift)
                                        } label: {
                                            Label("Edit", systemImage: "pencil")
                                        }
                                        .tint(theme.accent)
                                    }
                            }
                        } header: {
                            Text("Found \(pendingScheduleImportShifts.count) shift\(pendingScheduleImportShifts.count == 1 ? "" : "s")")
                        } footer: {
                            Text("Click a shift to edit it, or use the pencil/trash buttons. Swipe for the same actions.")
                        }

                        Section {
                            TextField("e.g. Sam, Samantha", text: $workEmployeeName)
                                .textInputAutocapitalization(.words)
                                .disableAutocorrection(true)
                        } header: {
                            Text("Your Name On This Schedule")
                        } footer: {
                            Text("If this photo lists multiple employees, set your name here and click Re-run OCR — only rows mentioning it will be imported. Separate multiple spellings with a comma if the schedule ever prints yours differently (e.g. \"Sam, Samantha\" for a typo, nickname, or full name). Nicknames also match loosely on their own (\"Sam\" alone still catches \"Samantha\"). Leave blank to import every row on the page.")
                        }

                        Section {
                            Button {
                                beginAddingMissingShift()
                            } label: {
                                Label("Add Missing Shift", systemImage: "plus.circle")
                            }

                            Button {
                                rerunScheduleOCR()
                            } label: {
                                Label("Re-run OCR", systemImage: "arrow.clockwise")
                            }
                            .disabled(currentScheduleImportRecord == nil || isImportingSchedule)

                            if !allCandidateShiftLines.isEmpty {
                                Button {
                                    beginLineVerification()
                                } label: {
                                    Label("Verify Lines From Photo", systemImage: "checklist")
                                }
                            }

                            if currentScheduleImportRecord != nil {
                                Button {
                                    showOriginalScheduleViewer = true
                                } label: {
                                    Label("View Original Schedule", systemImage: "doc.text.image")
                                }

                                Button {
                                    showRawScheduleText = true
                                } label: {
                                    Label("View Raw Extracted Text", systemImage: "text.magnifyingglass")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Review Schedule Import")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) {
                        cancelScheduleImport()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import All Confirmed") {
                        confirmScheduleImport()
                    }
                    .disabled(pendingScheduleImportShifts.isEmpty)
                }
            }
        }
        .themedPresentationBackground(theme)
        .sheet(isPresented: $showOriginalScheduleViewer) {
            if let record = currentScheduleImportRecord {
                OriginalScheduleViewerSheet(record: record, theme: theme)
            }
        }
        .sheet(isPresented: $showRawScheduleText) {
            if let record = currentScheduleImportRecord {
                RawScheduleTextSheet(record: record, theme: theme)
                    .themedPresentationBackground(theme)
            }
        }
        .overlay {
            if editingImportedShiftID != nil {
                ShiftEditorPopup(
                    theme: theme,
                    title: isAddingMissingShift ? "Add Missing Shift" : "Correct Shift",
                    saveLabel: isAddingMissingShift ? "Add Shift" : "Save Correction",
                    onSave: {
                        saveEditingImportedShift()
                    },
                    onCancel: {
                        cancelEditingImportedShift()
                    }
                ) {
                    CompactShiftFields(theme: theme, date: $editingShiftDraftDate, startTime: $editingShiftDraftStart, endTime: $editingShiftDraftEnd)
                }
                .transition(.opacity)
                .animation(.spring(response: 0.3, dampingFraction: 0.86), value: editingImportedShiftID)
            }
        }
    }

    @ViewBuilder
    func scheduleReviewEmptyState() -> some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 34, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.5))
            Text("Could not read this schedule.")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(theme.primaryText)
            Text("Try a clearer photo, a schedule PDF with selectable text, or add shifts manually below.")
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 30)

            if !workEmployeeName.isEmpty {
                VStack(spacing: 6) {
                    Text("If this is a multi-employee schedule, double-check the name(s) below match how they're printed (comma-separate more than one spelling), then re-run OCR.")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                    TextField("e.g. Sam, Samantha", text: $workEmployeeName)
                        .textInputAutocapitalization(.words)
                        .disableAutocorrection(true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .harvestInnerTile(theme, corner: 10)
                        .padding(.horizontal, 40)
                }
            }

            if !allCandidateShiftLines.isEmpty {
                Button {
                    beginLineVerification()
                } label: {
                    Label("Verify Lines From Photo", systemImage: "checklist")
                }
                .buttonStyle(NeonButtonStyle(primary: true, theme: theme))
            }

            Button {
                beginAddingMissingShift()
            } label: {
                Label("Add Shift Manually", systemImage: "plus.circle.fill")
            }
            .buttonStyle(allCandidateShiftLines.isEmpty ? NeonButtonStyle(primary: true, theme: theme) : NeonButtonStyle(primary: false, theme: theme))

            if currentScheduleImportRecord != nil {
                Button {
                    rerunScheduleOCR()
                } label: {
                    Label("Re-run OCR", systemImage: "arrow.clockwise")
                }
                .font(.system(size: 13, weight: .regular))
                .disabled(isImportingSchedule)

                Button {
                    showOriginalScheduleViewer = true
                } label: {
                    Label("View Original Schedule", systemImage: "doc.text.image")
                }
                .font(.system(size: 13, weight: .regular))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    @ViewBuilder
    func scheduleReviewSummaryCard() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // A big, tappable hero photo instead of a 56×56 thumbnail nobody could actually read —
            // real report: "I can see it on the top left corner, but it's a very small photo and I
            // can't click on it to see it." Tapping opens the same full zoomable viewer the buried
            // "View Original Schedule" button already did; that button stays too, lower down, for
            // anyone who dismisses this card without noticing the photo is tappable.
            if let record = currentScheduleImportRecord, let thumbURL = ScheduleImportStore.shared.thumbnailURL(for: record),
               let uiImage = UIImage(contentsOfFile: thumbURL.path) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showOriginalScheduleViewer = true
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 180)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        Label("Click to zoom", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.55))
                            .clipShape(Capsule())
                            .padding(8)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View original schedule photo, full size")
            } else {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.main.opacity(0.1))
                    .frame(height: 100)
                    .frame(maxWidth: .infinity)
                    .overlay(Image(systemName: "doc.text").foregroundColor(theme.accent.opacity(0.6)))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Found \(pendingScheduleImportShifts.count) shift\(pendingScheduleImportShifts.count == 1 ? "" : "s")")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(theme.primaryText)

                if let record = currentScheduleImportRecord {
                    Text("\(record.sourceTypeLabel) • \(record.confidenceSummary)")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(.secondary)
                }

                if scheduleImportWarnings.isEmpty {
                    Label("Looks complete", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.green)
                } else {
                    Label("Import may be incomplete — see warnings", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.orange)
                }
            }
        }
        .padding(12)
        .harvestInnerTile(theme, corner: 14)
    }

    @ViewBuilder
    func scheduleReviewShiftRow(_ shift: ParsedScheduleShift) -> some View {
        Button {
            beginEditingImportedShift(shift)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    // A plain `Text` here previously blended into the row on some theme/appearance
                    // combinations (a real report: "the date doesn't show up anymore"). A pill with
                    // its own background fill can't blend into whatever sits behind it, unlike bare
                    // text relying entirely on foreground/background contrast staying correct.
                    Text(shift.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(theme.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.accent.opacity(0.14))
                        .clipShape(Capsule())
                    Text("\(shift.startTime.formatted(date: .omitted, time: .shortened)) – \(shift.endTime.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.primaryText)
                    if let note = shift.sourceNote, !note.isEmpty {
                        Text(note)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundColor(shift.confidence == .low ? .red : .orange)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 6) {
                    Text(shift.confidence.label)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(confidenceColor(shift.confidence))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(confidenceColor(shift.confidence).opacity(0.14))
                        .clipShape(Capsule())

                    HStack(spacing: 14) {
                        Button {
                            beginEditingImportedShift(shift)
                        } label: {
                            Image(systemName: "pencil.circle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(theme.accent)
                        }
                        .accessibilityLabel("Edit shift")
                        Button {
                            removeImportedShift(shift)
                        } label: {
                            Image(systemName: "trash.circle.fill")
                                .font(.system(size: 20))
                                .foregroundColor(.red.opacity(0.75))
                        }
                        .accessibilityLabel("Remove shift")
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    func confidenceColor(_ confidence: ShiftParseConfidence) -> Color {
        switch confidence {
        case .high: return .green
        case .medium: return .orange
        case .low: return .red
        }
    }

    /// The manual verification checklist: every readable line OCR found on the whole page, from
    /// every employee, grouped by date. A user who can read the original photo can just check the
    /// rows that are actually theirs — the direct answer to "the line for me would be the one
    /// that says Samantha on the third line, and I could just check that" — instead of relying on
    /// the automatic name filter to land on the right rows by itself.
    @ViewBuilder
    func lineVerificationSheet() -> some View {
        NavigationStack {
            List {
                // The photo itself, right at the top, same as the review screen's hero image —
                // so the person can actually look at the schedule while deciding which lines are
                // theirs instead of scrolling away to a buried "View Original" button.
                if let record = currentScheduleImportRecord, let thumbURL = ScheduleImportStore.shared.thumbnailURL(for: record),
                   let uiImage = UIImage(contentsOfFile: thumbURL.path) {
                    Section {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showOriginalScheduleViewer = true
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
                                Image(uiImage: uiImage)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(height: 200)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                                Label("Click to zoom", systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(.black.opacity(0.55))
                                    .clipShape(Capsule())
                                    .padding(8)
                            }
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }

                Section {
                    EmptyView()
                } footer: {
                    Text("Every readable line on the photo is listed below, whoever it belongs to. Check the ones that are actually your shifts, then click Use Checked Lines.")
                }

                ForEach(candidateLinesByDate(), id: \.date) { group in
                    Section(group.date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())) {
                        ForEach(group.candidates) { candidate in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                if checkedCandidateLineIDs.contains(candidate.id) {
                                    checkedCandidateLineIDs.remove(candidate.id)
                                } else {
                                    checkedCandidateLineIDs.insert(candidate.id)
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: checkedCandidateLineIDs.contains(candidate.id) ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 18))
                                        .foregroundColor(checkedCandidateLineIDs.contains(candidate.id) ? theme.accent : Color.secondary)

                                    VStack(alignment: .leading, spacing: 2) {
                                        // `theme.primaryText` reads white/invisible inside this plain
                                        // system `List` on a light presentation — a real report ("I
                                        // can't see the names"). `.primary` is the system-adaptive
                                        // color that actually matches what a List row renders on.
                                        Text(likelyNameLabel(for: candidate.sourceLine) ?? candidate.sourceLine)
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundColor(.primary)
                                        Text(candidate.sourceLine)
                                            .font(.system(size: 11, weight: .regular))
                                            .foregroundColor(.secondary)
                                            .lineLimit(1)
                                        Text("\(candidate.shift.startTime.formatted(date: .omitted, time: .shortened)) – \(candidate.shift.endTime.formatted(date: .omitted, time: .shortened))")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundColor(.primary)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Verify Your Shifts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showLineVerificationSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Checked") { applyLineVerification() }
                }
                ToolbarItem(placement: .navigation) {
                    if currentScheduleImportRecord != nil {
                        Menu {
                            Button {
                                showOriginalScheduleViewer = true
                            } label: {
                                Label("View Original Schedule", systemImage: "doc.text.image")
                            }
                            Button {
                                showRawScheduleText = true
                            } label: {
                                Label("View Raw Extracted Text", systemImage: "text.magnifyingglass")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
        }
        // This sheet is now presented as its OWN top-level screen (not nested inside the review
        // sheet the way it used to be), so it needs its own `.sheet` modifiers for anything it
        // opens — reusing `$showOriginalScheduleViewer`/`$showRawScheduleText` without one here
        // was a real bug: setting the flag did nothing because no `.sheet` in THIS view hierarchy
        // was listening for it (the one that was still only lived on the old, no-longer-shown
        // review screen).
        .sheet(isPresented: $showOriginalScheduleViewer) {
            if let record = currentScheduleImportRecord {
                OriginalScheduleViewerSheet(record: record, theme: theme)
            }
        }
        .sheet(isPresented: $showRawScheduleText) {
            if let record = currentScheduleImportRecord {
                RawScheduleTextSheet(record: record, theme: theme)
                    .themedPresentationBackground(theme)
            }
        }
    }

    private struct CandidateDateGroup {
        let date: Date
        let candidates: [ScheduleLineCandidate]
    }

    private func candidateLinesByDate() -> [CandidateDateGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: allCandidateShiftLines) { calendar.startOfDay(for: $0.shift.date) }
        return grouped.keys.sorted().map { day in
            CandidateDateGroup(date: day, candidates: (grouped[day] ?? []).sorted { $0.shift.startTime < $1.shift.startTime })
        }
    }

    /// Best-effort employee name for display only — the first capitalized word in the line that
    /// isn't a weekday/AM-PM/connector word, same heuristic `lineHasNameCandidate` uses to decide
    /// whether a row has a name at all, just surfaced here as a label instead of a yes/no.
    private func likelyNameLabel(for sourceLine: String) -> String? {
        let skipWords: Set<String> = ["am", "pm", "to", "close", "closing", "deliveries", "delivery"]
        let words = sourceLine.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
        for word in words {
            guard word.count >= 2, let first = word.first, first.isUppercase else { continue }
            if skipWords.contains(word.lowercased()) { continue }
            if Calendar.current.shortWeekdaySymbols.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame })
                || Calendar.current.weekdaySymbols.contains(where: { $0.caseInsensitiveCompare(word) == .orderedSame }) { continue }
            return word
        }
        return nil
    }
}

extension WorkHoursPanel {
    /// The selected Wolf World traveler cheering from the corner while a shift runs — the game and
    /// the job are the same life. Line rotates every 10 minutes so it stays fresh on long shifts.
    var companionCheerChip: some View {
        let character = TraversalSession.shared.riderCharacter
        let lines = [
            "\(character.displayName) is with you — every hour is XP.",
            "\(character.displayName): \"Keep going. The city's waiting.\"",
            "\(character.displayName) paces the lot outside. Clock out strong.",
            "\(character.displayName): \"This shift funds the garage.\"",
        ]
        let index = (Calendar.current.component(.hour, from: Date()) * 6
            + Calendar.current.component(.minute, from: Date()) / 10) % lines.count
        return HStack(spacing: 8) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(theme.accent)
            Text(lines[index])
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.primary.opacity(0.85))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(theme.accent.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
