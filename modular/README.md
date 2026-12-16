# KERNEL — a chess engine in pure Lua 5.4

No dependencies, no other languages. Runs offline in a terminal.

## Install & run

```
sudo apt install lua5.4          # Ubuntu
cd kernel_project
lua5.4 kernel.lua                # interactive menu
lua5.4 kernel.lua test           # test suite (add --full for deep perft)
lua5.4 kernel.lua bench [depth]  # search benchmark
lua5.4 kernel.lua perft 5        # perft (optionally followed by a FEN)
```

Files: `kernel.lua` (UI), `tests.lua`, and `kernel/` = `tables.lua`, `board.lua`, `eval.lua`, `search.lua`, `registry.lua`, `game.lua`, `pgn.lua`.

**Mobile / single file:** `kernel_single.lua` is the whole engine in ONE file (all modules embedded). Copy just that file to your executer (Termux: `pkg install lua54`) and run `lua5.4 kernel_single.lua`. It has everything except the test-suite (`bench`, `perft`, all game modes and PGN work).

## PGN export
- During a game type `pgn` (print) or `pgn mygame.pgn` (save). When a game ends in normal mode you are asked whether to save it.
- Main menu option 7 exports the last game even after returning to the menu (works in move-only mode too).
- Proper SAN: piece letters, `x`, file/rank disambiguation, `=Q` promotions, `O-O`/`O-O-O`, `+`/`#`; headers incl. Date, players, Result, and `SetUp`/`FEN` for games started from a FEN.

## KERNEL vs KERNEL
- Menu 3: one game; you set depth and time **separately for White and Black**.
- Menu 6: **match mode**: engine A vs engine B (own depth/time each), N games, colours alternate, varied openings, every game appended to a PGN file, final score table. Example: depth 2 vs depth 4 at 0.2 s/move, 4 games -> 0-4.
- The transposition table is cleared each move when the two sides have different settings so they cannot share information.

## In-game commands
`e2 e4` / `e2e4` move · `e7 e8 q` promotion (asked if omitted) · `o-o`, `o-o-o` · `moves [sq]` · `board` · `undo` (vs KERNEL: undoes your move + its reply) · `help` · `menu` · `quit`
Extras: `hint`, `eval`, `fen [string]` (show/set position — handy with an external board), `flip`, `display normal|move`, `depth N`, `time N`, `empty <char>`.

**Move-only mode** prints just the coordinate move (`e7 e5`, promotions `e7 e8 q`), no board, no prompts; errors are `illegal` / `?`. Game end prints `checkmate` or `draw`.
**Normal mode** shows the board (18 columns wide, empty square `_`, configurable), whose turn it is, check warning, last move, per-depth search info and the chosen move.

## Architecture (and why)

| Module | Role |
|---|---|
| `tables.lua` | piece codes, material, piece-square tables (built once into `MG[piece][sq]`, `EG[piece][sq]`) |
| `board.lua` | position, FEN, move generation, make/unmake, Zobrist, perft |
| `eval.lua` | tapered evaluation |
| `search.lua` | iterative-deepening PVS alpha-beta engine |
| `registry.lua` | your structured board: `currentpos`, white/black piece registries |
| `game.lua` | rules layer: legal moves, input, undo, mate/stalemate/draw detection |

**Board: where I deviated from your design, and why.** The search core uses a 10x12 *mailbox of plain integers* (piece codes 1-6 white, 9-14 black, 15 = off-board sentinel; a1 = 22, h8 = 99). Table-of-tables boards cost an allocation or several table reads per square touched, which is exactly what makes Lua engines slow. With sentinels, "is this on the board?" is one array read.
Your structure is still there and is the *display/game-layer* board (`registry.lua`):
`reg.currentpos[1..64]` = `{pos="e2", hori="e", Vert=2, occupied=true, piece=<record>}`;
`reg.whitepieces / reg.blackpieces` = lists of `{type, shortcut, color, pos, hori, Vert, gamevalue, Canpromote}` (`Canpromote` = true for pawns).
It is rebuilt from the core after every real move/undo, so the two cannot drift; `Registry.verify` cross-checks them and the tests run it after every move of random games. The honest trade-off: the registry is regenerated (64 squares), not mutated in place — irrelevant at one call per real move, and it keeps the hot path allocation-free.

**Incremental state.** `put()/take()` are the only functions that add/remove a piece, and they update board, Zobrist hash, pawn-only hash, material+PST (mg/eg), game phase, piece counts, per-file pawn counts, king squares and non-pawn material together. make/unmake therefore cannot desynchronise them (`Board.verify` recomputes everything from FEN and compares).

**Moves** are single integers (from | to<<8 | promo<<16 | flags<<20); move buffers are preallocated per ply; undo data is in per-ply arrays. No tables are created during search.

