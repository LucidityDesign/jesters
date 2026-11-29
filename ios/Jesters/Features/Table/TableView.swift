import SwiftUI

/// The game screen: players, trump, the current trick, whose turn it is, and the player's hand.
struct TableView: View {
    let model: GameModel
    let game: GameDoc

    @State private var selectedCard: PlayableCard?
    @State private var isShowingScores = false
    @State private var isShowingLookBack = false
    @State private var isShowingReactions = false

    private var isMyTurn: Bool {
        game.isMyTurn(model.uid)
    }

    private var mySeat: Int {
        game.seat(of: model.uid) ?? 0
    }

    private var isBlind: Bool {
        model.hand?.isBlind ?? false
    }

    /// The cards in the player's hand: face down in the blind first round.
    private var hand: [PlayableCard] {
        if let hidden = model.hand?.hiddenCards, hidden > 0 {
            return Array(repeating: .hidden, count: hidden)
        }
        return Card.sortedHand(model.hand?.cards ?? []).map(PlayableCard.card)
    }

    private var roundNumber: Int? {
        game.round?.number
    }

    /// The bid chosen for this round before the player's turn, if any.
    private var queuedBid: QueuedBid? {
        guard let queued = model.hand?.queuedBid, queued.round == roundNumber else { return nil }
        return queued
    }

    /// The card chosen for this round before the player's turn, if any.
    private var queuedCard: QueuedCard? {
        guard let queued = model.hand?.queuedCard, queued.round == roundNumber else { return nil }
        return queued
    }

    /// Before their turn, a player may choose their bid already.
    private var canQueueBid: Bool {
        !isMyTurn && !game.hasLeft(model.uid) && model.hand != nil
            && (game.status == .bidding || game.status == .choosingTrump)
            && (game.round?.bids[safe: mySeat] ?? nil) == nil
    }

    /// Before their turn, a player may choose the card to play on it.
    private var canQueueCard: Bool {
        !isMyTurn && !game.hasLeft(model.uid) && model.hand != nil && game.status == .playing
    }

    /// With only one card the rules allow, the server plays it for the player after a moment.
    private var hasOnlyCard: Bool {
        guard isMyTurn, game.status == .playing, let hand = model.hand else { return false }
        return hand.isBlind ? hand.hiddenCards == 1 : hand.legalCards.count == 1
    }

