// ProfileViews.swift — « Who's Watching? » and the profile editor, for the
// Apple TV, the iPhone and iPad, and the Mac; Settings' Profiles section on
// the iPhone and iPad, and the Mac's Profiles pane. The profiles themselves
// are PopcornKit's (`ProfileManager`); each app decides what a pick does
// (tvOS: SceneDelegate / ProfilesPresenter; iOS and macOS: `ProfileGate`,
// Settings, the Mac's Switch Profile… command).
//
// The look is the app's dark glass, quiet: circles of one calm tone each, a
// white ring that only ever means focus (Apple TV) or the pointer (iPad,
// Mac), a check for the profile in use, the system's glass buttons.

import SwiftUI
import PopcornKit
#if os(macOS)
import AppKit
#endif

func profilesLocalized(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: nil, table: nil)
}

#if DEBUG
/// `-PTDebugProfilesScreen <name>` (screenshots, DEBUG builds only): a
/// profile screen that needs a press, shown once per run where it can be —
/// `manage` (the picker in Manage mode), `editor` (the second profile's
/// editor, else the first's), `new` (a new profile's editor), on the first
/// picker shown; `picker` (iPhone, iPad: Settings › Switch Profile's cover,
/// with `-PTDebugSettings YES`), `taste` (iPhone, iPad: Your Preferences
/// pushed), `languages` (iPhone, iPad: « Langues par type » pushed), `sheet` (Mac: Switch Profile…'s sheet), `paneEditor` (Mac:
/// the Profiles pane's editor of the second profile).
@MainActor
enum ProfilesDebugScreen {
    private static var taken = false

    /// The screen asked for, if it is one of `names` and not shown yet.
    static func take(_ names: Set<String>) -> String? {
        guard !taken, let name = UserDefaults.standard.string(forKey: "PTDebugProfilesScreen"),
              names.contains(name) else { return nil }
        taken = true
        return name
    }
}
#endif

// MARK: - Avatars

/// The avatars a profile can have: a symbol on a circle of one tone. A
/// profile stores the index (`Profile.avatar`): the symbols and their order
/// never change, an unknown index wraps around.
enum ProfileAvatar {
    struct Style {
        let symbol: String
        /// The circle's tone at its top; the bottom is the same hue, a
        /// fifth darker: light falling on it, not a second colour.
        let top: (red: Double, green: Double, blue: Double)

        /// Top, then bottom.
        var colors: [Color] {
            [Color(red: top.red, green: top.green, blue: top.blue),
             Color(red: top.red * 0.8, green: top.green * 0.8, blue: top.blue * 0.8)]
        }
    }

    // Calm tones of moderate saturation, each a hue of its own: a white
    // symbol reads on every one of them.
    static let all: [Style] = [
        Style(symbol: "popcorn.fill", top: (0.70, 0.39, 0.35)),         // clay
        Style(symbol: "star.fill", top: (0.39, 0.52, 0.70)),            // slate blue
        Style(symbol: "bolt.fill", top: (0.64, 0.52, 0.32)),            // ochre
        Style(symbol: "leaf.fill", top: (0.35, 0.58, 0.46)),            // sage
        Style(symbol: "moon.stars.fill", top: (0.48, 0.41, 0.68)),      // lavender
        Style(symbol: "heart.fill", top: (0.70, 0.41, 0.50)),           // rose
        Style(symbol: "gamecontroller.fill", top: (0.29, 0.53, 0.58)),  // teal
        Style(symbol: "pawprint.fill", top: (0.56, 0.50, 0.44)),        // taupe
        Style(symbol: "music.note", top: (0.62, 0.38, 0.54)),           // plum
        Style(symbol: "film.fill", top: (0.45, 0.47, 0.52)),            // graphite
        Style(symbol: "sparkles", top: (0.50, 0.55, 0.33)),             // olive
        Style(symbol: "flame.fill", top: (0.68, 0.45, 0.34)),           // burnt orange
    ]

    static func style(_ index: Int) -> Style {
        all[((index % all.count) + all.count) % all.count]
    }

    /// The avatar of a new profile: the first that no profile has yet.
    static func firstUnused(by profiles: [Profile]) -> Int {
        let used = Set(profiles.map { ((($0.avatar % all.count) + all.count) % all.count) })
        return all.indices.first { !used.contains($0) } ?? profiles.count % all.count
    }
}

/// A profile's avatar: its symbol on its circle, with the hairline the cast
/// photos have. Decoration only: the tile or the row says the name.
struct ProfileAvatarView: View {
    let avatar: Int
    var size: CGFloat
    /// false: the tone alone (Manage mode, where the pencil is the one
    /// symbol on the circle).
    var showsSymbol = true

    var body: some View {
        let style = ProfileAvatar.style(avatar)
        Circle()
            .fill(LinearGradient(colors: style.colors, startPoint: .top, endPoint: .bottom))
            .overlay { Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: max(1, size * 0.006)) }
            .overlay {
                if showsSymbol {
                    Image(systemName: style.symbol)
                        .font(.system(size: size * 0.40, weight: .medium))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// « Add Profile »: an outlined, quiet circle — never a bright tile beside
/// the profiles.
private struct ProfileAddAvatar: View {
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(Color.white.opacity(0.06))
            .overlay {
                #if os(tvOS)
                Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 3)
                #else
                Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5)
                #endif
            }
            .overlay {
                Image(systemName: "plus")
                    .font(.system(size: size * 0.34, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Manage mode: a pencil on a dark disc over the dimmed tone (its symbol
/// left out), so that only one symbol shows. No glass: it sits inside a
/// button that scales.
private struct ProfileEditMark: View {
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(Color.black.opacity(0.55))
            .overlay { Circle().strokeBorder(Color.white.opacity(0.25), lineWidth: 1) }
            .overlay {
                Image(systemName: "pencil")
                    .font(.system(size: size * 0.16, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size * 0.36, height: size * 0.36)
            .accessibilityHidden(true)
    }
}

/// The page behind the profile screens: the black of the app's pages, with a
/// faint light at the top for the glass to refract (`GlassSettingsBackdrop`).
private struct ProfilesBackdrop: View {
    /// 1100 on the Apple TV, 900 in a Mac window, 700 on an iPhone or iPad.
    let radius: CGFloat

    var body: some View {
        ZStack {
            Color.black
            RadialGradient(colors: [Color.white.opacity(0.10), .clear],
                           center: UnitPoint(x: 0.5, y: 0), startRadius: 0, endRadius: radius)
        }
    }
}

// MARK: - Focus and pointer

private struct ProfileTilePressedKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    /// The tile's button is pressed (handed to its label by ProfileTileStyle).
    var profileTilePressed: Bool {
        get { self[ProfileTilePressedKey.self] }
        set { self[ProfileTilePressedKey.self] = newValue }
    }
}

/// The profiles' buttons (tiles, the editor's avatars). The style itself
/// draws nothing: it hands its state to the label — the focus on the Apple
/// TV, the pointer elsewhere (`glassItemFocused`, as GlassCircleButtonStyle
/// does), and the press — and the label lights its circle only
/// (`ProfileCircleLift`): the name under it never moves. The whole label is
/// the hit area, the name included.
private struct ProfileTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        TileBody(configuration: configuration)
    }

    private struct TileBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var isFocused
        #if !os(tvOS)
        @State private var isHovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        #endif

        var body: some View {
            #if os(tvOS)
            configuration.label
                .environment(\.glassItemFocused, isFocused)
                .environment(\.profileTilePressed, configuration.isPressed)
                .contentShape(Rectangle())
            #else
            configuration.label
                // Full Keyboard Access's focus lights it as the pointer does.
                .environment(\.glassItemFocused, isHovered || isFocused)
                .environment(\.profileTilePressed, configuration.isPressed)
                .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.95 : 1))
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .contentShape(Rectangle())
                .onHover { isHovered = $0 }
            #endif
        }
    }
}

/// A circle that answers its button's focus or pointer (`ProfileTileStyle`)
/// as the app's posters do: on the Apple TV it lifts by a tenth, rings in
/// white over a thin dark edge (seen on a light avatar too) and casts a
/// shadow; under a pointer the same at desk scale. A check badge (`badge`:
/// its diameter) sits over the ring, at 45° on the circle's bottom-trailing
/// edge, and lifts with it. No motion under Reduce Motion.
private struct ProfileCircleLift: ViewModifier {
    let size: CGFloat
    var hoverScale: CGFloat = 1.04
    var badge: CGFloat?
    @Environment(\.glassItemFocused) private var lit
    @Environment(\.profileTilePressed) private var pressed
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if os(tvOS)
        content
            .overlay {
                ZStack {
                    Circle().strokeBorder(Color.black.opacity(0.6), lineWidth: 2)
                    Circle().inset(by: 2).strokeBorder(Color.white, lineWidth: 4)
                }
                .opacity(lit ? 1 : 0)
            }
            .overlay(alignment: .bottomTrailing) { checkBadge }
            .scaleEffect(pressed ? 1.04 : (lit ? 1.10 : 1))
            // One silhouette casts the shadow: the circle's, not the glyph's
            // and the badge's on the circle.
            .compositingGroup()
            .shadow(color: .black.opacity(lit ? 0.6 : 0), radius: 30, y: 16)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: lit)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: pressed)
        #else
        content
            .overlay {
                ZStack {
                    Circle().strokeBorder(Color.black.opacity(0.85), lineWidth: 2).padding(-2)
                    Circle().strokeBorder(Color.white.opacity(0.7), lineWidth: 2).padding(-4)
                }
                .opacity(lit ? 1 : 0)
                .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) { checkBadge }
            .opacity(pressed ? 0.85 : 1)
            .scaleEffect(reduceMotion ? 1 : (lit ? hoverScale : 1))
            .compositingGroup()
            .shadow(color: .black.opacity(lit ? 0.55 : 0), radius: lit ? 12 : 0, y: lit ? 6 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: lit)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: pressed)
        #endif
    }

    @ViewBuilder
    private var checkBadge: some View {
        if let badge {
            // The badge's centre on the circle at 45°: (1 − cos 45°) / 2 of
            // the size from the bottom and trailing edges. Padding, not an
            // offset, so that it mirrors in Arabic.
            let inset = size * 0.146 - badge / 2
            Image(systemName: "checkmark.circle.fill")
                .resizable()
                .symbolRenderingMode(.palette)
                .foregroundStyle(.black, .white)
                .frame(width: badge, height: badge)
                .background(Circle().fill(Color.black).padding(-3))
                .padding(.trailing, inset)
                .padding(.bottom, inset)
                .accessibilityHidden(true)
        }
    }
}

