import SwiftUI

#Preview("Home") {
    let state = DynamicNotchState(defaults: UserDefaults(suiteName: "DynamicNotch.Preview.Home")!)
    HomeComposition(state: state, layout: state.homeLayout, interactive: false)
        .padding().frame(width: 650, height: 150)
        .foregroundStyle(paper).background(ink).preferredColorScheme(.dark)
}
