import Foundation
import Network
import PopcornKit
import SwiftUI

/// The current network path, watched from launch so that a Play tap knows at
/// once whether the connection is one the system calls expensive (cellular
/// data, a personal hotspot): `CellularStreamingPolicy` asks before a stream
/// starts on it. iPhone / iPad and Mac (a Mac on an iPhone's hotspot).
final class NetworkPathObserver: @unchecked Sendable {
    static let shared = NetworkPathObserver()

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var expensive = false
    private var constrained = false
    private var started = false
    private var known = false

    /// Posted on the main queue when the path is first known and when it
    /// becomes expensive / constrained or stops being so.
    static let didChange = Notification.Name("NetworkPathObserver.didChange")

    private init() {}

    /// Idempotent.
    func start() {
        lock.lock()
        let begin = !started
        started = true
        lock.unlock()
        guard begin else { return }
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.lock()
            let changed = !self.known || self.expensive != path.isExpensive || self.constrained != path.isConstrained
            self.known = true
            self.expensive = path.isExpensive
            self.constrained = path.isConstrained
            self.lock.unlock()
            if changed {
                DispatchQueue.main.async { NotificationCenter.default.post(name: Self.didChange, object: self) }
            }
        }
        monitor.start(queue: DispatchQueue(label: "popcorntime.network-path", qos: .utility))
    }

    /// The first path is known (`isExpensive` and `meteredConnection` mean
    /// something): a few milliseconds after `start`.
    var hasPath: Bool {
        lock.lock()
        defer { lock.unlock() }
        return known
    }

    /// Cellular data or a personal hotspot. False until the first path is
    /// known (a few milliseconds after `start`).
    var isExpensive: Bool {
        #if DEBUG && os(iOS)
        if IOSDebugHooks.forcesExpensiveNetwork { return true }
        #endif
        lock.lock()
        defer { lock.unlock() }
        return expensive
    }

    /// What the Mac asks about before a stream: a hotspot (expensive: its
    /// hotspot is usually an iPhone's), or a network the user put in Low
    /// Data Mode. nil: neither.
    var meteredConnection: MeteredConnection? {
        #if DEBUG && os(macOS)
        if UserDefaults.standard.bool(forKey: "PTDebugExpensiveNetwork") { return .hotspot }
        #endif
        lock.lock()
        let constrained = constrained
        lock.unlock()
        return MeteredConnection(isExpensive: isExpensive, isConstrained: constrained)
    }
}

#if os(macOS)
extension View {
    /// The Mac's player sheet: on a metered connection, with « Stream on
    /// Hotspot or Low Data Mode » off (`CellularStreamingPolicy`), a
    /// question comes before the stream starts — the sheet's content (and
    /// its stream) only once the user said yes.
    /// - Parameters:
    ///   - needed: what plays now uses the network (false: a download
    ///     played from its file).
    ///   - playback: what plays now. A later playback of the same sheet
    ///     that needs the network (the next episode) is asked about before
    ///     its content (and its stream) is built, unless the user already
    ///     said yes in this sheet; once per playback, never mid-film.
    func meteredNetworkQuestion(needed: Bool = true, playback: AnyHashable) -> some View {
        modifier(MeteredNetworkQuestion(needed: needed, playback: playback))
    }
}

private struct MeteredNetworkQuestion: ViewModifier {
    let needed: Bool
    let playback: AnyHashable
    @Environment(\.dismiss) private var dismiss
    /// nil: nothing to ask (or « Stream on Hotspot or Low Data Mode » is on).
    @State private var asking: MeteredConnection?
    /// The user said yes: the answer holds for the sheet's later streams.
    @State private var answered = false
    /// The playback the question was decided for.
    @State private var decided: AnyHashable

    init(needed: Bool, playback: AnyHashable) {
        self.needed = needed
        self.playback = playback
        _asking = State(initialValue: needed ? Self.question() : nil)
        _decided = State(initialValue: playback)
    }