/// The sizes a tile has in one place (the picker on each platform, the Mac's
/// sheet): its circle, the gap to its name, the name's font and width.
private struct ProfileTileMetrics {
    var tile: CGFloat
    var gap: CGFloat
    var nameFont: Font
    /// Wider than the circle: the name may run into the gap between tiles,
    /// which are laid out by their circles.
    var nameWidth: CGFloat
    var nameLines = 1
}

/// A tile: the circle (lit by its button), then the name under it. On the
/// Apple TV the name goes from secondary to primary with the focus; it never
/// scales.
private struct ProfileTileLabel<Avatar: View>: View {
    let name: String
    let metrics: ProfileTileMetrics
    /// The check of the profile in use.
    var isCurrent = false
    @ViewBuilder let avatar: () -> Avatar
    @Environment(\.glassItemFocused) private var lit

    var body: some View {
        VStack(spacing: metrics.gap) {
            avatar()
                .frame(width: metrics.tile, height: metrics.tile)
                .modifier(ProfileCircleLift(size: metrics.tile, badge: isCurrent ? metrics.tile * 0.20 : nil))
            Text(verbatim: name)
                .font(metrics.nameFont)
                .foregroundStyle(nameColor)
                .lineLimit(metrics.nameLines)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
                .frame(width: metrics.nameWidth)
        }
        .frame(width: metrics.tile)
    }

    private var nameColor: Color {
        #if os(tvOS)
        return lit ? GlassPalette.primaryText : GlassPalette.secondaryText
        #else
        return .primary
        #endif
    }
}

// MARK: - Model

/// The profiles as the screens show them, kept current.
@MainActor
final class ProfilesModel: ObservableObject {
    @Published private(set) var profiles: [Profile]
    @Published private(set) var activeID: String
    /// The profile in use was deleted and the main one, which has a PIN,
    /// took its place: a profile must be picked (`activeNeedsPick`).
    @Published private(set) var needsPick: Bool
    let manager: ProfileManager
    private var observers: [NSObjectProtocol] = []

    init(manager: ProfileManager = .shared) {
        self.manager = manager
        profiles = manager.profiles
        activeID = manager.activeID
        needsPick = manager.activeNeedsPick
        for name in [Notification.Name.profilesDidChange, .activeProfileDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: manager, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            })
        }
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func reload() {
        profiles = manager.profiles
        activeID = manager.activeID
        needsPick = manager.activeNeedsPick
    }

    /// The editor of `profile` (a new one: nil). `parentCleared`: a
    /// parent's PIN was typed to reach it, or a parent is in use.
    func draft(for profile: Profile?, parentCleared: Bool) -> ProfileDraft {
        var draft = profile.map(ProfileDraft.editing)
            ?? ProfileDraft(id: nil, name: "", avatar: ProfileAvatar.firstUnused(by: profiles))
        draft.parentCleared = parentCleared
        return draft
    }

    /// After the PIN a request asked: the editor it was for, if any.
    /// `pin`: the PIN typed.
    func draft(after request: ProfilePINRequest, pin: String, unlockedByParent: Bool) -> ProfileDraft? {
        let cleared = request.asksParent || unlockedByParent || manager.checkParentPIN(pin)
        guard let id = request.profile?.id else { return draft(for: nil, parentCleared: cleared) }
        return profiles.first { $0.id == id }.map { draft(for: $0, parentCleared: cleared) }
    }

    var canAdd: Bool { profiles.count < ProfileManager.maxProfiles }

    var active: Profile? { profiles.first { $0.id == activeID } }

    /// nil when saved; else the text to show.
    func save(_ draft: ProfileDraft) -> String? {
        do {
            let id: String
            if let existing = draft.id {
                try manager.update(existing, name: draft.name, avatar: draft.avatar,
                                   isKid: draft.isKid, maxRating: draft.maxRating)
                id = existing
            } else {
                id = try manager.create(name: draft.name, avatar: draft.avatar,
                                        isKid: draft.isKid, maxRating: draft.maxRating).id
            }
            switch draft.pin {
            case .keep: break
            case .set(let pin): try manager.setPIN(pin, for: id)
            case .remove: try manager.setPIN(nil, for: id)
            }
            reload()
            return nil
        } catch let error as ProfileManager.ProfileError {
            reload()
            return ProfilesModel.message(error)
        } catch {
            return error.localizedDescription
        }
    }

    func delete(_ id: String) {
        try? manager.delete(id)
        reload()
    }

    static func message(_ error: ProfileManager.ProfileError) -> String {
        switch error {
        case .emptyName: return profilesLocalized("Profiles.Error.EmptyName")
        case .duplicateName: return profilesLocalized("Profiles.Error.DuplicateName")
        case .tooManyProfiles: return profilesLocalized("Profiles.Error.TooMany")
        case .cannotDeletePrimary: return profilesLocalized("Profiles.Primary.Note")
        // Deleted meanwhile (another window of the Mac): the editor closes
        // as soon as it sees it; this is for a save that came first.
        case .unknownProfile: return profilesLocalized("Profiles.Error.Gone")
        case .invalidPIN: return profilesLocalized("Profiles.Error.InvalidPIN")
        }
    }
}

/// What the editor changes: a new profile (`id` nil) or an existing one.
struct ProfileDraft: Identifiable, Equatable {
    /// What Save does to the profile's PIN.
    enum PINChange: Equatable {
        case keep
        case set(String)
        case remove
    }

    var id: String?
    var name: String
    var avatar: Int
    var isKid = false
    var maxRating = ContentRating.default
    var pin = PINChange.keep
    /// The profile had a PIN when the editor opened.
    var hadPIN = false
    /// A parent's PIN was typed to open the editor, or a parent is in use:
    /// a PIN can be given to a profile that has none
    /// (`ProfileManager.addPINGate`).
    var parentCleared = false
    var isPrimary: Bool { id == Profile.primaryID }

    var identity: String { id ?? "new" }

    /// The profile will have a PIN once saved.
    var hasPIN: Bool {
        switch pin {
        case .keep: return hadPIN
        case .set: return true
        case .remove: return false
        }
    }
}

extension ProfileDraft {
    static func editing(_ profile: Profile) -> ProfileDraft {
        ProfileDraft(id: profile.id, name: profile.name, avatar: profile.avatar,
                     isKid: profile.isKid, maxRating: profile.maxRating, hadPIN: profile.hasPIN)
    }
}

/// The highest rating of a kids profile, as the editor names it.
enum ProfileRatingText {
    static func name(_ rating: ContentRating) -> String {
        switch rating {
        case .allAges: return profilesLocalized("Profiles.MaxRating.G")
        case .pg: return profilesLocalized("Profiles.MaxRating.PG")
        case .pg13: return profilesLocalized("Profiles.MaxRating.PG13")
        }
    }

}

// MARK: - « Who's Watching? »

/// The profiles in a row, « Add Profile » last: a press picks one (`onPick`:
/// the host makes it the active profile), « Manage Profiles » turns a press
/// into editing it. Opened to change the profile in use (`onCancel` set),
/// that profile carries a check; at launch nothing is marked and there is no
/// way out but a pick. Its hosts give the way back: Menu on the Apple TV,
/// the glass ✕ of the iPhone's cover, Cancel in the Mac's sheet.
struct ProfilePickerView: View {
    /// `.page`: a screen of its own (every platform). `.sheet`: the Mac's
    /// Popcorn Time › Switch Profile…, a sheet over the window.
    enum Layout {
        case page
        case sheet
    }

    @StateObject private var model: ProfilesModel
    let layout: Layout
    /// The profile picked. The host makes it active (or does nothing when
    /// it already is).
    let onPick: (Profile) -> Void
    /// nil: no way out but picking (at launch).
    let onCancel: (() -> Void)?

    @State private var managing = false
    @State private var draft: ProfileDraft?
    /// A protected profile pressed: its PIN is asked first.
    @State private var pinRequest: ProfilePINRequest?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(tvOS)
    @FocusState private var focusedTile: String?
    #endif
    #if os(iOS)
    /// The tiles grow with the text size, up to a third more.
    @ScaledMetric(relativeTo: .title) private var typeScale: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    #endif

    init(manager: ProfileManager = .shared, layout: Layout = .page,
         onPick: @escaping (Profile) -> Void, onCancel: (() -> Void)? = nil) {
        _model = StateObject(wrappedValue: ProfilesModel(manager: manager))
        self.layout = layout
        self.onPick = onPick
        self.onCancel = onCancel
    }

    /// The profile in use carries a check when the picker is opened to
    /// change it — never on the launch question, nor once the profile in
    /// use was deleted for a main profile that has a PIN: no one picked
    /// that one (`ProfilesModel.needsPick`).
    private var marksCurrent: Bool { onCancel != nil && !model.needsPick }

    /// A way out without picking: not at launch, nor once a profile must be
    /// picked (`ProfilesModel.needsPick`).
    private var cancel: (() -> Void)? { model.needsPick ? nil : onCancel }

    private enum Item: Identifiable {
        case profile(Profile)
        case add

        var id: String {
            switch self {
            case .profile(let profile): return profile.id
            case .add: return "add"
            }
        }
    }

    private var items: [Item] {
        model.profiles.map(Item.profile) + (model.canAdd && !isLockedDown ? [.add] : [])
    }

