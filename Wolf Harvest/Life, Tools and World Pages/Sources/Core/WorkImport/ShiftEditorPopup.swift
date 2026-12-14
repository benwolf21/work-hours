import SwiftUI

/// The one shared "compact centered popup" chrome for every shift-editing context in Wolf: Add Shift,
/// Edit Shift, correcting a shift during schedule-import review, and adding a shift the import missed.
/// Replaces the old full-screen Edit Shift sheet — the background stays dimmed but visible (not a
/// full-screen cover), the card is a fixed medium size, and it dismisses on a background tap or
/// Cancel. Each caller supplies its own field content (so the existing `RadialTimeRangePicker`-based
/// form keeps working unchanged inside it) — this view only owns the chrome: title, dimmed backdrop,
/// centered card, and the bottom action row.
struct ShiftEditorPopup<Content: View>: View {
    let theme: WolfTheme
    let title: String
    var subtitle: String? = nil
    var showDelete: Bool = false
    var saveLabel: String = "Save"
    var saveDisabled: Bool = false
    var onSave: () -> Void
    var onDelete: (() -> Void)? = nil
    var onCancel: () -> Void
    @ViewBuilder var content: () -> Content

    private var cardBackground: Color {
        theme.isLight ? Color.white : Color(red: 0.11, green: 0.11, blue: 0.13)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.48)
                .ignoresSafeArea()
                .onTapGesture { onCancel() }

            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 17, weight: .bold))
                            .foregroundColor(theme.primaryText)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundColor(theme.secondaryText(0.6))
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        onCancel()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundColor(theme.main.opacity(0.32))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 12)

                ScrollView {
                    VStack(spacing: 12) {
                        content()
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 4)
                }
                .frame(maxHeight: 440)

                Divider().opacity(0.15)

                HStack(spacing: 10) {
                    if showDelete, let onDelete {
                        Button(role: .destructive) {
                            onDelete()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.red)
                                .frame(width: 44, height: 42)
                                .background(Color.red.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }

                    Button {
                        onCancel()
                    } label: {
                        Text(L("common.cancel"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(theme.primaryText)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .harvestInnerTile(theme, corner: 12)
                    }

                    Button {
                        onSave()
                    } label: {
                        Text(saveLabel)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(theme.buttonText)
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(saveDisabled ? theme.accent.opacity(0.35) : theme.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(saveDisabled)
                }
                .padding(14)
            }
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.28), radius: 26, y: 14)
            .frame(maxWidth: 420)
            .padding(.horizontal, 26)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
        }
        .zIndex(60)
    }
}

/// A compact date + `RadialTimeRangePicker` field set for contexts that don't need the full manual
/// shift form (break controls, note field) — used inside `ShiftEditorPopup` when correcting an
/// imported shift or adding one the import missed.
struct CompactShiftFields: View {
    let theme: WolfTheme
    @Binding var date: Date
    @Binding var startTime: Date
    @Binding var endTime: Date

    var body: some View {
        VStack(spacing: 12) {
            DatePicker("Date", selection: $date, displayedComponents: .date)
                .tint(theme.accent)

            RadialTimeRangePicker(startTime: $startTime, endTime: $endTime, theme: theme)
                .padding(.vertical, 4)

            Text(durationText)
                .font(.system(size: 12, weight: .regular))
                .foregroundColor(theme.accent.opacity(0.8))
        }
    }

    private var durationText: String {
        let seconds = endTime > startTime ? endTime.timeIntervalSince(startTime) : endTime.addingTimeInterval(86400).timeIntervalSince(startTime)
        let hours = Int(seconds / 3600)
        let minutes = Int((seconds.truncatingRemainder(dividingBy: 3600)) / 60)
        let durationPart = minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m"
        return "\(durationPart) • \(startTime.formatted(date: .omitted, time: .shortened)) – \(endTime.formatted(date: .omitted, time: .shortened))"
    }
}
