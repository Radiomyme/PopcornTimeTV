

import Foundation
import AVFoundation
import Alamofire

/// Class for managing TV Show and Movie Theme songs.
///
/// Every play and every stop starts a new "turn" (`turn`): a download or a
/// soundtrack search still on its way when the page was left, or when
/// another page asked for its own theme, is dropped when it lands — a theme
/// never starts over the player or over the next page. A stop fades out the
/// theme that was playing, and only that one.
///
/// A page may pass itself as the `owner` of its theme: its stop then only
/// touches what it asked for, so the page leaving can never cancel the theme
/// of the page arriving, whatever order the two run in (the Mac's SwiftUI
/// pages, where UIKit's disappear-then-appear order does not hold).
public class ThemeSongManager: NSObject, AVAudioPlayerDelegate {

    /// The setting the Apple TV and the Mac share: the theme's volume, 0
    /// when theme songs are off (the default).
    public static let volumeKey = "themeSongVolume"
    /// Volume written when theme songs are turned on: the volume a fresh
    /// install always had (`playTheme` scales it further).
    public static let onVolume: Float = 0.25

    /// Theme songs are on (Settings › Theme Songs).
    public static var isEnabled: Bool {
        get { UserDefaults.standard.float(forKey: volumeKey) > 0 }
        set { UserDefaults.standard.set(newValue ? onVolume : 0, forKey: volumeKey) }
    }

    /// Global player ref.
    private var player: AVAudioPlayer?

    /// Global download task ref.
    private var task: URLSessionTask?

    /// The soundtrack search of a movie's theme.
    private var search: DataRequest?

    /// Bumped by each play and stop (main queue): what an older one asked
    /// for is dropped when it arrives.
    private var turn = 0

    /// Who asked for the current turn's theme (nil: nobody said).
    private weak var turnOwner: AnyObject?

    /// Who asked for the theme `player` plays (nil: nobody said).
    private weak var playerOwner: AnyObject?

    /// Creates new instance of ThemeSongManager class
    public static let shared: ThemeSongManager = ThemeSongManager()

    /**
     Starts playing TV Show theme music.

     - Parameter id: TVDB id of the show.
     - Parameter owner: The page asking, for `stopTheme(owner:)`.
     */
    public func playShowTheme(_ id: Int, owner: AnyObject? = nil) {
        onMain {
            let turn = self.nextTurn(owner: owner)
            self.playTheme("https://tvthemes.plexapp.com/\(id).mp3", turn: turn)
        }
    }

    /**
     Starts playing Movie theme music.

     - Parameter name: The name of the movie.
     - Parameter owner: The page asking, for `stopTheme(owner:)`.
     */
    public func playMovieTheme(_ name: String, owner: AnyObject? = nil) {
        onMain {
            let turn = self.nextTurn(owner: owner)
            self.search = AF.request("https://itunes.apple.com/search", parameters: ["term": "\(name) soundtrack", "media": "music", "attribute": "albumTerm", "limit": 1]).validate().responseData { response in
                // Main queue (Alamofire's default).
                guard
                    turn == self.turn,
                    case .success(let data) = response.result,
                    let json    = try? JSONSerialization.jsonObject(with: data, options: .allowFragments),
                    let dict    = json as? [String: Any],
                    let results = dict["results"] as? [[String: Any]],
                    let url     = results.first?["previewUrl"] as? String
                else { return }
                self.playTheme(url, turn: turn)
            }
        }
    }

    /**
     Starts playing theme music from URL.

     - Parameter url: Valid url pointing to a track.
     - Parameter turn: The play this download belongs to.
     */
    private func playTheme(_ url: String, turn: Int) {
        guard let address = URL(string: url) else { return }
        task?.cancel()
        let task = URLSession.shared.dataTask(with: address) { (data, response, error) in
            guard let data = data else { return }
            DispatchQueue.main.async {
                // Left meanwhile (a stop, another page's theme): nothing plays.
                guard turn == self.turn else { return }
                do {
                    // AVAudioSession doesn't exist on macOS — playback just works.
                    // iPhone / iPad: mixed with the user's music, and silent
                    // with the Ring / Silent switch (the players set
                    // `.playback` again before a film).
                    #if os(iOS)
                    try AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
                    #elseif !os(macOS)
                    try AVAudioSession.sharedInstance().setCategory(.playback)
                    #endif

                    let player = try AVAudioPlayer(data: data)
                    player.volume = 0
                    player.numberOfLoops = NSNotFound
                    player.delegate = self
                    player.prepareToPlay()
                    player.play()

                    let adjustedVolume = UserDefaults.standard.float(forKey: ThemeSongManager.volumeKey) * 0.25
                    player.setVolume(adjustedVolume, fadeDuration: 3.0)

                    self.player?.stop()
                    self.player = player
                    self.playerOwner = self.turnOwner
                } catch let error {
                    print(error)
                }
            }
        }
        self.task = task
        task.resume()
    }

    /// Stops playing theme music, if previously playing.
    public func stopTheme() {
        onMain {
            _ = self.nextTurn(owner: nil)
            self.fadeOutPlayer()
        }
    }

    /// Stops what `owner` asked for, and nothing else: its pending search or
    /// download if its turn is still the current one, and its theme if that
    /// is the one playing. Another page's theme, asked for meanwhile, goes on.
    public func stopTheme(owner: AnyObject) {
        onMain {
            if self.turnOwner === owner {
                _ = self.nextTurn(owner: nil)
            }
            if self.playerOwner === owner {
                self.fadeOutPlayer()
            }
        }
    }

    /// `owner`'s theme is on its way or playing, and was not stopped since
    /// (main queue). Off once anyone stops all themes (the setting turned
    /// off), so the page asks again next time.
    public func hasTheme(of owner: AnyObject) -> Bool {
        turnOwner === owner || playerOwner === owner
    }

    /// Faded out, then stopped: that player only — a theme started within
    /// the second must not be stopped with it.
    private func fadeOutPlayer() {
        guard let player else { return }
        self.player = nil
        playerOwner = nil
        let delay = 1.0
        player.setVolume(0, fadeDuration: delay)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { player.stop() }
    }

    /// A new turn: the download and the search of the last one are dropped,
    /// and a theme playing now goes at once (another page's starts).
    private func nextTurn(owner: AnyObject?) -> Int {
        turn &+= 1
        turnOwner = owner
        task?.cancel()
        task = nil
        search?.cancel()
        search = nil
        return turn
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }
}