    var body: some View {
        content
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: managing)
            #if DEBUG
            .task {
                try? await Task.sleep(for: .milliseconds(600))
                switch ProfilesDebugScreen.take(["manage", "editor", "new", "pin", "parentpin"]) {
                case "manage": managing = true
                // The PIN of the first protected profile; a parent's PIN.
                case "pin":
                    pinRequest = model.profiles.first(where: \.hasPIN)
                        .map { ProfilePINRequest(profile: $0, purpose: .open, asksParent: false) }
                case "parentpin": pinRequest = ProfilePINRequest(profile: nil, purpose: .add, asksParent: true)
                case "editor": draft = (model.profiles.dropFirst().first ?? model.profiles.first).map(ProfileDraft.editing)
                case "new": draft = ProfileDraft(id: nil, name: "", avatar: ProfileAvatar.firstUnused(by: model.profiles))
                default: break
                }
            }
            #endif
            #if os(tvOS)
            // At launch (nothing to go back to) Menu is the system's: it
            // leaves the app for the Home Screen, as on any first screen.
            // Elsewhere it leaves Manage mode first, then closes.
            // Once a profile must be picked (the one in use deleted),
            // Menu does nothing but leave Manage mode.
            .onExitCommand(perform: managing || onCancel != nil ? { exit() } : nil)
            .fullScreenCover(item: $draft) { editor($0) }
            .fullScreenCover(item: $pinRequest) { pinView($0) }
            #else
            .sheet(item: $draft) { editor($0) }
            .background { Color.clear.sheet(item: $pinRequest) { pinView($0) } }
            #endif
    }

    /// Opened from a kids profile (Settings, the menu): it cannot manage
    /// the profiles nor add one — it can only switch.
    private var isLockedDown: Bool {
        onCancel != nil && (model.active?.isKid ?? false)
    }

    private var title: some View {
        Text(profilesLocalized(managing ? "Profiles.Manage" : "Profiles.WhoIsWatching"))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("Profiles.Title")
    }

    // MARK: Layouts

    #if os(tvOS)
    /// 1920 × 1080: the title, 72 pt, the row of 220 pt circles 80 pt apart,
    /// 88 pt, Manage Profiles — the block centred.
    private var content: some View {
        ZStack {
            ProfilesBackdrop(radius: 1100).ignoresSafeArea()
            VStack(spacing: 0) {
                title
                    .font(.system(size: 60, weight: .bold))
                    .foregroundStyle(GlassPalette.primaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HStack(alignment: .top, spacing: 80) {
                    ForEach(items) { itemView($0) }
                }
                .focusSection()
                .padding(.top, 72)
                // Down from any tile reaches the button; Up from it goes
                // back to the tile it came from.
                HStack { manageButton.glassActionStyle() }
                    .frame(maxWidth: .infinity)
                    .focusSection()
                    .padding(.top, 88)
            }
            .padding(.horizontal, 90)
            // The editor's card floats over the backdrop alone: the big
            // circles and the title showed through its glass and past its
            // edges.
            .opacity(draft == nil ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: draft != nil)
        }
        // The profile in use first, at launch as from Settings.
        .defaultFocus($focusedTile, model.activeID)
    }
    #elseif os(macOS)
    @ViewBuilder
    private var content: some View {
        switch layout {
        case .page:
            // The launch question, in the window.
            ZStack {
                ProfilesBackdrop(radius: 900).ignoresSafeArea()
                VStack(spacing: 0) {
                    title
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(GlassPalette.primaryText)
                    HStack(alignment: .top, spacing: 36) {
                        ForEach(items) { itemView($0) }
                    }
                    .padding(.top, 40)
                    manageButton
                        .glassActionStyle()
                        .controlSize(.large)
                        // White as the names: the glass button's own grey
                        // read as disabled whenever the window was not key.
                        .foregroundStyle(GlassPalette.primaryText)
                        .padding(.top, 44)
                }
                .padding(40)
            }
            .modifier(MacPickerWindowChrome())
        case .sheet:
            VStack(spacing: 0) {
                VStack(spacing: 28) {
                    title
                        .font(.system(size: 26, weight: .bold))
                        .multilineTextAlignment(.center)
                    HStack(alignment: .top, spacing: 28) {
                        ForEach(items) { itemView($0) }
                    }
                }
                .padding(.top, 32)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
                Divider()
                HStack {
                    manageButton
                    Spacer()
                    if let cancel {
                        Button(profilesLocalized("Profiles.Cancel"), action: cancel)
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier("Profiles.Cancel")
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .frame(width: 680)
        }
    }
    #else
    /// Centred on the screen; it scrolls only when the text is very large.
    private var content: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 32) {
                    title
                        .font(.largeTitle.bold())
                        .foregroundStyle(GlassPalette.primaryText)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                    rows(width: proxy.size.width - 32)
                    manageButton
                        .glassActionStyle()
                        .controlSize(.large)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background { ProfilesBackdrop(radius: 700).ignoresSafeArea() }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// One row when every tile fits, else rows of three (or two), each
    /// centred: « Add Profile » alone on the last row stays in the middle.
    private func rows(width: CGFloat) -> some View {
        let all = items
        let spacing: CGFloat = isPhone ? 24 : 40
        let rows = ProfilePickerRows.rows(count: all.count, tile: metrics.tile, spacing: spacing, width: width)
        return VStack(spacing: isPhone ? 28 : 36) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(rows[row].map { all[$0] }) { itemView($0) }
                }
            }
        }
    }
    #endif

    private var metrics: ProfileTileMetrics {
        #if os(tvOS)
        return ProfileTileMetrics(tile: 220, gap: 32, nameFont: .system(size: 30, weight: .medium), nameWidth: 260)
        #elseif os(macOS)
        switch layout {
        case .page: return ProfileTileMetrics(tile: 120, gap: 12, nameFont: .system(size: 15, weight: .medium), nameWidth: 144)
        case .sheet: return ProfileTileMetrics(tile: 96, gap: 10, nameFont: .system(size: 13, weight: .medium), nameWidth: 112)
        }
        #else
        let tile = (isPhone ? 96 : 120) * min(max(typeScale, 1), 1.35)
        return ProfileTileMetrics(tile: tile, gap: isPhone ? 10 : 12,
                                  nameFont: (isPhone ? Font.subheadline : Font.body).weight(.medium),
                                  nameWidth: tile + (isPhone ? 16 : 24),
                                  nameLines: dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        #endif
    }

    // MARK: Tiles

    @ViewBuilder
    private func itemView(_ item: Item) -> some View {
        let metrics = self.metrics
        switch item {
        case .profile(let profile):
            let isCurrent = marksCurrent && profile.id == model.activeID
            SwiftUI.Button { press(profile) } label: {
                ProfileTileLabel(name: profile.name, metrics: metrics, isCurrent: isCurrent && !managing) {
                    ProfileAvatarView(avatar: profile.avatar, size: metrics.tile, showsSymbol: !managing)
                        .opacity(managing ? 0.4 : 1)
                        .overlay { if managing { ProfileEditMark(size: metrics.tile) } }
                        .overlay(alignment: .bottomTrailing) {
                            if profile.hasPIN { ProfileLockMark(size: metrics.tile) }
                        }
                }
            }
            .buttonStyle(ProfileTileStyle())
            #if os(tvOS)
            .focused($focusedTile, equals: profile.id)
            #endif
            .accessibilityLabel(Text(verbatim: managing
                                     ? String(format: profilesLocalized("Profiles.EditNamed"), profile.name)
                                     : profile.name))
            .accessibilityValue(Text(verbatim: [isCurrent ? profilesLocalized("Profiles.CurrentValue") : "",
                                                profile.hasPIN ? profilesLocalized("Profiles.PIN.LockedValue") : "",
                                                profile.isKid ? profilesLocalized("Profiles.Kid") : ""]
                .filter { !$0.isEmpty }.joined(separator: ", ")))
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            .accessibilityIdentifier("Profiles.Profile.\(profile.name)")
        case .add:
            SwiftUI.Button {
                // A parent's PIN first, once there is one: else a child
                // would make itself a profile for everyone.
                if model.manager.editGate(for: nil, unlockedByParent: unlockedByParent) == .parentPIN {
                    pinRequest = ProfilePINRequest(profile: nil, purpose: .add, asksParent: true)
                } else {
                    draft = model.draft(for: nil, parentCleared: unlockedByParent)
                }
            } label: {
                ProfileTileLabel(name: profilesLocalized("Profiles.Add"), metrics: metrics) {
                    ProfileAddAvatar(size: metrics.tile)
                }
            }
            .buttonStyle(ProfileTileStyle())
            .accessibilityLabel(Text(verbatim: profilesLocalized("Profiles.Add")))
            .accessibilityIdentifier("Profiles.Add")
        }
    }

    /// Manage Profiles, or Done in Manage mode: text only. Not offered to
    /// a kids profile (`isLockedDown`).
    private var manageButton: some View {
        SwiftUI.Button {
            managing.toggle()
        } label: {
            Text(profilesLocalized(managing ? "Profiles.Done" : "Profiles.Manage"))
                .lineLimit(1)
        }
        .disabled(isLockedDown)
        .opacity(isLockedDown ? 0 : 1)
        .accessibilityHidden(isLockedDown)
        #if os(iOS)
        // Neutral glass, white words: the app's red tint is kept for what
        // deletes. (Not on the Mac: its glass button fills its capsule with
        // the tint, a white pill brighter than the title.)
        .tint(.primary)
        #endif
        .accessibilityIdentifier("Profiles.Manage")
    }

    private func press(_ profile: Profile) {
        if managing {
            // Editing or deleting a protected profile: its PIN first; a
            // kids profile: a parent's, once there is one.
            switch model.manager.editGate(for: profile, unlockedByParent: unlockedByParent) {
            case .none: draft = model.draft(for: profile, parentCleared: unlockedByParent)
            case .ownPIN: pinRequest = ProfilePINRequest(profile: profile, purpose: .edit, asksParent: false)
            case .parentPIN: pinRequest = ProfilePINRequest(profile: profile, purpose: .edit, asksParent: true)
            }
        } else if profile.hasPIN && (!marksCurrent || profile.id != model.activeID) {
            // Opening it: its PIN first — not when the picker opened to
            // switch is closed on the profile already in use (it is asked
            // when no one picked that one: `marksCurrent`).
            pinRequest = ProfilePINRequest(profile: profile, purpose: .open, asksParent: false)
        } else {
            onPick(profile)
        }
    }

    /// Opened from inside the app (Settings) on a parent's profile, which
    /// was opened with its PIN: Manage asks no parent's PIN again.
    private var unlockedByParent: Bool {
        marksCurrent && model.manager.activeOpenedByParent
    }

    private func pinView(_ request: ProfilePINRequest) -> some View {
        ProfilePINView(request: request, manager: model.manager) { pin in
            pinRequest = nil
            guard let pin else { return }
            switch request.purpose {
            case .open: request.profile.map(onPick)
            case .edit, .add:
                let cleared = unlockedByParent
                // After the PIN's cover has gone: one presentation at a time.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    draft = model.draft(after: request, pin: pin, unlockedByParent: cleared)
                }
            }
        }
    }

    #if os(tvOS)
    private func exit() {
        if managing { managing = false } else { cancel?() }
    }
    #endif

    private func editor(_ draft: ProfileDraft) -> some View {
        ProfileEditorView(model: model, draft: draft) { self.draft = nil }
    }
}

