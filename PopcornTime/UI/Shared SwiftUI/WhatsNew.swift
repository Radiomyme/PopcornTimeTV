import Foundation

// "What's new in this version": the release notes and the once-per-version
// rule shared by the tvOS, iOS and macOS apps. Foundation only (no SwiftUI, no
// PopcornKit) so the rule can be unit-tested on its own; the screen itself is
// `WhatsNewView`.
//
// The text is bilingual in code rather than in Localizable.strings: the
// notes are only written in English and French, and the screen must read the
// same on all three apps. French is used when the app runs in French (see
// `WhatsNewGate.prefersFrench`).

/// Platforms an item is announced on.
enum WhatsNewPlatform: Hashable {
    case tvOS, iOS, macOS

    /// The platform this binary was built for.
    static var current: WhatsNewPlatform {
        #if os(tvOS)
        return .tvOS
        #elseif os(macOS)
        return .macOS
        #else
        return .iOS
        #endif
    }
}

/// One line of the release notes: an SF Symbol, a title and one sentence.
struct WhatsNewItem: Identifiable {
    let id: String
    let symbol: String
    let titleFR: String
    let bodyFR: String
    let titleEN: String
    let bodyEN: String
    let platforms: Set<WhatsNewPlatform>

    func title(french: Bool) -> String { french ? titleFR : titleEN }
    func body(french: Bool) -> String { french ? bodyFR : bodyEN }
}

/// The notes of one release. `version` is the marketing version they describe;
/// it is also the value remembered once the screen has been seen.
struct WhatsNewRelease {
    let version: String
    let items: [WhatsNewItem]

    /// "5.1.0" -> "5.1", "5.1.2" -> "5.1.2": the version as shown in the title.
    var shortVersion: String {
        var parts = version.split(separator: ".").map(String.init)
        while parts.count > 2, parts.last == "0" { parts.removeLast() }
        return parts.joined(separator: ".")
    }

    func items(for platform: WhatsNewPlatform) -> [WhatsNewItem] {
        items.filter { $0.platforms.contains(platform) }
    }

    /// The latest release's notes: the version the app is numbered with
    /// (keep CHANGELOG.md's section of that version in step).
    static let latest = v5_7_4

    /// Every release's notes, newest first.
    static let all = [v5_7_4, v5_7_3, v5_7_2, v5_7_1, v5_7_0, v5_6_4, v5_6_3, v5_6_2, v5_6_1, v5_6_0, v5_5_1, v5_5_0, v5_4_1, v5_4_0, v5_3_0, v5_2_0, v5_1_0]

    /// The notes shown at launch and from Settings: the newest release
    /// with something for this platform. A release without items for a
    /// platform (5.6.3 and 5.6.4: the Mac only; 5.7.0: not the Apple TV) then
    /// shows nothing new there, instead of an empty screen.
    static var current: WhatsNewRelease { newest(for: .current) }

    /// The newest release with at least one item for `platform`.
    static func newest(for platform: WhatsNewPlatform) -> WhatsNewRelease {
        all.first { !$0.items(for: platform).isEmpty } ?? latest
    }

    /// What is new since 5.7.3 (CHANGELOG.md's "5.7.4"): every platform (the
    /// icons and the opening are the same on the Apple TV, the iPhone, the
    /// iPad and the Mac).
    static let v5_7_4 = WhatsNewRelease(version: "5.7.4", items: [
        WhatsNewItem(id: "new-logo", symbol: "sparkles",
                     titleFR: "Un nouveau logo",
                     bodyFR: "La mascotte a de nouveaux yeux et vous fait un clin d'œil au démarrage.",
                     titleEN: "A new logo",
                     bodyEN: "The mascot has new eyes and winks at you when the app opens.",
                     platforms: [.tvOS, .iOS, .macOS]),
    ])

    /// What is new since 5.7.2 (CHANGELOG.md's "5.7.3"): the covers on every
    /// platform; the sidebar and the player's buttons on the Mac only (the iPad's
    /// sidebar and the iOS player work differently and never had these faults).
    static let v5_7_3 = WhatsNewRelease(version: "5.7.3", items: [
        WhatsNewItem(id: "yts-covers", symbol: "photo",
                     titleFR: "Les affiches reviennent",
                     bodyFR: "Les affiches des films récents s'affichent à nouveau.",
                     titleEN: "Posters are back",
                     bodyEN: "Recent films show their posters again.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "mac-sidebar-stays", symbol: "sidebar.left",
                     titleFR: "La barre latérale reste",
                     bodyFR: "Elle ne disparaît plus dans Ma liste, Recherche ou les pages d'acteur.",
                     titleEN: "The sidebar stays",
                     bodyEN: "It no longer disappears in Watchlist, Search or person pages.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "mac-player-full-screen", symbol: "arrow.up.left.and.arrow.down.right",
                     titleFR: "Plein écran en un clic",
                     bodyFR: "Un bouton dans le lecteur, et ses boutons se cachent quand la souris s'arrête.",
                     titleEN: "Full screen in one click",
                     bodyEN: "A button in the player, and its buttons hide when the pointer rests.",
                     platforms: [.macOS]),
    ])

    /// What is new since 5.7.1 (CHANGELOG.md's "5.7.2"): every platform (the
    /// jump wait and the hand-over to the other player are the same on the
    /// Apple TV, the iPhone, the iPad and the Mac).
    static let v5_7_2 = WhatsNewRelease(version: "5.7.2", items: [
        WhatsNewItem(id: "far-jumps-native", symbol: "forward",
                     titleFR: "Les sauts lointains marchent",
                     bodyFR: "Loin en avant ou en arrière, la lecture reprend à l'endroit choisi.",
                     titleEN: "Far jumps work",
                     bodyEN: "Far forward or far back, playback picks up where you chose.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "language-kept", symbol: "character.bubble",
                     titleFR: "Votre langue reste",
                     bodyFR: "L'audio et les sous-titres choisis sont gardés si la lecture change de lecteur.",
                     titleEN: "Your language stays",
                     bodyEN: "The audio and subtitles you chose are kept if playback switches players.",
                     platforms: [.tvOS, .iOS, .macOS]),
    ])

