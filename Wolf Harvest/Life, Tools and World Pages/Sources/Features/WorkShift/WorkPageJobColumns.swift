import SwiftUI

/// The Work page: one column per job, each the whole phone-style Work page for that job.
struct WorkPageJobColumns: View {
    let theme: WolfTheme
    var columnsScroll = true
    var onNavigateToSection: (String) -> Void = { _ in }
    var onTimeline: (String, String?) -> Void = { _, _ in }

    @AppStorage(WorkJobs.entriesKey, store: .standard) private var entriesData = Data()
    @State private var jobIDs: [String] = WorkJobs.ids
    @State private var tallest: CGFloat = 0
    @ObservedObject private var nextJob = WorkNextJob.shared

    private var allEntries: [WorkHourEntry] {
        (try? JSONDecoder().decode([WorkHourEntry].self, from: entriesData)) ?? []
    }

    var body: some View {
        #if os(macOS)
        content
        #else
        ScrollView { content.padding(.horizontal, 14).padding(.bottom, 24) }
        #endif
    }

    private var columnsLayout: AnyLayout {
        #if os(macOS)
        AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        #else
        AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
        #endif
    }

    private var columnsScrollHere: Bool {
        #if os(macOS)
        columnsScroll
        #else
        false
        #endif
    }

    private var headerLayout: AnyLayout {
        #if os(macOS)
        AnyLayout(HStackLayout(spacing: 10))
        #else
        AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        #endif
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            headerLayout {
                WolfHeroHeader(spec: .work, theme: theme)
                Menu {
                    if jobIDs.count < WorkJobs.mostJobs {
                        Button("A job I have") { if WorkJobs.addJob() != nil { jobIDs = WorkJobs.ids } }
                    }
                    if nextJob.connected { Button("A job I want (paste a link)") { nextJob.sheet = .addLink } }
                } label: {
                    Label("Add a job", systemImage: "plus")
                }
                .menuStyle(.button)
                .buttonStyle(.roomSecondary)
                .fixedSize()
            }
            #if os(macOS)
            HStack(spacing: 10) {
                Text("Your shift clock and saved hours work on this Mac. Lock Screen activities and automatic phone arrival checks stay on your iPhone.")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                WorkNextShiftLine()
            }
            #endif
            Spacer().frame(height: 8)
            columnsLayout {
                ForEach(jobIDs, id: \.self) { id in
                    WorkJobColumn(jobID: id, theme: theme, allEntries: allEntries, scrolls: columnsScrollHere, sharedHeight: tallest,
                                  onNavigateToSection: onNavigateToSection, onTimeline: onTimeline,
                                  onRemoved: { jobIDs = WorkJobs.ids })
                        .frame(maxWidth: .infinity, maxHeight: columnsScrollHere ? .infinity : nil, alignment: .top)
                }
                if nextJob.connected {
                    WorkNextJobColumn(theme: theme, onTook: { jobIDs = WorkJobs.ids })
                        .frame(maxWidth: .infinity, maxHeight: columnsScrollHere ? .infinity : nil, alignment: .top)
                        .padding(.top, 2)
                } else if jobIDs.count == 1 {
                    VStack(spacing: 10) {
                        Image(systemName: "briefcase.fill").font(.system(size: 30)).foregroundStyle(theme.accent.opacity(0.7))
                        Text("Work a second job?").font(.system(size: 16, weight: .semibold)).foregroundColor(theme.primaryText)
                        Text("Add it beside this one. Each job keeps its own hours, shifts and paychecks.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 280)
                        Button {
                            if WorkJobs.addJob() != nil { jobIDs = WorkJobs.ids }
                        } label: {
                            Label("Add a job", systemImage: "plus")
                        }
                        .buttonStyle(.roomSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(theme.accent.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                    .padding(.top, 46)
                }
            }
        }
        .onPreferenceChange(WorkColumnHeight.self) { height in if abs(height - tallest) > 2 { tallest = height } }
        .onAppear { jobIDs = WorkJobs.setUpTwoJobsIfNeeded() }
        .sheet(item: $nextJob.sheet) { sheet in
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button("Done") { nextJob.sheet = nil }.keyboardShortcut(.cancelAction)
                }.padding(10)
                nextJob.screen?(sheet)
            }
            .frame(width: sheet == .search ? 1180 : 700, height: sheet == .search ? 760 : 660)
            .onDisappear { nextJob.refresh?() }
        }
    }
}

private struct WorkJobColumn: View {
    let jobID: String
    let theme: WolfTheme
    let allEntries: [WorkHourEntry]
    let scrolls: Bool
    var sharedHeight: CGFloat = 0
    let onNavigateToSection: (String) -> Void
    let onTimeline: (String, String?) -> Void
    let onRemoved: () -> Void

    @State private var hoursInput = ""
    @State private var minutesInput = ""
    @State private var noteInput = ""
    @State private var dateInput = Date()
    @State private var scrollTarget: String?
    @State private var naturalHeight: CGFloat = 1

