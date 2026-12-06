

import Foundation
import AppKit
import AVFoundation
import Combine
import SwiftUI
import PopcornKit

/// macOS Settings window (⌘,) mirroring the iOS `SettingsView`: same
/// UserDefaults keys, so preferences carry the same meaning across platforms.
/// Five panes, as a Mac's settings have — Profiles (`MacProfilesSettingsPane`:
/// who is watching, each profile's editor, Your Preferences; then
/// `MacLanguagesSettingsSection`: each profile's languages by type), Playback,
/// Home, Streaming (`MacStreamingSettingsPane`: the TMDB key, the country,
/// the services), About — each a grouped form no taller than its rows: in
/// one pane the window had grown taller than a 14-inch screen once the
/// Home's settings were added.
/// Trakt: no sign-in is offered — Trakt refuses the app's key (403), the
/// browser flow could only end on an error. An account signed in with an
/// earlier version still shows, so that it can be signed out.
/// Each pane is its own view: a tab click or a toggle redraws the pane it
/// concerns, not every pane's rows (the Playback pane asks the display
/// about HDR and sorts the language lists).
struct MacSettingsView: View {
    /// The window's panes.
    private enum Pane: Hashable {
        case profiles
        case playback
        case home
        case streaming
        case about
    }

    /// The pane shown last, kept outside the view: a profile switch makes
    /// the window's content again (`ProfileScoped`), on the pane it was on.
    @MainActor private static var lastPane = Pane.profiles
    @State private var pane = MacSettingsView.lastPane

    var body: some View {
        TabView(selection: $pane) {
            // The profiles, what the one in use has learned, then each
            // profile's « Langues par type » (`MacLanguagesSettingsSection`).
            VStack(spacing: 0) {
                MacProfilesSettingsPane()
                MacLanguagesSettingsSection()
            }
                .tabItem { Label(profilesLocalized("Profiles"), systemImage: "person.2") }
                .tag(Pane.profiles)
            MacPlaybackSettingsPane(isShown: pane == .playback)
                .tabItem { Label("Playback", systemImage: "play.circle") }
                .tag(Pane.playback)
            // Reads its rows again each time it is shown: a key saved or
            // removed in the Streaming pane lists the « Services » shelf,
            // or not, among the Home's.
            MacHomeSettingsPane(isShown: pane == .home)
                .tabItem { Label("Home", systemImage: "house") }
                .tag(Pane.home)
            MacStreamingSettingsPane(store: MacStreamingSettings.store)
                .tabItem { Label("Settings.Streaming.Tab", systemImage: "play.tv") }
                .tag(Pane.streaming)
            MacAboutSettingsPane()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(Pane.about)
        }
        .onAppear {
            #if DEBUG
            // `-PTDebugSettingsPane <profiles|playback|home|streaming|about>`: that
            // pane; `-PTDebugSettingsSheet <languages|shelves>`: the Home's
            // pane with that list open (`MacHomeSettingsPane`),
            // `<tmdbkey|services>`: the Streaming pane with that sheet open.
            switch MacDebugHooks.settingsPane {
            case "profiles": pane = .profiles
            case "playback": pane = .playback
            case "home": pane = .home
            case "streaming": pane = .streaming
            case "about": pane = .about
            default: break
            }
            // `-PTDebugSettingsSheet contentLanguages`: the Profiles pane with
            // the profile in use's « Langues par type » open.
            if MacDebugHooks.settingsSheet == "contentlanguages" { pane = .profiles }
            if MacDebugHooks.settingsSheet.flatMap(MacStreamingSettingsPane.Sheet.init(rawValue:)) != nil {
                pane = .streaming
            }
            if MacHomeSettingsPane.debugList != nil { pane = .home }
            #endif
        }
        .onChange(of: pane) { _, pane in
            MacSettingsView.lastPane = pane
        }
    }
}

