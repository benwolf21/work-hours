import Foundation
import MapKit
import CoreLocation

/// User's preferred way of getting to work — stored separately from `PlayerWorkInfo` for now (a
/// simple `@AppStorage` flag) rather than another Player Profile model field, since it's really a
/// commute-engine setting, not a durable identity fact.
enum CommuteTravelMode: String, CaseIterable, Identifiable, Codable {
    case driving, walking, transit

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .driving: return "Driving"
        case .walking: return "Walking"
        case .transit: return "Transit"
        }
    }

    var transportType: MKDirectionsTransportType {
        switch self {
        case .driving: return .automobile
        case .walking: return .walking
        case .transit: return .transit
        }
    }
}

struct CommuteEstimate {
    let travelTime: TimeInterval
    let distanceMeters: Double
    let mode: CommuteTravelMode
}

/// Home→work travel-time estimation via on-device MapKit — no paid APIs, matching the rest of the
/// app's location features. Lives alongside `ScheduledShiftStore`/`AutomaticClockInEngine`/
/// `WorkLocationSetupView` in the WorkShift feature rather than under `Core/Location/` — commuting
/// to a shift is a Work concept that happens to use location services, not a general-purpose
/// location primitive the rest of the app shares (contrast `LocationIntelligenceService`, which
/// really is shared infrastructure for region monitoring + reverse geocoding).
///
/// This app already has several overlapping location features (Arrival Proof, Wolf World zones,
/// World Tour, this commute engine) that could stand to be organized under one umbrella later — not
/// done here, deliberately, since the right grouping needs more thought than a drive-by rename.
final class CommuteETAEngine {
    static let shared = CommuteETAEngine()

    static let defaultBufferSeconds: TimeInterval = 10 * 60
    private static let travelModeKey = "commuteTravelMode"

    private let geocoder = CLGeocoder()

    private init() {}

    var preferredTravelMode: CommuteTravelMode {
        get { CommuteTravelMode(rawValue: UserDefaults.standard.string(forKey: Self.travelModeKey) ?? "") ?? .driving }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: Self.travelModeKey) }
    }

    /// Prefers the precisely-geocoded `.work` `MeaningfulPlace` (set via `WorkLocationSetupView`'s
    /// MapKit search, already a real coordinate) over forward-geocoding the free-text
    /// `PlayerWorkInfo.workplaceAddress`, since the former needs no network round-trip and is exactly
    /// what `AutomaticClockInEngine` already treats as the canonical workplace location.
    func workCoordinate() async -> CLLocationCoordinate2D? {
        if let place = MeaningfulPlaceStore.shared.places.first(where: { $0.category == .work }) {
            return CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        }
        guard let address = PlayerProfileStore.shared.profile?.advancedInfo?.work?.workplaceAddress,
              !address.isEmpty else { return nil }
        return await geocode(address)
    }

    /// Same idea for home — a `.home` `MeaningfulPlace` if the user added one via Arrival Proof's
    /// current-location capture, otherwise the current entry in `PlayerAdvancedInfo.currentHome`
    /// (its own coordinate if `PlaceAutocompleteField` already resolved one, else forward-geocoded).
    func homeCoordinate() async -> CLLocationCoordinate2D? {
        if let place = MeaningfulPlaceStore.shared.places.first(where: { $0.category == .home }) {
            return CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        }
        guard let home = PlayerProfileStore.shared.profile?.advancedInfo?.currentHome else { return nil }
        if let latitude = home.latitude, let longitude = home.longitude {
            return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        }
        guard let address = home.address, !address.isEmpty else { return nil }
        return await geocode(address)
    }

    private func geocode(_ address: String) async -> CLLocationCoordinate2D? {
        (try? await geocoder.geocodeAddressString(address))?.first?.location?.coordinate
    }

    /// `nil` when either endpoint is missing/ungeocodable or MapKit can't compute a route for the
    /// requested mode (e.g. transit unavailable in the area) — callers should fall back to a
    /// generic buffer-only estimate rather than showing nothing.
    func estimate(mode: CommuteTravelMode? = nil) async -> CommuteEstimate? {
        let mode = mode ?? preferredTravelMode
        guard let home = await homeCoordinate(), let work = await workCoordinate() else { return nil }

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: home))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: work))
        request.transportType = mode.transportType
        request.requestsAlternateRoutes = false

        guard let response = try? await MKDirections(request: request).calculate(),
              let route = response.routes.first else { return nil }

        return CommuteEstimate(travelTime: route.expectedTravelTime, distanceMeters: route.distance, mode: mode)
    }

    /// The recommended time to leave home so as to arrive at `shiftStart` with `bufferSeconds` to
    /// spare. When no route can be computed, falls back to `shiftStart` minus `bufferSeconds` alone
    /// (still a usable, if less precise, departure time) — the returned `estimate` is `nil` in that
    /// case so callers can show a plainer "leave with time to spare" message instead of a fake ETA.
    func recommendedDeparture(
        for shiftStart: Date, bufferSeconds: TimeInterval = defaultBufferSeconds, mode: CommuteTravelMode? = nil
    ) async -> (departure: Date, estimate: CommuteEstimate?) {
        guard let estimate = await estimate(mode: mode) else {
            return (shiftStart.addingTimeInterval(-bufferSeconds), nil)
        }
        let departure = shiftStart.addingTimeInterval(-(estimate.travelTime + bufferSeconds))
        return (departure, estimate)
    }
}
