import Foundation

// Mirrors the Firestore documents written by the backend (backend/functions/src/game/model.ts).
// Arrays described "by seat" are indexed by seat, the index in `players`.

enum GameStatus: String, Codable, Sendable {
    case lobby, choosingTrump, bidding, playing, finished, abandoned

    var isRunning: Bool {
        self == .choosingTrump || self == .bidding || self == .playing
    }
}

struct Player: Codable, Sendable, Hashable {
    let uid: String
    let name: String
    /// The bot level for computer players (the server makes their moves), `nil` for people.
    var bot: String? = nil
    /// Left the running game: a bot plays this seat until the end.
    var left: Bool? = nil

    var isBot: Bool {
        bot != nil
    }

    /// How strong a computer player plays, `nil` for people.
    var botLevel: BotLevel? {
        bot.map(BotLevel.init(stored:))
    }
}

/// How strong the bots the host can add play.
enum BotLevel: String, CaseIterable, Sendable {
    case easy, medium, hard

    /// Older games store "beginner", which plays as easy; levels this version doesn't know show as easy.
    init(stored: String) {
        self = BotLevel(rawValue: stored) ?? .easy
    }

    var name: String {
        switch self {
        case .easy: String(localized: "Easy")
        case .medium: String(localized: "Medium")
        case .hard: String(localized: "Hard")
        }
    }
}

extension Player {
    /// The backend stores an empty name once a player has deleted their data.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        self.init(
            uid: try container.decode(String.self, forKey: .uid),
            name: name.isEmpty ? String(localized: "Former player") : name,
            bot: try container.decodeIfPresent(String.self, forKey: .bot),
            left: try container.decodeIfPresent(Bool.self, forKey: .left)
        )
    }
}

struct GameSettings: Codable, Sendable, Hashable {
    var noEvenBids: Bool
    /// A person whose stalled move the others hand to a bot loses `GameDoc.stallPenaltyPoints`.
    var stallPenalty: Bool?
    /// In the first round, everyone sees the others' cards but not their own.
    var blindFirstRound: Bool?
}

/// A person's auto-play: a bot plays for them until they take over, until `until`, or through
/// round `untilRound`.
struct AutoPlay: Codable, Sendable, Hashable {
    var until: Date?
    var untilRound: Int?
}

/// The new game for playing again, once someone started it after this one.
struct Rematch: Codable, Sendable, Hashable {
    let gameId: String
    let hostUid: String
    let uids: [String]
}

struct PublicRound: Codable, Sendable, Hashable {
    let number: Int
    let totalRounds: Int
    let dealerSeat: Int
    let trumpCard: Card?
    let trumpSuit: Suit?
    /// By seat; `nil` until that player has bid.
    let bids: [Int?]
    let tricksWon: [Int]
    let handSizes: [Int]
}

struct PublicTrick: Codable, Sendable, Hashable {
    let leaderSeat: Int
    /// In play order, starting with the leader.
    let cards: [Card]
}

struct LastTrick: Codable, Sendable, Hashable {
    let leaderSeat: Int
    let cards: [Card]
    let winnerSeat: Int
}

struct RoundResult: Codable, Sendable, Hashable {
    let round: Int
    let bids: [Int]
    let won: [Int]
    let deltas: [Int]
    let totals: [Int]
}

/// `games/{gameId}`
struct GameDoc: Codable, Sendable, Hashable {
    let status: GameStatus
    let roomKey: String
    let hostUid: String
    let settings: GameSettings
    let players: [Player]
    let playerUids: [String]
    let active: Bool
    let version: Int
    let round: PublicRound?
    let trick: PublicTrick?
    let lastTrick: LastTrick?
    let turnSeat: Int?
    let turnUid: String?
    let results: [RoundResult]
    let abandonedBy: String?
    /// Closed automatically after a long time without a move.
    let expired: Bool?
    /// People who let a bot play for them, by uid.
    var autoPlay: [String: AutoPlay]?
    /// The rounds in which a bot moved for a person on auto-play, by uid.
    var autoPlayedRounds: [String: [Int]]?
    var rematch: Rematch?
    /// Points lost for stalled moves, by uid and then by round (as a string).
    var stallPenalties: [String: [String: Int]]?
    /// The version whose waiting move another player handed to a bot.
    var botMoveVersion: Int?
    /// When the game last changed, i.e. since when the current turn has been waiting.
    let updatedAt: Date?

    /// Points a person loses for each stalled move the others hand to a bot, if the host chose so.
    static let stallPenaltyPoints = 5
    /// How long a turn may wait before the others may hand it to a bot (as in the backend).
    static let stallInterval: TimeInterval = 30 * 60

    func seat(of uid: String) -> Int? {
        playerUids.firstIndex(of: uid)
    }

    func name(atSeat seat: Int) -> String {
        players.indices.contains(seat) ? players[seat].name : "?"
    }

    func name(of uid: String) -> String? {
        players.first { $0.uid == uid }?.name
    }

    func isMyTurn(_ uid: String) -> Bool {
        active && turnUid == uid && !hasLeft(uid)
    }

    /// Whether `uid` left this running game, so that a bot plays their seat.
    func hasLeft(_ uid: String) -> Bool {
        players.contains { $0.uid == uid && $0.left == true }
    }

