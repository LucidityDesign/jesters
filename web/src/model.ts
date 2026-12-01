import type { Timestamp } from "firebase/firestore";

// Mirrors the Firestore documents written by the backend (backend/functions/src/game/model.ts).
// Arrays described "by seat" are indexed by seat, the index in `players`.

export type Suit = "H" | "S" | "D" | "C";
export const SUITS: readonly Suit[] = ["H", "S", "D", "C"];

/** A card in the server's compact encoding: "H14" (ace of hearts), "W1" (Wizard), "J1" (Jester). */
export type Card = string;

export type GameStatus =
  | "lobby"
  | "choosingTrump"
  | "bidding"
  | "playing"
  | "finished"
  | "abandoned";

export interface Player {
  uid: string;
  /** Empty once the player has deleted their data. */
  name: string;
  /** Set for computer players; the server makes their moves. Older games hold "beginner" (= easy). */
  bot?: string;
  /** Left the running game: a bot plays this seat until the end. */
  left?: boolean;
}

/** How strong the bots the host can add play. */
export const BOT_LEVELS = ["easy", "medium", "hard"] as const;
export type BotLevel = (typeof BOT_LEVELS)[number];

/** The level a stored bot plays at; unknown values (from newer servers) count as easy. */
export function botLevel(bot: string): BotLevel {
  return (BOT_LEVELS as readonly string[]).includes(bot) ? (bot as BotLevel) : "easy";
}

export interface PublicRound {
  number: number;
  totalRounds: number;
  dealerSeat: number;
  trumpCard: Card | null;
  trumpSuit: Suit | null;
  /** By seat; null until that player has bid. */
  bids: (number | null)[];
  tricksWon: number[];
  handSizes: number[];
}

export interface PublicTrick {
  leaderSeat: number;
  /** In play order, starting with the leader. */
  cards: Card[];
}

export interface LastTrick extends PublicTrick {
  winnerSeat: number;
}

export interface RoundResult {
  round: number;
  bids: number[];
  won: number[];
  deltas: number[];
  totals: number[];
}

/**
 * A person's auto-play: a bot plays for them until they take over, until `until`, or through
 * round `untilRound`.
 */
export interface AutoPlay {
  until?: Timestamp;
  untilRound?: number;
}

/** `games/{gameId}` */
export interface GameDoc {
  status: GameStatus;
  roomKey: string;
  hostUid: string;
  settings: { noEvenBids: boolean; stallPenalty?: boolean; blindFirstRound?: boolean };
  players: Player[];
  playerUids: string[];
  active: boolean;
  version: number;
  round: PublicRound | null;
  trick: PublicTrick | null;
  lastTrick: LastTrick | null;
  turnSeat: number | null;
  turnUid: string | null;
  results: RoundResult[];
  abandonedBy?: string;
  /** Closed automatically after a long time without a move. */
  expired?: boolean;
  /** People who let a bot play for them, by uid. */
  autoPlay?: Record<string, AutoPlay>;
  /** The rounds in which a bot moved for a person on auto-play, by uid. */
  autoPlayedRounds?: Record<string, number[]>;
  /** The new game for playing again, once someone started it after this one. */
  rematch?: { gameId: string; hostUid: string; uids: string[] };
  /** Points lost for stalled moves, by uid and then by round. */
  stallPenalties?: Record<string, Record<string, number>>;
  /** The version whose waiting move another player handed to a bot. */
  botMoveVersion?: number;
  /**
   * How long the others waited for each person's moves, by uid: the sum (ms) and the number of
   * moves. Kept since December 2026; older games have none.
   */
  waits?: Record<string, { ms: number; moves: number }>;
  /** When the game last changed, i.e. since when the current turn has been waiting. */
  updatedAt?: Timestamp | null;
}