// MARK: - PIN

/// A protected profile pressed in « Who's Watching? »: its PIN is asked
/// before it opens (`open`) or before its editor does (`edit`: editing,
/// deleting).
struct ProfilePINRequest: Identifiable {
    enum Purpose {
        case open
        case edit
        /// A new profile (`profile` nil).
        case add
    }

    let profile: Profile?
    let purpose: Purpose
    /// A parent's PIN (`ProfileManager.parentProfiles`), not the profile's.
    let asksParent: Bool
    var id: String { "\(profile?.id ?? "new")|\(asksParent)" }
}

extension ProfilePINView {
    /// The PIN a request asks: a parent's, else the profile's own.
    init(request: ProfilePINRequest, manager: ProfileManager, onDone: @escaping (String?) -> Void) {
        if !request.asksParent, let profile = request.profile {
            // Editing it: a parent's PIN opens it too — a forgotten PIN
            // can then be changed (`EditGate.ownPIN`).
            let check: (String) -> Bool = request.purpose == .edit
                ? { manager.checkOwnOrParentPIN($0, for: profile.id) }
                : { manager.checkPIN($0, for: profile.id) }
            self.init(mode: .verify(profile), check: check, acceptsParentPIN: request.purpose == .edit, onDone: onDone)
        } else {
            self.init(mode: .parent, check: { manager.checkParentPIN($0) }, onDone: onDone)
        }
    }
}

/// A padlock on a protected profile's circle.
private struct ProfileLockMark: View {
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(Color.black.opacity(0.7))
            .overlay { Circle().strokeBorder(Color.white.opacity(0.3), lineWidth: 1) }
            .overlay {
                Image(systemName: "lock.fill")
                    .font(.system(size: size * 0.12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size * 0.28, height: size * 0.28)
            .accessibilityHidden(true)
    }
}

/// Four digits on a keypad: a protected profile's PIN (`verify`), or a new
/// one typed twice (`choose`). The keypad is buttons, so the Apple TV's
/// remote moves over it and selects; the Mac also takes the keyboard's
/// digits and Delete. `onDone` gets the PIN, or nil (Cancel, Menu, Escape).
struct ProfilePINView: View {
    enum Mode {
        case verify(Profile)
        /// A parent's PIN: any of `ProfileManager.parentProfiles`.
        case parent
        case choose
    }

    let mode: Mode
    /// `verify`: whether the PIN typed is the profile's.
    var check: (String) -> Bool = { _ in true }
    /// `verify`: a parent's PIN opens it too (a profile's editor, so a
    /// forgotten PIN can be changed): its mistakes count as guesses at a
    /// parent's (`ProfilePINLockout`).
    var acceptsParentPIN = false
    let onDone: (String?) -> Void

    @State private var digits = ""
    /// `choose`: the first entry, waiting to be typed again.
    @State private var firstEntry: String?
    @State private var message: String?
    @State private var attempts = 0
    /// Seconds before a PIN may be typed again (`ProfilePINLockout`).
    @State private var lockedSeconds = 0
    #if os(tvOS)
    @FocusState private var focusedKey: Int?
    #endif

    private var title: String {
        switch mode {
        case .verify(let profile): return String(format: profilesLocalized("Profiles.PIN.Enter"), profile.name)
        case .parent: return profilesLocalized("Profiles.PIN.Parent")
        case .choose: return profilesLocalized(firstEntry == nil ? "Profiles.PIN.New" : "Profiles.PIN.Confirm")
        }
    }

    var body: some View {
        content
            #if os(tvOS)
            .onExitCommand { onDone(nil) }
            .defaultFocus($focusedKey, 5)
            #endif
            #if os(macOS)
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(phases: .down) { press in
                if let digit = Int(press.characters), press.characters.count == 1 {
                    type(digit)
                    return .handled
                }
                if press.key == .delete || press.key == .deleteForward {
                    deleteLast()
                    return .handled
                }
                return .ignored
            }
            #endif
    }

    private var content: some View {
        ZStack {
            ProfilesBackdrop(radius: metrics.backdrop).ignoresSafeArea()
            VStack(spacing: metrics.spacing) {
                if case .verify(let profile) = mode {
                    ProfileAvatarView(avatar: profile.avatar, size: metrics.avatar)
                } else {
                    Image(systemName: "lock.fill")
                        .font(.system(size: metrics.avatar * 0.4, weight: .medium))
                        .foregroundStyle(GlassPalette.primaryText)
                        .frame(height: metrics.avatar)
                        .accessibilityHidden(true)
                }
                Text(verbatim: title)
                    .font(.system(size: metrics.title, weight: .bold))
                    .foregroundStyle(GlassPalette.primaryText)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("Profiles.PIN.Title")
                dots
                Text(verbatim: lockedSeconds > 0
                     ? String(format: profilesLocalized("Profiles.PIN.Locked"), lockedSeconds)
                     : message ?? " ")
                    .font(.system(size: metrics.message, weight: .medium))
                    .foregroundStyle(GlassPalette.accent)
                    .accessibilityIdentifier("Profiles.PIN.Message")
                    .accessibilityHidden(message == nil && lockedSeconds == 0)
                // Not disabled while locked (Cancel stays usable): `type` ignores the digits.
                keypad
            }
            .padding(metrics.spacing)
        }
        .onAppear(perform: refreshLock)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            if lockedSeconds > 0 { refreshLock() }
        }
    }

    /// A PIN is checked (not chosen): the wrong ones count.
    private var isChecking: Bool {
        if case .choose = mode { return false }
        return true
    }

    /// The keypad whose mistakes a wrong PIN counts with, and the one a
    /// right PIN clears (`ProfilePINLockout`): never a parent's for a right
    /// PIN that may be the profile's own.
    private var lockTargets: (failure: String, success: String) {
        switch mode {
        case .verify(let profile):
            return (acceptsParentPIN ? ProfilePINLockout.parentTarget : profile.id, profile.id)
        case .parent, .choose:
            return (ProfilePINLockout.parentTarget, ProfilePINLockout.parentTarget)
        }
    }

    private func refreshLock() {
        guard isChecking else { return }
        lockedSeconds = Int(ProfilePINLockout.shared.remainingWait.rounded(.up))
    }

    private var dots: some View {
        HStack(spacing: metrics.dot) {
            ForEach(0..<ProfilePIN.length, id: \.self) { index in
                Circle()
                    .fill(index < digits.count ? GlassPalette.primaryText : Color.clear)
                    .overlay { Circle().strokeBorder(GlassPalette.primaryText, lineWidth: 2) }
                    .frame(width: metrics.dot, height: metrics.dot)
            }
        }
        .modifier(ProfilePINShake(attempts: CGFloat(attempts)))
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "\(digits.count) / \(ProfilePIN.length)"))
        .accessibilityIdentifier("Profiles.PIN.Dots")
    }

    private var keypad: some View {
        VStack(spacing: metrics.keyGap) {
            ForEach(0..<3) { row in
                HStack(spacing: metrics.keyGap) {
                    ForEach(1...3, id: \.self) { column in key(row * 3 + column) }
                }
            }
            HStack(spacing: metrics.keyGap) {
                SwiftUI.Button { onDone(nil) } label: {
                    Text(verbatim: profilesLocalized("Profiles.Cancel"))
                        .font(.system(size: metrics.keyFont * 0.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: metrics.key, height: metrics.keyHeight)
                }
                .modifier(ProfilePINKeyStyle())
                #if os(macOS)
                .keyboardShortcut(.cancelAction)
                #endif
                .accessibilityIdentifier("Profiles.PIN.Cancel")
                key(0)
                SwiftUI.Button(action: deleteLast) {
                    Image(systemName: "delete.left")
                        .font(.system(size: metrics.keyFont * 0.6, weight: .medium))
                        .frame(width: metrics.key, height: metrics.keyHeight)
                }
                .modifier(ProfilePINKeyStyle())
                .disabled(digits.isEmpty)
                .accessibilityLabel(Text(verbatim: profilesLocalized("Profiles.PIN.DeleteDigit")))
                .accessibilityIdentifier("Profiles.PIN.Delete")
            }
        }
    }

    private func key(_ digit: Int) -> some View {
        SwiftUI.Button { type(digit) } label: {
            Text(verbatim: "\(digit)")
                .font(.system(size: metrics.keyFont, weight: .medium))
                .monospacedDigit()
                .frame(width: metrics.key, height: metrics.keyHeight)
        }
        .modifier(ProfilePINKeyStyle())
        #if os(tvOS)
        .focused($focusedKey, equals: digit)
        #endif
        .accessibilityIdentifier("Profiles.PIN.Key.\(digit)")
    }

    private func type(_ digit: Int) {
        guard digits.count < ProfilePIN.length, !(isChecking && lockedSeconds > 0) else { return }
        digits.append(String(digit))
        message = nil
        guard digits.count == ProfilePIN.length else { return }
        let typed = digits
        // The fourth dot shows before the answer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { complete(typed) }
    }

    private func deleteLast() {
        guard !digits.isEmpty else { return }
        digits.removeLast()
    }

    private func complete(_ typed: String) {
        switch mode {
        case .verify, .parent:
            // Locked meanwhile (another keypad): the PIN is not even checked.
            refreshLock()
            guard lockedSeconds == 0 else { digits = ""; return }
            if check(typed) {
                ProfilePINLockout.shared.recordSuccess(at: lockTargets.success)
                return onDone(typed)
            }
            ProfilePINLockout.shared.recordFailure(at: lockTargets.failure)
            fail(profilesLocalized("Profiles.PIN.Wrong"))
            refreshLock()
        case .choose:
            if let first = firstEntry {
                if first == typed { return onDone(typed) }
                firstEntry = nil
                fail(profilesLocalized("Profiles.PIN.Mismatch"))
            } else {
                firstEntry = typed
                digits = ""
            }
        }
    }

    private func fail(_ text: String) {
        digits = ""
        message = text
        withAnimation(.default) { attempts += 1 }
        #if os(iOS)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        #endif
    }

    private struct Metrics {
        var backdrop: CGFloat, spacing: CGFloat, avatar: CGFloat, title: CGFloat, message: CGFloat
        var dot: CGFloat, key: CGFloat, keyHeight: CGFloat, keyGap: CGFloat, keyFont: CGFloat
    }

    private var metrics: Metrics {
        #if os(tvOS)
        return Metrics(backdrop: 1100, spacing: 26, avatar: 120, title: 46, message: 26,
                       dot: 28, key: 150, keyHeight: 84, keyGap: 22, keyFont: 40)
        #elseif os(macOS)
        return Metrics(backdrop: 600, spacing: 16, avatar: 64, title: 20, message: 13,
                       dot: 14, key: 64, keyHeight: 40, keyGap: 10, keyFont: 20)
        #else
        return Metrics(backdrop: 700, spacing: 18, avatar: 72, title: 22, message: 15,
                       dot: 16, key: 76, keyHeight: 76, keyGap: 18, keyFont: 30)
        #endif
    }
}