    /// What is new since 5.7.0 (CHANGELOG.md's "5.7.1"): every platform (the
    /// conversion that jumps is the same on the Apple TV, the iPhone, the iPad
    /// and the Mac).
    static let v5_7_1 = WhatsNewRelease(version: "5.7.1", items: [
        WhatsNewItem(id: "far-seek-boundary", symbol: "forward",
                     titleFR: "Des sauts plus sûrs",
                     bodyFR: "Un saut lointain reprend l'image à l'endroit choisi, même pile à la fin d'un passage.",
                     titleEN: "Safer far jumps",
                     bodyEN: "A far jump picks the picture up where you chose, even right at the end of a stretch.",
                     platforms: [.tvOS, .iOS, .macOS]),
    ])

    /// What is new since 5.6.4 (CHANGELOG.md's "5.7.0"): the Mac, the iPhone
    /// and the iPad; nothing the Apple TV would see.
    static let v5_7_0 = WhatsNewRelease(version: "5.7.0", items: [
        WhatsNewItem(id: "downloads", symbol: "arrow.down.circle",
                     titleFR: "Téléchargements",
                     bodyFR: "Gardez un film ou un épisode pour le regarder hors connexion.",
                     titleEN: "Downloads",
                     bodyEN: "Keep a film or an episode to watch offline.",
                     platforms: [.iOS, .macOS]),
        WhatsNewItem(id: "mac-screen-on", symbol: "display",
                     titleFR: "L'écran reste allumé",
                     bodyFR: "Pendant un film, le Mac ne se met plus en veille.",
                     titleEN: "The screen stays on",
                     bodyEN: "During a film, the Mac no longer goes to sleep.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "mac-full-screen", symbol: "arrow.up.left.and.arrow.down.right",
                     titleFR: "Un vrai plein écran",
                     bodyFR: "Épisode suivant, Passer l'intro et les sous-titres restent visibles en plein écran.",
                     titleEN: "A true full screen",
                     bodyEN: "Next Episode, Skip Intro and subtitles stay visible in full screen.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "mac-media-keys", symbol: "playpause",
                     titleFR: "Touches média",
                     bodyFR: "Le clavier, les AirPods et le Centre de contrôle pilotent le film.",
                     titleEN: "Media keys",
                     bodyEN: "The keyboard, AirPods and Control Center control the film.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "theme-songs", symbol: "music.note",
                     titleFR: "Génériques",
                     bodyFR: "La musique du film ou de la série joue sur sa page.",
                     titleEN: "Theme songs",
                     bodyEN: "The film's or show's music plays on its page.",
                     platforms: [.iOS, .macOS]),
        WhatsNewItem(id: "mac-trailers", symbol: "film",
                     titleFR: "Bandes-annonces dans l'app",
                     bodyFR: "Elles se lisent ici, sans ouvrir le navigateur.",
                     titleEN: "Trailers in the app",
                     bodyEN: "They play right here, without opening the browser.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "mac-sharper", symbol: "photo",
                     titleFR: "Plus net, plus fluide",
                     bodyFR: "Des images nettes sur écran Retina et des grilles chargées en avance.",
                     titleEN: "Sharper and smoother",
                     bodyEN: "Sharp artwork on Retina screens and grids loaded ahead.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "clear-cache", symbol: "trash",
                     titleFR: "Vider le cache",
                     bodyFR: "Dans les Réglages, libérez la place prise par l'app.",
                     titleEN: "Clear Cache",
                     bodyEN: "In Settings, free the space the app takes.",
                     platforms: [.iOS, .macOS]),
    ])

    /// What is new since 5.6.3 (CHANGELOG.md's "5.6.4"): the Mac only.
    static let v5_6_4 = WhatsNewRelease(version: "5.6.4", items: [
        WhatsNewItem(id: "mac-far-seek", symbol: "forward",
                     titleFR: "Avance rapide plus sûre",
                     bodyFR: "Un saut lointain affiche l'écran d'attente, même en plein écran, puis reprend l'image directement.",
                     titleEN: "Smoother far seeks",
                     bodyEN: "A far jump shows the waiting screen, in full screen too, then picks the picture right up.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "mac-trackpad", symbol: "hand.draw",
                     titleFR: "Défilement au trackpad",
                     bodyFR: "Un grand geste fait glisser l'Accueil d'un trait, sans à-coup.",
                     titleEN: "Trackpad scrolling",
                     bodyEN: "A big swipe glides down the Home in one go, without a hitch.",
                     platforms: [.macOS]),
    ])

    /// What is new since 5.6.2 (CHANGELOG.md's "5.6.3"): the Mac only.
    static let v5_6_3 = WhatsNewRelease(version: "5.6.3", items: [
        WhatsNewItem(id: "mac-speed", symbol: "hare",
                     titleFR: "Un Mac plus fluide",
                     bodyFR: "Les sections s'ouvrent deux fois plus vite et l'Accueil défile sans à-coups.",
                     titleEN: "A smoother Mac app",
                     bodyEN: "Sections open twice as fast and the Home scrolls without stutter.",
                     platforms: [.macOS]),
    ])

    /// What is new since 5.6.1 (CHANGELOG.md's "5.6.2").
    static let v5_6_2 = WhatsNewRelease(version: "5.6.2", items: [
        WhatsNewItem(id: "new-opening", symbol: "sparkles",
                     titleFR: "Une nouvelle ouverture",
                     bodyFR: "La mascotte sort de son pot, fait un clin d'œil et vous ouvre l'app.",
                     titleEN: "A new opening",
                     bodyEN: "The mascot pops out of its cup, winks and opens the app for you.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "pin-lock", symbol: "lock.shield",
                     titleFR: "Codes PIN mieux protégés",
                     bodyFR: "Après plusieurs codes faux, le clavier fait patienter un moment.",
                     titleEN: "Safer PINs",
                     bodyEN: "After a few wrong PINs, the keypad makes you wait a little.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "link-source", symbol: "link",
                     titleFR: "Les liens demandent la source",
                     bodyFR: "Un lien venu d'une autre app vous laisse choisir la version à lire.",
                     titleEN: "Links ask for the source",
                     bodyEN: "A link from another app lets you pick the version to play.",
                     platforms: [.tvOS]),
    ])

