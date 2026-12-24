import SwiftUI

#Preview("Dashboard") {
    DashboardView(state: DynamicNotchState(defaults: UserDefaults(suiteName: "DynamicNotch.Preview.Dashboard")!), edit: {})
        .padding().frame(width: 465, height: 205)
        .foregroundStyle(paper).background(ink).preferredColorScheme(.dark)
}

#Preview("Dashboard editor") {
    DashboardEditor(draft: .standard, page: 0, cancel: {}, save: { _ in })
}
