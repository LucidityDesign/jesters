import Foundation
import Testing
@testable import Jesters

struct StatsTests {
    /// A finished game; `players` as JSON objects, `results` as [bids, won, totals] by round.
    static func game(_ players: String, _ results: [([Int], [Int], [Int])], extra: String = "") throws -> GameDoc {
        let rounds = results.enumerated().map { index, round in
            #"{"round":\#(index + 1),"bids":\#(round.0),"won":\#(round.1),"deltas":[],"totals":\#(round.2)}"#
        }
        let uids = try JSONSerialization.jsonObject(with: Data("[\(players)]".utf8)) as? [[String: Any]] ?? []
        let uidList = uids.map { "\"\($0["uid"] as? String ?? "")\"" }.joined(separator: ",")
        let json = """
        {"status":"finished","roomKey":"K","hostUid":"a","settings":{"noEvenBids":true},
         "players":[\(players)],"playerUids":[\(uidList)],
         "active":false,"version":1,"round":null,"trick":null,"lastTrick":null,
         "turnSeat":null,"turnUid":null,"results":[\(rounds.joined(separator: ","))]\(extra)}
        """
        return try JSONDecoder().decode(GameDoc.self, from: Data(json.utf8))
    }

    let stats: Stats

    init() throws {
        let anna = #"{"uid":"a","name":"Anna"}"#
        let ben = #"{"uid":"b","name":"Ben"}"#
        let cleo = #"{"uid":"c","name":"Cleo"}"#
        stats = Stats(games: [
            try Self.game("\(anna),\(ben),{\"uid\":\"bot-1\",\"name\":\"Bot\",\"bot\":\"hard\"}", [
                ([1, 0, 0], [1, 0, 0], [30, 20, 20]),
                ([1, 1, 0], [2, 0, 0], [20, 10, 40]),
            ]),
            try Self.game("\(anna),\(ben),\(cleo)", [([0, 1, 0], [0, 1, 0], [20, 30, 20])],
                          extra: #","autoPlayedRounds":{"a":[1]}"#),
            try Self.game("\(anna),{\"uid\":\"bot-2\",\"name\":\"Bot\",\"bot\":\"hard\"}", [([1, 0], [0, 1], [-10, -10])]),
        ], uid: "a")
    }

    @Test func countsThePlayersOwnGames() {
        #expect(stats.me.games == 3)
        #expect(stats.me.wins == 1)
        #expect(stats.me.points == 30)
        #expect(stats.me.best == 20)
        #expect(stats.me.places == 5)
    }

    @Test func countsOnlyBidsThePlayerMadeThemselves() {
        #expect(stats.me.rounds == 3)
        #expect(stats.me.hits == 1)
        #expect(stats.me.over == 1)
        #expect(stats.me.under == 1)
    }

    @Test func ranksOpponentsWithOneEntryPerBotLevel() {
        #expect(stats.opponents.map(\.key) == ["bot:hard", "b", "c"])
        let bot = stats.opponents[0]
        #expect(bot.games == 2 && bot.wins == 2 && bot.ahead == 0 && bot.behind == 1 && bot.level == 1)
        #expect(bot.rounds == 0)
        let ben = stats.opponents[1]
        #expect(ben.name == "Ben" && ben.games == 2 && ben.wins == 1 && ben.ahead == 1 && ben.behind == 1)
    }
}