    var body: some View {
        // Auto-play and stalled turns run out by the clock.
        TimelineView(.periodic(from: .now, by: 15)) { context in
            content(now: context.date)
        }
        .navigationTitle(roundTitle)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    isShowingReactions = true
                } label: {
                    Label("Send a reaction", systemImage: "face.smiling")
                }
                Button {
                    isShowingLookBack = true
                } label: {
                    Label("Last trick and round", systemImage: "clock.arrow.circlepath")
                }
                Button {
                    isShowingScores = true
                } label: {
                    Label("Scores", systemImage: "list.number")
                }
            }
        }
        .leaveGameMenu(model: model, game: game)
        .sheet(isPresented: $isShowingScores) {
            NavigationStack {
                ScoreSheetView(game: game)
                    .navigationTitle("Scores")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isShowingScores = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $isShowingLookBack) {
            LookBackSheet(game: game)
        }
        .sheet(isPresented: $isShowingReactions) {
            ReactionPicker { emoji in
                isShowingReactions = false
                Task { await model.react(emoji) }
            }
            .presentationDetents([.medium])
        }
        .sensoryFeedback(.impact, trigger: isMyTurn) { wasMyTurn, isMyTurn in !wasMyTurn && isMyTurn }
        .onChange(of: isMyTurn) { _, isMyTurn in
            // VoiceOver users don't see the banner change.
            if isMyTurn {
                AccessibilityNotification.Announcement(bannerText).post()
            }
        }
        .onChange(of: game.version) { selectedCard = nil }
    }

    private func content(now: Date) -> some View {
        let myAutoPlay = game.activeAutoPlay(for: model.uid, now: now)
        let stalled = game.turnUid != model.uid ? game.stalledSeat(now: now) : nil
        return VStack(spacing: 12) {
            PlayersView(
                game: game,
                uid: model.uid,
                now: now,
                reactions: model.reactions,
                othersCards: model.hand?.othersCards ?? []
            )
            RoundInfoView(game: game)
            TrickView(game: game)
            Spacer(minLength: 0)
            if let myAutoPlay {
                autoPlayBar(myAutoPlay, now: now)
            } else if let stalled {
                stalledBar(seat: stalled, now: now)
            }
            banner
            actions
            hints
            HandView(
                cards: hand,
                legalCards: Set(model.hand?.legalCards ?? []),
                canPlay: isMyTurn && game.status == .playing && !model.isSending,
                canQueue: canQueueCard && !model.isSending,
                queued: queuedCard?.rejected == true ? nil : queuedCard?.card,
                selected: $selectedCard,
                onPlay: { card in Task { await model.play(card) } },
                onQueue: { card in Task { await model.queueCard(card) } }
            )
            if myAutoPlay == nil, !game.hasLeft(model.uid) {
                AutoPlayMenu(isEnabled: !model.isSending) { minutes, rounds in
                    Task { await model.startAutoPlay(minutes: minutes, rounds: rounds) }
                }
            }
        }
        .padding(.vertical)
    }

    private var roundTitle: Text {
        guard let round = game.round else { return Text(verbatim: "") }
        return Text("Round \(round.number) of \(round.totalRounds)")
    }

    private var banner: some View {
        Text(bannerText)
            .font(.headline)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(10)
            .background(
                isMyTurn ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.1),
                in: RoundedRectangle(cornerRadius: 10)
            )
            .padding(.horizontal)
    }

    private var bannerText: String {
        let name = game.turnSeat.map(game.name(atSeat:)) ?? "?"
        switch game.status {
        case .choosingTrump:
            return isMyTurn
                ? String(localized: "A Wizard was turned up. Choose trump.")
                : String(localized: "Waiting for \(name) to choose trump")
        case .bidding:
            return isMyTurn
                ? String(localized: "How many tricks will you take?")
                : String(localized: "Waiting for \(name) to bid")
        case .playing:
            return isMyTurn
                ? String(localized: "Your turn: tap a card, then tap it again to play")
                : String(localized: "Waiting for \(name) to play")
        case .finished:
            return String(localized: "Game over")
        case .lobby, .abandoned:
            return ""
        }
    }

    private func autoPlayBar(_ auto: AutoPlay, now: Date) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("🤖 Auto-play is on").font(.subheadline.bold())
                Text(autoPlayEnd(auto, now: now)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Take over") {
                Task { await model.stopAutoPlay() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isSending)
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal)
    }

    private func stalledBar(seat: Int, now: Date) -> some View {
        let waited = now.timeIntervalSince(game.updatedAt ?? now)
        let name = game.name(atSeat: seat)
        let time = Duration.seconds(waited).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2))
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(name) hasn't moved for \(time).").font(.subheadline)
                if game.settings.stallPenalty == true {
                    Text("A bot move costs them \(GameDoc.stallPenaltyPoints) points.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Let a bot move") {
                Task { await model.letBotMove() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isSending)
        }
        .padding(10)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal)
    }

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 8) {
            if isMyTurn, game.status == .bidding, let round = game.round {
                BidPicker(
                    maxBid: round.number,
                    forbiddenBid: model.hand?.forbiddenBid,
                    rejected: queuedBid?.rejected == true ? queuedBid?.bid : nil,
                    isEnabled: !model.isSending
                ) { bid in
                    Task { await model.bid(bid) }
                }
            }
            if canQueueBid, let round = game.round {
                QueueBidPicker(maxBid: round.number, queued: queuedBid?.bid, isEnabled: !model.isSending) { bid in
                    Task { await model.queueBid(bid) }
                }
            }
            if isMyTurn, game.status == .choosingTrump {
                TrumpPicker(isEnabled: !model.isSending) { suit in
                    Task { await model.chooseTrump(suit) }
                }
            }
            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private var hints: some View {
        VStack(spacing: 4) {
            if isMyTurn, game.status == .playing, let queuedCard, queuedCard.rejected == true {
                Text("Your chosen card \(queuedCard.card.name) can't be played on this trick. Choose another.")
                    .foregroundStyle(.red)
            }
            if canQueueCard, !hand.isEmpty {
                if let queuedCard, queuedCard.rejected != true {
                    Text("\(queuedCard.card.name) is played when it's your turn, if it's allowed then. Tap it again to clear it.")
                } else {
                    Text("Tap a card to play it when it's your turn.")
                }
            }
            if hasOnlyCard {
                Text("Your only playable card is played in a moment.")
            }
            if isBlind {
                Text("Round 1 is played blind: you see everyone's card but your own.")
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal)
    }
}

/// When the player's auto-play ends.
func autoPlayEnd(_ auto: AutoPlay, now: Date) -> String {
    if let until = auto.until {
        let minutes = max(1, Int((until.timeIntervalSince(now) / 60).rounded(.up)))
        return String(localized: "\(minutes) min left")
    }
    if let round = auto.untilRound {
        return String(localized: "Until the end of round \(round)")
    }
    return String(localized: "Until you take over")
}

/// One row per player: turn marker, name, badges, bid, tricks won and total score.
struct PlayersView: View {
    let game: GameDoc
    let uid: String
    let now: Date
    let reactions: [String: ShownReaction]
    /// In the blind first round, the others' cards by seat.
    let othersCards: [Card?]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(game.players.enumerated()), id: \.element.uid) { seat, player in
                HStack(spacing: 8) {
                    Image(systemName: game.turnSeat == seat ? "circle.fill" : "circle")
                        .font(.caption2)
                        .foregroundStyle(game.turnSeat == seat ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                    Text(player.name)
                        .fontWeight(player.uid == uid ? .bold : .regular)
                        .lineLimit(1)
                    if let level = player.botLevel {
                        badge(Text("Bot (\(level.name))"))
                    } else if let note = botModeNote(player) {
                        badge(Text(note))
                    }
                    if game.round?.dealerSeat == seat {
                        badge(Text("Dealer"))
                    }
                    if let card = othersCards[safe: seat] ?? nil {
                        CardView(card: card, size: 0.45)
                    }
                    if let reaction = reactions[player.uid] {
                        Text(reaction.emoji)
                            .font(.title2)
                            .transition(.scale.combined(with: .opacity))
                            .id(reaction.nonce)
                            .accessibilityLabel(Text("Reaction: \(reaction.emoji)"))
                    }
                    Spacer()
                    bidText(seat: seat)
                        .font(.subheadline)
                        .monospacedDigit()
                    Text(game.totals[safe: seat] ?? 0, format: .number)
                        .font(.subheadline.bold())
                        .monospacedDigit()
                        .frame(minWidth: 44, alignment: .trailing)
                        .accessibilityLabel(Text("Score: \(game.totals[safe: seat] ?? 0)"))
                }
                .animation(.spring, value: reactions[player.uid])
                .accessibilityElement(children: .combine)
                .accessibilityValue(game.turnSeat == seat ? Text("Current turn") : Text(verbatim: ""))
            }
        }
        .padding(.horizontal)
    }

    private func badge(_ text: Text) -> some View {
        text
            .font(.caption)
            .lineLimit(1)
            .padding(.horizontal, 6)
            .background(.quaternary, in: Capsule())
    }

    /// Why a bot plays for a person, if one does.
    private func botModeNote(_ player: Player) -> String? {
        if player.left == true { return String(localized: "Left · a bot plays") }
        guard let auto = game.activeAutoPlay(for: player.uid, now: now) else { return nil }
        return "🤖 " + autoPlayEnd(auto, now: now)
    }

    private func bidText(seat: Int) -> Text {
        let won = game.round?.tricksWon[safe: seat] ?? 0
        guard let bid = game.round?.bids[safe: seat] ?? nil else {
            return Text("won \(won)")
        }
        return Text("won \(won) of \(bid)")
    }
}

