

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

    /// Creates new instance of ThemeSongManager class
    public static let shared: ThemeSongManager = ThemeSongManager()

    /**
     Starts playing TV Show theme music.

     - Parameter id: TVDB id of the show.
     */
    public func playShowTheme(_ id: Int) {
        onMain {
            let turn = self.nextTurn()
            self.playTheme("https://tvthemes.plexapp.com/\(id).mp3", turn: turn)
        }
    }

    /**
     Starts playing Movie theme music.

     - Parameter name: The name of the movie.
     */
    public func playMovieTheme(_ name: String) {
        onMain {
            let turn = self.nextTurn()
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
                    #if !os(macOS)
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
            _ = self.nextTurn()
            // Faded out, then stopped: that player only — a theme started
            // within the second must not be stopped with it.
            guard let player = self.player else { return }
            self.player = nil
            let delay = 1.0
            player.setVolume(0, fadeDuration: delay)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { player.stop() }
        }
    }

    /// A new turn: the download and the search of the last one are dropped,
    /// and a theme playing now goes at once (another page's starts).
    private func nextTurn() -> Int {
        turn &+= 1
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
