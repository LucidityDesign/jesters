import type { Timestamp } from "firebase-admin/firestore";
import { type BotLevel, normalizeLevel } from "../bots/index.js";
import {
  type Card,
  type CompletedTrick,
  forbiddenBid,
  type GameState,
  isBlindRound,
  legalCardsFor,
  type RandomInt,
  type RoundResult,
  reduce,
  type Settings,
  type Suit,
} from "../engine/index.js";

// Firestore document shapes. Arrays named by seat are indexed by seat (= index in `players`).

export type GameStatus = "lobby" | GameState["phase"] | "abandoned";

export interface Player {
  uid: string;
  /** Empty once the player has deleted their data. */
  name: string;
  /** Set for computer players, which the server moves for. Older games may hold `"beginner"` (= easy). */
  bot?: BotLevel | "beginner";
  /** A bot's temperament, -0.2 (cautious) to 0.2 (aggressive): how high it bids and how it plays. */
  aggression?: number;
  /** Set for a person who left the running game: a bot plays their seat until the end. */
  left?: boolean;
}

/**
 * A person's auto-play: a bot plays for them until they take over, until `until`, or through
 * round `untilRound`.
 */
export interface AutoPlay {
  until?: Timestamp;
  untilRound?: number;
}

/**
 * How long a person's turn may wait before the others are asked whether a bot should make that
 * move (see `letBotMove`).
 */
export const STALL_MS = 30 * 60 * 1000;

/** Points a person loses for each stalled move the others hand to a bot, if the host chose so. */
export const STALL_PENALTY = 5;

/** The rules of a game: the engine's, plus the table's own. */
export interface GameSettings extends Settings {
  /** Whether a person loses `STALL_PENALTY` points for each stalled move handed to a bot. */
  stallPenalty?: boolean;
}

/** The bot level that plays for people on auto-play (or who left). People can't choose it. */
export const AUTO_PLAY_LEVEL: BotLevel = "hard";

/**
 * Whether `uid`'s auto-play covers a turn that began at `at` (ms) in round `round`. The turn's
 * start decides, so a turn either is played by the bot or notifies the person, never neither.
 */
export function autoPlays(
  game: Partial<Pick<GameDoc, "autoPlay">>,
  uid: string,
  round: number,
  at: number,
): boolean {
  const auto = game.autoPlay?.[uid];
  if (!auto) return false;
  if (auto.until && at >= auto.until.toMillis()) return false;
  return auto.untilRound === undefined || round <= auto.untilRound;
}

/**
 * The level of the bot that moves now in a running game: a computer player's, or the one playing
 * for a person on auto-play. `null` when a person is to move.
 */
export function botToMove(
  game: Pick<GameDoc, "active" | "players" | "turnSeat"> &
    Partial<Pick<GameDoc, "autoPlay" | "round" | "updatedAt" | "version" | "botMoveVersion">>,
): BotLevel | null {
  if (!game.active || game.turnSeat === null) return null;
  const player = game.players[game.turnSeat];
  if (!player) return null;
  if (player.bot) return normalizeLevel(player.bot) ?? "easy";
  // A person who left, or whose stalled turn the others handed to a bot.
  if (player.left) return AUTO_PLAY_LEVEL;
  if (game.botMoveVersion !== undefined && game.botMoveVersion === game.version) {
    return AUTO_PLAY_LEVEL;
  }
  const turnBegan = game.updatedAt?.toMillis() ?? Date.now();
  return autoPlays(game, player.uid, game.round?.number ?? 1, turnBegan) ? AUTO_PLAY_LEVEL : null;
}

export interface PublicRound {
  number: number;
  totalRounds: number;
  dealerSeat: number;
  trumpCard: Card | null;
  trumpSuit: Suit | null;
  bids: (number | null)[];
  tricksWon: number[];
  handSizes: number[];
}

export interface PublicTrick {
  leaderSeat: number;
  cards: Card[];
}

export interface PublicLastTrick extends PublicTrick {
  winnerSeat: number;
}

/** The fields of `games/{gameId}` that are derived from the engine state. */
export interface PublicPlay {
  status: GameStatus;
  round: PublicRound | null;
  trick: PublicTrick | null;
  lastTrick: PublicLastTrick | null;
  turnSeat: number | null;
  turnUid: string | null;
  results: RoundResult[];
}