## Search
Iterative deepening · negamax/PVS alpha-beta (root included; root move from the previous iteration is searched first) · aspiration windows (depth ≥ 5, widening re-search) · 2^18-entry transposition table (exact/lower/upper, mate-score ply adjustment, age + depth replacement) · Zobrist hashing · triangular PV table · quiescence (captures + queen promotions, stand-pat, delta pruning) · null-move pruning · late-move reductions · futility and reverse-futility pruning · check extension · mate-distance pruning · move ordering: TT/PV move, MVV-LVA (good captures), killers, history, bad captures last · repetition/50-move/insufficient-material draws inside the tree · time limit checked every 2048 nodes, returns best move found so far (a partially searched iteration is only trusted for moves that were fully re-searched) · mate found → stop.

## Evaluation (tapered mg/eg, 24-point phase)
Material + PSTs (incremental) · pawn structure with pawn-hash cache: doubled, isolated, passed (by rank, extra if supported), supported, phalanx · bishop pair · mobility (N/B/R/Q) · centre control · rook on open/semi-open file and 7th · king safety: pawn shield, open files, attackers in king zone · development (undeveloped minors, king stuck in centre after losing castling) · tempo · mop-up for won pawnless endings. Colour-symmetric (tested).

## Test results (all run, Lua 5.4 — `lua5.4 kernel.lua test`)
- Standard run: **149 passed, 0 failed** (`--full` adds 6 deeper perft checks).
- Perft matches published counts on 8 positions (start, Kiwipete, positions 3-6, mirrored position 4, promotion position); `--full` adds start d5 = 4,865,609, Kiwipete d4 = 4,085,603, pos3 d5 = 674,624, pos5 d4 = 2,103,487, pos6 d4 = 3,894,594, promotion d4 = 182,838.
- Special moves: en passant (incl. expiry and the pinned-rank illegal case), castling both colours/sides (through/out of check, blocked, rights lost by king/rook move or rook capture), promotion (4 pieces, capture-promotion, black), double push rules.
- Piece movement counts, pins, evasions; fool's mate, scholar's mate, back-rank mate, stalemate; draws: K v K, KB/KN v K, same-colour bishops, opposite-colour bishops *not* drawn, KNN v K not drawn, threefold, 50-move (and mate on move 100 beats it).
- 3,200 random-game plies: incremental hash/material/PST/counts equal recomputed state after every move, full undo restores exact FEN + hash, registry in sync.
- PGN/SAN: known game text, castling, disambiguation, promotion-with-check, en passant, FEN-start headers, and a round-trip check that every SAN in 15 random games identifies exactly one legal move.
- Evaluation: mirror symmetry, side-flip consistency, material, pawn terms, bishop pair, rook file/7th, development.
- Search: mate-in-1 (3 positions), mate-in-2 (all defences answered by mate in 1), wins hanging queen, avoids stalemating, **root score identical to a plain minimax reference** on 8 positions with heuristic pruning off (with and without TT), pruning reduces node count, time limit respected, KQ v K and KR v K converted to mate by self-play.
- Not a unit test but run: self-play, depth 6 vs depth 3, 12 games from 6 openings with colours swapped: **11 wins, 0 losses, 1 draw**.

## Benchmarks (this sandbox, single core; your machine will differ)
Fixed depth, TT cleared per position:

| depth 5 | nodes | time | | depth 7 | nodes | time |
|---|---|---|---|---|---|---|
| start | 4,277 | 0.05 s | | start | 19,099 | 0.15 s |
| Kiwipete | 15,460 | 0.23 s | | Kiwipete | 123,493 | 1.38 s |
| open middlegame | 16,681 | 0.15 s | | open middlegame | 53,696 | 0.50 s |
| tactical | 8,616 | 0.09 s | | tactical | 47,788 | 0.62 s |
| rook endgame | 8,345 | 0.05 s | | rook endgame | 18,044 | 0.10 s |
| queen middlegame | 13,730 | 0.18 s | | queen middlegame | 55,628 | 0.72 s |
| **total** | 67,109 | 0.75 s (~90k nps) | | **total** | 317,748 | 3.46 s (~92k nps) |

Perft speed: ~650k nodes/s. A 10 s search on a middlegame reached depth 11. Memory: ~25 MB (mostly the TT; `Settings → Hash` changes it).

## Known limitations
- Strength is verified only by self-play and tactics tests; no external engine (Stockfish etc.) was available offline, so no Elo estimate. Eval weights are hand-set, not tuned.
- Quiescence does not search checks or evasions; no SEE (bad captures are ordered by a cheap heuristic); no opening book, tablebases, pondering, multi-PV or UCI protocol.
- Draws by threefold/fifty-move are applied automatically (no claim step).
- An en-passant square is only recorded when an enemy pawn can actually capture, so `fen` output may omit it otherwise (positions are identical for rules purposes).
- Time uses `os.clock()` (CPU time); the limit can overshoot by a few ms.
- Tested with Lua 5.4 through the Debian/Ubuntu `liblua5.4` library via a tiny launcher, because the sandbox had no `lua5.4` binary. Same interpreter, but I have not run it through the packaged `lua5.4` executable itself.
