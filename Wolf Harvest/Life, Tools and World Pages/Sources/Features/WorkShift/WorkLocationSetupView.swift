import SwiftUI
import MapKit
import CoreLocation

/// Search-as-you-type business/address lookup for the Automatic Clock In workplace — Apple's own
/// `MKLocalSearchCompleter` gives the same live-suggestion behavior Maps uses, so results genuinely
/// match what a user would find searching "My Job" or "123 Main Street" in Maps itself.
private final class WorkplaceSearchCompleter: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var queryFragment: String = "" {
        didSet { completer.queryFragment = queryFragment }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []

    private let completer: MKLocalSearchCompleter

    override init() {
        completer = MKLocalSearchCompleter()
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
    }
}

/// One resolved search result, ready to save as a `MeaningfulPlace`.
private struct ResolvedWorkplace {
    let name: String
    let addressLine: String
    let coordinate: CLLocationCoordinate2D
}

/// Settings screen for the single workplace Automatic Clock In watches. Saves through the existing
/// `MeaningfulPlaceStore` as a `.work`-category `MeaningfulPlace` — the same store/region-monitoring
/// pipeline the World Tour panel (`WorldTourPanel`) already uses, so nothing about arrival detection is reinvented here,
/// only the search UX (Maps-style autocomplete instead of "use my current location"). The store
/// itself already supports many places; this screen enforces single-workplace semantics on top of it
/// by design — architected so a future "add another workplace" screen is just a second call site.
struct WorkLocationSetupView: View {
    let theme: WolfTheme
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var placeStore = MeaningfulPlaceStore.shared
    @StateObject private var searchCompleter = WorkplaceSearchCompleter()

    @State private var isSearching = false
    @State private var resolvedWorkplace: ResolvedWorkplace?
    @State private var isResolving = false
    @State private var resolveErrorText: String?
    @State private var editingName = ""
    @State private var showRemoveWorkplaceConfirmation = false

    private var currentWorkplace: MeaningfulPlace? {
        placeStore.places.first { $0.category == .work }
    }

