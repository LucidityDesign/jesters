import FirebaseFirestore
import SwiftUI

/// The player's statistics and a leaderboard of everyone they have played with.
struct StatsView: View {
    let uid: String

    /// How many of the player's most recent ended games count.
    static let gameLimit = 500

    @State private var stats: Stats?
    @State private var loadFailed = false

    var body: some View {
        List {
            if let stats {
                if stats.me.games == 0 {
                    Text("Finish a game to see your statistics here.")
                        .foregroundStyle(.secondary)
                } else {
                    myStats(stats.me)
                    leaderboard(stats)
                }
            } else if loadFailed {
                Text("Could not load your games.").foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Leaderboard")
        .task { await load() }
    }

    private func load() async {
        let query = Firestore.firestore().collection("games")
            .whereField("playerUids", arrayContains: uid)
            .whereField("active", isEqualTo: false)
            .order(by: "updatedAt", descending: true)
            .limit(to: Self.gameLimit)
        do {
            let snapshot = try await query.getDocuments()
            let games = snapshot.documents.compactMap { try? $0.data(as: GameDoc.self) }
            stats = Stats(games: games, uid: uid)
        } catch {
            loadFailed = true
        }
    }

    private func myStats(_ me: Tally) -> some View {
        Section {
            LabeledContent("Games", value: me.games.formatted())
            LabeledContent("Wins") {
                Text("\(me.wins) (\(me.winRate.formatted(.percent.precision(.fractionLength(0)))))")
            }
            LabeledContent("Average points", value: me.averagePoints.formatted(.number.precision(.fractionLength(0...1))))
            LabeledContent("Best game", value: me.best.formatted())
            LabeledContent("Average place", value: me.averagePlace.formatted(.number.precision(.fractionLength(0...1))))
            LabeledContent("Bids made") {
                if let hitRate = me.hitRate {
                    Text("\(hitRate.formatted(.percent.precision(.fractionLength(0)))) · \(me.hits) of \(me.rounds) rounds")
                } else {
                    Text(verbatim: "–")
                }
            }
            LabeledContent("Too many tricks", value: share(me.over, of: me.rounds))
            LabeledContent("Too few tricks", value: share(me.under, of: me.rounds))
        } header: {
            Text("Your statistics")
        } footer: {
            Text("Rounds a bot played for you don't count for your bids.")
        }
    }

    private func share(_ count: Int, of total: Int) -> String {
        (total == 0 ? 0 : Double(count) / Double(total)).formatted(.percent.precision(.fractionLength(0)))
    }

    private func leaderboard(_ stats: Stats) -> some View {
        let rows = ([stats.me] + stats.opponents).sorted(by: Tally.ranksBefore)
        return Section {
            ForEach(Array(rows.enumerated()), id: \.element.key) { index, row in
                let isMe = row.key == stats.me.key
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: "\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name(of: row, isMe: isMe))
                            .fontWeight(isMe ? .bold : .regular)
                            .lineLimit(1)
                        Text(details(of: row, isMe: isMe))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(row.winRate.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit()
                        .fontWeight(isMe ? .bold : .regular)
                }
                .listRowBackground(isMe ? Color.accentColor.opacity(0.12) : nil)
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Leaderboard")
        } footer: {
            Text("Everyone you have played with, from your games together, ranked by wins.")
        }
    }

    private func name(of row: Tally, isMe: Bool) -> String {
        if isMe { return String(localized: "You") }
        if let bot = row.bot { return String(localized: "Bot (\(bot.name))") }
        return row.name
    }

    private func details(of row: Tally, isMe: Bool) -> String {
        var parts = [
            String(localized: "\(row.games) games"),
            String(localized: "Ø \(row.averagePoints.formatted(.number.precision(.fractionLength(0)))) points"),
        ]
        if let hitRate = row.hitRate {
            parts.append(String(localized: "bids \(hitRate.formatted(.percent.precision(.fractionLength(0))))"))
        }
        if !isMe {
            parts.append(String(localized: "you \(row.ahead)–\(row.behind)"))
        }
        return parts.joined(separator: " · ")
    }
}
