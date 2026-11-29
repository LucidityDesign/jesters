import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions

struct RoomResponse: Decodable, Sendable {
    let gameId: String
    let roomKey: String
}

private struct GameIdResponse: Decodable, Sendable {
    let gameId: String
}

private struct OKResponse: Decodable, Sendable {}

private struct EmptyRequest: Encodable, Sendable {}

private struct VersionResponse: Decodable, Sendable {
    let version: Int
}

private struct CreateRoomRequest: Encodable, Sendable {
    let name: String
}

private struct JoinRoomRequest: Encodable, Sendable {
    let roomKey: String
    let name: String
}

private struct GameRequest: Encodable, Sendable {
    let gameId: String
}

/// Only the given settings change; the others are left out of the request.
private struct SettingsRequest: Encodable, Sendable {
    let gameId: String
    var noEvenBids: Bool?
    var stallPenalty: Bool?
    var blindFirstRound: Bool?
}

private struct AddBotRequest: Encodable, Sendable {
    let gameId: String
    let level: String
}

private struct RemovePlayerRequest: Encodable, Sendable {
    let gameId: String
    let uid: String
}

struct TransferCodeResponse: Decodable, Sendable {
    let code: String
    /// Milliseconds since 1970.
    let expiresAt: Double
}

private struct RedeemRequest: Encodable, Sendable {
    let code: String
}

private struct RedeemResponse: Decodable, Sendable {
    let token: String
    let displayName: String?
}

// Moves and other actions in a running game all go through the one function `gameAction`, so one
// warm server instance answers every move. `action` names the action.

struct ChooseTrumpRequest: Encodable, Sendable {
    var action = "chooseTrump"
    let gameId: String
    let version: Int?
    let suit: Suit
}

struct PlaceBidRequest: Encodable, Sendable {
    var action = "placeBid"
    let gameId: String
    let version: Int?
    let bid: Int
}

struct PlayCardRequest: Encodable, Sendable {
    var action = "playCard"
    let gameId: String
    let version: Int?
    let card: PlayableCard
}

/// Queues a bid for the player's turn; `nil` clears it (sent as `null`, which the server requires).
struct QueueBidRequest: Encodable, Sendable {
    let gameId: String
    let bid: Int?

    private enum CodingKeys: String, CodingKey { case action, gameId, bid }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("queueBid", forKey: .action)
        try container.encode(gameId, forKey: .gameId)
        if let bid { try container.encode(bid, forKey: .bid) } else { try container.encodeNil(forKey: .bid) }
    }
}

/// Queues a card for the player's turn; `nil` clears it (sent as `null`).
struct QueueCardRequest: Encodable, Sendable {
    let gameId: String
    let card: PlayableCard?

    private enum CodingKeys: String, CodingKey { case action, gameId, card }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("queueCard", forKey: .action)
        try container.encode(gameId, forKey: .gameId)
        if let card { try container.encode(card, forKey: .card) } else { try container.encodeNil(forKey: .card) }
    }
}

/// Auto-play on (with exactly one limit: `minutes` or `rounds`) or off.
struct SetAutoPlayRequest: Encodable, Sendable {
    var action = "setAutoPlay"
    let gameId: String
    let on: Bool
    var minutes: Int?
    var rounds: Int?
}

struct LetBotMoveRequest: Encodable, Sendable {
    var action = "letBotMove"
    let gameId: String
    let version: Int
}

/// Calls to Firebase Auth, the user profile and the Cloud Functions backend.
enum API {
    /// Signs in as an anonymous guest unless already signed in. Returns the user id.
    static func signInAsGuest() async throws -> String {
        if let user = Auth.auth().currentUser {
            return user.uid
        }
        return try await Auth.auth().signInAnonymously().user.uid
    }

    /// The signed-in guest's id.
    static var currentUid: String? {
        Auth.auth().currentUser?.uid
    }

    /// Stores the name, time zone and language, used for reminders at sensible local times.
    static func saveProfile(uid: String, displayName: String) async throws {
        let profile: [String: Any] = [
            "displayName": displayName,
            "timeZone": TimeZone.current.identifier,
            "locale": Locale.current.identifier(.bcp47),
        ]
        try await Firestore.firestore().collection("users").document(uid).setData(profile, merge: true)
    }

