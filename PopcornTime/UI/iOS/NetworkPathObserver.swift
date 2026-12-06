import Foundation
import Network
import PopcornKit
#if os(macOS)
import SwiftUI
#endif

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
            self.expensive = path.isExpensive
            self.constrained = path.isConstrained
            self.lock.unlock()
        }
        monitor.start(queue: DispatchQueue(label: "popcorntime.network-path", qos: .utility))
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
    func meteredNetworkQuestion() -> some View {
        modifier(MeteredNetworkQuestion())
    }
}

private struct MeteredNetworkQuestion: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    /// Read once, when the sheet opens: the answer holds for its streams.
    /// nil: nothing to ask (or « Stream on Hotspot or Low Data Mode » is on).
    @State private var asking: MeteredConnection? = {
        let connection = NetworkPathObserver.shared.meteredConnection
        return CellularStreamingPolicy.decision(isExpensive: connection != nil) == .stream ? nil : connection
    }()

    @ViewBuilder
    func body(content: Content) -> some View {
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
                        self.asking = nil
                    }
                    Button("Play") { self.asking = nil }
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
