import SwiftUI

/// Rounds × players: running total, with bid / tricks won below. 🤖 marks rounds a bot played for
/// a person, ⏳ points lost for stalling.
struct ScoreSheetView: View {
    let game: GameDoc

    private var places: [Int?] {
        game.places
    }

    private var legend: Text {
        var text = Text("Small numbers: bid / tricks won")
        let anyAutoPlayed = game.results.contains { result in
            game.players.contains { game.wasAutoPlayed($0.uid, round: result.round) }
        }
        if anyAutoPlayed {
            text = text + Text(verbatim: " · 🤖 ") + Text("Played by auto-play")
        }
        if game.players.contains(where: { game.penalty(of: $0.uid) > 0 }) {
            text = text + Text(verbatim: " · ⏳ ")
                + Text("−\(GameDoc.stallPenaltyPoints) points for each move a bot made after stalling")
        }
        return text
    }

    var body: some View {
        if game.results.isEmpty {
            ContentUnavailableView("No scores yet", systemImage: "list.number", description: Text("Scores appear after the first round."))
        } else {
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading) {
                Grid(alignment: .trailing, horizontalSpacing: 20, verticalSpacing: 10) {
                    GridRow {
                        Text("Round").bold()
                        ForEach(Array(game.players.enumerated()), id: \.element.uid) { seat, player in
                            Text(verbatim: "\(Medal.emoji(for: places[safe: seat] ?? nil))\(player.name)")
                                .bold()
                                .lineLimit(1)
                        }
                    }
                    Divider()
                    ForEach(game.results, id: \.round) { result in
                        GridRow {
                            Text(result.round, format: .number)
                            ForEach(game.players.indices, id: \.self) { seat in
                                let uid = game.players[seat].uid
                                let penalty = game.penalty(of: uid, round: result.round)
                                VStack(alignment: .trailing, spacing: 2) {
                                    HStack(spacing: 2) {
                                        if game.wasAutoPlayed(uid, round: result.round) {
                                            Text(verbatim: "🤖")
                                                .font(.caption2)
                                                .accessibilityLabel(Text("Played by auto-play"))
                                        }
                                        if penalty > 0 {
                                            Text(verbatim: "⏳")
                                                .font(.caption2)
                                                .accessibilityLabel(Text("−\(penalty) for stalling"))
                                        }
                                        Text((result.totals[safe: seat] ?? 0) - game.penalty(of: uid, round: result.round, upTo: true), format: .number)
                                            .monospacedDigit()
                                    }
                                    Text(verbatim: "\(result.bids[safe: seat] ?? 0)/\(result.won[safe: seat] ?? 0)")
                                        .font(.caption)
                                        .foregroundStyle((result.deltas[safe: seat] ?? 0) > 0 ? Color.green : Color.red)
                                        .accessibilityLabel(Text("Bid \(result.bids[safe: seat] ?? 0), won \(result.won[safe: seat] ?? 0)"))
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
                .padding()
                legend
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                }
            }
        }
    }
}
