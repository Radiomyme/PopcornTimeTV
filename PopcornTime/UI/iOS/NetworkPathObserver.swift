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
    /// - Parameter needed: what plays now uses the network (false: a
    ///   download played from its file). A later stream of the same sheet
    ///   that needs it (the next episode) is asked about then, unless the
    ///   user already said yes in this sheet.
    func meteredNetworkQuestion(needed: Bool = true) -> some View {
        modifier(MeteredNetworkQuestion(needed: needed))
    }
}

private struct MeteredNetworkQuestion: ViewModifier {
    let needed: Bool
    @Environment(\.dismiss) private var dismiss
    /// nil: nothing to ask (or « Stream on Hotspot or Low Data Mode » is on).
    @State private var asking: MeteredConnection?
    /// The user said yes: the answer holds for the sheet's later streams.
    @State private var answered = false

    init(needed: Bool) {
        self.needed = needed
        _asking = State(initialValue: needed ? Self.question() : nil)
    }

    private static func question() -> MeteredConnection? {
        let connection = NetworkPathObserver.shared.meteredConnection
        return CellularStreamingPolicy.decision(isExpensive: connection != nil) == .stream ? nil : connection
    }

    func body(content: Content) -> some View {
        Group { questionOrContent(content) }
            .onChange(of: needed) { _, needed in
                if needed, !answered, asking == nil { asking = Self.question() }
            }
    }

    @ViewBuilder
    private func questionOrContent(_ content: Content) -> some View {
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

    func body(content: Content) -> some View {
        content.alert(Text("Downloads.Metered.Title"),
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
