import SwiftUI
import AppKit

enum CompactActivity: Equatable {
    case fileDrop, battery, focus, focusPlayback, namedTimer, meeting, completed, completedPlayback, playback, idleDecoration, otherwise

    static func resolve(dragging: Bool, battery: Bool, focus: Bool, completed: Bool,
                        playing: Bool, namedTimer: Bool = false, meeting: Bool = false,
                        idleDecoration: Bool = false) -> Self {
        if dragging { return .fileDrop }
        if completed { return playing ? .completedPlayback : .completed }
        if battery { return .battery }
        if focus { return playing ? .focusPlayback : .focus }
        if namedTimer { return .namedTimer }
        if meeting { return .meeting }
        if playing { return .playback }
        return idleDecoration ? .idleDecoration : .otherwise
    }

    var isIdle: Bool { self == .otherwise }
}

enum NotchPresentation: Equatable {
    case idle
    case compact(CompactActivity)
    case hover(CompactActivity)
    case mediaPreview
    case detail(NotchDetail)
    case expanded(DynamicNotchTab, DashboardWidget?)

    init(expanded: Bool, activity: CompactActivity, tab: DynamicNotchTab, widget: DashboardWidget?, preview: Bool = false, acknowledgesHover: Bool = false) {
        if expanded { self = .expanded(tab, widget) }
        else if preview && activity == .playback { self = .mediaPreview }
        else if acknowledgesHover { self = .hover(activity) }
        else { self = activity.isIdle ? .idle : .compact(activity) }
    }
}