    /// Shrinks the whole column to fit its height when a little shrinking is enough; past that it keeps full size and scrolls.
    private func fitScale(room: CGFloat) -> CGFloat {
        let tall = max(naturalHeight, sharedHeight)
        guard tall > 1, room > 0, tall > room else { return 1 }
        let scale = room / tall
        return scale >= 0.6 ? scale : 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkJobNameRow(jobID: jobID, theme: theme, shiftCount: WorkJobs.entries(for: jobID, in: allEntries).count, onRemoved: onRemoved)
            if scrolls {
                GeometryReader { box in
                    let scale = fitScale(room: box.size.height)
                    ScrollViewReader { proxy in
                        ScrollView {
                            panel
                                .padding(.trailing, 4)
                                .frame(width: box.size.width / scale)
                                .background(GeometryReader { Color.clear.preference(key: WorkColumnHeight.self, value: $0.size.height) })
                                .scaleEffect(scale, anchor: .topLeading)
                                .frame(width: box.size.width, height: naturalHeight * scale, alignment: .topLeading)
                        }
                        .scrollDisabled(scale < 1 || max(naturalHeight, sharedHeight) <= box.size.height)
                        .onPreferenceChange(WorkColumnHeight.self) { height in
                            if abs(height - naturalHeight) > 2 { naturalHeight = height }
                        }
                        .onChange(of: scrollTarget) { _, target in
                            if let target { withAnimation { proxy.scrollTo(target, anchor: .top) } }
                            scrollTarget = nil
                        }
                    }
                }
            } else {
                panel
            }
        }
        .defaultAppStorage(WorkJobs.defaults(for: jobID))
    }

    private var panel: some View {
        WorkHoursPanel(
            entries: WorkJobs.entries(for: jobID, in: allEntries),
            hoursInput: $hoursInput,
            minutesInput: $minutesInput,
            noteInput: $noteInput,
            dateInput: $dateInput,
            theme: theme,
            onRequestScroll: { scrollTarget = $0 },
            onNavigateToSection: onNavigateToSection,
            onAdd: addShift,
            onDeleteEntry: { entry in
                WorkJobs.saveAll(WorkJobs.allEntries().filter { $0.id != entry.id })
                onTimeline("Deleted \(entry.hours)h \(entry.minutes)m", nil)
            },
            onEditEntry: { entry in
                dateInput = entry.date
                hoursInput = String(entry.hours)
                minutesInput = String(entry.minutes)
                noteInput = entry.note ?? ""
            },
            onImportEntries: { merged in
                WorkJobs.saveAll(WorkJobs.replacing(jobEntries: merged, for: jobID, in: WorkJobs.allEntries()))
                onTimeline("Imported shifts from CSV", nil)
            },
            jobID: jobID,
            showsPageHeader: false
        )
    }

    private func addShift() {
        let hours = Int(hoursInput) ?? 0
        let minutes = Int(minutesInput) ?? 0
        guard hours > 0 || minutes > 0 else { return }
        let clean = noteInput.trimmingCharacters(in: .whitespacesAndNewlines)
        var all = WorkJobs.allEntries()
        all.insert(WorkJobs.tagged(WorkHourEntry(date: dateInput, hours: hours, minutes: minutes, note: clean.isEmpty ? nil : clean), for: jobID), at: 0)
        WorkJobs.saveAll(all)
        hoursInput = ""
        minutesInput = ""
        noteInput = ""
        dateInput = Date()
        onTimeline("Logged \(hours)h \(minutes)m", clean.isEmpty ? nil : clean)
    }
}

private struct WorkJobNameRow: View {
    let jobID: String
    let theme: WolfTheme
    let shiftCount: Int
    let onRemoved: () -> Void

    @AppStorage("workEmployerName") private var name = WorkJobs.firstJobDefaultName
    @State private var askingToRemove = false

    var body: some View {
        HStack(spacing: 8) {
            TextField("Job name", text: $name)
                .textFieldStyle(.plain)
                .font(adaptiveFont(20, weight: .bold, theme: theme))
                .foregroundColor(theme.primaryText)
                .lineLimit(1)
                .help("Type to rename this job")
            if !WorkJobs.isFirst(jobID) {
                Button { askingToRemove = true } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(theme.accent.opacity(0.85))
                }
                .buttonStyle(.plain)
                .help("Remove this job from the page")
            }
        }
        .padding(.horizontal, 4)
        .confirmationDialog(shiftCount == 0 ? "Remove \(name) from the Work page?" : "\(name) has \(shiftCount) saved shift\(shiftCount == 1 ? "" : "s").",
                            isPresented: $askingToRemove, titleVisibility: .visible) {
            if shiftCount == 0 {
                Button("Remove \(name)", role: .destructive) {
                    WorkJobs.removeJob(jobID)
                    onRemoved()
                }
            } else {
                Button("Move the shifts to \(WorkJobs.name(of: WorkJobs.firstID)) and remove \(name)") {
                    WorkJobs.moveShiftsToFirstJob(from: jobID)
                    WorkJobs.removeJob(jobID)
                    onRemoved()
                }
            }
            Button("Keep \(name)", role: .cancel) {}
        } message: {
            Text(shiftCount == 0 ? "No shifts are lost." : "No shift is deleted: they move to \(WorkJobs.name(of: WorkJobs.firstID)) first.")
        }
    }
}

private struct WorkColumnHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