/// Trump and the total of the bids so far.
struct RoundInfoView: View {
    let game: GameDoc

    var body: some View {
        HStack {
            if let trumpCard = game.round?.trumpCard {
                CardView(card: trumpCard, size: 0.6)
            }
            if let suit = game.round?.trumpSuit {
                if game.round?.trumpCard?.kind == .wizard, let dealer = game.round?.dealerSeat {
                    Text("Trump: \(Text(suit.symbol).foregroundStyle(suit.color)) \(suit.name) (chosen by \(game.name(atSeat: dealer)))")
                } else {
                    Text("Trump: \(Text(suit.symbol).foregroundStyle(suit.color)) \(suit.name)")
                }
            } else if game.status == .choosingTrump {
                Text("Trump: to be chosen")
            } else if game.round?.trumpCard != nil {
                Text("No trump (Jester)")
            } else {
                Text("No trump (last round)")
            }
            Spacer()
            if let round = game.round {
                let total = round.bids.compactMap { $0 }.reduce(0, +)
                Text("Bids: \(total) of \(round.number)")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .padding(.horizontal)
    }
}

/// The cards of the current trick, or the round's last trick while the next one has not started.
struct TrickView: View {
    let game: GameDoc

    var body: some View {
        VStack(spacing: 6) {
            if let trick = game.trick, !trick.cards.isEmpty {
                cards(trick.cards, leaderSeat: trick.leaderSeat)
                Text("Current trick").font(.caption).foregroundStyle(.secondary)
            } else if let last = game.lastTrickOfRound {
                cards(last.cards, leaderSeat: last.leaderSeat)
                    .opacity(0.6)
                Text("\(game.name(atSeat: last.winnerSeat)) won the last trick")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("No cards played yet")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    private func cards(_ cards: [Card], leaderSeat: Int) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(cards.enumerated()), id: \.element) { index, card in
                VStack(spacing: 4) {
                    CardView(card: card)
                    Text(game.name(atSeat: (leaderSeat + index) % max(game.players.count, 1)))
                        .font(.caption2)
                        .lineLimit(1)
                        .frame(maxWidth: 56)
                }
            }
        }
    }
}

/// The player's cards. On their turn: tap to select, tap again to play. Before it: tap to choose
/// the card to play on it, tap again to clear the choice.
struct HandView: View {
    let cards: [PlayableCard]
    let legalCards: Set<Card>
    let canPlay: Bool
    let canQueue: Bool
    let queued: PlayableCard?
    @Binding var selected: PlayableCard?
    let onPlay: (PlayableCard) -> Void
    let onQueue: (PlayableCard?) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(cards.enumerated()), id: \.offset) { _, card in
                    let isPlayable = canPlay && isLegal(card)
                    let isQueued = queued == card
                    PlayableCardView(
                        card: card,
                        isDimmed: canPlay && !isPlayable,
                        isSelected: selected == card,
                        isQueued: isQueued
                    )
                    .onTapGesture { tap(card, isPlayable: isPlayable, isQueued: isQueued) }
                    .accessibilityAddTraits(isPlayable || canQueue ? .isButton : [])
                    .accessibilityAddTraits(isQueued ? .isSelected : [])
                    .accessibilityValue(canPlay && !isPlayable ? Text("Can't be played now") : Text(verbatim: ""))
                    .accessibilityHint(
                        isPlayable ? Text("Double-tap to play")
                            : canQueue ? Text("Double-tap to play it when it's your turn") : Text(verbatim: "")
                    )
                    .accessibilityAction {
                        if isPlayable { onPlay(card) } else if canQueue { onQueue(isQueued ? nil : card) }
                    }
                }
            }
            .padding(.top, 16)
            .padding(.horizontal)
        }
        .frame(height: 100)
    }

    /// Only one card is ever dealt face down, so it is the one to play.
    private func isLegal(_ card: PlayableCard) -> Bool {
        switch card {
        case .card(let card): legalCards.contains(card)
        case .hidden: true
        }
    }

    private func tap(_ card: PlayableCard, isPlayable: Bool, isQueued: Bool) {
        if canQueue {
            onQueue(isQueued ? nil : card)
            return
        }
        guard isPlayable else { return }
        if selected == card {
            selected = nil
            onPlay(card)
        } else {
            selected = card
        }
    }
}