    var body: some View {
        #if os(macOS)
        NavigationStack {
            Form {
                Section {
                    Label("Automatic clock-in runs on your iPhone", systemImage: "iphone")
                        .font(.headline)
                    Text("This Mac does not monitor workplace arrivals or automatically start and end shifts. Use Clock In and Clock Out here. Manage automatic clock-in and its location permission on your iPhone.")
                        .foregroundStyle(.secondary)
                }
                if let currentWorkplace {
                    Section("Saved iPhone workplace") {
                        Text(currentWorkplace.name)
                        if let city = currentWorkplace.city {
                            Text([currentWorkplace.neighborhood, city].compactMap { $0 }.joined(separator: ", "))
                                .foregroundStyle(.secondary)
                        }
                        Text("This saved copy does not update the iPhone configuration.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("iPhone Automatic Clock In")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 440, minHeight: 300)
        #else
        NavigationStack {
            Group {
                if isSearching {
                    searchView
                } else if let resolvedWorkplace {
                    confirmView(resolvedWorkplace)
                } else {
                    summaryView
                }
            }
            .navigationTitle("Automatic Clock In")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isSearching || resolvedWorkplace != nil ? "Cancel" : "Done") {
                        if isSearching {
                            isSearching = false
                        } else if resolvedWorkplace != nil {
                            resolvedWorkplace = nil
                        } else {
                            dismiss()
                        }
                    }
                }
            }
        }
        .confirmationDialog(
            "Remove this workplace?",
            isPresented: $showRemoveWorkplaceConfirmation,
            titleVisibility: .visible
        ) {
            Button("Remove Workplace", role: .destructive) {
                if let currentWorkplace {
                    placeStore.delete(currentWorkplace)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Automatic Clock In will stop working until you set up a workplace again.")
        }
        #endif
    }

    // MARK: - Summary (no search in progress)

    @ViewBuilder
    private var summaryView: some View {
        Form {
            Section {
                Text("Wolf starts your Live Shift automatically when you're at this workplace AND a scheduled shift is currently active — never from location alone, never from schedule alone.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            if let currentWorkplace {
                Section("Your Workplace") {
                    HStack(spacing: 12) {
                        Image(systemName: "briefcase.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundColor(theme.accent)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(currentWorkplace.name)
                                .font(.system(size: 15, weight: .semibold))
                            if let city = currentWorkplace.city {
                                Text([currentWorkplace.neighborhood, city].compactMap { $0 }.joined(separator: ", "))
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        beginSearch()
                    } label: {
                        Label("Change Workplace", systemImage: "magnifyingglass")
                    }

                    Button(role: .destructive) {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        showRemoveWorkplaceConfirmation = true
                    } label: {
                        Label("Remove Workplace", systemImage: "trash")
                    }
                }
            } else {
                Section {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        beginSearch()
                    } label: {
                        Label("Search for Your Workplace", systemImage: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                    }
                } footer: {
                    Text("Search like you would in Maps — a business name (\u{201C}My Job\u{201D}) or an address works.")
                }
            }
        }
    }

    private func beginSearch() {
        searchCompleter.queryFragment = ""
        resolveErrorText = nil
        isSearching = true
    }

    // MARK: - Search

    @ViewBuilder
    private var searchView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.secondary)
                TextField("Business name or address", text: $searchCompleter.queryFragment)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
            }
            .padding(10)
            .harvestInnerTile(theme, corner: 12)
            .padding()

            if let resolveErrorText {
                Text(resolveErrorText)
                    .font(.footnote)
                    .foregroundColor(.red)
                    .padding(.horizontal)
            }

            if isResolving {
                ProgressView()
                    .padding(.top, 20)
                Spacer()
            } else {
                List(searchCompleter.results, id: \.self) { completion in
                    Button {
                        resolve(completion)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(completion.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.primary)
                            if !completion.subtitle.isEmpty {
                                Text(completion.subtitle)
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func resolve(_ completion: MKLocalSearchCompletion) {
        isResolving = true
        resolveErrorText = nil
        let request = MKLocalSearch.Request(completion: completion)
        MKLocalSearch(request: request).start { response, error in
            isResolving = false
            guard let item = response?.mapItems.first else {
                resolveErrorText = "Couldn't find that location. Try a more specific search."
                return
            }
            let name = item.name ?? completion.title
            let addressLine = [item.placemark.thoroughfare, item.placemark.locality, item.placemark.administrativeArea]
                .compactMap { $0 }
                .joined(separator: ", ")
            editingName = name
            resolvedWorkplace = ResolvedWorkplace(
                name: name,
                addressLine: addressLine.isEmpty ? completion.subtitle : addressLine,
                coordinate: item.placemark.coordinate
            )
            isSearching = false
        }
    }

    // MARK: - Confirm

    @ViewBuilder
    private func confirmView(_ workplace: ResolvedWorkplace) -> some View {
        Form {
            Section("Confirm Workplace") {
                TextField("Name", text: $editingName)
                Text(workplace.addressLine)
                    .font(.footnote)
                    .foregroundColor(.secondary)
            }

            Section {
                Button {
                    save(workplace)
                } label: {
                    Text("Save Workplace")
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func save(_ workplace: ResolvedWorkplace) {
        let name = editingName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = name.isEmpty ? workplace.name : name
        let wasFirstPlace = placeStore.places.isEmpty

        if let existing = currentWorkplace {
            var updated = existing
            updated.name = finalName
            updated.latitude = workplace.coordinate.latitude
            updated.longitude = workplace.coordinate.longitude
            updated.geocodedAt = nil
            placeStore.update(updated)
        } else {
            placeStore.add(
                name: finalName,
                category: .work,
                latitude: workplace.coordinate.latitude,
                longitude: workplace.coordinate.longitude
            )
        }

        if wasFirstPlace {
            LocationIntelligenceService.shared.requestAlwaysAuthorization()
        }

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        resolvedWorkplace = nil
        dismiss()
    }
}
