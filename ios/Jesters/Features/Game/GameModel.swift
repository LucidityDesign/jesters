import FirebaseFirestore
import Observation

/// One game: the public game document and the player's own hand, live from Firestore, plus actions.
@Observable
@MainActor
final class GameModel {
    let gameId: String
    let uid: String

    private(set) var game: GameDoc?
    private(set) var hand: HandDoc?
    /// The game was deleted or the player was removed from it.
    private(set) var isGone = false
    private(set) var isSending = false
    var errorMessage: String?
    /// The round just scored while the game was open, shown briefly as a toast.
    var roundSummary: RoundSummary?
    /// Emoji reactions on screen, by sender uid. Only those sent after the game was opened.
    private(set) var reactions: [String: ShownReaction] = [:]
    /// The game just ended while it was open: the table stays a moment before the results.
    private(set) var isHoldingFinalTrick = false

    init(gameId: String, uid: String) {
        self.gameId = gameId
        self.uid = uid
    }

    func observe() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.observeGame() }
            group.addTask { await self.observeHand() }
            group.addTask { await self.observeReactions() }
        }
    }

    private func observeGame() async {
        let reference = Firestore.firestore().collection("games").document(gameId)
        do {
            for try await game in reference.values(GameDoc.self) {
                // Rounds scored before the game was opened are not announced.
                if let game, let previous = self.game, game.results.count > previous.results.count {
                    roundSummary = game.lastRoundSummary(for: uid)
                }
                if let game, let previous = self.game, previous.status.isRunning, !game.status.isRunning,
                   game.status == .finished {
                    holdFinalTrick()
                }
                self.game = game
                isGone = game == nil
            }
        } catch {
            // Reading fails once the player is no longer part of the game.
            game = nil
            isGone = true
        }
    }

    private func observeHand() async {
        let reference = Firestore.firestore().document("games/\(gameId)/hands/\(uid)")
        do {
            for try await hand in reference.values(HandDoc.self) {
                self.hand = hand
            }
        } catch {
            // Access problems are reported by the game listener.
        }
    }

    /// How long the last trick stays on the table before the results, when the game ends.
    static let finalTrickDuration: Duration = .seconds(5)

    private func holdFinalTrick() {
        isHoldingFinalTrick = true
        Task {
            try? await Task.sleep(for: Self.finalTrickDuration)
            isHoldingFinalTrick = false
        }
    }

    private func observeReactions() async {
        for await reaction in ReactionFeed.reactions(gameId: gameId) {
            reactions[reaction.uid] = reaction
            Task {
                try? await Task.sleep(for: ShownReaction.duration)
                if reactions[reaction.uid]?.nonce == reaction.nonce {
                    reactions[reaction.uid] = nil
                }
            }
        }
    }

    // MARK: Lobby

    func setNoEvenBids(_ enabled: Bool) async {
        await send { try await API.updateSettings(gameId: self.gameId, noEvenBids: enabled) }
    }

    func setStallPenalty(_ enabled: Bool) async {
        await send { try await API.updateSettings(gameId: self.gameId, stallPenalty: enabled) }
    }

    func setBlindFirstRound(_ enabled: Bool) async {
        await send { try await API.updateSettings(gameId: self.gameId, blindFirstRound: enabled) }
    }

    func start() async {
        await send { try await API.startGame(gameId: self.gameId) }
    }

    func addBot(level: BotLevel) async {
        await send { try await API.addBot(gameId: self.gameId, level: level) }
    }

    func remove(_ playerUid: String) async {
        await send { try await API.removePlayer(gameId: self.gameId, uid: playerUid) }
    }

    /// Returns whether leaving worked.
    func leave() async -> Bool {
        await send { try await API.leaveGame(gameId: self.gameId) }
    }

    // MARK: Playing

    func chooseTrump(_ suit: Suit) async {
        let request = ChooseTrumpRequest(gameId: gameId, version: game?.version, suit: suit)
        await send { try await API.chooseTrump(request) }
    }

    func bid(_ bid: Int) async {
        let request = PlaceBidRequest(gameId: gameId, version: game?.version, bid: bid)
        await send { try await API.placeBid(request) }
    }

    func play(_ card: PlayableCard) async {
        let request = PlayCardRequest(gameId: gameId, version: game?.version, card: card)
        await send { try await API.playCard(request) }
    }

    /// Chooses the bid to place on the player's turn; `nil` clears it.
    func queueBid(_ bid: Int?) async {
        let request = QueueBidRequest(gameId: gameId, bid: bid)
        await send { try await API.queueBid(request) }
    }

    /// Chooses the card to play on the player's turn, if allowed then; `nil` clears it.
    func queueCard(_ card: PlayableCard?) async {
        let request = QueueCardRequest(gameId: gameId, card: card)
        await send { try await API.queueCard(request) }
    }

    /// Lets a bot play for the player for some minutes or rounds.
    func startAutoPlay(minutes: Int? = nil, rounds: Int? = nil) async {
        let request = SetAutoPlayRequest(gameId: gameId, on: true, minutes: minutes, rounds: rounds)
        await send { try await API.setAutoPlay(request) }
    }

    func stopAutoPlay() async {
        let request = SetAutoPlayRequest(gameId: gameId, on: false)
        await send { try await API.setAutoPlay(request) }
    }

    /// Hands the waiting move of a player who has stalled to a bot.
    func letBotMove() async {
        guard let version = game?.version else { return }
        let request = LetBotMoveRequest(gameId: gameId, version: version)
        await send { try await API.letBotMove(request) }
    }

    /// Starts or joins the next game with the same players; returns its id.
    func playAgain() async -> String? {
        var next: String?
        let ok = await send { next = try await API.playAgain(gameId: self.gameId) }
        return ok ? next : nil
    }

    func react(_ emoji: String) async {
        do {
            try await API.sendReaction(gameId: gameId, uid: uid, emoji: emoji)
        } catch {
            // Reactions are a nice extra; at most one per second is allowed.
        }
    }

    @discardableResult
    private func send(_ action: () async throws -> Void) async -> Bool {
        guard !isSending else { return false }
        isSending = true
        defer { isSending = false }
        do {
            try await action()
            errorMessage = nil
            return true
        } catch {
            errorMessage = APIError.message(for: error)
            return false
        }
    }
}