    /// What is new since 5.6.0 (CHANGELOG.md's "5.6.1").
    static let v5_6_1 = WhatsNewRelease(version: "5.6.1", items: [
        WhatsNewItem(id: "opening", symbol: "sparkles",
                     titleFR: "Une ouverture animée",
                     bodyFR: "La mascotte vous accueille au lancement. Vous pouvez la couper dans les Réglages.",
                     titleEN: "An animated opening",
                     bodyEN: "The mascot greets you at launch. You can turn it off in Settings.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "menu-home", symbol: "house",
                     titleFR: "Menu ramène à l'Accueil",
                     bodyFR: "Depuis n'importe quel onglet, Menu revient à l'Accueil, puis quitte l'app.",
                     titleEN: "Menu goes Home",
                     bodyEN: "From any tab, Menu goes back to Home, then leaves the app.",
                     platforms: [.tvOS]),
    ])

    /// What is new since 5.5.1 (CHANGELOG.md's "5.6.0"): at most eight
    /// items per platform.
    static let v5_6_0 = WhatsNewRelease(version: "5.6.0", items: [
        WhatsNewItem(id: "skip-intro", symbol: "forward.end",
                     titleFR: "Passer l'intro",
                     bodyFR: "Un bouton saute l'intro, le résumé ou le générique quand le fichier les indique.",
                     titleEN: "Skip the intro",
                     bodyEN: "A button skips the intro, recap or credits when the file marks them.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "kids", symbol: "figure.and.child.holdinghands",
                     titleFR: "Profils Enfants",
                     bodyFR: "Un profil Enfant ne voit que les titres de son âge.",
                     titleEN: "Kids profiles",
                     bodyEN: "A Kids profile sees only titles for its age.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "pin", symbol: "lock",
                     titleFR: "Un code par profil",
                     bodyFR: "Protégez un profil avec un code à quatre chiffres.",
                     titleEN: "A PIN for each profile",
                     bodyEN: "Protect a profile with a four-digit PIN.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "previews-tv", symbol: "photo.on.rectangle",
                     titleFR: "Aperçus en avance rapide",
                     bodyFR: "Des images du film s'affichent quand vous avancez ou reculez.",
                     titleEN: "Previews while scrubbing",
                     bodyEN: "Pictures of the movie show as you move forward or back.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "cast", symbol: "person.crop.rectangle.stack",
                     titleFR: "Acteurs et suggestions",
                     bodyFR: "Avec votre clé TMDB, ouvrez la page d'un acteur et découvrez des titres proches.",
                     titleEN: "Cast and suggestions",
                     bodyEN: "With your TMDB key, open an actor's page and find similar titles.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "choose-source", symbol: "list.bullet.rectangle",
                     titleFR: "Choisir la source",
                     bodyFR: "Prenez une autre version d'un titre commencé, elle reprend au même endroit.",
                     titleEN: "Choose the source",
                     bodyEN: "Pick another version of a title you started; it resumes at the same spot.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "original-audio", symbol: "speaker.wave.2",
                     titleFR: "Version originale",
                     bodyFR: "Si votre langue manque, l'audio passe en version originale.",
                     titleEN: "Original version",
                     bodyEN: "If your language is missing, the audio plays in the original version.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "hdr10plus-steady", symbol: "sparkles.tv",
                     titleFR: "HDR10+ plus stable",
                     bodyFR: "L'image HDR10+ ne scintille plus sur certains films.",
                     titleEN: "Steadier HDR10+",
                     bodyEN: "HDR10+ pictures no longer flicker on some movies.",
                     platforms: [.tvOS]),
    ])

    /// What is new since 5.5.0 (CHANGELOG.md's "5.5.1").
    static let v5_5_1 = WhatsNewRelease(version: "5.5.1", items: [
        WhatsNewItem(id: "resume", symbol: "play.circle",
                     titleFR: "Reprise plus fiable",
                     bodyFR: "Plus de films reprennent dans le lecteur d'Apple, au bon endroit.",
                     titleEN: "Better resume",
                     bodyEN: "More movies resume in Apple's player, right where you left off.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "subtitles", symbol: "captions.bubble",
                     titleFR: "Sous-titres mieux choisis",
                     bodyFR: "Les sous-titres faits pour une copie filmée en salle passent en dernier.",
                     titleEN: "Better subtitle picks",
                     bodyEN: "Subtitles made for cinema camera copies now come last.",
                     platforms: [.tvOS, .iOS, .macOS]),
    ])

    /// What is new since 5.4.1 (CHANGELOG.md's "5.5.0").
    static let v5_5_0 = WhatsNewRelease(version: "5.5.0", items: [
        WhatsNewItem(id: "hdr10plus-tv", symbol: "sparkles.tv",
                     titleFR: "HDR10+ pour le Dolby Vision",
                     bodyFR: "Sur un téléviseur HDR10+ sans Dolby Vision, les films Dolby Vision 8.1 passent en HDR10+.",
                     titleEN: "HDR10+ from Dolby Vision",
                     bodyEN: "On an HDR10+ TV without Dolby Vision, Dolby Vision 8.1 movies play in HDR10+.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "hdr10plus", symbol: "sparkles.tv",
                     titleFR: "HDR10+ reconnu",
                     bodyFR: "Les films HDR10+ sont signalés comme tels au lecteur.",
                     titleEN: "HDR10+ recognised",
                     bodyEN: "HDR10+ movies are announced as such to the player.",
                     platforms: [.iOS, .macOS]),
        WhatsNewItem(id: "subtitle-sync", symbol: "captions.bubble",
                     titleFR: "Sous-titres recalés",
                     bodyFR: "Les sous-titres téléchargés se calent seuls sur les dialogues.",
                     titleEN: "Subtitles in sync",
                     bodyEN: "Downloaded subtitles line up with the dialogue on their own.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "languages-by-type", symbol: "globe",
                     titleFR: "Vos langues par type",
                     bodyFR: "Choisissez l'audio et les sous-titres des films, des dessins animés et des animés.",
                     titleEN: "Your languages by type",
                     bodyEN: "Choose audio and subtitles for movies, cartoons and anime.",
                     platforms: [.tvOS, .iOS, .macOS]),
    ])

    /// What is new since 5.4.0 (CHANGELOG.md's "5.4.1").
    static let v5_4_1 = WhatsNewRelease(version: "5.4.1", items: [
        WhatsNewItem(id: "dolby-vision", symbol: "sparkles.tv",
                     titleFR: "Dolby Vision selon votre téléviseur",
                     bodyFR: "Le Dolby Vision 8.1 s'adapte à votre téléviseur, ou passe en HDR10 si l'image scintille.",
                     titleEN: "Dolby Vision that fits your TV",
                     bodyEN: "Dolby Vision 8.1 adapts to your TV, or plays as HDR10 if the picture flickers.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "audio-switch", symbol: "speaker.wave.3",
                     titleFR: "Changer de langue audio",
                     bodyFR: "La piste choisie repart proprement, Dolby Atmos compris.",
                     titleEN: "Switching audio",
                     bodyEN: "The track you pick starts cleanly, Dolby Atmos included.",
                     platforms: [.tvOS, .iOS, .macOS]),
    ])