/// A key of the PIN pad: the system's focused platter on the Apple TV, a
/// round glass key on the iPhone and iPad, a bordered button on the Mac.
private struct ProfilePINKeyStyle: ViewModifier {
    func body(content: Content) -> some View {
        #if os(tvOS)
        content.buttonStyle(.bordered)
        #elseif os(macOS)
        content.buttonStyle(.bordered).controlSize(.large)
        #else
        content
            .buttonStyle(.plain)
            .foregroundStyle(GlassPalette.primaryText)
            .background(Circle().fill(Color.white.opacity(0.12)))
            .contentShape(Circle())
        #endif
    }
}

/// The dots shake sideways at a wrong PIN.
private struct ProfilePINShake: GeometryEffect {
    var attempts: CGFloat
    var animatableData: CGFloat {
        get { attempts }
        set { attempts = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 10 * sin(attempts * .pi * 6), y: 0))
    }
}

// MARK: - Editor

/// A profile's name and avatar; Delete for a profile other than the main
/// one. Apple TV: a glass card, as Settings' sheets; the picker steps back
/// while it is up (only its backdrop stays behind the glass).
/// iPhone and iPad: a system form sheet. Mac: a sheet with its buttons at
/// the bottom, as the Settings window's sheets.
struct ProfileEditorView: View {
    @ObservedObject var model: ProfilesModel
    let onClose: () -> Void

    @State private var draft: ProfileDraft
    /// As opened: a sheet with changes is not swiped away (iPhone).
    private let initial: ProfileDraft
    @State private var error: String?
    @State private var confirmDelete = false
    /// A new PIN being typed (`ProfilePINView`, `choose`).
    @State private var choosingPIN = false
    /// A parent's PIN asked before a profile without one is given one
    /// (`ProfileManager.addPINGate`).
    @State private var askingParent = false
    /// That parent's PIN was typed (or not needed: `ProfileDraft.parentCleared`).
    @State private var parentCleared: Bool
    #if os(tvOS)
    /// Change or remove the PIN (the Apple TV's PIN button).
    @State private var pinActions = false
    private enum Field: Hashable { case name, save }
    @FocusState private var focus: Field?
    @Environment(\.glassSettingsFallback) private var fallback
    #else
    @FocusState private var nameFocused: Bool
    #endif
    #if os(iOS)
    @Environment(\.layoutDirection) private var layoutDirection
    #endif
    #if os(macOS)
    /// The window the editor is on, its own sheet.
    @State private var hostWindow: NSWindow?
    /// Deleting the profile in use makes the main one active, which
    /// rebuilds every main window: not while one shows the player (or
    /// another sheet), as Use waits.
    @State private var deleteWaits = false
    #endif

    init(model: ProfilesModel, draft: ProfileDraft, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        _draft = State(initialValue: draft)
        _parentCleared = State(initialValue: draft.parentCleared)
        initial = draft
    }

    private var trimmedName: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isDirty: Bool { draft != initial }
    /// Delete is offered for a profile saved before, other than the main one.
    private var isDeletable: Bool { draft.id != nil && !draft.isPrimary }
    private var title: String { profilesLocalized(draft.id == nil ? "Profiles.New" : "Profiles.Edit") }

    var body: some View {
        content
            .onChange(of: draft.name) { _, name in
                if name.count > ProfileManager.maxNameLength { draft.name = String(name.prefix(ProfileManager.maxNameLength)) }
                error = nil
            }
            .onChange(of: draft.isKid) { _, _ in error = nil }
            #if os(tvOS)
            .fullScreenCover(isPresented: $choosingPIN) { pinChooser }
            .fullScreenCover(isPresented: $askingParent) { parentPIN }
            #else
            .sheet(isPresented: $choosingPIN) { pinChooser }
            .background { Color.clear.sheet(isPresented: $askingParent) { parentPIN } }
            #endif
            // Deleted meanwhile (the Mac's other window, Settings): there is
            // nothing left to edit.
            .onChange(of: model.profiles) { _, profiles in
                if let id = draft.id, !profiles.contains(where: { $0.id == id }) { onClose() }
            }
            // On a host of its own: the neutral tint reaches the alert only.
            .background {
                Color.clear
                    .alert(profilesLocalized("Profiles.Delete"), isPresented: $confirmDelete) {
                        SwiftUI.Button(profilesLocalized("Profiles.Delete"), role: .destructive) {
                            #if os(macOS)
                            // A player may have started while the alert was up.
                            refreshDeleteWaits()
                            guard !deleteWaits else { return NSSound.beep() }
                            #endif
                            if let id = draft.id { model.delete(id) }
                            onClose()
                        }
                        SwiftUI.Button(profilesLocalized("Profiles.Cancel"), role: .cancel) {}
                    } message: {
                        Text(verbatim: String(format: profilesLocalized("Profiles.Delete.Message"), draft.name))
                    }
                    #if os(iOS)
                    // Cancel neutral, Delete the system's red: not both red.
                    .tint(.primary)
                    #endif
            }
    }

    #if os(macOS)
    private func refreshDeleteWaits() {
        deleteWaits = draft.id == model.activeID && MacNavigator.isASheetUp(apartFrom: hostWindow)
    }
    #endif

    private func save() {
        guard !trimmedName.isEmpty else { return }
        if let message = model.save(draft) { error = message } else { onClose() }
    }

    /// A new PIN for the profile: a parent's PIN first when the profile
    /// had none and parents exist (`ProfileManager.addPINGate`).
    private func choosePIN() {
        if !draft.hadPIN && model.manager.addPINGate(parentCleared: parentCleared) == .parentPIN {
            askingParent = true
        } else {
            choosingPIN = true
        }
    }

    private var parentPIN: some View {
        ProfilePINView(mode: .parent, check: { model.manager.checkParentPIN($0) }) { pin in
            askingParent = false
            guard pin != nil else { return }
            parentCleared = true
            // After the PIN's cover has gone: one presentation at a time.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { choosingPIN = true }
        }
        #if os(macOS)
        .frame(width: 360, height: 520)
        #endif
    }

    /// A new PIN, typed twice: kept in the draft until Save.
    private var pinChooser: some View {
        ProfilePINView(mode: .choose) { pin in
            choosingPIN = false
            if let pin { draft.pin = .set(pin) }
        }
    }

    /// Without a TMDB key few titles have a rating: the footer says so.
    private var kidsFooterKey: String {
        HomeSettings().tmdbAPIKey == nil ? "Profiles.Kid.Footer.NoKey" : "Profiles.Kid.Footer"
    }

    private var ratingBinding: Binding<ContentRating> {
        Binding(get: { draft.maxRating }, set: { draft.maxRating = $0 })
    }

    #if !os(tvOS)
    /// Kids profile and its highest rating; then the PIN (iPhone, iPad, Mac).
    @ViewBuilder
    private var kidsAndPINSections: some View {
        Section {
            Toggle(isOn: $draft.isKid) {
                Text(verbatim: profilesLocalized("Profiles.Kid"))
            }
            .accessibilityIdentifier("Profiles.Editor.Kid")
            if draft.isKid {
                Picker(selection: ratingBinding) {
                    ForEach(ContentRating.allCases, id: \.self) { rating in
                        Text(verbatim: ProfileRatingText.name(rating)).tag(rating)
                    }
                } label: {
                    Text(verbatim: profilesLocalized("Profiles.MaxRating"))
                }
                .accessibilityIdentifier("Profiles.Editor.MaxRating")
            }
        } footer: {
            Text(verbatim: profilesLocalized(kidsFooterKey))
        }
        Section {
            if draft.hasPIN {
                Button(profilesLocalized("Profiles.PIN.Change"), action: choosePIN)
                    .accessibilityIdentifier("Profiles.Editor.PIN")
                Button(profilesLocalized("Profiles.PIN.Remove"), role: .destructive) { draft.pin = .remove }
                    .accessibilityIdentifier("Profiles.Editor.PIN.Remove")
            } else {
                Button(profilesLocalized("Profiles.PIN.Add"), action: choosePIN)
                    .accessibilityIdentifier("Profiles.Editor.PIN")
            }
        } header: {
            Text(verbatim: profilesLocalized("Profiles.PIN"))
        } footer: {
            Text(verbatim: profilesLocalized("Profiles.PIN.Footer"))
        }
    }
    #endif