/** `games/{gameId}`: readable by the players of the game. */
export interface GameDoc extends PublicPlay {
  roomKey: string;
  hostUid: string;
  settings: GameSettings;
  players: Player[];
  playerUids: string[];
  /** False once finished or abandoned. Used for "my active games" queries. */
  active: boolean;
  /** Incremented on every change; clients may send it to detect stale views. */
  version: number;
  abandonedBy?: string;
  /** Set when the game was closed automatically after a long time without a move. */
  expired?: boolean;
  createdAt: Timestamp;
  updatedAt: Timestamp;
  /** When the current player's turn started (for reminders). */
  turnSince: Timestamp | null;
  /** When the last move was made: the next move's waiting time starts then. */
  movedAt?: Timestamp;
  /**
   * How long the others waited for each person's moves, by uid: the sum (ms) and the number of
   * moves. Moves a bot made for them don't count, unless the others handed it a stalled move.
   */
  waits?: Record<string, WaitTally>;
  /** When the last turn reminder was sent (see notify/reminders.ts). */
  lastReminderAt?: Timestamp;
  /** When each person last made a move here, by uid (see notify/messages.ts). */
  lastMoveAt?: Record<string, Timestamp>;
  /** People who let a bot play for them, by uid (see `setAutoPlay`). */
  autoPlay?: Record<string, AutoPlay>;
  /** The rounds in which a bot moved for a person on auto-play, by uid (for the score sheet). */
  autoPlayedRounds?: Record<string, number[]>;
  /** The new game for playing again, once someone started it after this one (see `playAgain`). */
  rematch?: Rematch;
  /** Points lost for stalled moves, by uid and then by round (see `letBotMove`). */
  stallPenalties?: Record<string, Record<string, number>>;
  /** The version whose waiting move another player handed to a bot (see `letBotMove`). */
  botMoveVersion?: number;
  /** The version whose stalled turn the others were asked about (see `askAboutStalledTurns`). */
  stallAskedVersion?: number;
}

export interface Rematch {
  gameId: string;
  /** Who started it, the new game's host. */
  hostUid: string;
  /** Who went to the new game from this one, the host first. */
  uids: string[];
}

export interface WaitTally {
  ms: number;
  moves: number;
}

/**
 * What a move adds to `GameDoc.waits`, by uid. The person whose turn it was waited `now` minus
 * the last move: when they moved themselves, or when the others handed their stalled move to a
 * bot. Their own auto-play and the only card the server plays for them don't count. People whose
 * queued bid or card was placed right after (`queuedSeats`) made no one wait: 0 ms each.
 */
export function waitsOfMove(
  game: Pick<GameDoc, "players" | "turnUid" | "movedAt" | "botMoveVersion" | "version">,
  {
    byBot,
    forced,
    queuedSeats,
    now,
  }: { byBot: boolean; forced: boolean; queuedSeats: number[]; now: number },
): Record<string, WaitTally> {
  const waits: Record<string, WaitTally> = {};
  const add = (uid: string, ms: number) => {
    const tally = waits[uid] ?? { ms: 0, moves: 0 };
    waits[uid] = { ms: tally.ms + ms, moves: tally.moves + 1 };
  };
  const mover = game.players.find((p) => p.uid === game.turnUid);
  const stalled = byBot && game.botMoveVersion === game.version;
  if (mover && !mover.bot && game.movedAt && !forced && (!byBot || stalled)) {
    add(mover.uid, Math.max(0, now - game.movedAt.toMillis()));
  }
  for (const seat of queuedSeats) {
    const player = game.players[seat];
    if (player && !player.bot && !player.left) add(player.uid, 0);
  }
  return waits;
}

/** `games/{gameId}/hands/{uid}`: readable only by that player. */
export interface HandDoc {
  cards: Card[];
  /** Cards that may be played now; empty when it is not this player's turn to play. */
  legalCards: Card[];
  /** The bid this player may not make now ("no even bids"), or null. */
  forbiddenBid: number | null;
  /** The bid this player queued for the current round before their turn, or null. */
  queuedBid?: QueuedBid | null;
  /**
   * The card this player chose before their turn, to play on it, or null. Its card is `"hidden"`
   * while the player can't see their own cards.
   */
  queuedCard?: (Omit<QueuedCard, "card"> & { card: Card | "hidden" }) | null;
  /**
   * How many cards this player holds without seeing them (`blindFirstRound`): `cards` and
   * `legalCards` are empty then.
   */
  hiddenCards?: number;
  /** The others' cards by seat while this player can't see their own (null for their own seat). */
  othersCards?: (Card | null)[];
}

