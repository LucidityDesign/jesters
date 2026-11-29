import Foundation

// Statistics from the finished games a player can read: their own, all of them; everyone else's,
// only from the games they played together. Mirrors web/src/stats.ts.

/// One person's (or one bot level's) record.
struct Tally: Hashable, Sendable {
    /// The uid, or `bot:<level>`: all bots of one level count as one opponent.
    let key: String
    /// The name in the most recent game; empty for bots.
    let name: String
    let bot: BotLevel?
    var games = 0
    /// Games finished first, ties included.
    var wins = 0
    var points = 0
    var best = Int.min
    /// Sum of places (1 = first), for the average.
    var places = 0
    /// Rounds bid by the person themselves (not by a bot for them).
    var rounds = 0
    var hits = 0
    var over = 0
    var under = 0
    /// Against the player, in their games together: finished ahead of them, behind them, level.
    var ahead = 0
    var behind = 0
    var level = 0

    var winRate: Double { games == 0 ? 0 : Double(wins) / Double(games) }
    var averagePoints: Double { games == 0 ? 0 : Double(points) / Double(games) }
    var averagePlace: Double { games == 0 ? 0 : Double(places) / Double(games) }
    /// Share of rounds that won exactly the bid; `nil` without rounds.
    var hitRate: Double? { rounds == 0 ? nil : Double(hits) / Double(rounds) }

    /// Win rate first, then average points, then more games.
    static func ranksBefore(_ a: Tally, _ b: Tally) -> Bool {
        if a.winRate != b.winRate { return a.winRate > b.winRate }
        if a.averagePoints != b.averagePoints { return a.averagePoints > b.averagePoints }
        return a.games > b.games
    }
}

struct Stats: Sendable {
    let me: Tally
    let opponents: [Tally]

    /// `games` newest first (names are taken from the newest game). Only finished games count.
    init(games: [GameDoc], uid: String) {
        var me = Tally(key: uid, name: "", bot: nil)
        var opponents: [String: Tally] = [:]
        var order: [String] = []

        for game in games {
            guard game.status == .finished, let mySeat = game.seat(of: uid) else { continue }
            let scores = game.totals
            guard let best = scores.max(), let myScore = scores[safe: mySeat] else { continue }

            for (seat, player) in game.players.enumerated() {
                let bot = player.botLevel
                // Someone who deleted their data has no name and can't be told apart.
                if bot == nil && player.name == String(localized: "Former player") { continue }
                let score = scores[safe: seat] ?? 0
                var tally: Tally
                if seat == mySeat {
                    tally = me
                } else {
                    let key = bot.map { "bot:\($0.rawValue)" } ?? player.uid
                    if opponents[key] == nil { order.append(key) }
                    tally = opponents[key] ?? Tally(key: key, name: bot == nil ? player.name : "", bot: bot)
                }
                tally.games += 1
                if score == best { tally.wins += 1 }
                tally.points += score
                tally.best = max(tally.best, score)
                tally.places += 1 + scores.filter { $0 > score }.count
                if bot == nil && player.left != true {
                    Self.countBids(&tally, game: game, seat: seat)
                }
                if seat == mySeat {
                    me = tally
                } else {
                    if myScore > score { tally.ahead += 1 } else if myScore < score { tally.behind += 1 } else { tally.level += 1 }
                    opponents[tally.key] = tally
                }
            }
        }
        self.me = me
        self.opponents = order.compactMap { opponents[$0] }.sorted(by: Tally.ranksBefore)
    }

    /// Adds the rounds a person bid themselves; rounds a bot played for them don't count.
    private static func countBids(_ tally: inout Tally, game: GameDoc, seat: Int) {
        let uid = game.playerUids[safe: seat] ?? ""
        for result in game.results where !game.wasAutoPlayed(uid, round: result.round) {
            guard let bid = result.bids[safe: seat], let won = result.won[safe: seat] else { continue }
            tally.rounds += 1
            if won == bid { tally.hits += 1 } else if won > bid { tally.over += 1 } else { tally.under += 1 }
        }
    }
}