    /// What is new since 5.3.0. Only what a check saw running is announced
    /// (see CHANGELOG.md's "5.4.0" and its known limits); at most eight
    /// items per platform.
    static let v5_4_0 = WhatsNewRelease(version: "5.4.0", items: [
        WhatsNewItem(id: "profiles-tv", symbol: "person.2.circle",
                     titleFR: "Un profil pour chacun",
                     bodyFR: "Jusqu'à cinq profils, chacun avec sa liste, ses reprises et ses langues.",
                     titleEN: "A profile for everyone",
                     bodyEN: "Up to five profiles, each with its own watchlist, progress and languages.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "profiles", symbol: "person.2.circle",
                     titleFR: "Un profil pour chacun",
                     bodyFR: "Jusqu'à cinq profils, chacun avec sa liste, ses reprises et ses langues.",
                     titleEN: "A profile for everyone",
                     bodyEN: "Up to five profiles, each with its own watchlist, progress and languages.",
                     platforms: [.iOS]),
        WhatsNewItem(id: "profiles-mac", symbol: "person.2.circle",
                     titleFR: "Un profil pour chacun",
                     bodyFR: "Jusqu'à cinq profils, chacun avec sa liste et ses reprises. Changez de profil avec ⇧⌘P.",
                     titleEN: "A profile for everyone",
                     bodyEN: "Up to five profiles, each with its own watchlist and progress. Switch with ⇧⌘P.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "for-you", symbol: "sparkles",
                     titleFR: "Pour vous",
                     bodyFR: "Des suggestions sur l'Accueil, selon ce que vous regardez.",
                     titleEN: "For You",
                     bodyEN: "Suggestions on Home, based on what you watch.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "automatic-language", symbol: "captions.bubble",
                     titleFR: "Langues automatiques",
                     bodyFR: "L'audio et les sous-titres suivent les langues que vous choisissez le plus.",
                     titleEN: "Automatic languages",
                     bodyEN: "Audio and subtitles follow the languages you pick most.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "source", symbol: "character.bubble",
                     titleFR: "Ça démarre plus vite",
                     bodyFR: "De meilleures sources, et les versions dans votre langue en premier.",
                     titleEN: "Faster starts",
                     bodyEN: "Better sources, with releases in your language first.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "services", symbol: "play.tv",
                     titleFR: "Vos services de streaming",
                     bodyFR: "Voyez ce que proposent Netflix, Prime Video ou Disney+, avec une clé TMDB gratuite.",
                     titleEN: "Your streaming services",
                     bodyEN: "See what's on Netflix, Prime Video or Disney+, with a free TMDB key.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "search-tv", symbol: "magnifyingglass",
                     titleFR: "Une seule recherche",
                     bodyFR: "Films et séries s'affichent ensemble.",
                     titleEN: "One search",
                     bodyEN: "Movies and shows, together.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "downloads-tv", symbol: "arrow.down.circle",
                     titleFR: "Téléchargements",
                     bodyFR: "La progression en un coup d'œil, et la pause ou la suppression d'un simple appui.",
                     titleEN: "Downloads",
                     bodyEN: "Progress at a glance, and pause or delete with one press.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "player-lists-tv", symbol: "list.bullet",
                     titleFR: "Un lecteur plus fluide",
                     bodyFR: "Les listes de sous-titres et d'audio défilent sans accroc.",
                     titleEN: "A smoother player",
                     bodyEN: "Subtitle and audio lists scroll smoothly.",
                     platforms: [.tvOS]),
    ])

