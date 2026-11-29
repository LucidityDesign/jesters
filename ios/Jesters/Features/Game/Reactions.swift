import FirebaseFirestore
import SwiftUI

/// An emoji reaction on screen over its sender's seat.
struct ShownReaction: Hashable, Sendable {
    let uid: String
    let emoji: String
    /// Different for every reaction, also when the same emoji is sent again.
    let nonce: String

    /// How long a reaction stays over the sender's seat.
    static let duration: Duration = .milliseconds(3500)

    /// The emojis offered first; any other emoji can be typed in.
    static let quick = [
        "👍", "👎", "👏", "🤝", "😂", "😮", "😮‍💨", "😡", "🎉", "🔥",
        "🤞", "🙈", "❤️", "👑", "🐥", "🐌", "😭", "😴", "🥱", "🙄",
    ]

    /// Whether `text` is something the rules accept as a reaction: one emoji, no letters or spaces.
    static func isValid(_ text: String) -> Bool {
        guard text.count == 1, let character = text.first, text.utf8.count <= 32 else { return false }
        let scalars = character.unicodeScalars
        guard let first = scalars.first else { return false }
        let isEmoji = first.properties.isEmojiPresentation
            || (first.properties.isEmoji && scalars.count > 1)
        let hasLetter = scalars.contains { CharacterSet.letters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0) }
        return isEmoji && !hasLetter && !"<>&\"".unicodeScalars.contains(first)
    }
}

/// The reactions sent to a game, live.
enum ReactionFeed {
    /// Each reaction sent after the call, once.
    static func reactions(gameId: String) -> AsyncStream<ShownReaction> {
        AsyncStream { continuation in
            let seen = Locked<Set<String>>([])
            let first = Locked(true)
            let registration = Firestore.firestore().collection("games/\(gameId)/reactions")
                .addSnapshotListener { snapshot, _ in
                    guard let snapshot else { return }
                    let isFirst = first.withLock { value in
                        defer { value = false }
                        return value
                    }
                    for change in snapshot.documentChanges where change.type != .removed {
                        let data = change.document.data()
                        guard let emoji = data["emoji"] as? String, let nonce = data["nonce"] as? String,
                              seen.withLock({ $0.insert(nonce).inserted }) else { continue }
                        // Reactions sent before the game was opened are not shown.
                        if !isFirst {
                            continuation.yield(ShownReaction(uid: change.document.documentID, emoji: emoji, nonce: nonce))
                        }
                    }
                }
            let box = ReactionListener(registration)
            continuation.onTermination = { _ in box.remove() }
        }
    }
}

/// A small lock-protected value for the snapshot callback.
private final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()

    init(_ value: Value) {
        self.value = value
    }

    func withLock<Result>(_ body: (inout Value) -> Result) -> Result {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

private final class ReactionListener: @unchecked Sendable {
    private let registration: ListenerRegistration

    init(_ registration: ListenerRegistration) {
        self.registration = registration
    }

    func remove() {
        registration.remove()
    }
}