/// A section's footer in the panes: small, secondary, leading.
private func macSettingsFooter(_ key: LocalizedStringKey) -> some View {
    Text(key)
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
}

// MARK: Playback

/// The Playback pane: quality, Dolby Vision, the next episode, the
/// languages, and the Trakt account signed in with an earlier version.
private struct MacPlaybackSettingsPane: View {
    /// The pane is the one on screen. Read by nothing but compared: the pane
    /// is drawn again each time it is shown, so that what nothing observes
    /// (« Automatic (Français) », the language learned from what is
    /// played) is read again then, as when every pane was drawn at each tab
    /// change.
    let isShown: Bool
    @AppStorage("autoSelectQuality") private var autoSelectQuality = "Balanced"
    /// With "autoSelectQuality", the automatic choice (`AutomaticQualityChoice`).
    @AppStorage(SourcePreferences.priorityKey) private var sourcePriority: String?
    /// « Maximum Resolution » in lines; 0: no limit.
    @AppStorage(SourcePreferences.maximumResolutionKey) private var maximumResolution = 0
    /// « Prefer Your Language » (on by default).
    @AppStorage(SourcePreferences.languageFirstKey) private var languageFirst = true
    /// « Dolby Vision 8.1 » (`DolbyVisionPlaybackMode`).
    @AppStorage(DolbyVisionPlaybackMode.defaultsKey) private var dolbyVisionMode = DolbyVisionPlaybackMode.automatic
    /// « Automatic Subtitle Sync » (`SubtitleAutoSyncPreference`, on by default).
    @AppStorage(SubtitleAutoSyncPreference.defaultsKey) private var autoSubtitleSync = true
    /// « Autoplay next episode » (decision D8: on unless turned off).
    @AppStorage(UpNextPreferences.autoPlayNextKey) private var autoPlayNext = true
    /// « Next Episode Card » (seconds before the end; absent = 60).
    @AppStorage(UpNextPreferences.cardLeadKey) private var storedCardLead = Int(UpNextCountdown.defaultCardLead)
    /// « Stream on Hotspot or Low Data Mode » (the iPhone's « Stream on Cellular
    /// Data » key, off by default: `CellularStreamingPolicy`).
    @AppStorage(CellularStreamingPolicy.defaultsKey) private var streamOnHotspot = false
    // Localized language NAME ("Français"), same convention as tvOS Settings.
    @AppStorage(PlaybackLanguagePreferences.audioLanguageDefaultsKey)    private var preferredAudioLanguage: String?
    @AppStorage(PlaybackLanguagePreferences.subtitleLanguageDefaultsKey) private var preferredSubtitleLanguage: String?
    @State private var isTraktSignedIn = TraktManager.shared.isSignedIn()
    /// The Dolby Vision row's « detected » line, read when the pane shows
    /// and when the display's HDR eligibility changes: each read asks the
    /// display (milliseconds), too slow for every redraw.
    @State private var detectedFormatsLine: String?

    /// The stored card time, one of the choices (anything else reads as 60 s).
    private var upNextCardLead: Binding<Int> {
        Binding(get: { Int(UpNextCountdown.cardLead(stored: storedCardLead)) },
                set: { storedCardLead = Int(UpNextCountdown.cardLead(stored: $0)) })
    }

    private static func readDetectedFormatsLine() -> String {
        DolbyVisionPlaybackMode.detectedFormatsLine(PlaybackCapabilities.displayHDRFormats)
    }

    var body: some View {
        Form { playbackSections }
            .macSettingsPane()
            .onAppear {
                detectedFormatsLine = Self.readDetectedFormatsLine()
                isTraktSignedIn = TraktManager.shared.isSignedIn()
            }
            .onReceive(NotificationCenter.default.publisher(for: AVPlayer.eligibleForHDRPlaybackDidChangeNotification)
                .receive(on: DispatchQueue.main)) { _ in
                detectedFormatsLine = Self.readDetectedFormatsLine()
            }
            .onReceive(NotificationCenter.default.publisher(for: .macTraktDidAuthenticate)) { _ in
                isTraktSignedIn = TraktManager.shared.isSignedIn()
            }
    }