    private static func question() -> MeteredConnection? {
        let connection = NetworkPathObserver.shared.meteredConnection
        return CellularStreamingPolicy.decision(isExpensive: connection != nil) == .stream ? nil : connection
    }

    func body(content: Content) -> some View {
        // A new playback is decided while its body is built: its content
        // (and its stream) never starts before the answer. Then kept.
        let undecided = playback != decided && needed && !answered
        Group { questionOrContent(content, asking: asking ?? (undecided ? Self.question() : nil)) }
            .onChange(of: playback) { _, playback in
                if needed, !answered, asking == nil { asking = Self.question() }
                decided = playback
            }
    }

    @ViewBuilder
    private func questionOrContent(_ content: Content, asking: MeteredConnection?) -> some View {
        if let asking {
            VStack(spacing: 12) {
                Image(systemName: asking == .hotspot ? "personalhotspot" : "network")
                    .font(.system(size: 36, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(asking == .hotspot ? "Hotspot.Title" : "Hotspot.LowData.Title")
                    .font(.title3.weight(.semibold))
                Text(asking == .hotspot ? "Hotspot.Message" : "Hotspot.LowData.Message")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                HStack(spacing: 12) {
                    Button("Cancel") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Hotspot.AlwaysAllow") {
                        CellularStreamingPolicy.allow()
                        answered = true
                        self.asking = nil
                    }
                    Button("Play") {
                        answered = true
                        self.asking = nil
                    }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.top, 6)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .environment(\.colorScheme, .dark)
            .onAppear { print("[Player] \(asking == .hotspot ? "personal hotspot" : "Low Data Mode"): asking before the stream starts") }
        } else {
            content
        }
    }
}
#endif

/// A download asked for (started, resumed, retried) on a metered connection
/// with the setting off (`DownloadsStore.networkAsksFirst`): held while the
/// question shows, run if the user turns the setting on. Its result: nil,
/// or why it cannot go (not enough space).
typealias DownloadNetworkAction = () -> String?

extension View {
    /// The question before a download on a metered connection
    /// (`DownloadsStore.networkAsksFirst`). `notice`: what the action said
    /// when it could not go.
    func downloadNetworkQuestion(_ pending: Binding<DownloadNetworkAction?>,
                                 notice: @escaping (String) -> Void) -> some View {
        modifier(DownloadNetworkQuestion(pending: pending, notice: notice))
    }
}

/// `action` at once, or held for the question (`downloadNetworkQuestion`).
func runDownloadAction(_ action: @escaping DownloadNetworkAction, pending: Binding<DownloadNetworkAction?>,
                       notice: (String) -> Void) {
    if DownloadsStore.networkAsksFirst {
        pending.wrappedValue = action
    } else if let message = action() {
        notice(message)
    }
}

private struct DownloadNetworkQuestion: ViewModifier {
    @Binding var pending: DownloadNetworkAction?
    let notice: (String) -> Void

    /// The Mac: a hotspot or Low Data Mode (`meteredConnection`), told apart
    /// as the stream's question does.
    private var title: LocalizedStringKey {
        #if os(macOS)
        NetworkPathObserver.shared.meteredConnection == .lowData ? "Downloads.Metered.Title.LowData" : "Downloads.Metered.Title.Hotspot"
        #else
        "Downloads.Metered.Title"
        #endif
    }

    func body(content: Content) -> some View {
        content.alert(Text(title),
                      isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
            Button("Turn On") {
                let action = pending
                pending = nil
                CellularStreamingPolicy.allow()
                // After this alert has gone: a « not enough space » one may follow.
                DispatchQueue.main.async {
                    if let message = action?() { notice(message) }
                }
            }
            Button("Cancel", role: .cancel) { pending = nil }
        } message: {
            #if os(macOS)
            Text("Downloads.Metered.Message.Mac")
            #else
            Text("Downloads.Metered.Message.iOS")
            #endif
        }
    }
}