struct BidPicker: View {
    let maxBid: Int
    let forbiddenBid: Int?
    /// The queued bid the rules ruled out, or `nil`.
    var rejected: Int?
    let isEnabled: Bool
    let onBid: (Int) -> Void

    var body: some View {
        VStack(spacing: 6) {
            if let rejected {
                Text("Your queued bid of \(rejected) isn't possible. Choose again.")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(0...maxBid, id: \.self) { bid in
                        Button {
                            onBid(bid)
                        } label: {
                            Text(bid, format: .number)
                                .frame(minWidth: 28)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!isEnabled || bid == forbiddenBid)
                    }
                }
            }
            if let forbiddenBid {
                Text("You can't bid \(forbiddenBid): the total of all bids must not equal the number of cards.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

/// Before their turn, a player may choose their bid: it is placed as soon as it is their turn.
/// Tapping the chosen bid again clears it.
struct QueueBidPicker: View {
    let maxBid: Int
    let queued: Int?
    let isEnabled: Bool
    let onQueue: (Int?) -> Void

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let queued {
                    Text("Your bid \(queued) is placed when it's your turn. Tap it again to clear it.")
                } else {
                    Text("Choose your bid now: it is placed when it's your turn.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(0...maxBid, id: \.self) { bid in
                        let isQueued = bid == queued
                        Button {
                            onQueue(isQueued ? nil : bid)
                        } label: {
                            Text(bid, format: .number)
                                .frame(minWidth: 28)
                        }
                        .buttonStyle(.bordered)
                        .tint(isQueued ? .accentColor : .secondary)
                        .accessibilityAddTraits(isQueued ? .isSelected : [])
                        .disabled(!isEnabled)
                    }
                }
            }
        }
    }
}

struct TrumpPicker: View {
    let isEnabled: Bool
    let onChoose: (Suit) -> Void