    /// « Auto Select Quality »: read from both keys (the two @AppStorage
    /// above make the row follow a change).
    private var automaticChoice: Binding<AutomaticQualityChoice> {
        Binding(get: { _ = (autoSelectQuality, sourcePriority); return AutomaticQualityChoice.stored() },
                set: { $0.store() })
    }

    @ViewBuilder
    private var playbackSections: some View {
        Section {
            // Stored as "autoSelectQuality" + the priority
            // (`AutomaticQualityChoice`; MacAutoQuality reads the first).
            Picker(selection: automaticChoice) {
                ForEach(AutomaticQualityChoice.allCases) { choice in
                    Text(LocalizedStringKey(choice.titleKey)).tag(choice)
                }
            } label: {
                Text("Auto Select Quality")
                Text(LocalizedStringKey(automaticChoice.wrappedValue.detailKey))
            }
            .pickerStyle(.menu)
            Picker(selection: $maximumResolution) {
                Text("No Limit").tag(0)
                ForEach(SourcePreferences.maximumResolutionChoices, id: \.rawValue) { quality in
                    Text(verbatim: quality.settingsLabel).tag(quality.rawValue)
                }
            } label: {
                Text("Maximum Resolution")
                Text("The automatic choice stays at or below it. Higher sources stay in the list.")
            }
            .pickerStyle(.menu)
            Picker(selection: $dolbyVisionMode) {
                ForEach(DolbyVisionPlaybackMode.allCases) { mode in
                    Text(verbatim: mode.title).tag(mode)
                }
            } label: {
                Text(verbatim: DolbyVisionPlaybackMode.settingTitle)
                Text(verbatim: (detectedFormatsLine ?? Self.readDetectedFormatsLine()) + " "
                     + String(localized: String.LocalizationValue(DolbyVisionPlaybackMode.settingFooterKey)))
            }
            .pickerStyle(.menu)
            // Off: the next episode's card stays without a countdown,
            // nothing starts by itself (episode chaining).
            Toggle("Settings.AutoPlayNext", isOn: $autoPlayNext)
                .accessibilityIdentifier("Settings.AutoPlayNext")
            // « Next Episode Card »: 30 / 45 / 60 / 90 s before the end
            // (an unknown stored value reads as the default, 60 s).
            Picker("Settings.UpNextCard", selection: upNextCardLead) {
                ForEach(UpNextCountdown.cardLeadChoices, id: \.self) { seconds in
                    Text(UpNextPreferences.cardLeadText(seconds)).tag(seconds)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("Settings.UpNextCard")
            // Off: a stream on a metered connection asks first
            // (`meteredNetworkQuestion`).
            Toggle(isOn: $streamOnHotspot) {
                Text("Settings.StreamOnHotspot")
                Text("Settings.StreamOnHotspot.Footer")
            }
            .accessibilityIdentifier("Settings.StreamOnHotspot")
        } header: {
            Text("Playback")
        } footer: {
            macSettingsFooter("Settings.AutoPlayNext.Footer")
        }

        Section {
            languagePicker("Audio Language", storage: $preferredAudioLanguage, subtitles: false)
            if PlaybackLanguagePreferences.SettingValue(stored: preferredAudioLanguage).tag != "" {
                Toggle(isOn: $languageFirst) {
                    Text("Prefer Your Language")
                    Text("A release in your audio language comes before a higher resolution in another language.")
                }
            }
            languagePicker("Subtitle Language", storage: $preferredSubtitleLanguage, subtitles: true)
            // Downloaded (OpenSubtitles) subtitles only, on the MKV route.
            Toggle(isOn: $autoSubtitleSync) {
                Text(LocalizedStringKey(SubtitleAutoSyncPreference.titleKey))
                Text(LocalizedStringKey(SubtitleAutoSyncPreference.footerKey))
            }
            .accessibilityIdentifier("Settings.SubtitleSync")
        } header: {
            Text("Languages")
        } footer: {
            Text(verbatim: "\(String(localized: "Audio and subtitles in these languages are picked automatically when the file or OpenSubtitles offers them.")) \(String(localized: "Settings.Language.Automatic.Footer"))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if isTraktSignedIn {
            Section("Trakt Account") {
                Label("Signed In to Trakt", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                Button(role: .destructive) {
                    try? TraktManager.shared.logout()
                    isTraktSignedIn = TraktManager.shared.isSignedIn()
                } label: {
                    Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
    }

    /// « Automatic (French) », "None", then common languages (localized
    /// names). The selection is the ISO code, the stored value the localized
    /// name (tvOS convention), so a name saved under another UI language
    /// still shows up selected. Automatic removes the key: the language the
    /// profile picks itself; « None » is stored as a choice, which a learnt
    /// language never takes the place of.
    private func languagePicker(_ title: LocalizedStringKey, storage: Binding<String?>, subtitles: Bool) -> some View {
        typealias Setting = PlaybackLanguagePreferences.SettingValue
        let selection = Binding<String>(
            get: { Setting(stored: storage.wrappedValue).tag },
            set: { storage.wrappedValue = Setting(tag: $0).stored }
        )
        var codes = PlaybackLanguagePreferences.sortedPickerLanguageCodes
        if let code = Setting(stored: storage.wrappedValue).code, !codes.contains(code) {
            codes.insert(code, at: 0)
        }
        return Picker(title, selection: selection) {
            Text(verbatim: PlaybackLanguagePreferences.automaticName(subtitles: subtitles)).tag(PlaybackLanguagePreferences.automaticTag)
            Text("None").tag("")
            ForEach(codes, id: \.self) { code in
                Text(verbatim: PlaybackLanguagePreferences.displayName(forCode: code)).tag(code)
            }
        }
        .pickerStyle(.menu)
    }
}

// MARK: About

/// The About pane: the app's cache (« Clear Cache », as on the Apple TV),
/// where the catalogue comes from, the version, What's New and the source
/// code.
private struct MacAboutSettingsPane: View {
    @Environment(\.openWindow) private var openWindow
    /// « Clear Cache » leaves a stream playing in a window alone.
    @StateObject private var cache = AppCacheModel(streamsInUse: { MacPlayerController.hasLiveStream() })
    @State private var confirmsClear = false

    var body: some View {
        Form { aboutSections }
            .macSettingsPane()
            .onAppear { cache.measure() }
            .alert("Clear Cache", isPresented: $confirmsClear) {
                Button("Clear Cache", role: .destructive) {
                    cache.clear()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(String(format: "About %@ will be freed.".localized, cache.sizeText))
            }
            .alert("Cache Cleared", isPresented: Binding(get: { cache.reclaimed != nil }, set: { if !$0 { cache.reclaimed = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                if let reclaimed = cache.reclaimed, reclaimed > 0 {
                    Text(String(format: "%@ reclaimed.".localized, AppCacheModel.format(reclaimed)))
                } else {
                    Text("Cache was already empty, no disk space was reclaimed.")
                }
            }
    }

    @ViewBuilder
    private var aboutSections: some View {
        Section {
            LabeledContent {
                HStack(spacing: 10) {
                    if cache.isClearing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text(verbatim: cache.sizeText)
                            .monospacedDigit()
                    }
                    Button("Clear Cache") { confirmsClear = true }
                        .disabled(cache.isClearing || cache.bytes == nil)
                        .accessibilityIdentifier("Settings.ClearCache")
                }
            } label: {
                Text("Storage")
            }
        } footer: {
            macSettingsFooter("Temporary video files, posters and network caches.")
        }

        // What the catalogue is really read from today (PopcornKit's
        // providers), by name: an About pane, not a diagnostics page.
        Section("Sources") {
            LabeledContent("Movies API", value: "YTS · Time4Popcorn")
            LabeledContent("Shows API", value: "EZTV · Time4Popcorn")
            LabeledContent("Metadata", value: "Cinemeta · TVMaze · metahub")
            LabeledContent("Torrents", value: "Torrentio · The Pirate Bay · Knaben")
        }

        Section("About") {
            LabeledContent("Version", value: Bundle.main.macShortVersion)
            Button {
                openWindow(id: MacWhatsNewWindow.id)
            } label: {
                Label("What's New", systemImage: "sparkles")
            }
            Link(destination: URL(string: "https://github.com/Radiomyme/PopcornTimeTV")!) {
                Label("Source Code", systemImage: "chevron.left.forwardslash.chevron.right")
            }
        }
    }
}

// MARK: Home

/// The Home pane, with its two lists in a sheet over the window, the
/// title pages' theme songs and the opening titles.
private struct MacHomeSettingsPane: View {
    /// The pane is the one shown: its rows are read again each time.
    let isShown: Bool
    /// « Animation d'ouverture » (`LaunchIntroPolicy`, on by default).
    @AppStorage(LaunchIntroPolicy.enabledKey) private var launchIntro = true
    /// The Home's settings, as their rows sum them up; read again whenever
    /// the pane shows or one of their lists closes.
    @State private var homeLanguages: String?
    @State private var homeHiddenShelves = ""
    @State private var sendsFollowedShows = Library.shared.isBulkEpisodeLookupEnabled
    /// « Theme Songs » (`ThemeSongManager.isEnabled`, shared with the Apple TV).
    @State private var themeSongs = ThemeSongManager.isEnabled
    /// The list open in a sheet over the window.
    @State private var homeList: HomeList?

    /// The two lists behind the Home's rows.
    enum HomeList: String, Identifiable {
        case languages
        case shelves

        var id: String { rawValue }
    }

    #if DEBUG
    /// `-PTDebugSettingsSheet <languages|shelves>`: the list to open.
    static var debugList: HomeList? {
        MacDebugHooks.settingsSheet.flatMap(HomeList.init(rawValue:))
    }

    /// The debug list was opened (once a run: closing it must not open it again).
    @MainActor private static var didOpenDebugList = false
    #endif

    var body: some View {
        Form { homeSection }
            .macSettingsPane()
            .onAppear {
                reloadHomeSettings()
                #if DEBUG
                if homeList == nil, !Self.didOpenDebugList, let list = Self.debugList {
                    Self.didOpenDebugList = true
                    homeList = list
                }
                #endif
            }
            .onChange(of: isShown) { _, shown in
                if shown { reloadHomeSettings() }
            }
            .sheet(item: $homeList, onDismiss: reloadHomeSettings) { list in
                MacHomeSettingsSheet(title: list == .languages ? "Home.Settings.Languages" : "Home.Settings.Shelves") {
                    switch list {
                    case .languages: HomeLanguagesSettingsView(state: MacHome.state)
                    case .shelves: HomeShelvesSettingsView(state: MacHome.state)
                    }
                } close: {
                    homeList = nil
                }
            }
    }

    /// The Home: which original languages its shelves keep, which shelves
    /// show, and whether the followed shows go to Cinemeta in one request —
    /// each with what it does written under it, as on iOS. The same stored
    /// values as on the other platforms (`HomeSettings`, `Library`) and the
    /// same lists as on iOS (`HomeSettingsViews`), each in a sheet: a
    /// change is stored at once and the Home is rebuilt from what it
    /// already has.
    @ViewBuilder
    private var homeSection: some View {
        Section {
            LabeledContent {
                HStack(spacing: 10) {
                    Group {
                        if let homeLanguages { Text(verbatim: homeLanguages) } else { Text("Home.Settings.AllLanguages.Value") }
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)
                    Button("Home.Settings.Edit") { homeList = .languages }
                        .accessibilityIdentifier("Settings.Home.Languages")
                }
            } label: {
                Text("Home.Settings.Languages")
            }
        } footer: {
            macSettingsFooter("Home.Settings.Languages.Footer")
        }
        Section {
            LabeledContent {
                HStack(spacing: 10) {
                    Text(verbatim: homeHiddenShelves)
                    Button("Home.Settings.Edit") { homeList = .shelves }
                        .accessibilityIdentifier("Settings.Home.Shelves")
                }
            } label: {
                Text("Home.Settings.HiddenShelves")
            }
        } footer: {
            macSettingsFooter("Home.Settings.Shelves.Footer")
        }
        Section {
            Toggle("Home.Settings.BulkLookup", isOn: Binding(get: { sendsFollowedShows }, set: { on in
                sendsFollowedShows = on
                Library.shared.isBulkEpisodeLookupEnabled = on
            }))
            .accessibilityIdentifier("Settings.Home.BulkLookup")
        } footer: {
            macSettingsFooter("Home.Settings.BulkLookup.Footer")
        }
        // The theme of the title on its page (`ThemeSongManager`, the Apple
        // TV's setting): off by default.
        Section {
            Toggle(isOn: Binding(get: { themeSongs }, set: { on in
                themeSongs = on
                ThemeSongManager.isEnabled = on
                // Off: the theme playing now goes too.
                if !on { ThemeSongManager.shared.stopTheme() }
            })) {
                Text("Theme Songs")
                Text("Plays the soundtrack of the movie or the theme of the show on its page.")
            }
            .accessibilityIdentifier("Settings.ThemeSongs")
        } header: {
            Text("Detail Pages")
        }
        // The opening titles over the window at launch, which opens on the
        // Home (`LaunchIntroOverlay`).
        Section {
            Toggle(isOn: $launchIntro) {
                Text("Settings.LaunchIntro")
                Text("Settings.LaunchIntro.Footer.Mac")
            }
            .accessibilityIdentifier("Settings.LaunchIntro")
        } header: {
            Text("Settings.Startup")
        }
    }

    private func reloadHomeSettings() {
        let model = HomeSettingsModel(settings: HomeSettings())
        homeLanguages = model.languageSummary
        homeHiddenShelves = model.hiddenSummary
        sendsFollowedShows = Library.shared.isBulkEpisodeLookupEnabled
        themeSongs = ThemeSongManager.isEnabled
    }
}

extension View {
    /// A pane of the Settings window: a grouped form 480 pt wide, as tall
    /// as its rows (the window takes the size of the pane shown).
    func macSettingsPane() -> some View {
        formStyle(.grouped)
            .frame(width: 480)
            .fixedSize()
    }
}

/// One of the Home's lists (content languages, shelves) — or the Streaming
/// pane's services — in a sheet over the Settings window: its title, the
/// list, and OK (Return; Escape too when `closesOnEscape`).
struct MacHomeSettingsSheet<Content: View>: View {
    let title: LocalizedStringKey
    var closesOnEscape = false
    @ViewBuilder let content: () -> Content
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 4)
            content()
                .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("OK", action: close)
                    .keyboardShortcut(.defaultAction)
            }
            .background {
                if closesOnEscape {
                    // Escape: a list of buttons takes no keyboard focus, so
                    // no view would get the cancel command — a button does.
                    Button("Close", action: close)
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        // No taller than the shortest pane it opens on (Home: 399 pt, 88 of
        // them the window's bar): a 520 pt sheet hung below the Settings
        // window, since 5.3.0. The list scrolls; the OK bar stays.
        .frame(width: 420, height: 300)
    }
}

extension Notification.Name {
    static let macTraktDidAuthenticate = Notification.Name("popcornkit.trakt.didAuthenticate.mac")
}

private extension Bundle {
    var macShortVersion: String {
        let v = object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }
}