    /// What was new in 5.3.0 (since 5.2.0), kept for the record.
    static let v5_3_0 = WhatsNewRelease(version: "5.3.0", items: [
        WhatsNewItem(id: "home", symbol: "house",
                     titleFR: "Un nouvel écran d'accueil",
                     bodyFR: "L'app s'ouvre sur Accueil : les sorties à la une en grand, puis Reprendre, les nouveaux épisodes de vos séries, les films et séries du moment, les nouveautés 4K, le Top 100 des films et celui des séries, Ma liste et vos genres. Réglages › Accueil choisit les langues et les rangées.",
                     titleEN: "A new Home screen",
                     bodyEN: "The app opens on Home: the featured releases up top, then Continue Watching, new episodes of your shows, trending movies and shows, new in 4K, the Top 100 movies and shows, your Watchlist and your genres. Settings › Home picks the languages and the rows.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "resume-tv", symbol: "play.circle",
                     titleFR: "Reprendre là où vous vous étiez arrêté",
                     bodyFR: "Un film encore en téléchargement reprend à l'endroit enregistré, et les retours en arrière comme les sauts lointains restent dans le lecteur natif, qui reçoit tels quels le Dolby Vision et le Dolby Atmos du fichier. Pendant l'attente, l'écran dit où en est le téléchargement : « Reprise à 22:35 — 45 % · 9,6 Mo/s ».",
                     titleEN: "Resume where you left off",
                     bodyEN: "A film that is still downloading resumes at its saved point, and rewinds and far jumps stay in the native player too, which gets the file's Dolby Vision and Dolby Atmos untouched. While it waits, the screen says how far the download has got: “Resuming at 22:35 — 45% · 9.6 MB/s”.",
                     platforms: [.tvOS]),
        // iPhone / iPad and Mac: the resume was run there; the far jumps and
        // rewinds of the merged tree were not, so they are not announced.
        WhatsNewItem(id: "resume", symbol: "play.circle",
                     titleFR: "Reprendre là où vous vous étiez arrêté",
                     bodyFR: "Un film encore en téléchargement reprend à l'endroit enregistré, sans quitter le lecteur natif : le torrent télécharge d'abord ce passage.",
                     titleEN: "Resume where you left off",
                     bodyEN: "A film that is still downloading resumes at its saved point, without leaving the native player: the torrent fetches that part first.",
                     platforms: [.iOS, .macOS]),
        WhatsNewItem(id: "up-next-tv", symbol: "forward.end",
                     titleFR: "Les épisodes s'enchaînent",
                     bodyFR: "60 s avant la fin (Réglages › Carte Épisode suivant : de 30 à 90 s), la carte « Épisode suivant » propose la suite. Elle démarre tout de suite avec « Lire maintenant », sinon à la fin de l'épisode si « Enchaîner les épisodes » est activé. La suite est prise dans une version proche (le même pack d'abord, sinon le même groupe ou la même qualité), sans redemander la qualité. « Reprendre » relance la version déjà regardée, sans question.",
                     titleEN: "Episodes play on",
                     bodyEN: "60 s before the end (Settings › Next Episode Card: 30 to 90 s), the Next Episode card offers the next one. It starts at once with Play Now, otherwise at the end of the episode when Autoplay Next Episode is on. The next one comes from a matching release (the same pack first, else the same group or quality), without asking for the quality again. Resume replays the release you were watching, with no question.",
                     platforms: [.tvOS]),
        // iPhone / iPad and Mac: the card at 60 s was not seen running there
        // (only its setting, on screen), so its time is not announced.
        WhatsNewItem(id: "up-next", symbol: "forward.end",
                     titleFR: "Les épisodes s'enchaînent",
                     bodyFR: "Avant la fin, la carte « Épisode suivant » propose la suite. Elle démarre tout de suite avec « Lire maintenant », sinon à la fin de l'épisode si « Enchaîner les épisodes » est activé. La suite est prise dans une version proche (le même pack d'abord, sinon le même groupe ou la même qualité), sans redemander la qualité. « Reprendre » relance la version déjà regardée, sans question.",
                     titleEN: "Episodes play on",
                     bodyEN: "Before the end, the Next Episode card offers the next one. It starts at once with Play Now, otherwise at the end of the episode when Autoplay Next Episode is on. The next one comes from a matching release (the same pack first, else the same group or quality), without asking for the quality again. Resume replays the release you were watching, with no question.",
                     platforms: [.iOS, .macOS]),
        WhatsNewItem(id: "detail", symbol: "bolt",
                     titleFR: "Des fiches qui s'ouvrent tout de suite",
                     bodyFR: "Une fiche montre aussitôt ce que l'affiche connaissait, puis se complète ; les sources arrivent une à une.",
                     titleEN: "Pages that open at once",
                     bodyEN: "A page shows straight away what its poster knew, then fills in; sources arrive one by one.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "grids", symbol: "square.grid.3x3",
                     titleFR: "Des grilles qui trient vraiment",
                     bodyFR: "Chaque tri donne sa propre liste, chaque catalogue ses propres genres, et la première page s'affiche dès le lancement depuis la dernière visite. Une page qui échoue propose Réessayer au lieu d'arrêter la liste.",
                     titleEN: "Grids that really sort",
                     bodyEN: "Each sort gives its own list, each catalog its own genres, and the first page shows at launch from your last visit. A page that fails offers Try Again instead of ending the list.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "artwork", symbol: "photo.on.rectangle",
                     titleFR: "Des images plus légères",
                     bodyFR: "Les affiches sont demandées à la taille où elles sont dessinées (jusqu'à 96 % de données en moins), et celles des vieux films ne restent plus grises.",
                     titleEN: "Lighter artwork",
                     bodyEN: "Posters are fetched at the size they're drawn (up to 96% less data), and old movies' posters no longer stay grey.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "tv-grids", symbol: "rectangle.grid.3x2",
                     titleFR: "Des grilles plus riches sur Apple TV",
                     bodyFR: "Six affiches par rangée, le tri et le genre affichés, des marques 4K, Nouveau, Nouvel épisode, vu et progression ; sous chaque affiche son année, sa note et ses formats, et sous l'affiche choisie son titre.",
                     titleEN: "Richer grids on Apple TV",
                     bodyEN: "Six posters per row, the sort and genre shown, 4K, New, New Episode, watched and progress marks; under every poster its year, rating and formats, and under the focused one its title.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "topshelf", symbol: "tv",
                     titleFR: "Le Top Shelf",
                     bodyFR: "Placez Popcorn Time dans la rangée du haut : l'écran d'accueil de l'Apple TV montre les dernières sorties en plein écran, avec de quoi lire un titre ou ouvrir sa fiche.",
                     titleEN: "The Top Shelf",
                     bodyEN: "Put Popcorn Time in the top row: the Apple TV home screen shows the latest releases full screen, ready to play a title or open its page.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "mac", symbol: "macwindow",
                     titleFR: "Un Mac plus complet",
                     bodyFR: "L'Accueil en tête de la barre latérale (⌘1), les menus Aller et Lecture, et ⌘R pour actualiser la page.",
                     titleEN: "A fuller Mac app",
                     bodyEN: "Home at the top of the sidebar (⌘1), the Go and Playback menus, and ⌘R to refresh the page.",
                     platforms: [.macOS]),
    ])