    #if os(tvOS)
    /// A 1100 pt card: the title; the 200 pt preview beside the name and the
    /// avatars; Save and Cancel; Delete Profile on a row of its own, or the
    /// main profile's note. It fits the screen without scrolling.
    private var content: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: title)
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(.white)
                HStack(alignment: .top, spacing: 56) {
                    ProfileAvatarView(avatar: draft.avatar, size: 200)
                        .frame(width: 220)
                    VStack(alignment: .leading, spacing: 0) {
                        // The field's focus region spans the column: Up
                        // from any column of avatars reaches it.
                        HStack {
                            TextField(profilesLocalized("Profiles.Name"), text: $draft.name)
                                .textContentType(.name)
                                .autocorrectionDisabled()
                                .focused($focus, equals: .name)
                                .onSubmit { if !trimmedName.isEmpty { focus = .save } }
                                .accessibilityIdentifier("Profiles.Editor.Name")
                        }
                        .frame(maxWidth: .infinity)
                        .focusSection()
                        if let error {
                            errorLine(error)
                                .padding(.top, 14)
                        }
                        avatarGrid
                            .focusSection()
                            .padding(.top, 28)
                    }
                    .frame(width: 708)
                }
                .padding(.top, 36)
                kidsAndPINRow
                    .focusSection()
                    .padding(.top, 32)
                if draft.isKid {
                    Text(verbatim: profilesLocalized(kidsFooterKey))
                        .font(.system(size: 22))
                        .foregroundStyle(GlassSettingsPalette.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 14)
                }
                HStack(spacing: 24) {
                    SwiftUI.Button(profilesLocalized("Profiles.Save"), action: save)
                        .glassActionStyle(prominent: true)
                        .disabled(trimmedName.isEmpty)
                        .focused($focus, equals: .save)
                        .accessibilityIdentifier("Profiles.Editor.Save")
                    SwiftUI.Button(profilesLocalized("Profiles.Cancel"), action: onClose)
                        .glassActionStyle()
                        .accessibilityIdentifier("Profiles.Editor.Cancel")
                }
                .lineLimit(1)
                .focusSection()
                .padding(.top, 40)
                if isDeletable {
                    Rectangle()
                        .fill(Color.white.opacity(0.10))
                        .frame(height: 1)
                        .padding(.top, 24)
                    deleteRow
                        .focusSection()
                        .padding(.top, 10)
                } else if draft.isPrimary {
                    Text(verbatim: profilesLocalized("Profiles.Primary.Note"))
                        .font(.system(size: 24))
                        .foregroundStyle(GlassSettingsPalette.tertiaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 24)
                }
            }
            .padding(.top, 58)
            .padding(.horizontal, 58)
            .padding(.bottom, 40)
            .frame(width: 1100)
            .fixedSize(horizontal: false, vertical: true)
            .modifier(GlassSettingsCard(cornerRadius: 50, fallback: fallback))
        }
        .defaultFocus($focus, .name)
        // Menu: Cancel, nothing kept.
        .onExitCommand(perform: onClose)
        .presentationBackground(.clear)
    }

    /// Kids profile (on / off), its highest rating (each press the next
    /// one), the PIN (add; or change, remove): three buttons on a row, each
    /// saying its value.
    private var kidsAndPINRow: some View {
        HStack(spacing: 24) {
            SwiftUI.Button { draft.isKid.toggle() } label: {
                // The check says on or off: « Profil Enfant : Oui » did not
                // fit beside the other two in French.
                Label {
                    Text(verbatim: profilesLocalized("Profiles.Kid"))
                } icon: {
                    Image(systemName: draft.isKid ? "checkmark.circle.fill" : "circle")
                }
            }
            .glassActionStyle()
            .accessibilityValue(Text(verbatim: profilesLocalized(draft.isKid ? "Profiles.On" : "Profiles.Off")))
            .accessibilityIdentifier("Profiles.Editor.Kid")
            if draft.isKid {
                SwiftUI.Button {
                    let all = ContentRating.allCases
                    draft.maxRating = all[((all.firstIndex(of: draft.maxRating) ?? 0) + 1) % all.count]
                } label: {
                    Text(verbatim: ProfileRatingText.name(draft.maxRating))
                }
                .glassActionStyle()
                .accessibilityLabel(Text(verbatim: profilesLocalized("Profiles.MaxRating")))
                .accessibilityValue(Text(verbatim: ProfileRatingText.name(draft.maxRating)))
                .accessibilityIdentifier("Profiles.Editor.MaxRating")
            }
            SwiftUI.Button {
                if draft.hasPIN { pinActions = true } else { choosePIN() }
            } label: {
                Label {
                    Text(verbatim: String(format: profilesLocalized("Profiles.ValueFormat"), profilesLocalized("Profiles.PIN"),
                                         profilesLocalized(draft.hasPIN ? "Profiles.On" : "Profiles.Off")))
                } icon: {
                    Image(systemName: draft.hasPIN ? "lock.fill" : "lock.open")
                }
            }
            .glassActionStyle()
            .accessibilityIdentifier("Profiles.Editor.PIN")
            .confirmationDialog(profilesLocalized("Profiles.PIN"), isPresented: $pinActions) {
                SwiftUI.Button(profilesLocalized("Profiles.PIN.Change"), action: choosePIN)
                SwiftUI.Button(profilesLocalized("Profiles.PIN.Remove"), role: .destructive) { draft.pin = .remove }
                SwiftUI.Button(profilesLocalized("Profiles.Cancel"), role: .cancel) {}
            } message: {
                Text(verbatim: profilesLocalized("Profiles.PIN.Footer"))
            }
        }
        .lineLimit(1)
    }

    /// Two rows of six, each circle lit by the focus; the chosen one has the
    /// check (the white ring is the focus's).
    private var avatarGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(84), spacing: 28), count: 6), spacing: 28) {
            ForEach(ProfileAvatar.all.indices, id: \.self) { index in
                SwiftUI.Button { draft.avatar = index } label: {
                    ProfileAvatarView(avatar: index, size: 84)
                        .modifier(ProfileCircleLift(size: 84, badge: index == draft.avatar ? 25 : nil))
                }
                .buttonStyle(ProfileTileStyle())
                .accessibilityLabel(Text(verbatim: "\(profilesLocalized("Profiles.Avatar")) \(index + 1)"))
                .accessibilityAddTraits(index == draft.avatar ? .isSelected : [])
                .accessibilityIdentifier("Profiles.Editor.Avatar.\(index)")
            }
        }
        // Its own width (6 × 84 + 5 × 28): under the field's leading edge,
        // not centred in the column.
        .frame(width: 644)
    }

    /// Delete Profile, a row of the card: red words that stay red on the
    /// focused white platter (large text, readable), never red on red. The
    /// confirmation carries the destructive role.
    private var deleteRow: some View {
        SwiftUI.Button { confirmDelete = true } label: {
            Text(verbatim: profilesLocalized("Profiles.Delete"))
                .font(.system(size: 31, weight: .medium))
                .foregroundStyle(GlassPalette.accent)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 26)
                .padding(.vertical, 18)
        }
        .buttonStyle(GlassSettingsRowStyle(cornerRadius: 22))
        .accessibilityIdentifier("Profiles.Editor.Delete")
    }

    private func errorLine(_ text: String) -> some View {
        Label {
            Text(verbatim: text)
        } icon: {
            Image(systemName: "exclamationmark.circle.fill")
        }
        .font(.system(size: 24, weight: .medium))
        .foregroundStyle(GlassPalette.accent)
        .accessibilityIdentifier("Profiles.Editor.Error")
    }
    #elseif os(macOS)
    /// The Settings window's sheet build: the title, a grouped form, then
    /// Delete Profile… (leading), Cancel and Save.
    private var content: some View {
        VStack(spacing: 0) {
            Text(verbatim: title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 4)
            Form {
                Section {
                    ProfileAvatarView(avatar: draft.avatar, size: 72)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    // The label only: as in System Settings' forms, an empty
                    // field beside it (the same word as a prompt read twice).
                    TextField(text: $draft.name, prompt: nil) {
                        Text(verbatim: profilesLocalized("Profiles.Name"))
                    }
                    .autocorrectionDisabled()
                    .focused($nameFocused)
                    .onSubmit(save)
                    .accessibilityIdentifier("Profiles.Editor.Name")
                } footer: {
                    nameFooter
                }
                Section(profilesLocalized("Profiles.Avatar")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 12), count: 6), spacing: 12) {
                        avatarCells(size: 36)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                kidsAndPINSections
            }
            .formStyle(.grouped)
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                if isDeletable {
                    Button(profilesLocalized("Profiles.Delete") + "…", role: .destructive) { confirmDelete = true }
                        .disabled(deleteWaits)
                        .help(deleteWaits ? profilesLocalized("Profiles.Use.Busy") : "")
                        .accessibilityIdentifier("Profiles.Editor.Delete")
                }
                Spacer()
                Button(profilesLocalized("Profiles.Cancel"), action: onClose)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("Profiles.Editor.Cancel")
                Button(profilesLocalized("Profiles.Save"), action: save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(trimmedName.isEmpty)
                    .accessibilityIdentifier("Profiles.Editor.Save")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        // Narrower than the Settings window's panes (480 pt): over them the
        // sheet sits inset, as the Home's lists do.
        .frame(width: 420)
        .background(MacHostWindowReader { window in
            hostWindow = window
            refreshDeleteWaits()
            // An edit opens on the avatars, not on a selected name: AppKit
            // makes the field first responder on its own, as the sheet
            // becomes key (after this): undone once it has settled.
            if draft.id != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if window.firstResponder is NSText { window.makeFirstResponder(nil) }
                }
            }
        })
        .onAppear { if draft.id == nil { nameFocused = true } }
        // A sheet put on or taken off any window (the player's): looked
        // again once it has settled.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willBeginSheetNotification)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { refreshDeleteWaits() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEndSheetNotification)) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { refreshDeleteWaits() }
        }
    }
    #else
    /// A system form: the preview and the name, the avatars, Delete Profile;
    /// Cancel and Done in the bar.
    private var content: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(profilesLocalized("Profiles.Name"), text: $draft.name)
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .accessibilityIdentifier("Profiles.Editor.Name")
                        // On the form's leading edge in a right-to-left UI,
                        // whatever the name's script: the field's natural
                        // alignment put a Latin « Alex » on the left in
                        // Arabic. Its trailing edge in a left-to-right field
                        // is the right one.
                        .multilineTextAlignment(layoutDirection == .rightToLeft ? .trailing : .leading)
                        .environment(\.layoutDirection, layoutDirection == .rightToLeft ? .leftToRight : layoutDirection)
                } header: {
                    // The preview over the name's card, not a clear first
                    // row of it: the name is a whole rounded card.
                    ProfileAvatarView(avatar: draft.avatar, size: 88)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 12)
                        .textCase(nil)
                } footer: {
                    nameFooter
                }
                Section(profilesLocalized("Profiles.Avatar")) {
                    // Six columns on every width, 6 + 6: the adaptive grid
                    // put 8 + 4 on an iPad. 40 pt on an iPhone so that six
                    // fit a 375 pt screen's row with the ring's room.
                    let isPhone = UIDevice.current.userInterfaceIdiom == .phone
                    let cell: CGFloat = isPhone ? 40 : 48
                    let spacing: CGFloat = isPhone ? 10 : 14
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: spacing), count: 6), spacing: spacing) {
                        avatarCells(size: cell)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                kidsAndPINSections
                if isDeletable {
                    Section {
                        Button(profilesLocalized("Profiles.Delete"), role: .destructive) { confirmDelete = true }
                            .accessibilityIdentifier("Profiles.Editor.Delete")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(profilesLocalized("Profiles.Cancel"), action: onClose)
                        .accessibilityIdentifier("Profiles.Editor.Cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(profilesLocalized("Profiles.Done"), action: save)
                        .bold()
                        .disabled(trimmedName.isEmpty)
                        .accessibilityIdentifier("Profiles.Editor.Save")
                }
            }
        }
        // Full height on an iPhone; the iPad keeps its form sheet.
        .presentationDetents([.large])
        .interactiveDismissDisabled(isDirty)
        // A new profile starts with its name; an edit does not bring the
        // keyboard up over the avatars.
        .task {
            guard draft.id == nil else { return }
            try? await Task.sleep(for: .milliseconds(450))
            nameFocused = true
        }
    }
    #endif

    #if !os(tvOS)
    /// Under the name: the error, else the main profile's note.
    @ViewBuilder
    private var nameFooter: some View {
        if let error {
            Label {
                Text(verbatim: error)
            } icon: {
                Image(systemName: "exclamationmark.circle.fill")
            }
            .foregroundStyle(GlassPalette.accent)
            .accessibilityIdentifier("Profiles.Editor.Error")
        } else if draft.isPrimary {
            Text(verbatim: profilesLocalized("Profiles.Primary.Note"))
        }
    }

    /// The avatars: the chosen one ringed in white, just outside its circle
    /// (no focus ring on these platforms to mistake it for).
    private func avatarCells(size: CGFloat) -> some View {
        ForEach(ProfileAvatar.all.indices, id: \.self) { index in
            SwiftUI.Button { draft.avatar = index } label: {
                ProfileAvatarView(avatar: index, size: size)
                    .overlay {
                        if index == draft.avatar {
                            Circle().strokeBorder(Color.white, lineWidth: 2.5).padding(-5)
                        }
                    }
                    .modifier(ProfileCircleLift(size: size, hoverScale: 1.06))
            }
            .buttonStyle(ProfileTileStyle())
            .accessibilityLabel(Text(verbatim: "\(profilesLocalized("Profiles.Avatar")) \(index + 1)"))
            .accessibilityAddTraits(index == draft.avatar ? .isSelected : [])
            .accessibilityIdentifier("Profiles.Editor.Avatar.\(index)")
        }
    }
    #endif
}

