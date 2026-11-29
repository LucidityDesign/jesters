import Foundation
import Testing
@testable import Jesters

struct GameDocTests {
    static let json = #"""
    {
      "status": "playing",
      "roomKey": "K7Q2XM",
      "hostUid": "a",
      "settings": { "noEvenBids": true },
      "players": [{ "uid": "a", "name": "Anna" }, { "uid": "b", "name": "Ben" }, { "uid": "c", "name": "Cleo" }],
      "playerUids": ["a", "b", "c"],
      "active": true,
      "version": 12,
      "round": {
        "number": 2, "totalRounds": 20, "dealerSeat": 0, "trumpCard": "S4", "trumpSuit": "S",
        "bids": [0, 1, null], "tricksWon": [1, 0, 0], "handSizes": [1, 2, 2]
      },
      "trick": { "leaderSeat": 1, "cards": ["H2"] },
      "lastTrick": { "leaderSeat": 1, "cards": ["H3", "H9", "H14"], "winnerSeat": 0 },
      "turnSeat": 2,
      "turnUid": "c",
      "results": [{ "round": 1, "bids": [0, 1, 0], "won": [0, 1, 0], "deltas": [20, 30, 20], "totals": [20, 30, 20] }]
    }
    """#

    let game: GameDoc

    init() throws {
        game = try JSONDecoder().decode(GameDoc.self, from: Data(Self.json.utf8))
    }

    @Test func decodesTheServerDocument() {
        #expect(game.status == .playing)
        #expect(game.round?.trumpSuit == .spades)
        #expect(game.round?.bids == [0, 1, nil])
        #expect(game.trick?.cards.map(\.code) == ["H2"])
        #expect(game.lastTrick?.winnerSeat == 0)
        #expect(game.abandonedBy == nil)
    }

    @Test func answersSeatAndTurnQuestions() {
        #expect(game.seat(of: "b") == 1)
        #expect(game.seat(of: "x") == nil)
        #expect(game.name(atSeat: 2) == "Cleo")
        #expect(game.name(atSeat: 7) == "?")
        #expect(game.isMyTurn("c"))
        #expect(!game.isMyTurn("a"))
        #expect(game.status.isRunning)
    }

    @Test func showsTheLastTrickOnlyDuringItsRound() throws {
        #expect(game.lastTrickOfRound?.winnerSeat == 0)
        let newRound = Self.json.replacingOccurrences(of: #""tricksWon": [1, 0, 0]"#, with: #""tricksWon": [0, 0, 0]"#)
        let next = try JSONDecoder().decode(GameDoc.self, from: Data(newRound.utf8))
        #expect(next.lastTrick != nil)
        #expect(next.lastTrickOfRound == nil)
    }

    @Test func summarizesThePlayersLastRound() {
        #expect(game.lastRoundSummary(for: "b") == RoundSummary(round: 1, bid: 1, won: 1, points: 30))
        #expect(game.lastRoundSummary(for: "b")?.madeBid == true)
        #expect(game.lastRoundSummary(for: "x") == nil)
    }

    @Test func computesTotalsAndLeaders() {
        #expect(game.totals == [20, 30, 20])
        #expect(game.leaders == [1])
    }

    @Test func namesPlayersWhoDeletedTheirData() throws {
        let players = try JSONDecoder().decode([Player].self, from: Data(#"[{"uid":"a","name":""},{"uid":"b","name":"Ben"}]"#.utf8))
        #expect(players.map(\.name) == [String(localized: "Former player"), "Ben"])
        #expect(!players[0].name.isEmpty)
    }

    @Test func marksBots() throws {
        let players = try JSONDecoder().decode([Player].self, from: Data(#"[{"uid":"a","name":"Anna"},{"uid":"bot-1","name":"Merlin","bot":"beginner"}]"#.utf8))
        #expect(players.map(\.isBot) == [false, true])
        #expect(players[1].bot == "beginner")
        #expect(players[1].botLevel == .easy)
        #expect(players[0].botLevel == nil)
    }

    @Test func readsBotLevels() {
        #expect(BotLevel(stored: "hard") == .hard)
        #expect(BotLevel(stored: "medium") == .medium)
        #expect(BotLevel(stored: "something-new") == .easy)
    }

    @Test func omitsAMissingVersionWhenEncodingRequests() throws {
        let data = try JSONEncoder().encode(PlaceBidRequest(gameId: "g", version: nil, bid: 2))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["version"] == nil)
        #expect(object["bid"] as? Int == 2)
    }

    @Test func sendsNullToClearAQueuedChoice() throws {
        let data = try JSONEncoder().encode(QueueBidRequest(gameId: "g", bid: nil))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["action"] as? String == "queueBid")
        #expect(object["bid"] is NSNull)
        let card = try JSONEncoder().encode(QueueCardRequest(gameId: "g", card: .hidden))
        let cardObject = try #require(try JSONSerialization.jsonObject(with: card) as? [String: Any])
        #expect(cardObject["card"] as? String == "hidden")
    }

    @Test func sendsMovesThroughGameAction() throws {
        let data = try JSONEncoder().encode(PlayCardRequest(gameId: "g", version: 3, card: .card(Card(code: "H14")!)))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["action"] as? String == "playCard")
        #expect(object["card"] as? String == "H14")
    }

    @Test func readsTheBlindRoundAndQueuedChoices() throws {
        let json = #"""
        {"cards":[],"legalCards":[],"forbiddenBid":null,"hiddenCards":1,"othersCards":[null,"S4","W2"],
         "queuedBid":{"round":1,"bid":0,"rejected":true},"queuedCard":{"round":1,"card":"hidden"}}
        """#
        let hand = try JSONDecoder().decode(HandDoc.self, from: Data(json.utf8))
        #expect(hand.isBlind)
        #expect(hand.othersCards?.map { $0?.code } == [nil, "S4", "W2"])
        #expect(hand.queuedBid?.rejected == true)
        #expect(hand.queuedCard?.card == .hidden)
    }

    @Test func subtractsStallPenaltiesAndKnowsWhoLeft() throws {
        let changed = Self.json
            .replacingOccurrences(of: #""turnUid": "c","#, with: #""turnUid": "c", "stallPenalties": {"b": {"1": 5}}, "autoPlayedRounds": {"c": [1]},"#)
            .replacingOccurrences(of: #"{ "uid": "c", "name": "Cleo" }"#, with: #"{ "uid": "c", "name": "Cleo", "left": true }"#)
        let game = try JSONDecoder().decode(GameDoc.self, from: Data(changed.utf8))
        #expect(game.totals == [20, 25, 20])
        #expect(game.penalty(of: "b", round: 1) == 5)
        #expect(game.wasAutoPlayed("c", round: 1))
        #expect(game.hasLeft("c"))
        #expect(!game.isMyTurn("c"))
        #expect(game.places == [2, 1, 2])
    }
}