/**
 * A bid a person chose before their turn, placed for them as soon as it is their turn. `rejected`
 * once the rules ruled it out then ("no even bids"): the person has to bid again themselves.
 */
export interface QueuedBid {
  round: number;
  bid: number;
  rejected?: true;
}

/**
 * A card a person chose before their turn, played for them as soon as it is their turn if the rules
 * allow it then. `rejected` when they didn't (another suit had to be followed): it is kept for the
 * person to see until they have played themselves.
 */
export interface QueuedCard {
  round: number;
  card: Card;
  rejected?: true;
}

/** The bids and cards people queued before their turn, by uid. */
export interface Queued {
  bids: Record<string, QueuedBid>;
  cards: Record<string, QueuedCard>;
}

/** `games/{gameId}/secret/state`: not readable by clients. */
export interface SecretDoc {
  /** Engine `GameState` as JSON (Firestore cannot store nested arrays). */
  state: string;
  schema: 1;
  /** Bids queued by uid, kept secret until they are placed. */
  queuedBids?: Record<string, QueuedBid>;
  /** Cards queued by uid, kept secret until they are played. */
  queuedCards?: Record<string, QueuedCard>;
}

/** The queued bids and cards of a secret document. */
export function queuedOf(secret: SecretDoc): Queued {
  return { bids: secret.queuedBids ?? {}, cards: secret.queuedCards ?? {} };
}

export function lobbyPlay(): PublicPlay {
  return {
    status: "lobby",
    round: null,
    trick: null,
    lastTrick: null,
    turnSeat: null,
    turnUid: null,
    results: [],
  };
}

export function publicPlay(state: GameState, playerUids: readonly string[]): PublicPlay {
  return {
    status: state.phase,
    round: {
      number: state.round,
      totalRounds: state.totalRounds,
      dealerSeat: state.dealer,
      trumpCard: state.trumpCard,
      trumpSuit: state.trumpSuit,
      bids: state.bids,
      tricksWon: state.tricksWon,
      handSizes: state.hands.map((hand) => hand.length),
    },
    trick: { leaderSeat: state.trick.leader, cards: state.trick.cards },
    lastTrick: state.lastTrick === null ? null : lastTrick(state.lastTrick),
    turnSeat: state.turn,
    turnUid: state.turn === null ? null : (playerUids[state.turn] ?? null),
    results: state.results,
  };
}

function lastTrick(trick: CompletedTrick): PublicLastTrick {
  return { leaderSeat: trick.leader, cards: trick.cards, winnerSeat: trick.winner };
}

export function handDoc(
  state: GameState,
  seat: number,
  queued: { bid?: QueuedBid | undefined; card?: QueuedCard | undefined } = {},
): HandDoc {
  const doc: HandDoc = {
    cards: state.hands[seat] ?? [],
    legalCards: legalCardsFor(state, seat),
    forbiddenBid: state.turn === seat ? forbiddenBid(state, seat) : null,
    queuedBid: queued.bid ?? null,
    queuedCard: queued.card ?? null,
  };
  if (!isBlindRound(state)) return doc;
  return {
    ...doc,
    cards: [],
    legalCards: [],
    queuedCard: queued.card ? { ...queued.card, card: "hidden" } : null,
    hiddenCards: doc.cards.length,
    othersCards: state.hands.map((hand, s) => (s === seat ? null : (hand[0] ?? null))),
  };
}

/** Whether `seat` may still queue a bid: bidding (or the trump choice before it) and no bid yet. */
export function canQueueBid(state: GameState, seat: number): boolean {
  return (
    (state.phase === "bidding" || state.phase === "choosingTrump") && state.bids[seat] === null
  );
}

/**
 * Places the queued bids of whoever's turn it is, one after another, until it is the turn of
 * someone without one. A queued bid the rules rule out is kept as `rejected` and stops there: that
 * person bids again themselves. Drops queued bids that no longer apply (placed, or an old round).
 */