// MARK: - iPhone, iPad and Mac: the gate

#if !os(tvOS)
/// The app's root behind « Who's Watching? »: the question at launch when
/// the device has more than one profile — in every window, until a pick in
/// one of them answers it (`ProfileLaunchQuestion`). The content is made
/// again for another profile (`.id`): every screen then reads the new
/// profile's library and preferences. Settings and the Mac's menu present
/// the picker themselves, over what is on screen.
struct ProfileGate<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @ObservedObject private var question = ProfileLaunchQuestion.shared
    @State private var activeID = ProfileManager.shared.activeID
    /// The profile in use made a kids profile, or no longer one: every
    /// screen is made again too (what it may show changed).
    @State private var restriction = ProfileManager.shared.active.restriction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if question.isAsking {
                ProfilePickerView(onPick: { profile in
                    ProfileManager.shared.activate(profile.id)
                    // The opening titles, when they waited for the pick:
                    // the picker fades into their black, then the content
                    // is made under them (`LaunchIntroOverlay`).
                    if let delay = LaunchIntroCoordinator.shared.titlesAfterPick(reduceMotion: reduceMotion) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { question.answer() }
                        return
                    }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { question.answer() }
                })
                .transition(.opacity)
                #if DEBUG
                // `-PTDebugProfilesPick <name>`: that profile answers the
                // question at once (screenshots of the content with several
                // profiles, DEBUG builds only).
                .onAppear {
                    guard let name = UserDefaults.standard.string(forKey: "PTDebugProfilesPick"),
                          let profile = ProfileManager.shared.profiles.first(where: { $0.name == name }) else { return }
                    ProfileManager.shared.activate(profile.id)
                    question.answer()
                }
                #endif
            } else {
                content()
                    .id("\(activeID)|\(restriction?.maxRating.rawValue ?? "all")")
                    .transition(.opacity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .activeProfileDidChange)) { _ in
            activeID = question.profileToShow(shown: activeID, active: ProfileManager.shared.activeID)
            if !question.isPickerUp { restriction = ProfileManager.shared.active.restriction }
            // The profile in use deleted (the Mac's Profiles pane) for a
            // main profile with a PIN: no one opened that one.
            if !question.isPickerUp && ProfileManager.shared.activeNeedsPick { question.ask() }
        }
        // A switch made under a picker, applied once it has closed.
        .onChange(of: question.isPickerUp) { _, isUp in
            if !isUp {
                activeID = ProfileManager.shared.activeID
                restriction = ProfileManager.shared.active.restriction
                if ProfileManager.shared.activeNeedsPick { question.ask() }
            }
        }
        // A link while the question is up has no screen to open in: held,
        // and opened by the content once a profile is picked
        // (`ProfileLaunchQuestion.takeHeldLink`). Trakt's redirect is not a
        // link to show: it stays the app's.
        .onOpenURL { url in
            if question.isAsking, DeepLink(url: url) != nil { question.hold(url) }
        }
        // The launch's Trakt sync, with the account of the profile watching
        // (never before « Who's Watching? » is answered), as on the Apple TV.
        .onChange(of: question.isAsking, initial: true) { _, asking in
            if !asking { TraktManager.shared.syncAtLaunch() }
        }
    }
}

/// Content made again when another profile becomes active (the Mac's
/// Settings window, beside the main one).
struct ProfileScoped<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var activeID = ProfileManager.shared.activeID

    var body: some View {
        content()
            .id(activeID)
            .onReceive(NotificationCenter.default.publisher(for: .activeProfileDidChange)) { _ in
                activeID = ProfileManager.shared.activeID
            }
    }
}
#endif

// MARK: - iPhone and iPad: Settings › Profiles

#if os(iOS)
/// Settings' Profiles section: Switch Profile (the profile in use as its
/// value; « Who's Watching? » over Settings) and Your Preferences (pushed).
/// Manage Profiles is the picker's own button.
struct ProfilesSettingsSection: View {
    @StateObject private var model = ProfilesModel()
    @State private var tasteGenres = ProfileTasteModel.summaryGenres()
    @State private var showsPicker = false
    /// Another profile picked: made active once the cover has gone. The
    /// app's content is then made again for it, which closes Settings.
    @State private var picked: String?
    #if DEBUG
    @State private var debugTaste = false
    /// `-PTDebugProfilesScreen languages`: « Langues par type » pushed.
    @State private var debugLanguages = false
    #endif

    var body: some View {
        Section {
            if let profile = model.active {
                switchRow(profile)
            }
            NavigationLink {
                ProfileTasteView()
            } label: {
                // Laid out as Switch Profile: the same 30 pt slot, so both
                // titles start on one edge, as the separator does; the
                // value on the title's line, cut rather than wrapped.
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                        .accessibilityHidden(true)
                    Text(verbatim: profilesLocalized("Profiles.Taste"))
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    // Both genres when they fit, else the strongest: never
                    // « Drama · Scie… » (an iPhone, a long translation).
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: tasteGenres.isEmpty ? profilesLocalized("Profiles.Taste.Nothing")
                                                           : tasteGenres.joined(separator: " · "))
                            .lineLimit(1)
                        Text(verbatim: tasteGenres.first ?? profilesLocalized("Profiles.Taste.Nothing"))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("Settings.ProfilePreferences")
            #if DEBUG
            .navigationDestination(isPresented: $debugTaste) { ProfileTasteView() }
            .task {
                try? await Task.sleep(for: .milliseconds(800))
                switch ProfilesDebugScreen.take(["picker", "taste", "languages"]) {
                case "picker": showsPicker = true
                case "taste": debugTaste = true
                case "languages": debugLanguages = true
                default: break
                }
            }
            #endif
            // Back from the page, after a reset, or learned meanwhile.
            .onAppear { tasteGenres = ProfileTasteModel.summaryGenres() }
            .onReceive(NotificationCenter.default.publisher(for: ProfileTaste.didChangeNotification).receive(on: RunLoop.main)) { _ in
                tasteGenres = ProfileTasteModel.summaryGenres()
            }
            // « Langues par type »: this profile's languages by content type
            // (LanguagesView.swift, iOS).
            NavigationLink {
                LanguagesByTypeSettingsView()
            } label: {
                LanguagesByTypeSettingsRow()
            }
            .accessibilityIdentifier("Settings.Row.contentLanguages")
            #if DEBUG
            .navigationDestination(isPresented: $debugLanguages) { LanguagesByTypeSettingsView() }
            #endif
        } header: {
            Text(verbatim: profilesLocalized("Profiles"))
        } footer: {
            Text(verbatim: profilesLocalized("Profiles.Footer"))
        }
    }