/** `games/{gameId}/hands/{uid}`, readable only by that player. */
export interface HandDoc {
  cards: Card[];
  /** Cards that may be played now; empty unless it is this player's turn to play. */
  legalCards: Card[];
  /** The bid this player may not make now ("no even bids"), or null. */
  forbiddenBid: number | null;
  /**
   * The bid this player queued before their turn. `rejected` when the rules ruled it out on their
   * turn: they have to bid again.
   */
  queuedBid?: { round: number; bid: number; rejected?: boolean } | null;
  /**
   * The card this player chose before their turn, played on it if the rules allow it then.
   * `rejected` when they didn't: the player has to choose another card.
   */
  queuedCard?: { round: number; card: Card | "hidden"; rejected?: boolean } | null;
  /** How many cards this player holds without seeing them (blind first round). */
  hiddenCards?: number;
  /** In a blind round, the others' cards by seat (null for this player and once played). */
  othersCards?: (Card | null)[];
}

export function isRunning(status: GameStatus): boolean {
  return status === "choosingTrump" || status === "bidding" || status === "playing";
}

export function isMyTurn(game: GameDoc, uid: string): boolean {
  return game.active && game.turnUid === uid && !hasLeft(game, uid);
}

/** Whether `uid` left this running game, so that a bot plays their seat. */
export function hasLeft(game: GameDoc, uid: string): boolean {
  return game.players.some((player) => player.uid === uid && player.left === true);
}

/** How long a turn may wait before the others may hand it to a bot (as in the backend). */
export const STALL_MS = 30 * 60 * 1000;

/**
 * The person who has kept the others waiting for `STALL_MS` at `now` (ms), if a bot doesn't move
 * for them anyway; else null.
 */
export function stalledSeat(game: GameDoc, now: number): number | null {
  const seat = game.turnSeat;
  const player = seat === null ? undefined : game.players[seat];
  if (!game.active || seat === null || !player || player.bot || player.left) return null;
  if (activeAutoPlay(game, player.uid, now) || game.botMoveVersion === game.version) return null;
  const since = game.updatedAt?.toMillis();
  return since !== undefined && now - since >= STALL_MS ? seat : null;
}

/**
 * The last completed trick, while it belongs to the current round. A new round starts with an
 * empty table: the server keeps the previous round's last trick, but it is not shown.
 */
export function lastTrickOfRound(game: GameDoc): LastTrick | null {
  const tricksPlayed = game.round?.tricksWon.reduce((sum, won) => sum + won, 0) ?? 0;
  return tricksPlayed > 0 ? game.lastTrick : null;
}

/** How the player did in a round. */
export interface RoundSummary {
  round: number;
  bid: number;
  won: number;
  points: number;
}

/** How `uid` did in the most recently scored round, or null before the first one. */
export function lastRoundSummary(game: GameDoc, uid: string): RoundSummary | null {
  const seat = game.playerUids.indexOf(uid);
  const result = game.results.at(-1);
  if (seat === -1 || !result) return null;
  return {
    round: result.round,
    bid: result.bids[seat] ?? 0,
    won: result.won[seat] ?? 0,
    points: result.deltas[seat] ?? 0,
  };
}

/** Current total score by seat. */
export function totals(game: GameDoc): number[] {
  const last = game.results.at(-1)?.totals ?? [];
  return game.players.map((player, seat) => (last[seat] ?? 0) - penaltyOf(game, player.uid));
}

/** Points a person loses for each stalled move the others hand to a bot, if the host chose so. */
export const STALL_PENALTY = 5;

/**
 * The points `uid` lost for stalled moves in round `round` only, or in all rounds up to it
 * (`upTo`), or in all rounds (no round). Mirrors `penaltyOf` in the backend.
 */
export function penaltyOf(game: GameDoc, uid: string, round?: number, upTo = false): number {
  return Object.entries(game.stallPenalties?.[uid] ?? {})
    .filter(([r]) => round === undefined || (upTo ? Number(r) <= round : Number(r) === round))
    .reduce((sum, [, points]) => sum + points, 0);
}

