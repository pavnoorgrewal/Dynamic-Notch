import SwiftUI

struct NotchDetailView: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject private var agenda: AgendaStore
    @ObservedObject private var media: MediaStore
    let detail: NotchDetail
    var widgetSettings: (DashboardWidget) -> Void = { _ in }

    init(state: DynamicNotchState, detail: NotchDetail, widgetSettings: @escaping (DashboardWidget) -> Void = { _ in }) {
        self.state = state
        self.agenda = state.agenda
        self.media = state.media
        self.detail = detail
        self.widgetSettings = widgetSettings
    }

    var body: some View {
        switch detail {
        case .calendar:
            AgendaView(agenda: agenda, goBack: back, openComposer: { state.showDetail(.newEvent) },
                       openEvent: { state.showDetail(.event($0)) })
        case .newEvent:
            CalendarEventComposer(agenda: agenda, cancel: finishComposer, saved: finishComposer,
                                  draft: Binding(get: { agenda.composerDraft ?? CalendarComposerDraft(agenda: agenda) },
                                                 set: { agenda.composerDraft = $0 }), back: back)
                .padding(.top, 2)
        case .nowPlaying:
            NowPlayingDetail(media: media, artworkTint: state.advanced.options.artworkTint,
                             baseTint: state.experience.accentColor, back: back, openDetail: state.showDetail)
        default:
            VStack(alignment: .leading, spacing: NotchDesign.widgetSpacing) {
                HStack(spacing: NotchDesign.widgetSpacing) {
                    IconAction("Back", icon: "chevron.left", diameter: 23, action: back)
                    Text(detail.title)
                        .font(NotchDesign.heading)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                }
                .frame(height: NotchDesign.detailHeader)

                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.top, 3)
        }
    }

    private func back() { state.goBack() }

    private func finishComposer() {
        agenda.composerDraft = nil
        back()
    }

    @ViewBuilder private var detailContent: some View {
        switch detail {
        case .event(let id):
            if let event = agenda.events.first(where: { $0.id == id }) {
                ScrollView {
                    CalendarEventDetailView(event: event, displayDay: agenda.date,
                                            useCalendarColors: agenda.useCalendarColors, onOpenCalendar: agenda.openCalendar)
                        .dynamicNotchCard()
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                EmptyNotice(icon: "calendar", title: "Event unavailable", detail: "Return to Calendar to refresh the day.", tint: NotchDesign.calendar)
            }
        case .weather, .systemWeather:
            NotchWeatherView(store: state.weather,
                             dynamicWeather: state.dynamicWeather,
                             openSettings: { widgetSettings(.weather) })
        case .camera, .systemCamera:
            CameraMirror(mirror: state.camera, active: state.expanded && state.detail == detail) {
                state.activateCamera(for: detail)
            }
        case .soundOutput, .nowPlayingSound, .systemSound:
            SoundOutputView(media: media)
        case .recentTracks, .nowPlayingHistory:
            RecentTracksView(media: media)
        case .timer:
            FocusTimerView(state: state, size: .wide, prominent: true)
                .padding(12)
                .dynamicNotchCard()
        case .clipboard:
            ClipboardPanel(store: state.workspace, showsHeader: false)
        case .notes:
            QuickNotes(store: state.workspace)
        case .system:
            SystemView(showsCamera: state.widgetIsEnabled(.camera), showsWeather: state.widgetIsEnabled(.weather),
                       open: state.showDetail)
        case .systemApps:
            LauncherView()
        case .awake:
            StayAwakeView(store: state.awake)
        case .reminders:
            RemindersPanel(store: state.reminders)
        case .workspace:
            WorkspaceView(store: state.workspace)
        case .calendar, .newEvent, .nowPlaying:
            EmptyView()
        }
    }
}