export function applyQueuedBids(
  state: GameState,
  playerUids: readonly string[],
  queued: Readonly<Record<string, QueuedBid>>,
  random: RandomInt,
): { state: GameState; queued: Record<string, QueuedBid>; moved: number[] } {
  const moved: number[] = [];
  const keep = (s: GameState) =>
    Object.fromEntries(
      Object.entries(queued).filter(([uid, q]) => {
        const seat = playerUids.indexOf(uid);
        return seat >= 0 && q.round === s.round && canQueueBid(s, seat);
      }),
    );
  let next = state;
  let left = keep(next);
  while (next.phase === "bidding" && next.turn !== null) {
    const uid = playerUids[next.turn];
    const q = uid === undefined ? undefined : left[uid];
    if (uid === undefined || !q || q.rejected) break;
    const result = reduce(next, { type: "bid", seat: next.turn, bid: q.bid }, random);
    if (!result.ok) {
      left = { ...left, [uid]: { ...q, rejected: true } };
      break;
    }
    moved.push(next.turn);
    next = result.state;
    left = keep(next);
  }
  return { state: next, queued: left, moved };
}

/** Whether `seat` may queue a card: during play, before their turn, with `card` in hand. */
export function canQueueCard(state: GameState, seat: number, card: Card): boolean {
  return state.phase === "playing" && state.turn !== seat && !!state.hands[seat]?.includes(card);
}

/**
 * Plays the queued cards of whoever's turn it is, one after another (on into the next trick),
 * until it is the turn of someone without one. A queued card the rules don't allow then is kept
 * as `rejected` until that person has played. Drops queued cards that no longer apply.
 */
export function applyQueuedCards(
  state: GameState,
  playerUids: readonly string[],
  queued: Readonly<Record<string, QueuedCard>>,
  random: RandomInt,
): { state: GameState; queued: Record<string, QueuedCard>; moved: number[] } {
  const moved: number[] = [];
  let left: Record<string, QueuedCard> = { ...queued };
  const keep = (s: GameState) => {
    left = Object.fromEntries(
      Object.entries(left).filter(([uid, q]) => {
        const seat = playerUids.indexOf(uid);
        if (seat < 0 || s.phase !== "playing" || q.round !== s.round) return false;
        if (!s.hands[seat]?.includes(q.card)) return false;
        // A rejected card stays only while its player is still to play.
        return !q.rejected || s.turn === seat;
      }),
    );
  };
  let next = state;
  keep(next);
  while (next.phase === "playing" && next.turn !== null) {
    const uid = playerUids[next.turn];
    const q = uid === undefined ? undefined : left[uid];
    if (uid === undefined || !q || q.rejected) break;
    const { [uid]: _played, ...others } = left;
    const result = reduce(next, { type: "play", seat: next.turn, card: q.card }, random);
    if (!result.ok) {
      left = { ...others, [uid]: { ...q, rejected: true } };
      break;
    }
    moved.push(next.turn);
    left = others;
    next = result.state;
    keep(next);
  }
  return { state: next, queued: left, moved };
}

/**
 * Places the queued bids, then plays the queued cards, of whoever's turn it comes to be. `moved`
 * holds the seats that moved this way, in order.
 */
export function applyQueued(
  state: GameState,
  playerUids: readonly string[],
  queued: Queued,
  random: RandomInt,
): { state: GameState; queued: Queued; moved: number[] } {
  const bids = applyQueuedBids(state, playerUids, queued.bids, random);
  const cards = applyQueuedCards(bids.state, playerUids, queued.cards, random);
  return {
    state: cards.state,
    queued: { bids: bids.queued, cards: cards.queued },
    moved: [...bids.moved, ...cards.moved],
  };
}

export function secretDoc(state: GameState): SecretDoc {
  return { state: JSON.stringify(state), schema: 1 };
}

export function stateFromSecret(doc: SecretDoc): GameState {
  const state = JSON.parse(doc.state) as GameState;
  // Games saved before the engine kept the round's tricks start their history late.
  return { ...state, roundTricks: state.roundTricks ?? [] };
}

/** The points `uid` lost for stalled moves, in rounds up to `round` (all rounds by default). */
export function penaltyOf(
  game: Pick<GameDoc, "stallPenalties">,
  uid: string,
  round = Number.POSITIVE_INFINITY,
): number {
  return Object.entries(game.stallPenalties?.[uid] ?? {})
    .filter(([r]) => Number(r) <= round)
    .reduce((sum, [, points]) => sum + points, 0);
}

/** Each seat's score: the last round's totals, less the points lost for stalled moves. */
export function finalTotals(
  game: Pick<GameDoc, "results" | "players" | "stallPenalties">,
): number[] {
  const totals = game.results.at(-1)?.totals ?? [];
  return game.players.map((player, seat) => (totals[seat] ?? 0) - penaltyOf(game, player.uid));
}