/** Seats with the highest total. */
export function leaders(game: GameDoc): number[] {
  const scores = totals(game);
  const best = Math.max(...scores);
  return scores.flatMap((score, seat) => (score === best ? [seat] : []));
}

/**
 * Each seat's place by total, 1 for the best; tied seats share a place and the next place is
 * skipped (30, 30, 20 → 1, 1, 3). `null` for everyone while all totals are level.
 */
export function places(game: GameDoc): (number | null)[] {
  const scores = totals(game);
  if (scores.every((score) => score === scores[0])) return scores.map(() => null);
  return scores.map((score) => 1 + scores.filter((other) => other > score).length);
}

export type CardKind =
  | { type: "regular"; suit: Suit; rank: number }
  | { type: "wizard" }
  | { type: "jester" };

type RegularKind = Extract<CardKind, { type: "regular" }>;

export function cardKind(card: Card): CardKind {
  const letter = card[0];
  if (letter === "W") return { type: "wizard" };
  if (letter === "J") return { type: "jester" };
  return { type: "regular", suit: letter as Suit, rank: Number(card.slice(1)) };
}

/**
 * Index (in play order) of the card taking the trick so far: the first Wizard, else the highest
 * trump, else the highest card of the led suit; with only Jesters, the first one. As in the
 * backend's `trickWinner`. `null` for an empty trick.
 */
export function trickLeader(cards: readonly Card[], trump: Suit | null): number | null {
  if (cards.length === 0) return null;
  const kinds = cards.map(cardKind);
  const firstWizard = kinds.findIndex((kind) => kind.type === "wizard");
  if (firstWizard !== -1) return firstWizard;
  const led = kinds.find((kind): kind is RegularKind => kind.type === "regular")?.suit;
  if (led === undefined) return 0;
  const highestOf = (suit: Suit): number =>
    kinds.reduce(
      (best, kind, index) =>
        kind.type === "regular" &&
        kind.suit === suit &&
        (best === -1 || kind.rank > (kinds[best] as RegularKind).rank)
          ? index
          : best,
      -1,
    );
  const bestTrump = trump === null ? -1 : highestOf(trump);
  return bestTrump !== -1 ? bestTrump : highestOf(led);
}

/** Wizards first, then the suits by rank (highest first), Jesters last. */
export function sortHand(cards: readonly Card[]): Card[] {
  const key = (card: Card): number[] => {
    const kind = cardKind(card);
    switch (kind.type) {
      case "wizard":
        return [0, 0, Number(card.slice(1))];
      case "regular":
        return [1, SUITS.indexOf(kind.suit), -kind.rank];
      case "jester":
        return [2, 0, Number(card.slice(1))];
    }
  };
  return [...cards].sort((a, b) => {
    const [ka, kb] = [key(a), key(b)];
    for (let i = 0; i < ka.length; i++) {
      const diff = (ka[i] ?? 0) - (kb[i] ?? 0);
      if (diff !== 0) return diff;
    }
    return 0;
  });
}

export const MIN_PLAYERS = 3;
export const MAX_PLAYERS = 6;

/**
 * `uid`'s auto-play while it lasts at `now` (ms), else null. Mirrors `autoPlays` in the backend,
 * which decides by when a turn began.
 */
export function activeAutoPlay(game: GameDoc, uid: string, now: number): AutoPlay | null {
  const auto = game.autoPlay?.[uid];
  if (!auto || !game.active) return null;
  if (auto.until && now >= auto.until.toMillis()) return null;
  if (auto.untilRound !== undefined && (game.round?.number ?? 1) > auto.untilRound) return null;
  return auto;
}

/** The average time the others waited for `uid`'s moves in this game (ms), or null if unknown. */
export function averageWait(game: GameDoc, uid: string): number | null {
  const wait = game.waits?.[uid];
  return wait && wait.moves > 0 ? wait.ms / wait.moves : null;
}