    var body: some View {
        HStack {
            ForEach(Suit.allCases, id: \.self) { suit in
                Button {
                    onChoose(suit)
                } label: {
                    Text(suit.symbol)
                        .font(.title)
                        .foregroundStyle(suit.color)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(!isEnabled)
                .accessibilityLabel(suit.name)
            }
        }
    }
}

/// Lets a bot play for the player for some minutes or rounds (the limits the backend accepts).
struct AutoPlayMenu: View {
    let isEnabled: Bool
    let onChoose: (_ minutes: Int?, _ rounds: Int?) -> Void

    var body: some View {
        Menu {
            Section("For some minutes") {
                ForEach([5, 10, 30], id: \.self) { minutes in
                    Button("\(minutes) minutes") { onChoose(minutes, nil) }
                }
            }
            Section("For some rounds") {
                ForEach([1, 2, 3], id: \.self) { rounds in
                    Button("Rounds: \(rounds)") { onChoose(nil, rounds) }
                }
            }
        } label: {
            Label("Let a bot play for you", systemImage: "cpu")
                .font(.footnote)
        }
        .disabled(!isEnabled)
    }
}

/// The last completed trick (also the previous round's last one at the start of a round) and how
/// everyone did in the last scored round.
struct LookBackSheet: View {
    let game: GameDoc
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Last trick") {
                    if let trick = game.lastTrick {
                        HStack(spacing: 8) {
                            ForEach(Array(trick.cards.enumerated()), id: \.element) { index, card in
                                let seat = (trick.leaderSeat + index) % max(game.players.count, 1)
                                VStack(spacing: 4) {
                                    CardView(card: card, size: 0.8)
                                    Text(game.name(atSeat: seat))
                                        .font(.caption2)
                                        .fontWeight(seat == trick.winnerSeat ? .bold : .regular)
                                        .lineLimit(1)
                                        .frame(maxWidth: 52)
                                }
                            }
                        }
                        Text("\(game.name(atSeat: trick.winnerSeat)) won the last trick")
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No trick played yet").foregroundStyle(.secondary)
                    }
                }
                if let result = game.results.last {
                    Section {
                        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
                            GridRow {
                                Text("Player").gridColumnAlignment(.leading)
                                Text("Bid")
                                Text("Won")
                                Text("Points")
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            ForEach(game.players.indices, id: \.self) { seat in
                                let points = result.deltas[safe: seat] ?? 0
                                GridRow {
                                    Text(game.name(atSeat: seat)).lineLimit(1)
                                    Text(result.bids[safe: seat] ?? 0, format: .number)
                                    Text(result.won[safe: seat] ?? 0, format: .number)
                                    Text(verbatim: points > 0 ? "+\(points)" : "\(points)")
                                        .foregroundStyle(points >= 0 ? Color.green : Color.red)
                                }
                                .monospacedDigit()
                            }
                        }
                    } header: {
                        Text("Round \(result.round)")
                    }
                } else {
                    Section("Last round") {
                        Text("No round finished yet").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Last trick and round")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The quick reactions, plus a field for any other emoji.
struct ReactionPicker: View {
    let onPick: (String) -> Void
    @State private var other = ""
    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible()), count: 5)

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(ShownReaction.quick, id: \.self) { emoji in
                        Button {
                            onPick(emoji)
                        } label: {
                            Text(emoji).font(.largeTitle)
                        }
                        .accessibilityLabel(Text(emoji))
                    }
                }
                .padding()
                HStack {
                    TextField("Any other emoji", text: $other)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.send)
                        .onSubmit(sendOther)
                    Button("Send", action: sendOther)
                        .disabled(!ShownReaction.isValid(other.trimmingCharacters(in: .whitespaces)))
                }
                .padding(.horizontal)
                Text("Switch to the emoji keyboard to choose any emoji.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }
            .navigationTitle("Send a reaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func sendOther() {
        let emoji = other.trimmingCharacters(in: .whitespaces)
        guard ShownReaction.isValid(emoji) else { return }
        onPick(emoji)
    }
}