    /// What was new in 5.2.0 (since 5.1.0), kept for the record.
    static let v5_2_0 = WhatsNewRelease(version: "5.2.0", items: [
        WhatsNewItem(id: "bitrate", symbol: "speedometer",
                     titleFR: "Une qualité adaptée à votre connexion",
                     bodyFR: "La version recommandée tient compte du débit de chaque fichier et de la vitesse réelle de vos téléchargements ; le choix de qualité affiche ce débit et signale les versions qui risquent de saccader.",
                     titleEN: "Quality that suits your connection",
                     bodyEN: "The recommended release weighs each file's bitrate against the speed your downloads actually reach; the quality picker shows that bitrate and flags releases that may stutter.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "loading", symbol: "hourglass",
                     titleFR: "Un chargement qui dit ce qu'il fait",
                     bodyFR: "L'écran de chargement indique s'il cherche des pairs, récupère les informations du torrent ou met la vidéo en mémoire tampon, avec le temps restant ; une source qui ne répond pas est signalée, et vous pouvez en choisir une autre.",
                     titleEN: "Loading that says what it's doing",
                     bodyEN: "The loading screen says whether it is looking for peers, fetching the torrent's details or buffering, with the time left; a source that doesn't respond is flagged, and you can pick another one.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "lighter", symbol: "arrow.triangle.2.circlepath",
                     titleFR: "Une version plus légère si la lecture saccade",
                     bodyFR: "Quand le téléchargement ne suit pas le débit de la vidéo, l'app propose une version plus légère et bien partagée, qui reprend au même endroit.",
                     titleEN: "A lighter version when playback can't keep up",
                     bodyEN: "When the download can't keep up with the video's bitrate, the app offers a lighter, well-seeded version that resumes at the same point.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "packs", symbol: "rectangle.stack",
                     titleFR: "Le bon épisode dans les packs de saison",
                     bodyFR: "Dans un torrent qui contient toute une saison, l'app retrouve l'épisode choisi par son nom ou son numéro ; s'il n'y figure pas, elle le dit au lieu de lancer un autre épisode.",
                     titleEN: "The right episode from season packs",
                     bodyEN: "When a torrent holds a whole season, the app finds the episode you picked by its name or number; if it isn't there, it says so instead of playing another episode.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "network", symbol: "arrow.down.circle",
                     titleFR: "Des téléchargements plus rapides",
                     bodyFR: "Le moteur torrent ne bride plus les téléchargements : plus de pairs à la fois, tous les trackers interrogés, et un pair lent ne retient plus la lecture. La vidéo peut démarrer plus tôt, et le téléchargement profiter davantage de votre connexion.",
                     titleEN: "Faster downloads",
                     bodyEN: "The torrent engine no longer holds downloads back: more peers at once, every tracker asked, and a slow peer no longer holds playback back. Videos can start sooner, and downloads can make more of your connection.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "tv-navigation", symbol: "appletvremote.gen4",
                     titleFR: "Une navigation plus fluide sur Apple TV",
                     bodyFR: "Le bouton Retour de la télécommande ramène à l'écran précédent, y compris pendant un chargement ou la recherche des sources, et le Top 100 comme les autres grilles réapparaissent sans à-coup, sur l'affiche que vous aviez quittée. Lecture/Pause lance un titre depuis son affiche, et un appui long ouvre ses raccourcis.",
                     titleEN: "Smoother navigation on Apple TV",
                     bodyEN: "The remote's Back button takes you to the previous screen, also while something loads or sources are being searched, and the Top 100 and the other grids come back without a jolt, on the poster you left. Play/Pause starts a title from its poster, and a long press opens its shortcuts.",
                     platforms: [.tvOS]),
    ])

    /// What was new in 5.1.0 (since 5.0.0), kept for the record.
    static let v5_1_0 = WhatsNewRelease(version: "5.1.0", items: [
        WhatsNewItem(id: "liquid-glass", symbol: "sparkles.tv",
                     titleFR: "Nouveau design Liquid Glass sur Apple TV",
                     bodyFR: "Les fiches des films et des séries, épisodes compris, ont été redessinées en verre translucide.",
                     titleEN: "A new Liquid Glass look on Apple TV",
                     bodyEN: "Movie and show pages, episodes included, have been redesigned in translucent Liquid Glass.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "people", symbol: "person.2.crop.square.stack",
                     titleFR: "Distribution et titres similaires",
                     bodyFR: "Les fiches retrouvent la distribution avec photos, des titres similaires et le logo du titre, sans compte Trakt.",
                     titleEN: "Cast and similar titles",
                     bodyEN: "Pages show the cast with photos, similar titles and the title's logo again, with no Trakt account.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "settings", symbol: "slider.horizontal.3",
                     titleFR: "Réglages simplifiés",
                     bodyFR: "Une page plus courte avec l'essentiel, et l'app s'affiche désormais en français sur Apple TV.",
                     titleEN: "Simpler Settings",
                     bodyEN: "A shorter page with just the essentials, and the Apple TV app now also speaks French.",
                     platforms: [.tvOS]),
        WhatsNewItem(id: "hdr", symbol: "sparkles.rectangle.stack",
                     titleFR: "Dolby Vision et HDR, sans conversion",
                     bodyFR: "Dolby Vision (profils 5 et 8), HDR10 et HLG sont lus tels qu'ils ont été encodés, sur beaucoup plus de films.",
                     titleEN: "Dolby Vision and HDR, untouched",
                     bodyEN: "Dolby Vision (profiles 5 and 8), HDR10 and HLG play exactly as encoded, on far more films.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "audio", symbol: "hifispeaker.2",
                     titleFR: "Dolby Atmos et toutes les pistes compatibles",
                     bodyFR: "Chaque piste compatible du fichier (langues, Dolby Digital, Atmos, AAC, FLAC…) se choisit dans le lecteur.",
                     titleEN: "Dolby Atmos and every compatible audio track",
                     bodyEN: "Every compatible track in the file (languages, Dolby Digital, Atmos, AAC, FLAC…) can be picked in the player.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "formats", symbol: "film.stack",
                     titleFR: "Bien plus de fichiers lus nativement",
                     bodyFR: "Les fichiers MKV (H.264, HEVC, Dolby Vision) passent par le lecteur d'Apple ; VLC ne prend le relais qu'en dernier recours.",
                     titleEN: "Far more files play natively",
                     bodyEN: "MKV files (H.264, HEVC, Dolby Vision) go through Apple's player; VLC only steps in as a last resort.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "subtitles", symbol: "captions.bubble",
                     titleFR: "Sous-titres intégrés et plus fiables",
                     bodyFR: "Les sous-titres texte du fichier (SRT, ASS, WebVTT) apparaissent dans le lecteur, et un sous-titre lent à télécharger ne retarde jamais le début du film de plus de 15 s environ.",
                     titleEN: "Built-in, more reliable subtitles",
                     bodyEN: "The file's own text subtitles (SRT, ASS, WebVTT) show up in the player, and a slow subtitle download never delays the start by more than about 15 s.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "resume", symbol: "forward.end",
                     titleFR: "Reprise et sauts dans la vidéo plus fiables",
                     bodyFR: "La lecture reprend là où vous l'aviez laissée, et un grand saut en avant ne bloque plus la lecture.",
                     titleEN: "More reliable resume and long jumps",
                     bodyEN: "Playback picks up where you left off, and a long jump ahead no longer gets stuck.",
                     platforms: [.tvOS, .iOS]),
        // Not announced on iOS yet: the code ships there too, but the iOS app
        // has never run it (tried on an Apple TV and in the Mac app).
        WhatsNewItem(id: "storage", symbol: "internaldrive",
                     titleFR: "Des films plus gros que l'espace libre",
                     bodyFR: "Un film qui ne tient pas dans l'espace libre se lit quand même : seule la partie autour de la lecture reste sur l'appareil, et le retour en arrière s'arrête à ce qui est encore stocké.",
                     titleEN: "Films larger than the free space",
                     bodyEN: "A film that doesn't fit in the free space plays anyway: only the part around the playhead stays on the device, and rewinds stop at what is still stored.",
                     platforms: [.tvOS, .macOS]),
        WhatsNewItem(id: "top100", symbol: "chart.line.uptrend.xyaxis",
                     titleFR: "Le Top 100",
                     bodyFR: "Un nouveau tri pour les films et les séries : les titres les plus partagés du moment sur The Pirate Bay.",
                     titleEN: "The Top 100",
                     bodyEN: "A new sort for movies and shows: the most shared titles of the moment on The Pirate Bay.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "sources", symbol: "magnifyingglass",
                     titleFR: "Plus de sources, une meilleure recherche",
                     bodyFR: "The Pirate Bay et Knaben (1337x, TorrentGalaxy, Nyaa…) ajoutent des torrents vérifiés titre par titre, et la recherche trouve aussi les titres absents des catalogues.",
                     titleEN: "More sources, better search",
                     bodyEN: "The Pirate Bay and Knaben (1337x, TorrentGalaxy, Nyaa…) add torrents checked title by title, and search also finds titles missing from the catalogs.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "picker", symbol: "list.star",
                     titleFR: "Un choix de qualité plus clair",
                     bodyFR: "Chaque source affiche sa qualité, ses seeds et sa taille ; la meilleure est recommandée.",
                     titleEN: "A clearer quality picker",
                     bodyEN: "Each source shows its quality, seeds and size; the best one is recommended.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "episodes", symbol: "list.number",
                     titleFR: "Des épisodes plus fiables",
                     bodyFR: "Les fichiers d'une autre série rangés par erreur sous le même titre sont écartés, ainsi que les saisons fantômes qu'ils ajoutaient.",
                     titleEN: "More reliable episodes",
                     bodyEN: "Files of another show filed under the same title by mistake are left out, along with the seasons they made up.",
                     platforms: [.tvOS, .iOS, .macOS]),
        WhatsNewItem(id: "mac-app", symbol: "macbook",
                     titleFR: "Une vraie app Mac",
                     bodyFR: "Popcorn Time tourne nativement sur macOS, avec le Dolby Atmos spatialisé sur le Mac et les AirPods.",
                     titleEN: "A real Mac app",
                     bodyEN: "Popcorn Time runs natively on macOS, with Dolby Atmos spatialized on the Mac and AirPods.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "mac-glass", symbol: "macwindow",
                     titleFR: "Fiches Liquid Glass sur Mac",
                     bodyFR: "Les fiches reprennent la mise en page de l'Apple TV : grande image, logo, épisodes, distribution, titres similaires, et « Ma liste » dans la barre latérale.",
                     titleEN: "Liquid Glass pages on the Mac",
                     bodyEN: "Pages take the Apple TV layout: full-size artwork, logo, episodes, cast, similar titles, and a Watchlist in the sidebar.",
                     platforms: [.macOS]),
        WhatsNewItem(id: "detail", symbol: "person.2.crop.square.stack",
                     titleFR: "Des fiches plus riches",
                     bodyFR: "Distribution, note en étoiles et titres similaires sur chaque fiche.",
                     titleEN: "Richer detail pages",
                     bodyEN: "Cast, star rating and related titles on every page.",
                     platforms: [.iOS]),
    ])
}

