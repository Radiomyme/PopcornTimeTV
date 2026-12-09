# Changelog

What changed in each version of this fork of PopcornTimeTV, newest first. The in-app
« What's New » notes of a version are the short form of its section here
(`PopcornTime/UI/Shared SwiftUI/WhatsNew.swift`). The technical reference (formats, Top Shelf,
logs, tests) is in [docs/TECHNICAL.md](docs/TECHNICAL.md).

## 5.7.4

A new logo, on every platform: its short form is shown once after the update
(`WhatsNewRelease.v5_7_4`). Checked with the unit tests, the builds of the three platforms and
stills of the opening rendered by the Mac app; not yet seen on a real device.

**Logo (Apple TV, iPhone, iPad, Mac)**
- The mascot's new picture: a red face and sparkles in its eyes, the same cup and ▶. It is in
  the app icons of the iPhone, the iPad and the Mac, the Apple TV's layered icons and Top Shelf
  banners, the tvOS Settings picture and the README (`docs/logo.png`).
- The opening uses it (2048 px, cut out) and winks the left eye, as in the drawn wink: the
  closed eye was rebuilt at full size from the wink animation's frames. The cup's traced edge
  and the ▶ are where they were, so the rest of the opening is unchanged.

## 5.7.3

Three fixes: their short form is shown once after the update (`WhatsNewRelease.v5_7_3`).
Checked with the unit tests, the builds of the three platforms, a review round and the Mac
rig (sidebar widths, section-change hang probe); not yet seen on a real device.

**Artwork (Apple TV, iPhone, iPad, Mac)**
- YTS covers show again. YTS now lists its images on yts.pw, which the image proxy refuses
  and some networks do not reach: each YTS cover failed once before another stood in, and the
  places with a single address (Top Shelf, Now Playing, the older screens) had none. The
  title's metahub pictures now come first and the YTS address last, never through the proxy;
  addresses kept on disk by older versions are unwrapped.

**Mac**
- The sidebar no longer folds away on Watchlist, Search, See All and person pages. Their poster
  grids measured their own width, so the page asked for more than the window (~1286 pt in an
  1100 pt window) and macOS hid the sidebar; opening a title brought it back. The pages now
  take the window's width and the grids drop columns.
- The native player has a full-screen button by the close button, so full screen no longer
  depends on the player's own controls showing (F still works). The top buttons show when the
  video appears or the pointer moves, hide 3 s later and stay while the pointer rests on them.
  The fallback player's bar no longer stays up after a full-screen change.
- Section changes measured at 0.1-0.18 s on real lists, 348 posters deep in each grid: the
  multi-second freeze was the one 5.6.3 fixed; no change.

## 5.7.2

Two fixes, on every platform: their short form is shown once after the update
(`WhatsNewRelease.v5_7_2`). 5.7.1 did not fix far jumps on a real film: its fix was right but
the cause was elsewhere. Checked with the unit tests, the builds of the three platforms, two
review rounds and the far-seek rig, now on a film like the real one (2 h, three audio tracks,
two subtitle tracks, one forced); not yet seen on a real device.