    private func switchRow(_ profile: Profile) -> some View {
        Button {
            showsPicker = true
        } label: {
            HStack(spacing: 12) {
                ProfileAvatarView(avatar: profile.avatar, size: 30)
                Text(verbatim: profilesLocalized("Profiles.Switch"))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(verbatim: profile.name)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Settings.SwitchProfile")
        // Over Settings: Cancel, the same profile or a change of name puts
        // the user back here, exactly as they left it.
        .fullScreenCover(isPresented: $showsPicker, onDismiss: switchToPicked) {
            NavigationStack {
                ProfilePickerView(onPick: { profile in
                    // The profile in use too: picked with its PIN, after
                    // the one in use was deleted (`activeNeedsPick`).
                    picked = profile.id
                    showsPicker = false
                }, onCancel: { showsPicker = false })
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        // No way out but a pick once one is needed.
                        if !model.needsPick {
                            Button(role: .close) { showsPicker = false }
                                .accessibilityIdentifier("Profiles.Cancel")
                        }
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
                .navigationBarTitleDisplayMode(.inline)
            }
            .onAppear { ProfileLaunchQuestion.shared.pickerOpened() }
        }
    }

    private func switchToPicked() {
        // Last: a switch made in the cover (the profile in use deleted)
        // and the pick are applied once it has gone (`ProfileGate`).
        defer { ProfileLaunchQuestion.shared.pickerClosed() }
        guard let id = picked else { return }
        picked = nil
        ProfileManager.shared.activate(id)
    }
}
#endif

// MARK: - Mac: Settings › Profiles, Popcorn Time › Switch Profile…

#if os(macOS)
/// The Settings window's Profiles pane: every profile on a row — Use makes
/// it the profile in use, ⓘ edits it — then what the one in use has
/// learned (`ProfileTasteSections`). It switches without the picker, so
/// nothing opens behind the Settings window.
struct MacProfilesSettingsPane: View {
    @StateObject private var model = ProfilesModel()
    /// The main window may still ask « Who's Watching? »: Use answers it.
    @ObservedObject private var question = ProfileLaunchQuestion.shared
    @State private var editing: ProfileDraft?
    /// A protected profile's Use or ⓘ: its PIN first.
    @State private var pinRequest: ProfilePINRequest?
    /// A main window shows the player (or another sheet: the quality
    /// picker, the release notes): a switch would close it, so Use waits.
    @State private var isASheetUp = MacNavigator.isASheetUp

    var body: some View {
        Form {
            Section {
                ForEach(model.profiles) { profile in
                    row(profile)
                }
                // A kids profile only switches (as in « Who's Watching? »).
                if model.canAdd && !(model.active?.isKid ?? false) {
                    Button {
                        if model.manager.editGate(for: nil, unlockedByParent: unlockedByParent) == .parentPIN {
                            pinRequest = ProfilePINRequest(profile: nil, purpose: .add, asksParent: true)
                        } else {
                            editing = model.draft(for: nil, parentCleared: unlockedByParent)
                        }
                    } label: {
                        Label(profilesLocalized("Profiles.Add") + "…", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    // The link look of System Settings' actions: a plain
                    // label read as one more profile's name.
                    .foregroundStyle(.tint)
                    .accessibilityIdentifier("Profiles.Add")
                }
            } header: {
                Text(verbatim: profilesLocalized("Profiles"))
            } footer: {
                Text(verbatim: model.canAdd
                     ? profilesLocalized("Profiles.Footer")
                     : profilesLocalized("Profiles.Footer") + " " + profilesLocalized("Profiles.Error.TooMany"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ProfileTasteSections()
        }
        .macSettingsPane()
        .sheet(item: $editing) { draft in
            ProfileEditorView(model: model, draft: draft) { editing = nil }
        }
        .background {
            Color.clear.sheet(item: $pinRequest) { request in
                ProfilePINView(request: request, manager: model.manager) { pin in
                    pinRequest = nil
                    guard let pin else { return }
                    switch request.purpose {
                    case .open: request.profile.map(use)
                    case .edit, .add:
                        let cleared = unlockedByParent
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            editing = model.draft(after: request, pin: pin, unlockedByParent: cleared)
                        }
                    }
                }
                .frame(width: 360, height: 520)
            }
        }
        // The editor's own sheet counted as one: Use is free again once it
        // has gone.
        .onChange(of: editing) { _, editing in
            guard editing == nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { isASheetUp = MacNavigator.isASheetUp }
        }
        .onAppear {
            isASheetUp = MacNavigator.isASheetUp
            #if DEBUG
            if ProfilesDebugScreen.take(["paneEditor"]) != nil {
                editing = (model.profiles.dropFirst().first ?? model.profiles.first).map(ProfileDraft.editing)
            }
            #endif
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            isASheetUp = MacNavigator.isASheetUp
        }
    }

    private func row(_ profile: Profile) -> some View {
        let isCurrent = profile.id == model.activeID
        let firstOther = model.profiles.first { $0.id != model.activeID }?.id
        return HStack(spacing: 10) {
            HStack(spacing: 10) {
                ProfileAvatarView(avatar: profile.avatar, size: 24)
                Text(verbatim: profile.name)
                    .lineLimit(1)
                if isCurrent {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: profile.name))
            .accessibilityValue(Text(verbatim: isCurrent ? profilesLocalized("Profiles.CurrentValue") : ""))
            Spacer(minLength: 8)
            if !isCurrent {
                Button(profilesLocalized("Profiles.Use")) {
                    if profile.hasPIN {
                        pinRequest = ProfilePINRequest(profile: profile, purpose: .open, asksParent: false)
                    } else {
                        use(profile)
                    }
                }
                .controlSize(.small)
                .disabled(isASheetUp)
                .help(isASheetUp ? profilesLocalized("Profiles.Use.Busy") : "")
                .accessibilityIdentifier(profile.id == firstOther ? "Settings.SwitchProfile" : "Settings.UseProfile.\(profile.name)")
            }
            if !(model.active?.isKid ?? false) {
            Button {
                switch model.manager.editGate(for: profile, unlockedByParent: unlockedByParent) {
                case .none: editing = model.draft(for: profile, parentCleared: unlockedByParent)
                case .ownPIN: pinRequest = ProfilePINRequest(profile: profile, purpose: .edit, asksParent: false)
                case .parentPIN: pinRequest = ProfilePINRequest(profile: profile, purpose: .edit, asksParent: true)
                }
            } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .help(profilesLocalized("Profiles.Edit"))
            .accessibilityLabel(Text(verbatim: String(format: profilesLocalized("Profiles.EditNamed"), profile.name)))
            .accessibilityIdentifier("Settings.EditProfile.\(profile.name)")
            }
        }
    }

    /// A parent's profile in use, the launch's question answered with its
    /// PIN: a kids profile's ⓘ and Add ask no parent's PIN again.
    private var unlockedByParent: Bool {
        !question.isAsking && model.manager.activeOpenedByParent
    }

    private func use(_ profile: Profile) {
        guard !MacNavigator.isASheetUp else {
            isASheetUp = true
            NSSound.beep()
            return
        }
        ProfileManager.shared.activate(profile.id)
        // The windows then show the profile picked, not the
        // question behind which it changed.
        if question.isAsking { question.answer() }
    }
}

/// Popcorn Time › Switch Profile… (⇧⌘P): « Who's Watching? » as a sheet on
/// the window in front; the other profile is made active once the sheet has
/// gone (`MacRootView`).
struct MacProfilePickerSheet: View {
    /// The profile picked (nil: Cancel, Escape).
    let close: (String?) -> Void

    var body: some View {
        ProfilePickerView(layout: .sheet, onPick: { close($0.id) }, onCancel: { close(nil) })
            .background(MacSheetToFront())
    }
}

/// The launch question's window as the Home's: no title, no toolbar
/// strip, the backdrop under the traffic lights — the window does not change
/// its chrome when the Home replaces the question.
private struct MacPickerWindowChrome: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .toolbar(removing: .title)
        } else {
            content
                .toolbarBackground(.hidden, for: .windowToolbar)
                .navigationTitle("")
        }
    }
}

/// Tells its view the window it is in (a sheet's own window).
private struct MacHostWindowReader: NSViewRepresentable {
    let found: (NSWindow) -> Void

    func makeNSView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.found = found
        return view
    }

    func updateNSView(_ view: ReaderView, context: Context) {}

    final class ReaderView: NSView {
        var found: ((NSWindow) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            DispatchQueue.main.async { [found] in found?(window) }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Brings the window a sheet is put on in front, with the app: the menu
/// command may come while the Settings window is the key one.
private struct MacSheetToFront: NSViewRepresentable {
    func makeNSView(context: Context) -> FrontView { FrontView() }
    func updateNSView(_ view: FrontView, context: Context) {}

    final class FrontView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            NSApp.activate()
            (window.sheetParent ?? window).makeKeyAndOrderFront(nil)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
#endif