    /// `uid`'s auto-play while it lasts at `now`, else `nil`. Mirrors `autoPlays` in the backend.
    func activeAutoPlay(for uid: String, now: Date) -> AutoPlay? {
        guard active, let auto = autoPlay?[uid] else { return nil }
        if let until = auto.until, now >= until { return nil }
        if let untilRound = auto.untilRound, (round?.number ?? 1) > untilRound { return nil }
        return auto
    }

    /// The person who has kept the others waiting for `stallInterval` at `now`, if a bot doesn't
    /// move for them anyway.
    func stalledSeat(now: Date) -> Int? {
        guard active, let seat = turnSeat, let player = players[safe: seat],
              !player.isBot, player.left != true,
              activeAutoPlay(for: player.uid, now: now) == nil,
              botMoveVersion != version,
              let since = updatedAt, now.timeIntervalSince(since) >= Self.stallInterval else { return nil }
        return seat
    }

    /// The points `uid` lost for stalled moves in `round` only, in all rounds up to it (`upTo`),
    /// or in all rounds (no round). Mirrors `penaltyOf` in the backend.
    func penalty(of uid: String, round: Int? = nil, upTo: Bool = false) -> Int {
        (stallPenalties?[uid] ?? [:]).reduce(0) { sum, entry in
            guard let round else { return sum + entry.value }
            let r = Int(entry.key) ?? 0
            return (upTo ? r <= round : r == round) ? sum + entry.value : sum
        }
    }

    /// Whether a bot played for `uid` in `round` (auto-play or a stalled move).
    func wasAutoPlayed(_ uid: String, round: Int) -> Bool {
        autoPlayedRounds?[uid]?.contains(round) ?? false
    }

    /// Each seat's place by total, 1 for the best; tied seats share a place. `nil` for everyone
    /// while all totals are level.
    var places: [Int?] {
        let scores = totals
        guard let first = scores.first, !scores.allSatisfy({ $0 == first }) else {
            return scores.map { _ in nil }
        }
        return scores.map { score in 1 + scores.filter { $0 > score }.count }
    }

    /// The last completed trick, while it belongs to the current round. A new round starts with an
    /// empty table: the server keeps the previous round's last trick, but it is not shown.
    var lastTrickOfRound: LastTrick? {
        let tricksPlayed = round?.tricksWon.reduce(0, +) ?? 0
        return tricksPlayed > 0 ? lastTrick : nil
    }

    /// How `uid` did in the most recently scored round, or `nil` before the first one.
    func lastRoundSummary(for uid: String) -> RoundSummary? {
        guard let seat = seat(of: uid), let result = results.last,
              let bid = result.bids[safe: seat], let won = result.won[safe: seat],
              let points = result.deltas[safe: seat] else { return nil }
        return RoundSummary(round: result.round, bid: bid, won: won, points: points)
    }

    /// Current total score by seat, less points lost for stalling.
    var totals: [Int] {
        let last = results.last?.totals ?? []
        return players.indices.map { seat in
            (last[safe: seat] ?? 0) - penalty(of: players[seat].uid)
        }
    }

    /// Seats with the highest total.
    var leaders: [Int] {
        guard let best = totals.max() else { return [] }
        return totals.indices.filter { totals[$0] == best }
    }
}

/// How a player did in one round.
struct RoundSummary: Sendable, Hashable {
    let round: Int
    let bid: Int
    let won: Int
    let points: Int

    var madeBid: Bool {
        bid == won
    }
}

/// A card to play: one the player sees, or their own face-down card in the blind first round.
enum PlayableCard: Hashable, Sendable, Codable {
    case card(Card)
    case hidden

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if (try? container.decode(String.self)) == "hidden" {
            self = .hidden
        } else {
            self = .card(try container.decode(Card.self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .card(let card): try container.encode(card)
        case .hidden: try container.encode("hidden")
        }
    }

    /// The card's name, or "Your card" for the face-down one.
    var name: String {
        switch self {
        case .card(let card): card.accessibilityName
        case .hidden: String(localized: "Your card")
        }
    }
}

/// A bid chosen before the player's turn. `rejected` when the rules ruled it out on their turn.
struct QueuedBid: Codable, Sendable, Hashable {
    let round: Int
    let bid: Int
    var rejected: Bool?
}

/// A card chosen before the player's turn. `rejected` when the rules didn't allow it then.
struct QueuedCard: Codable, Sendable, Hashable {
    let round: Int
    let card: PlayableCard
    var rejected: Bool?
}

/// `games/{gameId}/hands/{uid}`, readable only by that player.
struct HandDoc: Codable, Sendable, Hashable {
    let cards: [Card]
    /// Cards that may be played now; empty unless it is this player's turn to play.
    let legalCards: [Card]
    /// The bid this player may not make now ("no even bids"), or `nil`.
    let forbiddenBid: Int?
    var queuedBid: QueuedBid?
    var queuedCard: QueuedCard?
    /// How many cards this player holds without seeing them (blind first round).
    var hiddenCards: Int?
    /// In a blind round, the others' cards by seat (`nil` for this player and once played).
    var othersCards: [Card?]?

    /// Whether the player can't see their own cards (blind first round).
    var isBlind: Bool {
        (hiddenCards ?? 0) > 0
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
