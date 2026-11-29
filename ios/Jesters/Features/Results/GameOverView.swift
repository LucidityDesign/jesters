import SwiftUI

struct GameOverView: View {
    let model: GameModel
    let game: GameDoc

    @State private var isShowingLookBack = false

    private var uid: String {
        model.uid
    }

    private var standings: [(seat: Int, total: Int)] {
        game.totals.enumerated()
            .map { (seat: $0.offset, total: $0.element) }
            .sorted { $0.total > $1.total }
    }

    var body: some View {
        let places = game.places
        List {
            Section {
                if game.expired == true {
                    Text("This game was closed after 14 days without a move.")
                } else if game.status == .abandoned {
                    let name = game.abandonedBy.flatMap(game.name(of:)) ?? "?"
                    Text("\(name) left, so the game ended early.")
                } else {
                    let winners = game.leaders.map(game.name(atSeat:)).formatted(.list(type: .and))
                    Text("Winner: \(winners)")
                        .font(.title2.bold())
                }
            }

            if game.expired != true {
                playAgainSection
            }

            Section("Standings") {
                ForEach(standings, id: \.seat) { entry in
                    HStack {
                        Text(verbatim: Medal.emoji(for: places[safe: entry.seat] ?? nil))
                            .accessibilityHidden(true)
                        Text(game.name(atSeat: entry.seat))
                            .fontWeight(game.players[safe: entry.seat]?.uid == uid ? .bold : .regular)
                        Spacer()
                        Text(entry.total, format: .number).monospacedDigit()
                    }
                }
            }

            Section {
                Button {
                    isShowingLookBack = true
                } label: {
                    Label("Last trick and round", systemImage: "clock.arrow.circlepath")
                }
                NavigationLink("Score sheet") {
                    ScoreSheetView(game: game)
                        .navigationTitle("Scores")
                }
            }

            if let errorMessage = model.errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle(game.status == .abandoned ? LocalizedStringKey("Game ended") : LocalizedStringKey("Game over"))
        .sheet(isPresented: $isShowingLookBack) {
            LookBackSheet(game: game)
        }
    }

    /// The first to accept opens a new lobby with the same rules and bots; the others are asked to
    /// join it.
    private var playAgainSection: some View {
        let rematch = game.rematch
        let joined = rematch?.uids.contains(uid) ?? false
        let host = rematch.flatMap { game.name(of: $0.hostUid) } ?? "?"
        return Section {
            if rematch == nil {
                Text("Play again with the same players?")
            } else if joined {
                Text("You are in the new game.")
            } else {
                Text("\(host) wants to play again.")
            }
            Button {
                Task {
                    if let next = await model.playAgain() {
                        Router.shared.openGameId = next
                    }
                }
            } label: {
                if rematch == nil {
                    Text("Play again")
                } else if joined {
                    Text("Go to the new game")
                } else {
                    Text("Join the new game")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isSending)
        }
    }
}

/// 🥇🥈🥉 for the first three places, nothing while everyone is level.
enum Medal {
    static func emoji(for place: Int?) -> String {
        switch place {
        case 1: "🥇"
        case 2: "🥈"
        case 3: "🥉"
        default: ""
        }
    }
}