    /// One device per guest, so the list holds just this device's token.
    static func saveFCMToken(uid: String, token: String) async throws {
        try await Firestore.firestore().collection("users").document(uid).setData(["fcmTokens": [token]], merge: true)
    }

    /// Deletes the guest's data and account on the server (see `deleteMyData` in the backend), then signs out.
    static func deleteMyData() async throws {
        let _: OKResponse = try await call("deleteMyData", EmptyRequest())
        try Auth.auth().signOut()
    }

    static func createRoom(name: String) async throws -> RoomResponse {
        try await call("createRoom", CreateRoomRequest(name: name))
    }

    /// Returns the game id.
    static func joinRoom(key: String, name: String) async throws -> String {
        let response: GameIdResponse = try await call("joinRoom", JoinRoomRequest(roomKey: key, name: name))
        return response.gameId
    }

    static func updateSettings(
        gameId: String,
        noEvenBids: Bool? = nil,
        stallPenalty: Bool? = nil,
        blindFirstRound: Bool? = nil
    ) async throws {
        let request = SettingsRequest(
            gameId: gameId,
            noEvenBids: noEvenBids,
            stallPenalty: stallPenalty,
            blindFirstRound: blindFirstRound
        )
        let _: OKResponse = try await call("updateSettings", request)
    }

    static func startGame(gameId: String) async throws {
        let _: OKResponse = try await call("startGame", GameRequest(gameId: gameId))
    }

    static func addBot(gameId: String, level: BotLevel) async throws {
        let _: OKResponse = try await call("addBot", AddBotRequest(gameId: gameId, level: level.rawValue))
    }

    static func removePlayer(gameId: String, uid: String) async throws {
        let _: OKResponse = try await call("removePlayer", RemovePlayerRequest(gameId: gameId, uid: uid))
    }

    static func leaveGame(gameId: String) async throws {
        let _: OKResponse = try await call("leaveGame", GameRequest(gameId: gameId))
    }

    /// Starts or joins the new game after `gameId` ended; returns the new game's id.
    static func playAgain(gameId: String) async throws -> String {
        let response: GameIdResponse = try await call("playAgain", GameRequest(gameId: gameId))
        return response.gameId
    }

    static func chooseTrump(_ request: ChooseTrumpRequest) async throws {
        try await gameAction(request)
    }

    static func placeBid(_ request: PlaceBidRequest) async throws {
        try await gameAction(request)
    }

    static func playCard(_ request: PlayCardRequest) async throws {
        try await gameAction(request)
    }

    static func queueBid(_ request: QueueBidRequest) async throws {
        try await gameAction(request)
    }

    static func queueCard(_ request: QueueCardRequest) async throws {
        try await gameAction(request)
    }

    static func setAutoPlay(_ request: SetAutoPlayRequest) async throws {
        try await gameAction(request)
    }

    /// Hands the move of a player who has kept everyone waiting to a bot.
    static func letBotMove(_ request: LetBotMoveRequest) async throws {
        try await gameAction(request)
    }

    /// A code to enter on another device to move this guest there.
    static func createTransferCode() async throws -> TransferCodeResponse {
        try await call("createTransferCode", EmptyRequest())
    }

    /// Signs in here as the guest the transfer code belongs to. Returns their name, if known.
    static func moveHere(code: String) async throws -> String? {
        let response: RedeemResponse = try await call("redeemTransferCode", RedeemRequest(code: code))
        try await Auth.auth().signIn(withCustomToken: response.token)
        return response.displayName
    }

    /// Sends an emoji reaction to the other players. It replaces the player's previous one.
    static func sendReaction(gameId: String, uid: String, emoji: String) async throws {
        let nonce = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        try await Firestore.firestore().document("games/\(gameId)/reactions/\(uid)").setData([
            "emoji": emoji,
            "at": FieldValue.serverTimestamp(),
            "nonce": nonce,
        ])
    }

    private static func gameAction<Request: Encodable & Sendable>(_ request: Request) async throws {
        let _: VersionResponse = try await call("gameAction", request)
    }

    private static func call<Request: Encodable & Sendable, Response: Decodable & Sendable>(
        _ name: String,
        _ request: Request
    ) async throws -> Response {
        let callable = Backend.functions().httpsCallable(name, requestAs: Request.self, responseAs: Response.self)
        return try await callable.call(request)
    }
}
