//
//  LiveActivityAttributes.swift
//  Wolf
//
//  Shared between the Wolf app target and WolfWidgetExtension so both
//  can reference the same ActivityKit attributes/content state types.
//

#if canImport(ActivityKit) && !os(macOS)
import ActivityKit
typealias WolfPhoneActivityAttributes = ActivityAttributes
#else
protocol WolfPhoneActivityAttributes: Codable, Hashable {}
#endif
import AppIntents
import Foundation
import WidgetKit

struct WolfWorkActivityAttributes: WolfPhoneActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var elapsedMinutes: Int
        var estimatedPay: Double
        var status: String
        var shiftEndDate: Date
    }

    var shiftName: String
    var hourlyRate: Int
    var startDate: Date
}

/// Countdown to the user's NEXT scheduled shift — distinct from `WolfWorkActivityAttributes`, which
/// only exists while a shift is CURRENTLY active. Owned/started by `NextShiftCountdownManager`
/// (`Features/WorkShift/NextShiftCountdownManager.swift`); rendered by `NextShiftLiveActivityWidget`
/// in `WolfWidget/WolfWidgetLiveActivity.swift`. `departureTime` lives on `ContentState` (not
/// `attributes`) since a schedule edit or a recomputed commute estimate can change it after the
/// activity starts; `workplaceName`/`shiftStart` don't change for a given scheduled shift, so they
/// stay on `attributes` like `WolfWorkActivityAttributes.shiftName`/`startDate` do.
struct NextShiftActivityAttributes: WolfPhoneActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var departureTime: Date
    }

    var workplaceName: String
    var shiftStart: Date
}

struct ImaYareTimerAttributes: WolfPhoneActivityAttributes {
    struct ContentState: Codable, Hashable {
        var ends: Date
        var text: String
    }

    var area: String
}

