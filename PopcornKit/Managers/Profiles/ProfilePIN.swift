import Foundation
import CommonCrypto

/// A profile's PIN: four digits « Who's Watching? » asks before
/// opening the profile, editing it or deleting it. Only a hash is stored,
/// in the profiles' list: PBKDF2-HMAC-SHA256 of the PIN with a random salt
/// and the profile's id, « pbkdf2$<rounds>$<salt>$<hash> » (Base64). The
/// PIN itself is never written anywhere.
///
/// It keeps a child out of a profile, as Netflix's does; four digits are
/// not a password against someone holding the device's files.
public enum ProfilePIN {

    /// Digits in a PIN.
    public static let length = 4
    static let rounds: UInt32 = 20_000
    static let saltLength = 16
    /// The most rounds a stored hash is read with.
    static let maxRounds: UInt32 = 1_000_000

    /// Four digits 0–9 (ASCII), nothing else.
    public static func isValid(_ pin: String) -> Bool {
        return pin.count == length && pin.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }
    }

    /// The stored form of `pin` for the profile `profileID`, with a fresh salt.
    public static func hash(_ pin: String, profileID: String) -> String {
        var salt = [UInt8](repeating: 0, count: saltLength)
        if SecRandomCopyBytes(kSecRandomDefault, salt.count, &salt) != errSecSuccess {
            salt = (0..<saltLength).map { _ in UInt8.random(in: 0...255) }
        }
        // The rounds and the salt are valid: PBKDF2 cannot refuse them.
        return encode(pin, profileID: profileID, salt: Data(salt), rounds: rounds) ?? ""
    }

    /// Whether `pin` is the one `stored` was made from.
    public static func matches(_ pin: String, hash stored: String, profileID: String) -> Bool {
        let parts = stored.split(separator: "$", omittingEmptySubsequences: false)
        // A damaged list (no rounds, absurdly many) opens nothing rather
        // than trapping or freezing the keypad.
        guard parts.count == 4, parts[0] == "pbkdf2", let rounds = UInt32(parts[1]), (1...maxRounds).contains(rounds),
              let salt = Data(base64Encoded: String(parts[2])), !salt.isEmpty,
              let candidate = encode(pin, profileID: profileID, salt: salt, rounds: rounds) else { return false }
        // The same time whatever the first difference.
        let a = Array(candidate.utf8), b = Array(stored.utf8)
        guard a.count == b.count else { return false }
        return zip(a, b).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private static func encode(_ pin: String, profileID: String, salt: Data, rounds: UInt32) -> String? {
        let password = Array((profileID + ":" + pin).utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let saltBytes = [UInt8](salt)
        let status = password.withUnsafeBufferPointer { passwordBuffer in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                 passwordBuffer.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: Int8.self) },
                                 password.count, saltBytes, saltBytes.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &derived, derived.count)
        }
        guard status == kCCSuccess else { return nil }
        return "pbkdf2$\(rounds)$\(salt.base64EncodedString())$\(Data(derived).base64EncodedString())"
    }
}

/// How long the PIN keypad waits after wrong PINs, so the 10 000 four-digit
/// PINs cannot all be tried at « Who's Watching? »: the first few mistakes
/// cost nothing, then each one doubles the wait (30 s, 1 min, 2 min… up to
/// 15 min). Kept across launches; forgotten after a day without a mistake.
///
/// The mistakes are counted by keypad (`target`: a profile's id, or
/// `parentTarget` for a parent's PIN), and the wait comes from all of them
/// together. A right PIN clears only its own keypad's count: a child who
/// knows their own PIN cannot wipe the mistakes made at a parent's keypad
/// by opening their profile, and start over.
public final class ProfilePINLockout {

    public static let shared = ProfilePINLockout()

    /// The keypad that asks a parent's PIN, and the mistakes that may have
    /// been guesses at one (a profile's editor, which also takes a parent's).
    public static let parentTarget = "parent"
    /// Wrong PINs allowed before the first wait.
    public static let freeAttempts = 4
    public static let firstWait: TimeInterval = 30
    public static let longestWait: TimeInterval = 15 * 60
    /// A day without a mistake: the count starts over.
    public static let forgetAfter: TimeInterval = 24 * 60 * 60

    private let defaults: UserDefaults
    private let now: () -> Date
    private static let failuresKey = "profiles.pin.failuresByTarget"
    private static let lastFailureKey = "profiles.pin.lastFailure"
    private static let lockedUntilKey = "profiles.pin.lockedUntil"

    public init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    private var counts: [String: Int] {
        let last = defaults.double(forKey: Self.lastFailureKey)
        guard last > 0, abs(now().timeIntervalSince1970 - last) < Self.forgetAfter else { return [:] }
        return (defaults.dictionary(forKey: Self.failuresKey) as? [String: Int]) ?? [:]
    }

    /// Wrong PINs not cleared yet, every keypad together.
    public var failures: Int { counts.values.reduce(0, +) }

    /// Seconds left before a PIN may be typed again; 0 when it may.
    public var remainingWait: TimeInterval {
        let until = defaults.double(forKey: Self.lockedUntilKey)
        guard until > 0 else { return 0 }
        let left = until - now().timeIntervalSince1970
        guard left > 0 else { return 0 }
        if left > Self.longestWait {
            // A clock set back (or a value from the future): from now on the
            // wait counts down from the longest one, it does not stay there.
            defaults.set(now().timeIntervalSince1970 + Self.longestWait, forKey: Self.lockedUntilKey)
            return Self.longestWait
        }
        return left
    }

    /// The wait after `failures` wrong PINs.
    public static func wait(afterFailures failures: Int) -> TimeInterval {
        guard failures > freeAttempts else { return 0 }
        let doublings = min(failures - freeAttempts - 1, 10)
        return min(firstWait * pow(2, Double(doublings)), longestWait)
    }

    /// A wrong PIN at `target`'s keypad.
    public func recordFailure(at target: String) {
        var counts = self.counts
        counts[target, default: 0] += 1
        defaults.set(counts, forKey: Self.failuresKey)
        defaults.set(now().timeIntervalSince1970, forKey: Self.lastFailureKey)
        let wait = Self.wait(afterFailures: counts.values.reduce(0, +))
        if wait > 0 {
            defaults.set(now().timeIntervalSince1970 + wait, forKey: Self.lockedUntilKey)
        }
    }

    /// The right PIN at `target`'s keypad: its own mistakes are forgiven,
    /// not the other keypads'.
    public func recordSuccess(at target: String) {
        var counts = self.counts
        counts[target] = nil
        defaults.set(counts, forKey: Self.failuresKey)
        if counts.values.reduce(0, +) <= Self.freeAttempts {
            defaults.removeObject(forKey: Self.lockedUntilKey)
        }
    }
}