/// The once-per-version rule, as a pure function of its inputs.
enum WhatsNewPolicy {

    enum Decision: Equatable {
        /// Show the screen, and remember `release.version` as seen.
        case present
        /// Don't show it, but remember `release.version` as seen (fresh install).
        case markSeenSilently
        /// Don't show it and remember nothing (already seen, notes of a later
        /// version seen, URL launch, or notes written for a later version
        /// than this build).
        case skip
    }

    /// - Parameters:
    ///   - appVersion: the running `CFBundleShortVersionString`.
    ///   - notesVersion: the version the notes describe (`WhatsNewRelease.version`).
    ///   - lastSeenVersion: the notes version remembered last time, nil if never.
    ///   - isFreshInstall: first launch of a new install. The notes are not news
    ///     to a new user, so they are marked seen without being shown.
    ///   - launchedFromURL: launched to open a URL (Top Shelf / deep link), which
    ///     goes straight to playback. Nothing is remembered, so the notes show
    ///     on the next normal launch (a fresh install is still marked: its
    ///     next launch must not announce anything).
    static func decide(appVersion: String,
                       notesVersion: String,
                       lastSeenVersion: String?,
                       isFreshInstall: Bool,
                       launchedFromURL: Bool) -> Decision {
        // Never announce notes written for a version this build is not (yet).
        guard appVersion.compare(notesVersion, options: .numeric) != .orderedAscending else { return .skip }
        // Already seen, or notes of a later version seen (a downgrade).
        if let lastSeenVersion,
           lastSeenVersion.compare(notesVersion, options: .numeric) != .orderedAscending { return .skip }
        if isFreshInstall { return .markSeenSilently }
        if launchedFromURL { return .skip }
        return .present
    }

    /// iOS and macOS have no first-launch marker (no Terms of Service gate):
    /// an install is taken as fresh when none of the keys a used app writes
    /// exists yet: settings, watch progress, watched and watchlist entries,
    /// or an earlier "seen" marker.
    ///
    /// Known limit on macOS: before 5.1 the Mac app wrote only changed
    /// settings (it records no progress or watched entries), so a Mac that
    /// never changed a setting is taken as new and does not get the 5.1 notes.
    /// From 5.1 on, `lastWhatsNewVersion` is written at every first launch of
    /// a version, so later notes reach every install.
    static func looksLikeFreshInstall(defaultsKeys: [String]) -> Bool {
        let settingsKeys: Set<String> = [
            WhatsNewGate.lastSeenKey, "tosAccepted", "autoSelectQuality", "streamOnCellular",
            "preferredAudioLanguage", "preferredSubtitleLanguage", "themeSongVolume",
        ]
        let usageSuffixes = ["Progress", "Watchedlist", "Watchlist"]
        return !defaultsKeys.contains { key in
            settingsKeys.contains(key) || usageSuffixes.contains { key.hasSuffix($0) }
        }
    }
}

/// `WhatsNewPolicy` bound to UserDefaults and the main bundle.
enum WhatsNewGate {
    /// UserDefaults key: the notes version last shown (or skipped on a fresh install).
    static let lastSeenKey = "lastWhatsNewVersion"