**Playback (Apple TV, iPhone, iPad, Mac)**
- A far jump forward or back plays natively at the chosen spot. Before, once the media there
  was written, the app always built a new player item there; on a 4K film with several
  languages every such item stayed unready for 30 s on the Mac, and playback went to the
  fallback player. Now the item that was playing goes there first: on the Mac it keeps its
  rate during the wait, as on the Apple TV, and plays once the media is written. One that does
  not play by itself is moved there again and gets 8 s to play — or, paused, to show the
  picture — before a new item is tried (`StarvationPolicy.oldItemMoveVerdict`). An item whose
  picture died (-12880, the Apple TV's dropped video variant) still gets a new item at once.
- When the new item does not get ready, the log now says why: what the conversion's server
  still holds and the item's own errors.
- When playback has to go to the fallback player, it keeps the audio track and the subtitles
  the native player had: the language picked in the menu (English among two French tracks and
  the original, say), subtitles off when they were off, the same embedded track or OpenSubtitles
  file when one was shown, forced subtitles when only they were on screen. Before, the fallback
  player started again from the profile's automatic choice. The native player's choice is read
  at the hand-over and matched to the fallback player's tracks by position, then by language
  and name (the remuxer's codec suffix left out), then by rank among tracks of the same kind —
  never a full track in place of a forced-only one (`NativeTrackChoice`); nothing chosen keeps
  the automatic rules.

## 5.7.1

One fix, on every platform: its short form is shown once after the update
(`WhatsNewRelease.v5_7_1`). Checked with a unit test of the sequence, the builds of the three
platforms, the unit tests and the far-seek rig; not yet seen on a real device.

**Playback (Apple TV, iPhone, iPad, Mac)**
- A far seek to a few hundredths of a second before a segment's end no longer hands over to
  the fallback player. The conversion counted such a position in the next segment: it jumped
  to the right segment, then again to the next one, over it. AVPlayer loads the segment that
  holds the frame, waited 30 s on that hole and gave up (a 4K film, a seek to 2:11:59). A
  position ahead of the conversion now counts in the segment that holds it; behind it the
  tolerance stays, so a position reported a hair early after a jump never sends the
  conversion back (`RemuxRunPlanner.playerSegment`).

## 5.7.0

The Mac catches up with the Apple TV, after the audit of 5.6.4
([docs/audits/mac-vs-apple-tv-5.6.4.md](docs/audits/mac-vs-apple-tv-5.6.4.md)), and offline
downloads come to the Mac, the iPhone and the iPad. Its short form is shown once after the
update on the Mac, the iPhone and the iPad (`WhatsNewRelease.v5_7_0`); the Apple TV keeps
5.6.2's notes (nothing visible changes there). Checked with the unit tests, the builds of the
three platforms, three review rounds of the merged code and a local seeder (display-sleep
assertions, close and quit clean-up, the Downloads page); not yet seen on a real device.

**Playback (Mac)**
- The screen no longer sleeps during a film: the native player keeps the display awake while it
  plays (paused, it may sleep), and the Mac itself stays awake while a stream loads or plays
  (no App Nap behind another window).
- In full screen, every card of the player shows and answers clicks: Up Next (with Cancel),
  Skip Intro / Recap / Credits, the lighter version offer, the subtitle menu, Close, the
  storage notice. Next episode and lighter version go back to full screen. Playback menu:
  Enter / Exit Full Screen (F).
- Now Playing: Control Center shows the title, episode and poster; the media keys, AirPods and
  the widget play, pause and skip.
- The position is saved at each pause, when the player closes, when the Mac sleeps (playback
  pauses) and when the app quits (the stream stops cleanly and its data goes). Resume shows
  the time left. One stream at a time: a film started in another window saves and closes the
  first.
- The loading screen shows the title over its backdrop; ±10 s from the menu is fast on big
  remuxes; Live Text no longer analyses paused frames.
- In Picture in Picture on a direct MP4, a short notice says the downloaded subtitles cannot
  follow (they still show in the window).

**The fallback player (Mac)**
- Hardware decoding (VideoToolbox) instead of the processor, kept off only for the files that
  need it; the Apple TV's caching (fewer stalls while the torrent downloads).
- Real full screen (F, double click, Escape), entered again when the native player was in
  full screen; controls and pointer hide after 3 s of playback; no redraw twice a second.
- Now Playing and the media keys, the display kept awake while it plays, audio and subtitle
  delay.

**Downloads (Mac, iPhone, iPad)**
- Download a film or an episode from its page, follow it in a Downloads page (sidebar on the
  Mac; a button by Settings on the iPhone, a tab on a wide iPad), pause, resume, retry, delete,
  and play it offline through the normal player, at its saved position.
- Downloads live in the app's own folder; the space they will need is counted before a stream
  or another download starts. On a metered connection (cellular, hotspot, Low Data Mode) they
  follow the « Stream on cellular » choice and wait for Wi-Fi otherwise.
- The Mac stays awake while a download moves. An iPhone or iPad app that is suspended pauses
  its downloads (torrents need the app running); they resume when it comes back.

**Disk and network (Mac)**
- Streams live in the app's own cache folder; the partial file goes when the player closes.
- A full disk frees the app's caches and tries again, then offers a lighter version, Try Again
  or Manage Storage. Settings › Clear Cache (Mac and iPhone) shows what it frees.
- Bounded storage counts the space macOS can purge. Before a stream on an iPhone hotspot or in
  Low Data Mode, the Mac asks once (« Always Allow » remembers).
- Dolby Vision 8.1 « Automatic » keeps Dolby Vision on SDR Macs (macOS tone-maps it); the
  setting says « Your display » on the Mac and the iPhone.

**Home, grids and images (Mac)**
- Home rows are drawn again only when their content changes; hidden pages follow window
  resizes without work; a library change updates only what changed.
- The Home refreshes after the Mac wakes or the app comes back, when its lists are stale.
- Grids and See All ask for the next page well before the end and draw the next posters ahead;
  See All says when a page failed, with Try Again.
- Sharper artwork on Retina title pages (posters, related titles, cast) and when the window
  grows or goes full screen; decoded images are trimmed under memory pressure; montage
  backdrops are skipped as on the Apple TV.

**Features (Mac, iPhone, iPad)**
- The Service filter in the Movies and Shows grids (Mac).
- Theme songs on title pages (Mac, iPhone, iPad; on the iPhone they mix with other audio).
- Trailers play inside the app (Mac; Escape closes).
- Grids: Play on hover, arrow keys, Return opens, Space plays (Mac).
- The parental PIN locks again after sleep, a lock or hiding the app (Mac); Trakt syncs at
  launch (Mac, iPhone, iPad).

**Known limits**
- Nothing of 5.7.0 ran on a real Mac, iPhone or iPad, nor with a real swarm; full-screen clicks
  and the fallback player's full screen need a check on a real screen.
- Picture in Picture of the fallback player: the Mac's VLCKit has none.
- The Mac target has no hardened runtime yet: a public build could not be notarised.

## 5.6.4

The Mac only: its short form is shown once after the update on the Mac
(`WhatsNewRelease.v5_6_4`); the Apple TV, the iPhone and the iPad keep 5.6.2's notes. Checked
with the unit tests, the builds of the three platforms, a far-seek rig and a trackpad bench;
not yet seen on a real device.

**Playback (Mac)**
- A far seek in a remuxed stream shows the waiting card in full screen too: the card and the
  subtitles now sit on the video itself (AVKit moves the video into its own window in full
  screen, leaving the sheet's overlays behind).
- When the stream catches up, the Mac keeps the picture already playing at the target instead
  of loading the title again, which could stall and hand over to VLC for no reason. Kept only
  after two healthy looks: playing, with a live picture, near the target and its clock moving.

**Scrolling (Mac)**
- A big trackpad swipe glides down the Home in one go at 120 Hz: crossing the carousel's end
  no longer redraws the whole page (a 35 ms stall in every swipe); only the bar's shade changes.

## 5.6.3

The Mac only: its short form is shown once after the update on the Mac
(`WhatsNewRelease.v5_6_3`); the Apple TV, the iPhone and the iPad keep 5.6.2's notes. Checked
with the unit tests, the builds of the three platforms and a scroll bench; not yet seen on a
real device.

**Speed (Mac)**
- Switching sections is about twice as fast: the Movies and Shows grids stay alive once shown,
  as the Home does, and the hidden Home is no longer redrawn at each click, push or Back. The
  Go menu is no longer rebuilt at each change of page, the Settings panes are drawn one at a
  time, and the work done again at each redraw is kept (the synopsis language check, the Home's
  shelves, the language list, the HDR line, the episode dates). The Trakt keychain read leaves
  the main thread. Measured with Instruments on the same tour, before and after: coming back to
  Movies or Shows went from about 250 ms of main-thread work to about 100 ms.
- Scrolling the Home no longer stutters: its shelves are built once and kept, instead of being
  built again each time they come back on screen, and the hidden Home's cards stop following
  the pointer. Measured on the same swipes, before and after: the frames late for a 120 Hz screen
  went from 7.5 % to under 1 %, those late for 60 Hz from 44 to 8.

## 5.6.2

Its short form is shown once after the update (`WhatsNewRelease.v5_6_2`). Built on the pull
request of [RougeCiel](https://github.com/RougeCiel),
[#20](https://github.com/Radiomyme/PopcornTimeTV/pull/20), reviewed and completed. Checked with
the unit tests and the builds of the three platforms; not yet seen on a real device.

**Opening (Apple TV, iPhone / iPad, Mac)**
- A new opening, drawn by the app from two pictures of the glass mascot (2048 px, sharp on a 4K
  screen, about 0.5 MB): the cup rises, the mascot pops out of it among gold sparks, winks, its
  ▶ lights up, then the picture dives into the ▶ and the app opens through it. About 2.7 s, any
  button skips it; with Reduce Motion, the mascot winking, faded in and out.

**Profile PINs (Apple TV, iPhone / iPad, Mac)**
- After 4 wrong PINs the keypad waits 30 s, then twice as long at each mistake, up to 15 min.
  The mistakes are counted per keypad, and a right PIN only clears its own: opening your own
  profile does not forgive guesses at a parent's PIN. Kept across launches, forgotten after a
  day without a mistake. Cancel stays usable, and VoiceOver reads the wait.

**Links (Apple TV)**
- A `play` link from another app or the Top Shelf always brings up the source chooser, never a
  remembered release nor the automatic quality, as on the iPhone, the iPad and the Mac.

**Security**
- App Transport Security is back on (Apple TV, iPhone / iPad, Mac): plain HTTP only for the local
  streaming servers and the Time4Popcorn catalog. Fanart, the show theme songs and the
  Time4Popcorn posters go over HTTPS.
- A Trakt sign-in link is accepted only during a sign-in and with its exact `state`.
- Release builds no longer log magnets nor release links, and the Trakt tokens never appear in a
  log.

## 5.6.1

Its short form is shown once after the update (`WhatsNewRelease.v5_6_1`). Built on the pull
request of [RougeCiel](https://github.com/RougeCiel),
[#19](https://github.com/Radiomyme/PopcornTimeTV/pull/19), reviewed and completed on every
platform. Checked with the unit tests, the builds of the three platforms, the Apple TV UI tests
and the iPhone, iPad and Mac simulators; not yet seen on a real device.

**Opening titles (Apple TV, iPhone / iPad, Mac)**
([#19](https://github.com/Radiomyme/PopcornTimeTV/pull/19))
- At a cold launch the app's mascot rises out of the dark, « POPCORN TIME » writes itself and
  the picture dives into the app (about 3 s); any button, tap, click or key skips it without
  reaching the app, and Reduce Motion gets a plain fade. One picture for the three platforms.
- Never over what the launch asks (Terms of Service, What's New, « Your Languages »), never over
  « Who's Watching? » or a PIN (they play once the profile is in), never for a launch that opens
  a link, a restored scene or a second window. Settings › Startup › Opening Animation turns them
  off.

**Menu goes to Home (Apple TV)**
- From the first screen of any tab, Menu goes to Home with the focus on its tab; the next press
  leaves the app. Lower in a page Menu still goes back up first, and pushed pages still pop. The
  Siri Remote's Menu has no equivalent on the iPhone, the iPad or the Mac.

**Stats overlay**
- The audio line says Dolby Atmos only when the track played carries it (E-AC-3 JOC), Dolby
  Digital Plus otherwise; it used to say « Atmos-capable » for every E-AC-3 track.

## 5.6.0

Its short form is shown once in the app after the update (`WhatsNewRelease.v5_6_0`). Four
features come from the pull requests of [RougeCiel](https://github.com/RougeCiel),
[#15](https://github.com/Radiomyme/PopcornTimeTV/pull/15) to
[#18](https://github.com/Radiomyme/PopcornTimeTV/pull/18), reviewed, merged and fixed on every
platform; three fixes come with them. Checked with the unit tests, builds for the three
platforms and the Apple TV UI tests on the simulator, with local test files and recorded TMDB
answers. Not yet seen on a real Apple TV, iPhone, iPad or Mac.

**Skip Intro / Recap / Credits (Apple TV, iPhone / iPad, Mac)**
([#15](https://github.com/Radiomyme/PopcornTimeTV/pull/15))
- Files with chapters named for their intro, recap, credits or preview (« Intro », « Opening »,
  « OP », « Previously On », « Recap », « End Credits », « ED », « Preview »…, and their French,
  Spanish, Italian, German, Portuguese and Arabic names) offer « Skip Intro », « Skip Recap »,
  « Skip Credits » or « Skip Preview » while that part plays; the button jumps to its end.
  Matroska chapters are read from the file (also when they sit after the clusters, as the
  torrent downloads them), MP4 / MOV chapter tracks through AVFoundation. On the Apple TV the
  native player shows AVKit's contextual action, the VLC player a focused button that goes by
  itself after 10 s (Menu puts it away sooner); iPhone / iPad and Mac show it over the player,
  native and VLC alike.
- No button while a resume or a jump is waited for, during a fast-forward or rewind scan, nor
  with the « next episode » card (they share a place).
- Bounds keep a mislabelled chapter from skipping the story: an intro or recap within the first
  half and at most 5 min long, credits within the second half and at most 15 min long; a
  « Post-Credits Scene » is never skipped, and credits followed by one stay skippable instead of
  ending the episode. « Ending » alone is credits; « The Ending » or « Alternate Ending » is
  the story.
- When credits end an episode, the « next episode » card comes as they start (instead of the
  fixed « Next Episode Card » time), and its countdown runs that setting's length from there.
  Credits read before the file's length is known are taken back once it shows that something
  plays after them.
- External sources of intro times (a community base) can be plugged in behind a protocol
  (`SkipMarkerProvider`); none is enabled, the file's chapters work alone.

**Kids profiles and profile PINs (Apple TV, iPhone / iPad, Mac)**
([#16](https://github.com/Radiomyme/PopcornTimeTV/pull/16))
- A profile can be a **Kids profile**, with a maximum rating: All Ages (G, TV-Y, TV-G), up to
  PG (TV-Y7, TV-PG) or up to PG-13 (TV-14). It sees only the titles rated up to it on the Home
  (every shelf, the hero, Continue Watching), in Movies and Shows (the services' catalogues
  too), in Search, in « More Like This » (TMDB's related titles included), on a person's page,
  in the Watchlist and the Apple TV's Downloads; a title opened from a link (the Top Shelf, a
  `popcorntime://` link) opens only when it is rated for the profile, and says so otherwise. A
  title without a rating is hidden. Ratings are read in the US, UK, French, German, Canadian,
  Brazilian and Australian systems and as plain ages (« 12 », « 16+ »).
- Where the ratings come from: the title's source when it gives one (YTS, the Popcorn API), else
  TMDB with the user's TMDB key (`/find`, then the film's release dates or the show's content
  ratings: the US rating first, else the device's country's). They are kept in the Caches folder
  for every profile; a title TMDB has no rating for is asked again after 14 days. Without a TMDB
  key few titles are rated, and a Kids profile shows few titles (its editor says so). A list
  waits 4 s at most for the ratings it lacks; the Home, the related titles and the person pages
  are made again as they come.
- A profile can have a **4-digit PIN**: « Who's Watching? » asks it before opening the profile,
  and Manage Profiles before editing or deleting it (the Mac's Settings › Profiles too). Once a
  profile for everyone has a PIN, editing a Kids profile, adding a profile or giving a PIN to a
  profile without one asks a parent's PIN; a parent's PIN also opens the editor of any protected
  grown-up profile (a forgotten PIN). Deleting the profile in use never opens a protected one
  without its PIN. The PIN pad is buttons, so the Apple TV's remote works it; the Mac also takes
  the keyboard. Only a salted PBKDF2-SHA256 hash of the PIN is stored, in the profiles' list; a
  damaged hash opens nothing. A padlock marks a protected profile.
- Profiles saved by 5.5.1 and earlier are read as profiles for everyone, without a PIN: nothing
  to migrate. DEBUG: `-PTDebugProfilePINs "Alex:1234"` and `-PTDebugKidProfiles "Sam"`.

**Preview thumbnails while scrubbing (Apple TV)**
([#17](https://github.com/Radiomyme/PopcornTimeTV/pull/17))
- MKV files (the remux route) now have an HLS I-frame stream: the Apple TV transport bar shows
  a picture of the film while you scrub, fast-forward or rewind, as streaming apps do. Each
  thumbnail is the keyframe that opens a segment (one every ~6 s), copied from the converted
  video, so Dolby Vision, HDR10+, HDR10 and HLG keep their own codecs and range
  (`#EXT-X-I-FRAME-STREAM-INF` with the video's CODECS, SUPPLEMENTAL-CODECS and VIDEO-RANGE).
  iPhone / iPad and Mac get the same stream for their fast-forward and rewind.
- The thumbnails never read the torrent nor move the conversion: a part of the film that is not
  converted yet (not downloaded, skipped by a jump, deleted to save space) shows the nearest
  picture that is, so playback and the start are unchanged. A scan is no seek for the
  conversion until it stops, and a scan run to the end before the film's end is converted does
  not end the episode. Files without a known length (EVENT playlists), MP4 files played
  directly and VLC have no thumbnails. The user default `PTTrickPlayDisabled` (`YES`) turns
  them off.

**Related titles, cast and person pages from TMDB (Apple TV, iPhone / iPad, Mac)**
([#18](https://github.com/Radiomyme/PopcornTimeTV/pull/18))
- With a TMDB key (the one of the streaming services, Settings), a title's page takes from TMDB
  what Trakt gave until it refused the app's key: « More Like This » (TMDB's recommendations,
  its similar titles when none of them can be shown), the cast in billing order with photos and
  characters, a movie's directors and writers, a show's creators. A cast or crew member opens
  their page again on the Apple TV, and now on the iPhone, iPad and Mac too: their movies and
  shows, the most watched first, without talk shows, news, reality TV, adult titles or
  appearances as themselves. When TMDB does not answer, the page says so and offers Try Again.
  The IMDb ↔ TMDB ids come from TMDB (`/find`, once per title; external ids kept on disk).
- Without a key, or when TMDB does not answer, the page shows what the keyless sources (YTS,
  Cinemeta, TVMaze) give, as before; the people from these sources open no page, and a section
  with nothing stays hidden. A connected Trakt account is no longer asked first.

**Fixes (Apple TV, iPhone / iPad, Mac)**
- **HDR10+ without flicker**: in a file whose HDR10+ is written on some pictures only, each
  picture without it now carries the last one (until the next keyframe), so the TV no longer
  switches between HDR10+ and HDR10 from picture to picture. HDR10+ made from Dolby Vision is
  held for a whole shot instead of following each picture's levels: on the test file, 20 changes
  became none.
- **Choose the source**: « Choose Source » sits next to Play, in Play's long-press menu (Apple
  TV) and in a Continue Watching card's menu, also when Resume replays a remembered release. The
  release picked starts at the saved position without asking and becomes the one Resume replays.
- **Audio in the original version**: when the language chosen for the audio is not in the file,
  every player (Apple's, the remux, VLC) takes the title's original language, then the file's
  own default. A Matroska track without a language is no longer taken for English.

## 5.5.1

Fixes from a session on a real Apple TV. Its short form is shown once after the update
(`WhatsNewRelease.v5_5_1`). Checked with unit tests and on the Apple TV simulator; not yet seen
again on a real Apple TV.

- **Resume stays in Apple's player**: a file whose keyframe index stops before the end (it
  stopped 3 min early on a 4K release) sent every resume to VLC, even at 0:23. The index now
  serves up to its last keyframe; a position past it but near is reached by reading ahead, and
  only a far one goes to VLC.
- **Subtitles**: an OpenSubtitles file made for a cinema camera copy (TELESYNC, CAM…) now comes
  last, unless the played file is one; that was why the French subtitles came early. The
  automatic sync uses every embedded subtitle track as its reference, tries a frame-rate change
  only with good reason, and re-estimates as the film plays (measured on 38 real subtitle files).
- **Languages by type**: the original language decides what is anime, not the production country
  (an American-Japanese animated film is a cartoon); 3-letter language codes are understood.
- **VLC on Apple TV**: one Play/Pause press paused and resumed at once, which made the picture
  jump and the subtitles race; a press is now one toggle.

## 5.5.0

Its short form is shown once in the app after the update (`WhatsNewRelease.v5_5_0`).
Checked on the Apple TV simulator and with unit tests on a real Dolby Vision 8.1 file; an
independent decoder re-read all 719 frames of that file. Not yet seen on an HDR10+ TV.

**HDR10+ from Dolby Vision (Apple TV)**
- On a TV without Dolby Vision, a Dolby Vision 8.1 file with no HDR10+ of its own now plays in
  HDR10+: for every frame, the scene levels of its Dolby Vision metadata (L1 minimum, average and
  maximum, bounded by L6 and the mastering peak) become HDR10+ metadata (SMPTE ST 2094-40,
  one window, 400-nit target, a tone curve per scene). It follows Settings › Playback ›
  Dolby Vision 8.1: Automatic (HDR10+ when the TV has no Dolby Vision) or HDR10+. HDR10+ output
  needs an Apple TV 4K (3rd generation) or later and an HDR10+ TV; elsewhere it plays as HDR10.
  No public algorithm exists for this conversion: it is the app's own, from the published
  formats (dovi_tool, FFmpeg, ST 2094-40).

**Automatic subtitle sync (Apple TV, iPhone / iPad, Mac)**
- Subtitles downloaded from OpenSubtitles are lined up with the film on their own, for MKV
  files (the remux route). The reference is an embedded text subtitle track of the file when
  there is one (any language, never a forced-only or commentary track), else the speech heard in
  the audio's centre channel (AC-3, E-AC-3, AAC). A masked cross-correlation finds the offset,
  and a 25 / 23.976 fps difference, after a few minutes of playback; it is applied only when the
  match is clear and moves more than 0.15 s, then refined once. The corrected file is served and
  the player reloads in place, keeping the position and the chosen tracks. Settings ›
  Automatic Subtitle Sync turns it off. Checked with unit tests (synthetic films, real fixtures)
  and on the Apple TV simulator, where a file shifted by −2.0 s was set right (+2.04 s found).

**Languages by content type (Apple TV, iPhone / iPad, Mac)**
- Each profile chooses its audio and subtitles for three kinds of titles: movies and shows,
  cartoons (animation not from Japan) and anime (Japanese animation). Audio is Automatic (as
  before), the original version or a language; subtitles are Automatic, Off or a language. The
  choice feeds the release ranking and the player's audio and subtitle picks for that title.
- A title's kind and original language come from the metadata the app already loads
  (Cinemeta's genres and country, TVMaze's type and language, YTS's and TMDB's original
  language). YTS's « Animation » tag alone is not trusted. When the original language is unknown
  (a country with several languages and no source), the original version falls back to
  Automatic and the log says why. Nothing is fetched for a profile that keeps every kind on
  Automatic.
- « Your Languages » is asked once per profile at its next launch, after the release notes and
  « Who's Watching? »; « Later » keeps everything on Automatic. Settings › Profiles ›
  « Languages by Type » changes it at any time.
- Checked with unit tests and on the simulators (Apple TV, iPhone, Mac); not yet seen on a real
  device.

**Subtitles made for your file (Apple TV, iPhone / iPad, Mac)**
- Once the start and the end of the file are downloaded, its OpenSubtitles fingerprint
  (moviehash) is looked up: a subtitle made for this exact file wins its language. Otherwise the
  subtitle whose release name matches the torrent's (group, source, resolution, edition) comes
  first, and one that ends past the film or was made for another frame rate is set aside. A
  better file found during playback replaces the one shown (MKV: served again, the player
  reloads in place; MP4: switched live; VLC: at the next load). With nothing known about the
  file, the choice is the same as before.

**HDR10+ signalling (Apple TV, iPhone / iPad, Mac)**
- A stream whose frames carry HDR10+, its own or converted, is announced as HDR10+ to the player
  (`SUPPLEMENTAL-CODECS` with the `cdm4` brand, as Apple asks since 2024).

## 5.4.1

Its short form is shown once in the app after the update (`WhatsNewRelease.v5_4_1`).
Seen on the Apple TV simulator (tvOS 26.5) with a local test file; not yet on a real Apple TV.

**Dolby Vision 8.1 (Apple TV, iPhone / iPad, Mac)**
- A new setting, Settings › Playback › Dolby Vision 8.1, for profile 8 files with an HDR10
  base layer: **Automatic** (the default: Dolby Vision when the TV takes it, else HDR10+, which
  is HDR10 on a TV or a file without HDR10+), **Dolby Vision**, **HDR10** (the Dolby Vision and
  HDR10+ per-frame metadata are dropped: a steady picture on TVs that pump or flicker) or
  **HDR10+**. The setting shows the HDR formats detected for the TV (« Your TV: Dolby Vision,
  HDR10, HLG. »); tvOS has no way to tell HDR10+ support. Profiles 8.4 and 5 stay Dolby Vision.

**Audio tracks**
- A track picked in the player's Audio menu now restarts the item on that track at the same
  position: tvOS sets the HDMI output (passthrough, Dolby Atmos) up for the track an item starts
  on. A rebuild of a stuck item keeps the track being heard; it used to go back to the file's
  default language.

## 5.4.0

Their short form is shown once in the app after the update (`WhatsNewRelease.v5_4_0` in
`PopcornTime/UI/Shared SwiftUI/WhatsNew.swift`; keep the two in step). This release is built
on the work of [RougeCiel](https://github.com/RougeCiel): the pull requests
[#9](https://github.com/Radiomyme/PopcornTimeTV/pull/9) to
[#14](https://github.com/Radiomyme/PopcornTimeTV/pull/14), reviewed, merged and then reworked
to the app's design and rules on every platform, and
[#6](https://github.com/Radiomyme/PopcornTimeTV/pull/6) to
[#8](https://github.com/Radiomyme/PopcornTimeTV/pull/8), merged after 5.3.0 (the streaming
services, Menu to Home, the Xcode 26.2 build). Seen on simulators and on a Mac, with recorded
answers and a made-up TMDB key; the streaming services also on the Apple TV simulator against
TMDB itself with a real key (2026-11-21). Not yet on a real Apple TV, iPhone, iPad or Mac.

**Profiles — « Who's Watching? » (Apple TV, iPhone / iPad, Mac)**
([#12](https://github.com/Radiomyme/PopcornTimeTV/pull/12))
- **Who has what**: up to five profiles, each with a name and an avatar, and its own watched
  marks, playback positions and Continue Watching (the release to resume included), watchlist,
  new episodes already seen, preferred audio and subtitle languages, taste and recent searches
  (iPhone, iPad). A play is saved into the profile that started it, even when another one is
  picked meanwhile. No platform offers a Trakt sign-in any more (Trakt refuses the app's key);
  an account signed in with an earlier version belongs to the main profile, and a Trakt answer
  goes to the profile that asked for it. The Home's languages and shelves, the streaming
  services and TMDB key, the quality and Up Next settings, the subtitle appearance and encoding,
  the downloads and the caches stay the device's. The Top Shelf reads no user data (the
  extension cannot read the app's), so nothing changes there. There is no Kids profile and no
  PIN.
- **Where**: « Who's Watching? » at launch once the device has two profiles, asked once per run
  (not for a link opened from the Top Shelf: the last profile watches it; a link that comes
  while it asks opens after the pick); Settings › Profiles › Switch Profile, whose Manage
  Profiles adds, renames, changes the avatar of or deletes one. On the Mac: Settings › Profiles,
  the first pane (Use, edit, Your Preferences), and Popcorn Time › Switch Profile… (⇧⌘P), which
  asks over the window in front; a profile in use is not deleted while a window plays.
- **The design**, redone after the merge on every platform: quiet dark glass and the system's
  controls; avatars are circles of one calm tone each; on the Apple TV the focused circle lifts,
  rings in white and casts a shadow as a poster does, and the profile in use carries a check;
  the editor is a glass card on the Apple TV, a form sheet on iPhone and iPad, a Settings sheet
  on the Mac; no motion under Reduce Motion.
- **Nothing to migrate by hand**: the history from before profiles becomes the main profile's,
  under the very keys it was stored with (nothing is copied, an older build still reads it). The
  main profile can be renamed, not deleted; the others keep their keys behind their own prefix
  (`profile.<id>.…`), and deleting one removes them and its Trakt credential.
  (`ProfileManager` in PopcornKit; `Library.shared` is the active profile's library.)

**« For You » and Your Preferences (Apple TV, iPhone / iPad, Mac)**
([#13](https://github.com/Radiomyme/PopcornTimeTV/pull/13))
- **Each profile's taste, learnt on the device**: what a profile finishes, starts, gives up on
  (under a quarter and not resumed for two weeks) or adds to its list teaches its genres,
  decades, movies or shows and people; the audio and subtitle languages it picks in any player
  (VLC, the native player and its own menus, on every platform) and the quality it plays teach
  its habits. Recent activity counts more (a weight halves every 60 days); the same play saved
  again is counted once. No server, no account. (`ProfileTaste` in PopcornKit.)
- **« For You » on the Home**, near the top, after Continue Watching: the page's own titles (the catalogues,
  the Top 100s, the genres; not the shelves hidden in Settings › Home) ranked for the profile,
  in the genres it likes, leaving out what it watched, began or listed. It appears once enough
  is learnt and can be hidden in Settings › Home.
- **Settings › Profiles › Your Preferences** shows what was learnt (genres, movies or shows,
  decades, people, audio, subtitles, quality) and resets it; on the Apple TV the card asks in
  place. Deleting a profile deletes it. The quality is learnt and shown, not applied: the
  automatic quality stays a device setting.

**Languages (Apple TV, iPhone / iPad, Mac)**
([#10](https://github.com/Radiomyme/PopcornTimeTV/pull/10))
- **Releases in your language first**: the language of a release is read from its name (after
  the title, so *The French Dispatch* is not French) and from Torrentio's flags; subtitle
  notations (VOSTFR, Multi-Subs, CHS / CHT) are not audio. Inside a resolution, clean releases
  the connection can carry come first, then the active profile's audio language, then a likely
  match (a bare MULTi for French); a CAM or a 1-seed dub never goes above a healthy release.
  Torrentio keeps up to two releases per resolution in that language beside its usual three.
  English, the catalogue's own language, lifts nothing: it only puts other languages' dubs
  below the originals.
- **One quiet tag** in the quality pickers: « FR » (the language's code) or « MULTI », last on
  the Apple TV rows, leading the details line on iPhone, iPad and Mac; VoiceOver reads « Audio
  in French ». Nothing without a preference.
- **Automatic, None or a language**: Settings › Audio Language and Subtitle Language offer
  « Automatic », named with what it stands for (« Automatic (French) »): the language the
  profile picks most in the players (four times out of six, say). « None » stays none, and a
  learnt subtitle language is not turned on for audio already in that language, nor for audio
  of no known language. New profiles and fresh installs start on « Automatic »; an update from
  5.3.0 keeps its « None » until « Automatic » is chosen. The same rule reads the setting on
  every platform, the iPhone and iPad included.
- Dubbed season packs are kept for an episode on the Mac only, until one has played on an Apple
  TV with bounded storage.

**Choosing the source (Apple TV, iPhone / iPad, Mac)**
([#14](https://github.com/Radiomyme/PopcornTimeTV/pull/14), by
[RougeCiel](https://github.com/RougeCiel), rebuilt on the 5.4.0 rules)
- **Floors that follow the bitrate**: the seeds a release needs before it starts quickly grow
  with its estimated bitrate (up to four times its resolution's floor): a 73 Mb/s UHD remux
  needs 132 seeds where a 27 Mb/s UHD encode needs 50. Without an estimate (size or runtime
  unknown, a season pack) the resolution's floor, as before.
- **Comfortable swarms first**: at a resolution, a release with three times its floor comes
  before one just over it, whatever their picture (an HDR10 release with 800 seeds before a
  Dolby Vision one with 46: announced counts are often days old). Peers count a third of a
  seed, never more than the seeds themselves.
- **Your language, with enough seeds**: a release in the preferred audio language needs half
  its floor (at least 3) to come first; a French release with 3 seeds no longer beats a
  healthy MULTi one. The 5.4.0 rules stay: never a CAM, a release the display can't show or
  one too heavy for the connection because of its language, and never a dub in another
  language.
- **Settings**: Auto Select Quality offers Quick Start, Balanced, Best Picture and Always
  Ask, each with its sentence. Highest and Lowest are gone: a device set to Highest now uses
  Best Picture (the best picture among the sources shared widely enough), one set to Lowest
  Quick Start (the most shared source), converted at launch. Maximum Resolution (No Limit, 4K, 1080p,
  720p) keeps the automatic choice at or under it, the other sources stay in the lists;
  Prefer Your Language, under Audio Language, lets a higher resolution in another language
  win. They are the same on every device and for every profile (they are about the screen
  and the connection).

**Apple TV**
- **One search** ([#11](https://github.com/Radiomyme/PopcornTimeTV/pull/11)): no more Movies /
  Shows / People scope bar. A query searches both catalogues at once and shows a row of movies
  and a row of shows under the keyboard, together once both have answered, so a late answer
  never moves the focus; a catalogue that failed is said under the other with Try Again. People
  are left out: Trakt, their only source, refuses the app's key. The native search keyboard
  stays.
- **Player options** ([#9](https://github.com/Radiomyme/PopcornTimeTV/pull/9)): the Subtitles
  and Audio lists scroll without stutter, open on their checked row (the language, the delay,
  the encoding, the sound), and reused rows no longer keep a dark text or icon.
- **The quality chooser**: rows that fit (44 characters at most, the quality always readable),
  sizes in the interface's units (« 9,1 Go » in French).
- **Downloads**: the Downloads page is rebuilt in the Glass style. A download in progress
  shows its share in large type, its speed, the time left and how much is on disk, over a bar
  as wide as the row (the app's red, grey when paused); a failed one stays listed with its
  reason in the interface's language (« Échec — espace insuffisant (1,9 Go à libérer) »), with
  Try Again. Finished downloads are a shelf of posters. Select opens Pause, Resume, Try Again,
  Play or Delete (asked first; deleting frees the disk), Play/Pause on the remote pauses or
  resumes, and Pause All / Resume All sit by the title, over a gauge of the space downloads
  take and the space left. The progress is saved every 5 % or 30 s and when the app leaves
  the screen, so a relaunch shows it; what was downloading when the app quit starts again,
  what was paused stays paused; folders left by an old download are removed at launch; a
  release larger than the free space is refused with the sizes before it starts. The Download
  button of a title page opens the same choices instead of pausing silently. The Downloads
  icon carries its count in a small disc that leaves the arrow visible.
- **Menu at a tab's first screen goes to Home**
  ([#8](https://github.com/Radiomyme/PopcornTimeTV/pull/8)); Menu on Home leaves the app, as
  before.

**Browse by streaming service (Apple TV, iPhone / iPad, Mac)**
([#7](https://github.com/Radiomyme/PopcornTimeTV/pull/7))
- **What it needs**: your own free TMDB key (themoviedb.org › Settings › API), with the country
  and the services to offer (Netflix, Amazon Prime Video, Disney Plus and Apple TV until you
  choose). Without a key the app looks and behaves as in 5.3.0, apart from that Settings
  section.
- **Where the key goes**: one field takes the v3 API key or the v4 read access token, whichever
  you paste. What is pasted is cleaned: spaces and line breaks, quotes, invisible marks, a
  leading « Bearer », a whole `Authorization: Bearer …` or curl header line, `api_key=…` or an
  address that carries it, the « API Key » label copied with it. TMDB checks the key before it
  is kept; a key TMDB refuses is not stored, one saved while TMDB does not answer is kept and
  tried at the next request. Once saved it is never shown again, only its state (Set, Refused,
  Not Set); it stays in the app's preferences on that device (no iCloud, no Keychain).
  - **Apple TV**: **Settings › Streaming Services**, typed or pasted from the iPhone; the key
    sheet shows a QR code that opens TMDB's API page on a phone (the page, never the key) and,
    once a key is stored, **Check Again**.
  - **iPhone / iPad**: **Settings › Streaming Services**, under the Home sections: the key screen
    (Paste, Save, Check Again, Remove Key, a link to TMDB's page in Safari), the country list
    and the services list.
  - **Mac**: the **Streaming** tab of Settings (⌘,): the key sheet (⌘V or Paste, Return saves,
    Escape closes), the Country menu and the Services sheet.
- **The services offered** are TMDB's for your country, the most watched first: the
  subscription and free ones, not the stores (Apple TV Store, Amazon Video, Rakuten TV, YouTube,
  Canal VOD…), whose lists would be titles they rent or sell. A service's page lists the titles
  watched there with a subscription, for free or with ads. Amazon Prime Video is the
  country's own (TMDB numbers it differently in the United States, the United Kingdom, Germany,
  Austria and Japan), even before Settings has listed a new country's services, and choosing
  another country turns the services chosen into that country's, leaving out the ones it does
  not have.
- **The Services row** on Home, under Continue Watching: picking a service shows a page filtered
  on it — its popular, recent and top rated movies and shows in your country, placeholders while
  they come, « No results » when it lists nothing, an error with Try Again when TMDB does not
  answer, or saying so when TMDB refuses the key (Settings then shows the key as refused);
  « All », or Menu at the top of the page on the Apple TV, brings the usual page
  back. The choice lasts the session; hiding the row in Settings › Home shows the usual page.
  The row and the filtered page are the same on iPhone, iPad and Mac (a tap, a click, Return or
  Space on a card; the Mac's keyboard cursor walks the cards).
- **The Service filter** of the Movies and Shows grids, after Sort and Genre (Apple TV only for
  now: the iPhone, iPad and Mac grids do not have it yet): the grid lists the service's titles,
  with the sorts and genres its lists can follow.
- **What it is not**: the services' own apps or streams. Popcorn Time plays these titles from
  its own sources, as any other title. What each service offers comes from JustWatch, through
  TMDB; this product uses the TMDB API but is not endorsed or certified by TMDB.

**Everywhere else**
- **Search**: a title no catalogue has now says « No results », not a connection error: a list
  is an error only when its required source failed (every platform).
- **Mac**: the quality sheet in the app's red, its details in the interface's language
  (« 189 sources · 6,29 Go »); the Settings window opens on Profiles; the Home and Streaming
  panes' list sheets fit the window.
- **The tvOS build with Xcode 26.2** ([#6](https://github.com/Radiomyme/PopcornTimeTV/pull/6)):
  PopcornKit's module verifier is off (it rejected the CocoaPods search paths) and a local name
  that hid a method is renamed.

**Tests** (see [Tests](docs/TECHNICAL.md#tests))
- Unit tests for the profiles (`ProfileManagerTests`: the migration, a 5.3.0 install and a
  downgrade, real defaults, switching, separation, deletion, a late Trakt answer), the taste and
  « For You » (`ProfileTasteTests`), the release languages (`ReleaseLanguageTests`), the search
  session (`SearchSessionTests`), the language settings' three states, What's New, the source
  pick (#14), the retired quality choices and the downloads' status lines
  (`DownloadsCatalogTests`): 1,029 unit tests.
- Apple TV UI tests: `ProfilesUITests` (the launch picker, switching from Settings, Menu, the
  editor, links held, « For You » and Your Preferences) and Search in rows, its failures and a
  focus that stays, `DownloadsUITests` (the page, its actions, a delete, Pause All) and the
  new Settings rows; 98 tests.

**Known limits**
- **Devices**: nothing of 5.4.0 ran on a real Apple TV, iPhone, iPad or Mac.
- **Profiles**: no Kids profile and no PIN; the Top Shelf is the same for everyone; the Apple TV
  and the native Mac app keep no recent searches; the subtitle appearance is the device's.
- **Taste**: learnt only from what is played or listed on this device; the quality is shown,
  not applied.
- **Streaming services**: the Service filter is on the Apple TV grids only.
- **Downloads**: on the Apple TV only (the iPhone, iPad and Mac apps have none); checked with
  made-up downloads, never with a real one.

## 5.3.0

The same notes are shown once in the app after the update (`WhatsNewRelease.v5_3_0` in
`PopcornTime/UI/Shared SwiftUI/WhatsNew.swift`; keep the two in step). Timings below were
measured on simulators with a seeder on 127.0.0.1, unless said otherwise: they are upper bounds
of single runs on a shared machine. One session ran on a real Apple TV 4K with real swarms
(see [On a real Apple TV 4K](#on-a-real-apple-tv-4k-2026-11-16) below); what changed after it
ran on simulators and on the test rig only.

**Home and pages (Apple TV, iPhone / iPad, Mac)**
- **A Home screen** the app opens on: the featured releases up top (logo, formats, Play / More
  Info / Watchlist), then Continue Watching, new episodes of your shows, trending movies and
  shows, new in 4K, the Top 100 movies and shows, your Watchlist and your
  genres; "See All" at the end of a shelf. The Top 100 movies and shows are The Pirate Bay's HD
  movies and episodes seeded the most right now (its 48-hour lists are no longer used: for movies,
  mostly old re-encodes), ranked by the seeders of all their releases, including those The Pirate Bay lists
  without an IMDb id when their name matches a known title and year; theater copies and
  screeners (CAM, TS, TC, « HQ Pre », DVDScr…) are left out, in the Top 100 grid too. It paints at once from the last visit's lists, then refreshes; an offline launch says
  how old the lists are, an error page offers Try Again. **Settings › Home** picks the content
  languages and the shelves shown, and whether the new episodes of your shows are asked of
  Cinemeta in one request (public ids, no account) or show by show of TVMaze.
- **Pages that open at once**: a title's page shows what its poster knew at once, then fills
  in; the sources arrive one by one (tvOS simulator: on screen 137 ms after the press instead of
  1,791 ms, medians of five). Play pressed before the sources is kept and runs when they are in,
  with the rules of an episode's sources (3 s deadline, 12 s at most); Menu / Cancel drops it. A
  focused (Apple TV) or hovered (Mac) poster asks its page ahead.
- **One rating everywhere**, and on the cards the two best formats (Dolby Vision, then HDR, 4K,
  Atmos) whatever the row; a source's working title ("Untitled … thriller") is not printed;
  English summaries are marked "(in English)" when the app is in another language.

**Resume and playback**
- **A film that is still downloading resumes natively**: the remux conversion jumps to the
  saved position (by the file's keyframe index), the torrent downloads that part first, and
  « Resuming at 1:40:00… » (in a dark capsule, readable on a bright picture) shows until the
  picture is there; after a second it adds how much of the media needed there is downloaded and
  the download rate (« Resuming at 1:40:00 — 45% · 9.6 MB/s »; the share never goes back and
  stays at 99 % until the media is written; seen on the Apple TV simulator, in French; iPhone /
  iPad and Mac compiled only): 5.3 s from the answer to the first frame (Apple TV simulator),
  4.7 s (iPhone simulator), 5.5 s (Mac). On a real Apple TV, a 7.7 GB Dolby Vision 8.1 + E-AC-3
  Atmos MKV resumed natively, its first frame 5.7 s after the answer (5.3.0's first device run);
  in the session of 2026-11-16 a decided « Resume » took 158.9 s (see the known limits). What
  the jump skipped is a *hole*: listed in the playlist, written when playback comes back to it.
- **Apple TV: rewinds and far jumps stay native too**, also on a real Apple TV 4K (session of
  2026-11-16: the rewind in pause played at the chosen point 8.7 s after the click, three far
  jumps landed in 6.7 to 19.8 s, never through VLC): into a hole, the conversion jumps there and
  the film starts again at the chosen point by itself, ≈ 10 s on the simulator. The target is the one the remote's gesture gives AVKit's navigation delegate (`UserNavigationTarget`
  in `PopcornKit/Managers/Playback/UserNavigation.swift`), whatever the player's clock still
  reads; if tvOS doesn't tell the app, a request for a hole behind the playhead is taken as a
  seek there (`HoleRequestRule`); a failure of the old item meanwhile (-12889) is recovered at
  the target, and the player is no longer paused during the wait, so further presses are still
  seeks and the last one wins; if AVPlayer gives up on its held seek and puts its clock back
  where the move came from (with no failure), the wait stays at the target. This fixes the
  freeze seen on a real Apple TV in 5.3.0's first device run (pause, rewind ~10 minutes, click:
  a silent spinner and a dead transport bar): in the session of 2026-11-16 the same gesture
  (pause, about 15 minutes back, click) played at the chosen point. A press made while the
  previous one's seek is still held keeps the newest target (`navigation chained on the pending
  one`; before, the second of two quick +10 s presses was dropped as "went elsewhere", seen on
  the device; the fix is covered by unit tests, the rig only showed no regression). On iPhone and Mac rewinds and far jumps were checked on the
  fix branch only, not on the merged tree, and a move made while paused stays paused at the
  target (Play resumes there), as AVKit does. With **bounded storage**, a
  rewind past what is kept is blocked with « This part hasn't been downloaded (limited
  storage). »: nothing is downloaded again and nothing goes to VLC.
- **A late jump wait is made known to the torrent engine** (full storage mode only): the
  conversion reads the file from disk, so PopcornTorrent, which rescues only the readers of its
  own HTTP server, never treated the piece it waited for as late, and slow peers could keep its
  blocks for minutes. When a jump's wait has read nothing for max(8 s, twice the time the
  missing bytes need at the current rate), the app asks the engine's own server on 127.0.0.1 for
  small ranges of the missing pieces (two requests at most; the next one as soon as one is on
  disk; the piece the conversion is stopped on even past the share's end, inside the keyframe's
  Cluster it reads whole), so that the engine takes those pieces as waited for, until the jump's
  first two segments are written (`[Resume] jump wait late`). Proven on the loopback rig with
  synthetic slow peers: 150–263 s without it, 20–28 s with it (8 runs, before the last
  adjustments), 19.4 to 21.3 s with the final code (3 runs), 12.8 s and no request on a healthy
  swarm; a held piece past the share's end is covered by unit tests only; not yet run on a
  device. Known cost: a rewind made
  during an already-late wait is 1–4 s slower (the engine keeps a cancelled request's waiter
  for a few seconds; only an engine change can end that).
- VLC remains the last resort only (a file without a keyframe index, a codec Apple can't
  decode); the resume question says so when it happens. A crash of VLCKit after « Start from
  the beginning » on Apple TV is fixed.

**Episode chaining (Apple TV, iPhone / iPad, Mac)**
- **The Next Episode card** comes 60 s before the end of an episode by default (Settings ›
  Next Episode Card: 30, 45, 60 or 90 s, at most a third of a short episode); the next episode
  still starts at the end, or on *Play Now*. The card shows the episode, the release
  line (« 1080p HEVC · same pack », « · same group », « · same quality ») and a countdown. Apple
  TV: *Play Now* (focused), *Back to the Video*, *Choose Version*; iPhone / iPad and Mac: *Play
  Now*, *Cancel* and *Choose Version* in the "…" menu (Mac: Return plays, Escape closes the card,
  not the player). On Apple TV, *Play Now* / *Continue* are ignored during the card's first
  second on screen: on the device the next episode started the instant the card appeared, most
  likely from a press still made to skip ahead (AVKit's own didAccept is not held back; the
  `outcome accepted (…, card up N s)` line will tell next time). Menu, *Back to the Video* and
  *Choose Version* are never held back; iPhone / iPad and Mac have no such guard. At the end of the countdown the next episode starts in the same release: the
  same season pack when it holds it, else the same group at the same definition, else the same
  quality class, native releases first; the quality picker is not asked again. The finished
  episode's stream is stopped and its data deleted before the next one starts. When the length
  is unknown, an "Episode finished" card with 10 s comes at the end instead.
- **« Still watching? »** after three episodes chained with no action.
- **Resume replays the release you were watching**, with no « Resume at … ? » question (a native
  jump); if it has no peer after 20 s, « Choose another source » is offered; choosing it, or a
  failure of the stream, forgets that release (on Mac the offer alone does). The Home's "Next episode" cards replay the same pack without asking.
  The release keeps its name and details on Resume: it is looked up in the title's list by its
  exact link, then by its info-hash, else the remembered release is used (on the device the
  short link of the remembered release matched nothing, so the stream ran with a nameless
  release and saved it back without its name).
- **Settings › Autoplay Next Episode** (« Enchaîner les épisodes »), on by default on the three
  apps: off, the card and the end card wait for a press.
- **Settings › Next Episode Card** (« Carte Épisode suivant »): 30, 45, 60 (default) or 90 s
  before the end, on the three apps.
- The plan (which release, which file) is made at the start of the episode, before the card;
  the `[UpNext]` lines tell it (see [Logs](docs/TECHNICAL.md#logs)).

**Grids and artwork**
- **Grids that really sort**: each sort its own list, each catalog its own genres, the first
  page painted at launch from the last visit; a page that fails offers Try Again under the
  posters instead of ending the list.
- **Lighter artwork** (`ArtworkPipeline`): posters fetched at the size they are drawn and
  kept on disk: Shows · Recently Added grid on Apple TV 8.4 MB → 0.32 MB
  (−96 %), Movies 832 KB → 235 KB (−72 %), the Mac's 21 posters 1.54 MB → 0.45 MB; 0 bytes at the
  next launch. Old movies' posters no longer stay grey (metahub, then YTS's medium poster, when
  the proxy says nothing).

**Apple TV**
- **Richer grids**: six posters per row, the sort and genre in one header line, 4K / New / New
  Episode / watched / progress marks, under every poster its year, rating and formats, and under
  the focused one its title.
- **The Top Shelf**: with the app in the top row, the Apple TV home screen shows the latest
  releases full screen with their details and Play / More Info (see
  [The Apple TV Top Shelf](docs/TECHNICAL.md#the-apple-tv-top-shelf)).
- Home: a clear white focus ring on the cards, the main button in neutral glass (white when
  focused, no longer red), a top panel whose title no longer jumps, no empty screen at launch,
  collage backdrops left out; pages without the empty grey chip and without the tab bar sliding
  over them; genres in French in French.
- A Continue Watching card keeps the focus when Movies or Shows appears or reloads: Down pressed
  before the tab has finished appearing no longer lands on the card and then jumps to the first
  poster (a defect since 4.2.0).

**iPhone / iPad**
- The Home screen in a tab, the Next Episode card above the playback bar, Settings › Home and
  Autoplay Next Episode; the iPad's landscape carousel no longer shows the previous page under
  the sidebar.
- The app is also in Italian, Spanish, Arabic and Brazilian Portuguese (translations not
  reviewed by a speaker; What's New is in English in these languages).

**Mac**
- Home first in the sidebar (⌘1), the Go and Playback menus, ⌘R; the rank of a Top in "See All"
  is a badge in the corner instead of covering the poster's printed title; no ghost text under
  the window's bar; a black first paint instead of grey; window restoration off, with a safety
  net that opens a window when the app has none.

**Tests** (see [Tests](docs/TECHNICAL.md#tests))
- Unit tests for the Home feed, the library, the artwork pipeline, the native resume and jumps
  (`RemuxResumeEngineTests`, `RemuxJumpIdentityTests`, `RemuxSequentialGoldenTests`,
  `ResumeStartTests`, `VLCResumeWatchTests`), the jump wait's share on screen and its requests
  to the engine (`JumpWaitProgressTests`, `RemuxWaitNudgeTests`), the navigation rules
  (`UserNavigationTests`), episode chaining (`UpNextPlannerTests`, `UpNextSessionTests`,
  `UpNextCountdownTests`, `UpNextResumeReleaseTests`, `RememberedReleaseTests`) and
  What's New (`WhatsNewTests`). Apple TV UI tests for Home, the grids and the Next Episode card,
  and a Siri Remote script replayed on the player over a loopback torrent
  (`tools/remote-rig/fx-run.sh`).

#### On a real Apple TV 4K (2026-11-16)

One session of 5.3.0 on the user's Apple TV 4K: a Debug build, real swarms, one launch (its
console has 849 lines; `[Start]`, `[Measure]`, `[Resume]` and `[UpNext]` lines quoted here).
- **The Home** painted from disk in 58 ms (`[Measure] home paint from disk: yes in 58.0 ms (15
  shelves)`; a Debug build on an Apple TV 4K, not the Release build on an Apple TV HD the limit
  below asks for). The Top Shelf's *More Info* and *Play* opened the page and started the stream.
- **Starts**, Play to first frame: 14.0 s to 95.1 s (a 2160p Dolby Vision film with 256 KiB
  pieces 14.0 s, of which 7.7 s engine buffer and 5.8 s metadata; one with 4 MiB pieces 40.6 s;
  episodes of a 4K season pack with 8 MiB pieces 95.1 s and 39.6 s), most of it the engine's
  start buffer on the large-piece torrents; the conversion then took 0.2 to 1.3 s. **A chained episode** (the next one of the same
  pack, from the card) started in 39.6 s.
- **Jumps**: three far jumps landed in 6.7, 13.8 and 19.8 s; **the rewind in pause** (about 15
  minutes back) played at the chosen point 8.7 s after the click; « Resume » from a show's page
  started without the question.
- **Everything native**: every start, jump and the chained episode went remux → AVPlayer, with
  no VLC line in the console. The two films declared Dolby Vision 8.1 and E-AC-3 16/JOC (Atmos)
  to the player. The season pack (the chained episode, the slow « Resume » and the 6.7 s and
  13.8 s jumps) was HDR10 with AC-3 5.1, so episode chaining with Dolby Vision or Atmos was not
  seen on the device.
- **What it found** (changed since, on simulators and the test rig only): the decided « Resume »
  at 40 % of a 12.5 GB episode with 8 MiB pieces took 158.9 s to its first frame, 110 s of it
  under a bare « Resuming at 22:35… »; on that resume the release lost its name; the Next Episode
  card was accepted the instant it appeared (most likely a press still made to skip ahead; the
  console of 5.3.0 does not tell which path accepted); the user asked
  for the card earlier than 30 s, and for The Pirate Bay's Top 100 instead of the 48-hour movie
  Top.
- **Not covered by the session**: the touch-surface swipe rewind, the resume question on a film,
  a countdown running to its end, What's New on a second launch (no `[WhatsNew]` line then),
  the HDR / Dolby Vision and Atmos badges of the TV and receiver, any iPhone, iPad or Mac
  device. **Everything changed after it** — the share and rate on screen during a wait, the
  card at 60 s and its setting, the press guard, the release kept on « Resume », the wait made
  known to the engine, the Top 100 movies and shows — **ran on simulators and the test rig only**.

**Known limits**
- **Devices**: besides the Apple TV 4K session above, nothing ran on a real device: no iPhone or
  iPad, no Mac other than this one, no Apple TV HD, no tvOS 17 to 25, no macOS 14 or 15. Not
  seen on a device: the Siri Remote on the Next Episode card, a countdown run to its end, a
  touch-surface swipe (the simulator's remote only clicks). Release builds of the three apps
  compile, carry no `-PTDebug…` hook and were launched on the tvOS simulator only.
- **Resume**: a file without a keyframe index (Matroska without Cues) can't resume fast: VLC
  reads it up to the point, under « Resuming at … », and offers after 30 s to keep waiting or
  start from the beginning. On iPhone and Mac that VLC state and its offer were never seen on
  screen. Re-aiming a real torrent adds 2.6 to 6.9 s (diagnosis). On torrents with very large
  pieces (8 MiB) the engine's start buffer alone took 36 to 90 s on the device (it waits for
  20 pieces at the head and 1 or 2 at the end, whatever the film's bitrate; 44.6 s before the
  slow « Resume » below): unchanged, the engine is frozen. The slow decided « Resume » of the device session (158.9 s): its cause, the
  engine not treating the conversion's blocking piece as late while slow peers hold its blocks,
  was shown on the rig and is answered by the app (see « A late jump wait is made known to the
  torrent engine »); that answer has not run on a device yet. Its lateness counter restarts each
  time the conversion reads a little further, so a wait that crawls one piece every few seconds
  is never helped. A « Resume » whose seed is slower than the film no longer goes to VLC after 8 s
  when the keyframe index is read and only the first segment is still to come (a slow head): it
  waits, native (seen twice on the rig before the fix, `index not on disk … after 8 s`).
- **Rewinds (Apple TV)**: after a click, the old item may play about 2 s at the target before the
  new one replaces it, so a few seconds are replayed where a jump lands (on the device the new
  item went back 1.7 s; the replacement is kept on purpose: an old item can go on with its
  sound while its picture is frozen); Pause during the wait of a rewind or a far jump takes
  « Resuming at … » and its spinner away (the pause shows as a pause; Play brings the wait back:
  before, « … — 100 % » stayed over a spinner for minutes on the rig); after a blocked
  rewind (bounded storage) AVKit restarts playback by itself at the start of what is kept. The
  server-side net only sees holes *behind* the playhead (a paused forward move that tvOS doesn't
  report is not caught). A press while the resume's item is put in place, before its start seek
  (the player has no clock yet), is not a move: AVKit's own seek is sent to the resume point
  (`[Resume] navigation to … while the resume's item is put in place — ignored`; before, it sent
  the film to 0:00 once on the rig). On iPhone the net is the only source of the target; on Mac it is not
  wired (the player's clock shows the target there). Remote presses made during the black
  « Resuming at … » cover of a decided start are ignored (the start goes to the remembered
  point).
- **Episode chaining**: the Next Episode card can stay up over a slow-download recovery near the
  end; a rewind after the end does not cancel the 10 s end card; on Mac a scrub into the last
  0.75 s inside a hole can start the next episode during the jump wait; the AVKit transport bar
  can cross the card while playback stalls; the remembered release is forgotten at 20 s on Mac
  but only on « Choose another source » or a failure on Apple TV and iPhone. Apple TV, while
  AVKit's Next Episode card is up: Play/Pause neither pauses the film nor stops the countdown,
  left / right go to the card's buttons (not the transport bar); *Play Now* / *Continue* are
  ignored during the card's first second on screen (`[UpNext] Play Now ignored: card up 0.4 s`),
  but a Select pressed while AVKit is still bringing the card in (about 1.5 s on the simulator)
  may go to the player: once it paused the film instead (the countdown then stayed frozen). The
  cards of before 5.3 that the VLC player still shows (no session) stay at 30 s, without the
  guard. A chained episode restarts its stream: 39.6 s on the device for a 4K pack with 8 MiB
  pieces. A change of the card's setting applies from the next episode. *Back to the Video* (or Menu on
  the card) dismisses it for that episode: it does not come back, and at the end the player
  closes as before 5.3 instead of starting the next one; with the card at 60 to 90 s that
  dismiss falls in the episode's last scene more often (a decision left open). The card at 60 s and the
  guard were tried only with 3-minute test episodes from a local seeder.
- **Home, pages, artwork**: a card can announce a format (Dolby Vision) that the page's
  releases don't list; the Apple TV grids (Movies, Shows, Search) keep the older focus style;
  the first paint from disk takes ≈ 125 ms on the main thread on the simulator, 58 ms on the
  Apple TV 4K in a Debug build (to measure on an Apple TV HD in Release: `[Measure] home paint
  from disk: … ms` is printed at every launch, in every build). The Top 100 movies and shows: a release
  listed without an IMDb id counts only when its title and year match a title some list already
  knows (no search is made for it: a title only such releases name stays out), and a name that
  shortens the title (« Mission Impossible 2025 ») or carries two years does not count; an
  update shows no ranking shelf until its first refresh (the 48-hour lists' cache is
  dropped). On a fresh install the Apple TV Home asks nothing before the Terms of Service are
  accepted (the iPhone and Mac apps have no such terms);
  working titles and English summaries come from Cinemeta / YTS / TVMaze. TVMaze posters and
  stills go through the `images.weserv.nl` proxy, which sees the IP address and the shows
  viewed.
- **Top Shelf**: no shared container with the app (no App Group), so no resume card, no library,
  none of the app's settings; it asks Cinemeta, YTS and apibay's 4K ranking (`.topUHD`) itself,
  even before the Terms of Service are accepted.
- **Apple TV UI tests**: holding Select on a Continue Watching card once in a while opens no
  menu (2 runs in 97 of the test alone; cause unknown, the remote's simulation is not ruled
  out). A simulator with shows in progress breaks the Shows grid layout test, which takes them
  for the first row.
- Mac: no window at launch after a killed run whose state macOS restores (seen only in tests;
  restoration is now off and a window is opened, the real case is not reproduced). Grids and
  sources as in 5.2.0: a Pirate Bay or Knaben outage reads as "nothing found"; « No torrents
  found » comes after every source (12 s at most).

## 5.2.0

The same notes are shown once in the app after the update (`WhatsNewRelease.v5_2_0` in
`PopcornTime/UI/Shared SwiftUI/WhatsNew.swift`; keep the two in step).

**Choosing and loading (Apple TV, iPhone / iPad, Mac)**
- **A release the connection can carry**: each release's bitrate is estimated (file size ÷
  runtime; a Time4Popcorn episode by its own file; collections and packs left unknown) and
  weighed against the speed downloads actually reach (90th percentile of well-connected
  streams). The Balanced automatic choice and the pickers' recommendation avoid releases above
  85 % of it; picker rows show "≈ N Mb/s" and "May stutter: your downloads reach about N Mb/s".
- **Loading says what it is doing** from the first second: looking for peers, getting the
  torrent's details (with the peers connected), buffering with the time left. A source that
  doesn't answer gets "This source isn't responding" with *Choose another source* / *Keep
  waiting*, and is left out of that title's pickers and automatic picks; *Choose another
  source* also sits beside a slow buffering. On Apple TV a "Looking for sources…" card shows
  while an episode's sources load (Menu cancels it).
- **A lighter release when playback can't keep up**: when the download stays below the
  release's bitrate, the player offers a lighter, well-seeded release that fits, resuming at the
  same position (a banner on iPhone / iPad and Mac, a toast on Apple TV). Waiting after a seek
  and bounded-storage pacing don't count.
- **Season packs play the episode you chose**: in a multi-file torrent, a stream or a download
  takes the episode's own file: the file the source names (Time4Popcorn's file name), the
  magnet's `so=`, else the video file named after the episode (S01E03, S01EP03, 1x03, Cap.103,
  "S1 - 03", "Season 1 E03"…, a range such as S01E01-E03; E01 never taken for E10), else, in a
  folder or torrent named after the season (or a batch that names none, "(01-28) [Batch]", a
  "Complete" miniseries), the file numbered on its own ("Episode 03", "03 - Title", "Show -
  03", "Part 3", "3of6", "Серия 03", "103"). A `so=` file numbered absolutely is played when it
  is the episode's place in the season ("S03 - 50" for S03E13 in a pack from 38); without it, a
  later season's batch numbered absolutely ("S2 (14-38)") is not guessed, nor are the files of a
  "Complete" pack in folders not read as seasons ("Series 2", "Book 3 - Fire"), extras
  ("Extras/… Part 1", a making-of) and recaps ("- 06.5"): those fail as below. Samples are
  left out when they are much smaller than the episodes, also when the source names one (a
  show called *Trailer Park Boys* is not a trailer). A pack without the episode now fails with
  "This torrent does not contain the requested episode. Please choose another source." instead
  of playing its largest file, another episode, and offers *Choose another source* when another
  source is known (on Apple TV that pack is also left out of the title's automatic picks). Two episodes downloaded from one pack each keep
  their own folder. Single-file torrents and movies play as before.
- A quieter console (GCDWebServer and libvlc errors only).

**Torrent engine (every platform)**
- **Downloads at the swarm's speed**: streams and offline downloads no longer hold libtorrent in
  its time-critical mode ahead of time (deadlines on the next missing pieces allowed each peer
  one request at a time). The pieces ahead of the read position are fetched in file order at
  high priority, a deadline is set only on a piece a reader waits for once it is late, peers no
  longer take whole pieces each, and requests held by peers far slower than the rest are
  cancelled when they would make a needed piece late. After a forward seek or a resume, the
  pieces ahead of the reader come before the part skipped behind it; the progress a stream or a
  download reports counts the file's own pieces, so it no longer jumps back and forth then, and
  a torrent counts as finished only with its whole file.
- **More of the swarm**: more peers and connections (Apple TV 100 per torrent / 200 in all,
  iPhone / iPad 80 / 160, Mac 100 / 400; the app's limit of open files is raised so these apply),
  faster connection attempts and timeouts (kept moderate for home routers), every
  tracker announced to at once, a list of reliable public trackers added to public torrents,
  a random listen port per install instead of 6881, UPnP / NAT-PMP port mapping on Apple TV and
  Mac. A download nobody plays fetches the rarest pieces first.
- In the offline benchmark (PopcornTorrent's `Tools/NetworkBench`: seeders on 127.0.0.1 behind
  added latency and per-peer caps), a 12 MB/s swarm is ready to play in 6 s instead of 13 s and
  downloads at 11.9 MB/s instead of 9.0; a 36 MB/s swarm at 35.4 MB/s instead of 11.5. Real
  swarms and routers are not measured yet.

**Apple TV**
- **The remote's Back goes back**: Menu pressed right after opening a title no longer
  crashes the app (UIKit's back gesture during the push); Back on the loading screen or on a
  load error goes back a screen instead of leaving the app; Back on the playback loading screen
  stops the stream even while the subtitles are fetched or the screen is just appearing (it
  now appears without a transition, during which tvOS ignored the remote), and no player opens
  afterwards; Back on "Looking for sources…", even before it shows, drops the request (no
  chooser for a page you left).
- **The Top 100 comes back in place**: coming back from a page no longer lays the grid out four
  posters wide before six, nor reloads every poster; the poster you opened keeps the focus, at
  the same place. The grids reload only when their content changed. A grid's title and Sort /
  Genre scroll away with the posters, and the tab bar follows the scroll.
- Play/Pause on a poster opens the title and plays it, also on a Continue Watching card (on a
  page: the focused episode, a related title, or what Play plays); holding Select on a poster
  offers Play, Watchlist and Watched. Search shows its
  keyboard at once, Up from its results goes back to the keyboard and the tab bar (it used to
  loop back to the first result), and VoiceOver reads every poster's title.

**Tests** (see [Tests](docs/TECHNICAL.md#tests))
- ⌘U runs the app's unit tests on the Mac in seconds, offline; PopcornTorrent's own tests no
  longer stream public torrents; `tools/run-tests.sh` runs everything in parallel; the Apple TV
  navigation has UI tests.

## 5.1.0

Shown in the app as the 5.1 notes (`WhatsNewRelease.v5_1_0`).

**Apple TV**
- **Liquid Glass movie and show pages** (SwiftUI): full-bleed artwork, Play that names
  the episode it starts ("Play S2 · E5") with a progress bar, Trailer, Watchlist, Watched and
  Download buttons, season pills, an episode shelf with a summary panel, "Viewers Also Watched",
  cast & crew, information and accessibility cards. Real Liquid Glass on tvOS 26 and later,
  materials on tvOS 17–25. The page opens as soon as the movie or show info is known; related
  titles and cast fill in as they arrive.
- **Cast and similar titles are back**, without a Trakt account: Trakt now refuses the app's
  API key (HTTP 403) and the TMDB key is dead, so `OpenMetadata` (PopcornKit) uses keyless
  sources instead: cast with photos from YTS (movies) and TVMaze (shows), directors and
  writers from Cinemeta, "You Might Also Like" from YTS suggestions and Cinemeta's same-genre
  titles, logos and landscape backdrops from metahub.
- **Simpler Settings**: Auto Select Quality ("Always Ask" by default), audio and subtitle
  languages, theme songs on/off, Clear Cache, Trakt sign-out and the version with its release
  notes. Gone: the update check, Trakt sign-in, the VLC-only subtitle style rows and the
  "clear cache on exit" switch (now always on).
- **French**: the Apple TV app is now fully translated into French.
- **What's New**: the release notes appear once after an update (never on a fresh install),
  and again from Settings › Version.

**Playback (Apple TV, iPhone / iPad, Mac)** — the [remux engine](#500--the-remux-engine-true-dolby-atmos) now covers:
- **Dolby Vision** profiles 5, 8.1 and 8.4 signalled natively, profile 7 as its HDR10 base
  layer; HDR10, HDR10+ and HLG as encoded.
- **Every compatible audio track** as its own selectable rendition (E-AC-3 / AC-3, AAC, MP3,
  MP2, FLAC, Opus, ALAC; PCM converted to FLAC). TrueHD, DTS and Vorbis go to VLC unless the
  file also has a compatible track.
- **The file's own text subtitles** (SRT, SSA/ASS, WebVTT) in `AVPlayer`'s picker; a slow
  OpenSubtitles download delays the start by about 15 seconds at most.
- **Exact seeks** from the file's keyframe index, **download-aware playback** (waits for the
  data instead of falling back) and far jumps that stay native when the data will arrive in
  time; played segments are kept behind the playhead as far as the disk allows.
- **A clearer quality picker** on every platform: quality, seeds and size per source, the
  recommended one starred.

**Small disks (Apple TV, Mac)**
- **Films larger than the free space now play**: when a film doesn't fit (a 13 GB 4K film on an
  Apple TV with 3 GB free, say), it streams in bounded storage: only a window around the
  playhead stays on disk, and what has been watched is released as playback moves on, so the
  device never fills up. The loading screen says about how far back a rewind can reach; a
  rewind or a reverse scan past what is still stored stops at the earliest point still on disk,
  with a message, and jumps ahead work as before. Only when even that can't fit does the app say
  how much space to free (on Apple TV, with an offer to try a lower quality). Films that fit
  play exactly as before. The iPhone / iPad app has the same code but hasn't run it yet.

**Torrent engine (every platform)**
- **One torrent engine everywhere**: Apple TV and iPhone / iPad now use the PopcornTorrent Swift
  package the Mac already used (libtorrent 1.2.19 built from source; it streams the release's
  main video file, or the file a Torrentio link names) instead of the CocoaPods PopcornTorrent
  1.3.15 binary (libtorrent 1.2.1).

**Catalog & sources (every platform)**
- **Top 100**: a new sort for Movies and Shows with The Pirate Bay's most seeded titles of the
  moment (its precompiled top 100s: Movies + HD + UHD, TV + HD TV + UHD TV), each release mapped
  to its IMDb title through Cinemeta (TPB's id only when Cinemeta confirms title and year, else
  an exact title + year search; box sets and unreadable names left out), ranked by the seeders
  of all its torrents. Cached 15 minutes on disk; an older list is shown at once if The Pirate
  Bay is slow or blocked.
- **More torrents per title** from **The Pirate Bay** (apibay) and the **Knaben** meta-index
  (1337x, TorrentGalaxy, Nyaa, YTS, RARBG archives…: most of what link launchers such as xtorx
  list), labelled with their source in the picker. Precision first: a release is kept only when
  its name is the film's title (or a known alias) followed by its year, alone (no pack, box set,
  bonus disc, 3D or RiffTrax version, not filed under another film of that name), or exactly the
  episode asked (show name, alternate titles, year / country when another show has the name).
  Both sources are optional and fail fast: a blocked host costs a few seconds once, then is
  skipped.
- **Search finds more titles**: Cinemeta's catalog (every IMDb title) is added after the
  existing results, exact title matches first; a title only Cinemeta knows still opens, with
  Torrentio, The Pirate Bay and Knaben torrents (a series TVMaze doesn't know uses Cinemeta's
  episode list).

**Shows (every platform)**
- **Mislabelled torrents left out**: EZTV files releases of other shows under a show's IMDb id
  (every "Breaking Bad" entry is in fact "Breaking Brad", which added seasons 6–9 and wrong
  files to seasons 1–5). Releases whose name doesn't match the show's title or one of its
  alternate titles (TVMaze akas: "Money Heist" for "La Casa de Papel") are dropped.

**iPhone / iPad**
- Detail pages with cast, star rating and related titles (Apple TV parity).

**Mac**
- **Native Mac app** (macOS 14+) with the same remux engine: Dolby Atmos rendered spatially on
  the Mac and AirPods.
- **Liquid Glass movie and show pages** with the Apple TV layout (full-size artwork, logo,
  season pills and an episode shelf, cast, similar titles, information cards), hover effects,
  and a Watchlist section in the sidebar. The Mac app is now localized like the Apple TV one.

## 5.0.0 — the remux engine (true Dolby Atmos)

Extended in 5.1.0 and 5.3.0.

MKV releases used to fall back to VLC, whose bundled build can't bitstream Dolby and tone-maps
HDR to SDR. 5.0.0 adds a **pure-Swift, dependency-free Matroska demuxer + fragmented-MP4 (CMAF)
muxer** (`MKVToHLSRemuxer.swift`) that repackages an MKV **while it's still downloading** and
serves it to `AVPlayer` as a complete VOD HLS presentation over a localhost server:

- **True Dolby Atmos** — the E-AC-3 (DD+) audio, JOC objects and all, is passed to Apple's
  decoder untouched. The audio is exposed as its own HLS rendition tagged `CHANNELS="16/JOC"`
  and the player session is put in `.moviePlayback`, so an Apple TV lights the receiver's
  **Dolby Atmos** badge and renders true object audio.
- **HDR / Dolby Vision preserved** — the video bitstream is copied verbatim (no tone-mapping):
  HDR10, HDR10+ and HLG as encoded; Dolby Vision profiles 5, 8.1 and 8.4 signalled natively
  (`dvh1` + `dvvC`); profile 7 (UHD Blu-ray) plays its HDR10 base layer. `hev1`-style HEVC
  streams are rebuilt as `hvc1`.
- **Every audio track, natively** — each compatible track becomes its own selectable HLS
  rendition (language, channel layout, default flag): E-AC-3 / AC-3, AAC (LC, HE), MP3, MP2,
  FLAC, Opus and ALAC are passed through; PCM is converted losslessly to FLAC on the fly.
- **Native subtitles** — the file's own text subtitles (SRT, SSA/ASS, WebVTT, compressed or
  not) become WebVTT tracks in `AVPlayer`'s picker, with their *forced* and *SDH* flags;
  OpenSubtitles files (SRT, SSA/ASS, MicroDVD, SubViewer, WebVTT, in any common encoding) are
  added on demand. A subtitle download that fails never interrupts native playback, and a
  slow one delays the start by about 15 seconds at most: the movie then starts without it.
  Where the system offers machine-translated subtitles (OS 27), they are used only as a last
  resort.
- **Full VOD timeline from t=0** — the whole movie is listed from the first second with its real
  total duration: scrubbing and seeking, no "live" badge; segments are long-polled until
  remuxed. Segment boundaries come from the file's keyframe index (Matroska Cues) when it has
  one, so a seek lands where you aim even on long-GOP encodes. Files that don't declare a
  duration play from a growing playlist until the remux completes.
- **Download-aware playback** — when playback catches up with the download, the player waits
  for the data and resumes natively at the same position; a damaged or incomplete region of the
  torrent is waited for, never played as garbage. A jump just past the downloaded part also
  stays native: the player measures the download's pace and waits when the data will arrive
  within about 45 seconds. A far jump stays native too when the file has a keyframe index
  (Matroska Cues), as most releases do: the conversion moves to that position, the torrent
  downloads that part first, and « Resuming at 1:40:00… », with the share of the media there
  already downloaded and the download rate, shows until the picture is there. A
  film that is still downloading resumes where you left off the same way. VLC only takes over
  when native playback is impossible: a codec Apple can't decode, a resume, a far jump or a
  rewind into a part no longer on disk in a file without a keyframe index, or a full disk (with
  bounded storage, a rewind past what is kept is blocked instead). It
  continues at the current or chosen position, under the same « Resuming at … » until playback
  really runs there (after 30 seconds it offers to keep waiting or to start from the
  beginning).
- **Bounded disk use** — played segments are kept behind the playhead as far as the free disk
  space allows (at least 3 minutes), so rewinds stay native; only on a tight disk are the oldest
  ones pruned. Torrent / remux caches are reclaimed at launch and before each stream on **all**
  platforms.

The hidden switch that turns the native jumps off, `PTNativeJumpsDisabled` (5.3.0), is described
in [docs/TECHNICAL.md](docs/TECHNICAL.md#the-hidden-switch-ptnativejumpsdisabled).

> Note: macOS decodes Dolby to PCM and can't bitstream Atmos, so the Atmos badge is an **Apple
> TV** capability; on Mac the remux still gives you the untouched HDR video and the full-quality
> audio stream. AirPlay from a Mac does **not** carry Atmos.

## The fork, from 4.2.0

**Platform & build**
- Swift 5, tvOS 17+ (built and run on tvOS 26), iOS deployment target 26
- Builds cleanly on Xcode 26 (pods pinned/patched, third-party warnings silenced)
- New SwiftUI app for iPhone / iPad / Mac (Designed for iPad) sharing the `PopcornKit` core
- Native macOS app (macOS 14+) with the same remux engine, so Atmos is rendered spatially on
  the Mac instead of being downmixed
- One torrent engine on every platform: the PopcornTorrent Swift package (libtorrent 1.2.19) on
  Apple TV, iPhone / iPad and Mac

**Content & sources**
- Pluggable `MediaProvider` layer (no more hardcoded, dead `api-fetch` host)
- Movies via **YTS** (mirror-fallback chain) + **Torrentio** aggregation (a dozen indexers
  merged per title for far more releases)
- TV shows via **EZTV** (mirror chain) + **TVMaze** metadata, with the full episode guide
  merged with per-episode torrents
- **The Pirate Bay** + **Knaben** as extra torrent sources, The Pirate Bay's **Top 100**, and
  **Cinemeta** in search (see [5.1.0](#510))
- Image proxy (weserv.nl) so posters load even when the source CDN is ISP-blocked

**Series**
- Shows tab sorts by Trending / **Top 100** / Popular / Top Rated / New / **A–Z**, plus genre
  filtering
- Show detail lists episodes ordered by **season then episode**, duplicate releases collapsed
  into quality choices

**Playback**
- Subtitles revived via the OpenSubtitles REST API, best-per-language, with a default
  subtitle-language preference applied automatically
- **Audio-language** track picker in the player + a preferred-audio-language setting that
  auto-selects a matching track
- Quality system rewrite (2160p → 1080p → 720p → 480p, HDR/Dolby Vision/Atmos preferred)
- Three-way playback routing on the real file name: **remux → AVPlayer** for every Matroska /
  WebM file (the remuxer checks the codecs within seconds and hands anything Apple can't decode
  to VLC), **AVPlayer** for mp4/m4v/mov, **VLC** for AVI, MPEG-TS/M2TS, WMV, FLV, MPEG-PS/VOB,
  Ogg… and as the universal fallback
- On Apple TV, iPhone and iPad, playback resumes where you left off on every engine; a film
  that is still downloading asks « Resume at … » or « Start from the beginning » — both play
  natively (HDR, Dolby Vision, Atmos kept), and the question says so when resuming that file
  has to go through VLC