    #if DEBUG
    /// Launch with `-WhatsNewForce YES` to show the screen on every launch.
    /// Compiled only with DEBUG, which the app targets do not define: build
    /// with `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG` on the xcodebuild
    /// command line to get it (no test hook ships in a normal build).
    static let forceKey = "WhatsNewForce"
    #endif

    static var release: WhatsNewRelease { .current }

    /// True when the app runs in French: the localization the app resolved
    /// (the three apps ship fr.lproj; iOS since 5.3, with it, es, ar and
    /// pt-BR), so the notes match the rest of the UI, e.g. French for the
    /// languages [German, French] but English for [Italian, French].
    static var prefersFrench: Bool {
        return Bundle.main.preferredLocalizations.first?.lowercased().hasPrefix("fr") ?? false
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Applies the rule; when it says so, marks the notes seen. Returns true
    /// when the caller must present the screen now. `appVersion` and
    /// `release`: the running app's and its notes (the tests give theirs).
    static func checkAtLaunch(isFreshInstall: Bool,
                              launchedFromURL: Bool,
                              defaults: UserDefaults = .standard,
                              appVersion: String = WhatsNewGate.appVersion,
                              release: WhatsNewRelease = WhatsNewGate.release) -> Bool {
        #if DEBUG
        if defaults.bool(forKey: forceKey) { return !launchedFromURL }
        #endif
        let decision = WhatsNewPolicy.decide(appVersion: appVersion,
                                             notesVersion: release.version,
                                             lastSeenVersion: defaults.string(forKey: lastSeenKey),
                                             isFreshInstall: isFreshInstall,
                                             launchedFromURL: launchedFromURL)
        // Once per launch (`WhatsNewLaunchCheck`, `WhatsNewPresenter`), in every build: a device
        // session's console tells whether the notes came up.
        let said: String
        switch decision {
        case .present: said = "present"
        case .markSeenSilently: said = "marked seen silently"
        case .skip: said = "skip"
        }
        print("[WhatsNew] \(said) — last seen \(defaults.string(forKey: lastSeenKey) ?? "none"), notes \(release.version), "
              + "app \(appVersion)\(isFreshInstall ? ", fresh install" : "")\(launchedFromURL ? ", launched from a link" : "")")
        switch decision {
        case .present, .markSeenSilently:
            defaults.set(release.version, forKey: lastSeenKey)
        case .skip:
            break
        }
        return decision == .present
    }

    /// The rule of `checkAtLaunch` without marking anything or saying it:
    /// will the launch show the notes? (The opening titles of the iPhone,
    /// the iPad and the Mac ask before their first frame, and then stay
    /// away: `LaunchIntroOverlay`.)
    static func wouldPresentAtLaunch(isFreshInstall: Bool,
                                     launchedFromURL: Bool,
                                     defaults: UserDefaults = .standard,
                                     appVersion: String = WhatsNewGate.appVersion,
                                     release: WhatsNewRelease = WhatsNewGate.release) -> Bool {
        #if DEBUG
        if defaults.bool(forKey: forceKey) { return !launchedFromURL }
        #endif
        return WhatsNewPolicy.decide(appVersion: appVersion,
                                     notesVersion: release.version,
                                     lastSeenVersion: defaults.string(forKey: lastSeenKey),
                                     isFreshInstall: isFreshInstall,
                                     launchedFromURL: launchedFromURL) == .present
    }

    /// Fresh-install test for the iOS and macOS apps (see
    /// `WhatsNewPolicy.looksLikeFreshInstall`), on the keys this app has
    /// persisted (not the global or registered defaults): the persistent
    /// domain `domainName` (the app's bundle identifier; the tests give a
    /// suite's name).
    static func looksLikeFreshInstall(defaults: UserDefaults = .standard,
                                      domainName: String? = Bundle.main.bundleIdentifier) -> Bool {
        let persisted = domainName.flatMap { defaults.persistentDomain(forName: $0) } ?? [:]
        return WhatsNewPolicy.looksLikeFreshInstall(defaultsKeys: Array(persisted.keys))
    }
}

/// The launch check of the SwiftUI apps (iOS, macOS). They learn that a
/// popcorntime:// link opened them only through `onOpenURL`, which SwiftUI
/// may call before or just after the root view's `.task` runs the check:
/// - the link first: the check sees it (`launchedFromURL`): nothing shown,
///   nothing remembered;
/// - the check first, the notes shown, then the link within
///   `linkWindowSeconds`: the notes are closed and forgotten (the version
///   seen before is put back), as if the check had seen the link — the
///   next normal launch shows them.
/// A link later than that is an ordinary one: the notes stay as they are.
/// Pure state; the view keeps it in `@State`.
struct WhatsNewLaunchCheck {
    /// How long after the notes were shown a link still counts as the one
    /// that launched the app.
    static let linkWindowSeconds: TimeInterval = 5

    private(set) var linkArrived = false
    private(set) var checked = false
    /// When the notes were shown at this launch, and the version seen
    /// before (nil: none) — what a late link puts back.
    private var shownAt: TimeInterval?
    private var seenBefore: String?

    /// `.task`: applies the rule (`WhatsNewGate.checkAtLaunch`) once; true
    /// when the notes must be shown now. `now`: a monotonic clock (s).
    mutating func check(isFreshInstall: Bool,
                        defaults: UserDefaults = .standard,
                        appVersion: String = WhatsNewGate.appVersion,
                        release: WhatsNewRelease = WhatsNewGate.release,
                        now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard !checked else { return false }
        checked = true
        let before = defaults.string(forKey: WhatsNewGate.lastSeenKey)
        let present = WhatsNewGate.checkAtLaunch(isFreshInstall: isFreshInstall, launchedFromURL: linkArrived,
                                                 defaults: defaults, appVersion: appVersion, release: release)
        if present {
            shownAt = now
            seenBefore = before
        }
        return present
    }

    /// `onOpenURL`: a link arrived. True when the notes this launch showed
    /// must be closed now (they are forgotten in `defaults`).
    mutating func linkOpened(defaults: UserDefaults = .standard,
                             now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        linkArrived = true
        guard let shown = shownAt else { return false }
        shownAt = nil
        guard now - shown <= Self.linkWindowSeconds else { return false }
        if let seenBefore {
            defaults.set(seenBefore, forKey: WhatsNewGate.lastSeenKey)
        } else {
            defaults.removeObject(forKey: WhatsNewGate.lastSeenKey)
        }
        return true
    }
}
