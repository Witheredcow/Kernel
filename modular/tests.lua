-- tests.lua  --  KERNEL test suite.
-- Run:  lua5.4 tests.lua          (standard, ~1 minute)
--       lua5.4 tests.lua --full   (adds deeper perft runs, several minutes)
-- Also available as:  lua5.4 kernel.lua test

local script = arg and arg[0] or "tests.lua"
local dir = script:match("^(.*)[/\\]") or "."
package.path = dir .. "/?.lua;" .. package.path

local Board = require("kernel.board")
local Eval = require("kernel.eval")
local Search = require("kernel.search")
local Game = require("kernel.game")
local Registry = require("kernel.registry")

local FULL = false
for _, a in ipairs(arg or {}) do if a == "--full" then FULL = true end end

local passed, failed = 0, 0
local currentGroup = ""
local function group(name) currentGroup = name; print("\n== " .. name .. " ==") end
local function check(name, cond, detail)
  if cond then passed = passed + 1; print("  PASS  " .. name)
  else failed = failed + 1; print("  FAIL  " .. name .. (detail and ("   -> " .. tostring(detail)) or "")) end
end

local function posFrom(fen)
  local p = Board.new()
  local ok, err = Board.setFEN(p, fen)
  assert(ok, err)
  return p
end
local function legalStrings(p)
  local t = {}
  for _, m in ipairs(Board.legalMoves(p)) do t[#t + 1] = Board.moveToString(m) end
  table.sort(t)
  return t
end
local function has(list, s) for _, v in ipairs(list) do if v == s then return true end end return false end
local function play(p, s)
  local m = Board.findMove(p, s)
  assert(m, "move not legal: " .. s)
  Board.make(p, m)
end

------------------------------------------------------------------------------
group("1. Perft (move-generation correctness vs published node counts)")
local perftSuite = {
  { "start position", Board.START_FEN, { 20, 400, 8902, 197281 }, { 4865609 } },
  { "Kiwipete", "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", { 48, 2039, 97862 }, { 4085603 } },
  { "position 3 (en passant / pins)", "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", { 14, 191, 2812, 43238 }, { 674624 } },
  { "position 4 (promotions / castling)", "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", { 6, 264, 9467, 422333 }, {} },
  { "position 4 mirrored", "r2q1rk1/pP1p2pp/Q4n2/bbp1p3/Np6/1B3NBn/pPPP1PPP/R3K2R b KQ - 0 1", { 6, 264, 9467, 422333 }, {} },
  { "position 5", "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", { 44, 1486, 62379 }, { 2103487 } },
  { "position 6", "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10", { 46, 2079, 89890 }, { 3894594 } },
  { "promotion position", "n1n5/PPPk4/8/8/8/8/4Kppp/5N1N b - - 0 1", { 24, 496, 9483 }, { 182838 } },
}
for _, entry in ipairs(perftSuite) do
  local name, fen, counts, extra = entry[1], entry[2], entry[3], entry[4]
  local p = posFrom(fen)
  local all = {}
  for _, c in ipairs(counts) do all[#all + 1] = c end
  if FULL then for _, c in ipairs(extra) do all[#all + 1] = c end end
  for d, expected in ipairs(all) do
    local t = os.clock()
    local got = Board.perft(p, d)
    check(string.format("%s depth %d = %d (%.2fs)", name, d, expected, os.clock() - t), got == expected, "got " .. got)
  end
  local ok, err = Board.verify(p)
  check(name .. ": state intact after perft (hash/material/board recomputed)", ok, err)
end

------------------------------------------------------------------------------
group("2. Special moves")
do
  local p = posFrom("rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 3")
  check("en passant offered to black", has(legalStrings(p), "d4e3"))
  play(p, "d4e3")
  check("en passant removes the captured pawn", p.board[Board.parseSq("e4")] == 0 and p.board[Board.parseSq("e3")] == 9)
  Board.unmake(p)
  check("en passant undo restores both pawns", p.board[Board.parseSq("e4")] == 1 and p.board[Board.parseSq("d4")] == 9)
  check("board state valid after e.p. undo", Board.verify(p))

  local g = Game.new()
  g:play("e2", "e4"); g:play("a7", "a6"); g:play("e4", "e5"); g:play("d7", "d5")
  check("en passant available right after a double push", has(legalStrings(g.pos), "e5d6"))
  g:play("h2", "h3"); g:play("a6", "a5")
  check("en passant expires if not taken immediately", not has(legalStrings(g.pos), "e5d6"))

  p = posFrom("8/8/8/8/k2Pp2Q/8/8/3K4 b - d3 0 1")
  check("en passant illegal when it exposes own king on the rank", not has(legalStrings(p), "e4d3"))

  p = posFrom("r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1")
  local ls = legalStrings(p)
  check("white castles both sides", has(ls, "e1g1") and has(ls, "e1c1"))
  play(p, "e1g1")
  check("O-O places king g1 and rook f1", p.board[28] == 6 and p.board[27] == 4 and p.board[26] == 0 and p.board[29] == 0)
  check("O-O removes white castling rights", p.castle & 3 == 0)
  local ls2 = legalStrings(p)
  check("black castles both sides", has(ls2, "e8g8") and has(ls2, "e8c8"))
  play(p, "e8c8")
  check("O-O-O places king c8 and rook d8", p.board[94] == 14 and p.board[95] == 12 and p.board[96] == 0 and p.board[92] == 0)
  Board.unmake(p); Board.unmake(p)
  check("castling undo restores position", Board.toFEN(p) == "r3k2r/pppppppp/8/8/8/8/PPPPPPPP/R3K2R w KQkq - 0 1", Board.toFEN(p))
  check("state valid after castling undo", Board.verify(p))

  p = posFrom("r3k2r/pppppppp/8/8/8/5r2/PPPPP1PP/R3K2R w KQkq - 0 1")
  check("cannot castle through an attacked square (f1)", not has(legalStrings(p), "e1g1"))
  p = posFrom("4k3/8/8/8/8/8/4r3/R3K2R w KQ - 0 1")
  check("cannot castle out of check", not has(legalStrings(p), "e1g1") and not has(legalStrings(p), "e1c1"))
  p = posFrom("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
  play(p, "h1h2")
  check("moving the h-rook removes only king-side rights", p.castle & 1 == 0 and p.castle & 2 ~= 0)
  p = posFrom("r3k2r/8/8/8/8/8/6b1/R3K2R b KQkq - 0 1")
  play(p, "g2h1")
  check("capturing a rook on h1 removes white king-side rights", p.castle & 1 == 0)
  p = posFrom("r3k2r/8/8/8/8/8/8/Rn2K2R w KQkq - 0 1")
  check("cannot castle queen-side through an occupied square", not has(legalStrings(p), "e1c1"))
  p = posFrom("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
  play(p, "e1e2"); play(p, "a8a7"); play(p, "e2e1"); play(p, "a7a8")
  check("castling rights stay lost after the king returns", not has(legalStrings(p), "e1g1"))

  p = posFrom("8/P6k/8/8/8/8/8/4K3 w - - 0 1")
  ls = legalStrings(p)
  check("promotion offers q r b n", has(ls, "a7a8q") and has(ls, "a7a8r") and has(ls, "a7a8b") and has(ls, "a7a8n"))
  play(p, "a7a8n")
  check("under-promotion to knight", p.board[Board.parseSq("a8")] == 2)
  Board.unmake(p)
  check("promotion undo restores pawn", p.board[Board.parseSq("a7")] == 1 and p.board[Board.parseSq("a8")] == 0)
  p = posFrom("1n5k/P7/8/8/8/8/8/4K3 w - - 0 1")
  check("capture-promotion generated", has(legalStrings(p), "a7b8q"))
  p = posFrom("4k3/8/8/8/8/8/p7/4K3 b - - 0 1")
  check("black promotes on rank 1", has(legalStrings(p), "a2a1q"))
  p = posFrom(Board.START_FEN)
  check("pawn double push only from the start rank",
        has(legalStrings(p), "e2e4") and not has(legalStrings(p), "e2e5"))
  play(p, "e2e3"); play(p, "a7a6")
  check("no double push after the pawn has moved", not has(legalStrings(p), "e3e5"))
  p = posFrom("4k3/8/8/8/8/4p3/4P3/4K3 w - - 0 1")
  check("blocked pawn cannot move or double-push", not has(legalStrings(p), "e2e3") and not has(legalStrings(p), "e2e4"))
end

------------------------------------------------------------------------------
group("3. Piece movement, pins and legality")
do
  local p, ls
  p = posFrom("4k3/8/8/8/8/8/r7/4K3 w - - 0 1")
  ls = legalStrings(p)
  check("king may not step onto attacked squares", not has(ls, "e1d2") and not has(ls, "e1e2") and not has(ls, "e1f2")
        and has(ls, "e1d1") and has(ls, "e1f1"))
  p = posFrom("4r1k1/8/8/8/8/8/4B3/4K3 w - - 0 1")
  ls = legalStrings(p)
  check("pinned bishop cannot leave the pin line", not has(ls, "e2d3") and not has(ls, "e2f3"))
  p = posFrom("4k3/8/8/8/8/2n5/8/R3K3 w - - 0 1")
  local cnt = 0
  for _, m in ipairs(legalStrings(posFrom("4k3/8/8/8/3N4/8/8/4K3 w - - 0 1"))) do if m:sub(1, 2) == "d4" then cnt = cnt + 1 end end
  check("central knight has 8 moves", cnt == 8, cnt)
  cnt = 0
  for _, m in ipairs(legalStrings(posFrom("4k3/8/8/8/3Q4/8/8/4K3 w - - 0 1"))) do if m:sub(1, 2) == "d4" then cnt = cnt + 1 end end
  check("central queen has 27 moves", cnt == 27, cnt)
  cnt = 0
  for _, m in ipairs(legalStrings(posFrom("4k3/8/8/8/3R4/8/8/4K3 w - - 0 1"))) do if m:sub(1, 2) == "d4" then cnt = cnt + 1 end end
  check("central rook has 14 moves", cnt == 14, cnt)
  cnt = 0
  for _, m in ipairs(legalStrings(posFrom("4k3/8/8/8/3B4/8/8/4K3 w - - 0 1"))) do if m:sub(1, 2) == "d4" then cnt = cnt + 1 end end
  check("central bishop has 13 moves", cnt == 13, cnt)
  p = posFrom("4k3/8/8/8/8/8/3p4/4K3 w - - 0 1")
  check("king can capture an undefended adjacent pawn", has(legalStrings(p), "e1d2"))
  p = posFrom("4k3/8/8/8/8/8/3p4/2q1K3 w - - 0 1")
  check("king cannot capture a defended piece", not has(legalStrings(p), "e1d2"))
  p = posFrom("4k3/8/8/8/8/8/8/4K2r w - - 0 1")
  ls = legalStrings(p)
  check("in check by a rook: exactly the 3 king evasions are legal", #ls == 3 and has(ls, "e1d2") and has(ls, "e1e2") and has(ls, "e1f2"), table.concat(ls, " "))
  p = posFrom("k7/8/8/8/8/8/5PPP/r5K1 w - - 0 1")
  check("checkmated side has no legal moves", #legalStrings(p) == 0)
end

------------------------------------------------------------------------------
group("4. Check, checkmate, stalemate, draws")
do
  local g = Game.new()
  for _, mv in ipairs({ { "f2", "f3" }, { "e7", "e5" }, { "g2", "g4" }, { "d8", "h4" } }) do g:play(mv[1], mv[2]) end
  check("fool's mate detected as checkmate", g:status() and g:status().result == "checkmate" and g:status().winner == "black")
  check("check is reported", g:inCheck())
  local ok = g:undo()
  check("undo after mate returns to a live game", ok and g:status() == nil)

  g = Game.new("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")
  check("stalemate detected (not check, no moves)", g:status() and g:status().result == "stalemate" and not g:inCheck())
  g = Game.new("6k1/5ppp/8/8/8/8/8/R5K1 w - - 0 1")
  g:play("a1", "a8")
  check("back-rank mate detected", g:status() and g:status().result == "checkmate")
  g = Game.new("r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4")
  g:play("h5", "f7")
  check("scholar's mate detected", g:status() and g:status().result == "checkmate" and g:status().winner == "white")

  local function drawResult(fen) local gg = Game.new(fen); local s = gg:status(); return s and s.result end
  check("K v K draw", drawResult("4k3/8/8/8/8/8/8/4K3 w - - 0 1") == "insufficient")
  check("K+B v K draw", drawResult("4k3/8/8/8/8/8/8/3BK3 w - - 0 1") == "insufficient")
  check("K+N v K draw", drawResult("4k3/8/8/8/8/8/8/3NK3 w - - 0 1") == "insufficient")
  check("K+B v K+B same-colour bishops draw", drawResult("4kb2/8/8/8/8/8/8/2B1K3 w - - 0 1") == "insufficient")
  check("K+B v K+B opposite-colour bishops NOT auto-draw", drawResult("4k1b1/8/8/8/8/8/8/2B1K3 w - - 0 1") == nil)
  check("K+N+N v K is not auto-draw", drawResult("4k3/8/8/8/8/8/8/2NNK3 w - - 0 1") == nil)
  check("K+R v K is not a draw", drawResult("4k3/8/8/8/8/8/8/3RK3 w - - 0 1") == nil)
  check("K+P v K is not a draw", drawResult("4k3/8/8/8/8/8/4P3/4K3 w - - 0 1") == nil)

  g = Game.new()
  local shuffle = { { "g1", "f3" }, { "g8", "f6" }, { "f3", "g1" }, { "f6", "g8" } }
  for _ = 1, 2 do for _, mv in ipairs(shuffle) do g:play(mv[1], mv[2]) end end
  check("threefold repetition detected (start position 3rd time)", g:status() and g:status().result == "threefold")
  g = Game.new()
  for _, mv in ipairs(shuffle) do g:play(mv[1], mv[2]) end
  check("twice-repeated position is not yet a draw", g:status() == nil)
  g:undo()
  check("undo keeps repetition history consistent", g:status() == nil and Board.repetitionCount(g.pos) == 1)

  g = Game.new("4k3/8/8/8/8/8/R7/4K3 w - - 99 80")
  check("99 halfmoves: game still on", g:status() == nil)
  g:play("a2", "a3")
  check("fifty-move rule triggers at 100 halfmoves", g:status() and g:status().result == "fiftymove")
  g = Game.new("4k3/8/8/8/8/8/P7/4K3 w - - 99 80")
  g:play("a2", "a4")
  check("pawn move resets the fifty-move counter", g:status() == nil and g.pos.half == 0)
  g = Game.new("6k1/5ppp/8/8/8/8/8/R5K1 w - - 99 80")
  g:play("a1", "a8")
  check("checkmate on move 100 beats the fifty-move rule", g:status() and g:status().result == "checkmate")
end

------------------------------------------------------------------------------
group("5. Make / unmake integrity, hashing and the structured registry")
do
  local rng = 12345
  local function rand(n) rng = (rng * 1103515245 + 12345) & 0x7fffffff; return rng % n + 1 end
  local games, plies, bad = 40, 0, nil
  for gi = 1, games do
    local g = Game.new()
    local fens = {}
    for i = 1, 80 do
      local ms = g:legalMoves()
      if #ms == 0 or g:status() then break end
      local fenBefore = Board.toFEN(g.pos)
      fens[#fens + 1] = { fenBefore, g.pos.hash }
      g:applyMove(ms[rand(#ms)])
      plies = plies + 1
      local ok, err = Board.verify(g.pos)
      if not ok then bad = "verify failed: " .. err; break end
      ok, err = Registry.verify(g.pos, g.registry)
      if not ok then bad = "registry out of sync: " .. err; break end
    end
    if bad then break end
    -- unwind everything and make sure each earlier state is restored exactly
    for i = #fens, 1, -1 do
      g:undo()
      if Board.toFEN(g.pos) ~= fens[i][1] or g.pos.hash ~= fens[i][2] then bad = "undo mismatch at " .. fens[i][1]; break end
    end
    if bad then break end
    local ok, err = Registry.verify(g.pos, g.registry)
    if not ok then bad = "registry after undo: " .. err; break end
  end
  check(string.format("random games: %d plies, incremental state == recomputed state after every move", plies), not bad, bad)
  check("registry after undo-all still synchronised", not bad, bad)

  local a = Game.new(); local b = Game.new()
  a:play("g1", "f3"); a:play("g8", "f6"); a:play("b1", "c3"); a:play("b8", "c6")
  b:play("b1", "c3"); b:play("b8", "c6"); b:play("g1", "f3"); b:play("g8", "f6")
  check("transposed move orders give the same Zobrist hash", a.pos.hash == b.pos.hash)
  check("different positions give different hashes", Game.new().pos.hash ~= a.pos.hash)

  local g = Game.new()
  local reg = g.registry
  check("registry: 32 pieces (16 white, 16 black)", #reg.whitepieces == 16 and #reg.blackpieces == 16)
  local e2 = reg.currentpos[(2 - 1) * 8 + 5]
  check("registry field names: pos/hori/Vert/occupied/piece", e2.pos == "e2" and e2.hori == "e" and e2.Vert == 2 and e2.occupied and e2.piece)
  check("registry piece fields: type/shortcut/gamevalue/Canpromote",
        e2.piece.type == "pawn" and e2.piece.shortcut == "P" and e2.piece.gamevalue == 100 and e2.piece.Canpromote == true)
  g:play("e2", "e4")
  check("registry follows the move", not g.registry.currentpos[13].occupied and g.registry.currentpos[29].piece.shortcut == "P")
  g = Game.new("4k3/8/8/8/8/8/8/R3K3 w - - 0 1")
  check("registry in sparse position", #g.registry.whitepieces == 2 and #g.registry.blackpieces == 1)
end

------------------------------------------------------------------------------
group("6. Evaluation")
do
  local function mirrorFEN(fen)
    local rows, rest = fen:match("^(%S+)%s+(.*)$")
    local t = {}
    for row in rows:gmatch("[^/]+") do table.insert(t, 1, (row:gsub("%a", function(c) return c:lower() == c and c:upper() or c:lower() end))) end
    local stm, castle, ep, tail = rest:match("^(%S+)%s+(%S+)%s+(%S+)%s*(.*)$")
    stm = (stm == "w") and "b" or "w"
    castle = castle == "-" and "-" or (castle:gsub("%a", function(c) return c:lower() == c and c:upper() or c:lower() end))
    if ep ~= "-" then local f, r = ep:sub(1, 1), tonumber(ep:sub(2, 2)); ep = f .. (9 - r) end
    return table.concat(t, "/") .. " " .. stm .. " " .. castle .. " " .. ep .. " " .. tail
  end
  local fens = {
    Board.START_FEN,
    "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
    "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
    "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10",
    "4k3/8/8/3P4/8/8/8/4K3 w - - 0 1",
    "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8",
  }
  local symOk, bad = true, nil
  for _, f in ipairs(fens) do
    local e1 = Eval.evaluate(posFrom(f))
    local e2 = Eval.evaluate(posFrom(mirrorFEN(f)))
    if e1 ~= e2 then symOk = false; bad = f .. " : " .. e1 .. " vs " .. e2 end
  end
  check("evaluation is colour-symmetric (mirrored positions score identically)", symOk, bad)
  check("start position is balanced (only the tempo bonus)", Eval.evaluate(posFrom(Board.START_FEN)) == Eval.TEMPO)

  local w = Eval.evaluate(posFrom("4k3/8/8/8/8/8/8/Q3K3 w - - 0 1"))
  local b = Eval.evaluate(posFrom("4k3/8/8/8/8/8/8/Q3K3 b - - 0 1"))
  check("same position, side flipped: scores are negatives apart from tempo", (w - Eval.TEMPO) == -(b - Eval.TEMPO), w .. " / " .. b)
  check("a queen up is worth about 9 pawns", w > 800 and w < 1200, w)
  local connected = Eval.evaluate(posFrom("4k3/8/8/8/8/8/PP6/4K3 w - - 0 1"))
  local isolated = Eval.evaluate(posFrom("4k3/8/8/8/8/8/P1P5/4K3 w - - 0 1"))
  check("connected pawns beat isolated pawns", connected > isolated, connected .. " vs " .. isolated)
  local dbl = Eval.evaluate(posFrom("4k3/8/8/8/8/P7/P7/4K3 w - - 0 1"))
  local spl = Eval.evaluate(posFrom("4k3/8/8/8/8/8/PP6/4K3 w - - 0 1"))
  check("doubled pawns score lower than healthy pawns", dbl < spl, dbl .. " vs " .. spl)
  local passed = Eval.evaluate(posFrom("4k3/8/8/3P4/8/8/8/4K3 w - - 0 1"))
  local blocked = Eval.evaluate(posFrom("4k3/3p4/8/3P4/8/8/8/4K3 w - - 0 1"))
  check("a passed pawn is worth more than a blocked pawn pair", passed > blocked + 50, passed .. " vs " .. blocked)
  local advanced = Eval.evaluate(posFrom("4k3/8/3P4/8/8/8/8/4K3 w - - 0 1"))
  check("passed pawn bonus grows with advancement", advanced > passed, advanced .. " vs " .. passed)
  local pair = Eval.evaluate(posFrom("4k3/8/8/8/8/8/8/2B1KB2 w - - 0 1"))
  local single = Eval.evaluate(posFrom("4k3/8/8/8/8/8/8/2B1KN2 w - - 0 1"))
  check("bishop pair beats bishop + knight", pair > single, pair .. " vs " .. single)
  local onOpen = Eval.evaluate(posFrom("4k3/8/8/8/8/8/P7/3RK3 w - - 0 1"))
  local behindPawn = Eval.evaluate(posFrom("4k3/8/8/8/8/8/P7/R3K3 w - - 0 1"))
  check("rook on an open file scores clearly higher than a rook behind its own pawn", onOpen > behindPawn + 15, onOpen .. " vs " .. behindPawn)
  local seventh = Eval.evaluate(posFrom("4k3/R7/8/8/8/8/8/4K3 w - - 0 1"))
  local second = Eval.evaluate(posFrom("4k3/8/8/8/8/8/R7/4K3 w - - 0 1"))
  check("rook on the 7th rank is rewarded", seventh > second, seventh .. " vs " .. second)
  local dev = Eval.evaluate(posFrom("rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R b KQkq - 0 1"))
  local undev = Eval.evaluate(posFrom("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq - 0 1"))
  check("developing a knight improves White's score (middlegame)", dev < undev, "black-to-move scores " .. dev .. " vs " .. undev)
  local castled = Eval.evaluate(posFrom("r1bq1rk1/pppp1ppp/2n2n2/2b1p3/2B1P3/2N2N2/PPPP1PPP/R1BQ1RK1 w - - 0 1"))
  local stuck = Eval.evaluate(posFrom("r1bqk2r/pppp1ppp/2n2n2/2b1p3/2B1P3/2N2N2/PPPP1PPP/R1BQ1RK1 w kq - 0 1"))
  check("king safety/development: castled black is not worse than uncastled (white to move)", castled <= stuck + 40, castled .. " vs " .. stuck)
  local kc = Eval.evaluate(posFrom("8/8/4k3/8/8/8/8/4K3 w - - 0 1"))
  local ke = Eval.evaluate(posFrom("k7/8/8/8/8/8/8/4K3 w - - 0 1"))
  check("endgame: a centralised enemy king is better for the enemy than a cornered one", kc < ke, kc .. " vs " .. ke)
  check("eval from pawn cache equals fresh eval",
        (function() local p = posFrom(fens[2]); local a = Eval.evaluate(p); local b = Eval.evaluate(p); return a == b end)())
end

------------------------------------------------------------------------------
group("7. Search correctness")
do
  Search.clear()
  local function best(fen, depth, tl)
    local p = posFrom(fen)
    local r = Search.go(p, { maxDepth = depth, timeLimit = tl })
    return Board.moveToString(r.move), r, p
  end
  local mv, r = best("6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1", 4)
  check("mate in 1: Ra8#", mv == "a1a8" and r.score == Search.MATE - 1, mv .. " " .. r.score)
  mv, r = best("r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4", 4)
  check("mate in 1: Qxf7#", mv == "h5f7" and r.score == Search.MATE - 1, mv)
  mv, r = best("1k6/8/1K6/8/8/8/8/7R w - - 0 1", 4)
  check("mate in 1: Rh8#", mv == "h1h8" and r.score == Search.MATE - 1, mv)
  mv, r = best("k7/8/2K5/8/8/8/8/7Q w - - 0 1", 6)
  check("mate in 2 found (KQ v K)", r.score >= Search.MATE - 3 and r.score <= Search.MATE - 1, Search.scoreToString(r.score) .. " " .. mv)
  local g = Game.new("k7/8/2K5/8/8/8/8/7Q w - - 0 1")
  g:play(mv:sub(1, 2), mv:sub(3, 4))
  local replies = g:legalMoves()
  local forced = true
  for _, rep in ipairs(replies) do
    local rs = Board.moveToString(rep)
    local g2 = Game.new(g:fen())
    g2:play(rs:sub(1, 2), rs:sub(3, 4))
    local reply, r2 = best(g2:fen(), 3)
    if not (r2.score >= Search.MATE - 1) then forced = false end
  end
  check("mate in 2: every defence is met by mate in 1", forced)

  mv = best("4k3/8/8/3q4/8/8/8/3RK3 w - - 0 1", 4)
  check("wins a hanging queen: Rxd5", mv == "d1d5", mv)
  mv = best("rnb1kbnr/pppp1ppp/8/4p3/4P1q1/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 1", 4)
  check("search returns a legal move in a normal position", Board.findMove(posFrom("rnb1kbnr/pppp1ppp/8/4p3/4P1q1/5N2/PPPP1PPP/RNBQKB1R w KQkq - 0 1"), mv) ~= nil, mv)
  mv = best("4k3/8/8/8/8/8/4q3/4K1R1 w - - 0 1", 4)
  check("king captures an undefended queen: Kxe2", mv == "e1e2", mv)

  mv, r = best("7k/5Q2/5K2/8/8/8/8/8 w - - 0 1", 4)
  local gs = Game.new("7k/5Q2/5K2/8/8/8/8/8 w - - 0 1")
  gs:play(mv:sub(1, 2), mv:sub(3, 4))
  local st = gs:status()
  check("avoids stalemate when it can mate", st and st.result == "checkmate", mv .. " -> " .. (st and st.result or "game on"))


  -- Alpha-beta + TT + PVS must equal plain minimax when heuristic pruning is off
  local saved = {}
  for k, v in pairs(Search.options) do saved[k] = v end
  local function setOpts(t) for k, v in pairs(t) do Search.options[k] = v end end
  setOpts({ nullMove = false, lmr = false, futility = false, rfp = false, checkExt = false, aspiration = false, useTT = true })
  local ref = {
    { Board.START_FEN, 3 },
    { "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1", 2 },
    { "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1", 3 },
    { "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10", 2 },
    { "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", 2 },
    { "6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1", 3 },
    { "4k3/8/8/3q4/8/8/8/3RK3 w - - 0 1", 3 },
    { "r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR b KQkq - 4 4", 3 },
  }
  local allEqual, bad = true, nil
  for _, e in ipairs(ref) do
    Search.clear()
    local p = posFrom(e[1])
    local pruned = Search.go(p, { maxDepth = e[2] })
    local plain = Search.plainMinimax(posFrom(e[1]), e[2])
    if pruned.score ~= plain then allEqual = false; bad = e[1] .. " depth " .. e[2] .. ": ab=" .. pruned.score .. " plain=" .. plain end
  end
  check("alpha-beta + PVS + TT root score == plain minimax (8 positions)", allEqual, bad)
  -- same check with TT off to isolate pruning from table effects
  setOpts({ useTT = false })
  allEqual, bad = true, nil
  for _, e in ipairs(ref) do
    local p = posFrom(e[1])
    local pruned = Search.go(p, { maxDepth = e[2] })
    local plain = Search.plainMinimax(posFrom(e[1]), e[2])
    if pruned.score ~= plain then allEqual = false; bad = e[1] .. " depth " .. e[2] end
  end
  check("alpha-beta alone (no TT) root score == plain minimax", allEqual, bad)
  for k, v in pairs(saved) do Search.options[k] = v end

  -- Full-strength search: nodes ordering sanity and tactic agreement
  Search.clear()
  local kiwi = "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"
  local p = posFrom(kiwi)
  local nodesWith = Search.go(p, { maxDepth = 5 }).nodes
  setOpts({ nullMove = false, lmr = false, futility = false, rfp = false })
  Search.clear()
  local nodesWithout = Search.go(posFrom(kiwi), { maxDepth = 5 }).nodes
  for k, v in pairs(saved) do Search.options[k] = v end
  check(string.format("pruning shrinks the tree (%d nodes with vs %d without)", nodesWith, nodesWithout), nodesWith < nodesWithout)

  -- Time control: must stop promptly and still return a legal move
  Search.clear()
  p = posFrom("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1")
  local t0 = os.clock()
  r = Search.go(p, { maxDepth = 40, timeLimit = 0.5 })
  local dt = os.clock() - t0
  check(string.format("time limit respected (0.5s limit, took %.2fs, reached depth %d)", dt, r.depth), dt < 0.9)
  check("time-limited search returns a legal move", Board.findMove(posFrom("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1"), Board.moveToString(r.move)) ~= nil)
  check("search leaves the position unchanged", Board.verify(p) and Board.toFEN(p) == "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1")
  check("PV is reported", #r.pv >= 1 and r.pv[1] == Board.moveToString(r.move))

  -- Forced move shortcut and no-move positions
  p = posFrom("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")
  check("no legal moves -> search returns nil", Search.go(p, { maxDepth = 3 }) == nil)

  -- Repetition awareness: engine with a big lead should not walk into a repetition draw
  -- KQ v K: from a won position the engine must make progress and eventually mate
  Search.clear()
  local gm = Game.new("8/8/8/4k3/8/8/8/Q3K3 w - - 0 1")
  local mated = false
  for i = 1, 40 do
    if gm:status() then break end
    local rr = Search.go(gm.pos, { maxDepth = 6, timeLimit = 0.5 })
    gm:applyMove(rr.move)
  end
  local fin = gm:status()
  check("converts KQ v K to checkmate by itself (self-play)", fin and fin.result == "checkmate", fin and fin.result or "not finished in 40 moves: " .. gm:fen())
  Search.clear()
  gm = Game.new("8/8/8/4k3/8/8/8/R3K3 w - - 0 1")
  for i = 1, 60 do
    if gm:status() then break end
    local rr = Search.go(gm.pos, { maxDepth = 8, timeLimit = 0.5 })
    gm:applyMove(rr.move)
  end
  fin = gm:status()
  check("converts KR v K to checkmate by itself (self-play)", fin and fin.result == "checkmate", fin and fin.result or "not finished: " .. gm:fen())
end

------------------------------------------------------------------------------
group("8. PGN export / SAN")
do
  local Pgn = require("kernel.pgn")
  local function movetext(g) local p = Pgn.export(g, {}); return p:match("\n\n(.*)$"):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "") end
  local g = Game.new()
  for _, m in ipairs({ "e2e4", "e7e5", "f1c4", "b8c6", "d1h5", "g8f6", "h5f7" }) do g:play(m:sub(1, 2), m:sub(3, 4)) end
  check("scholar's mate PGN movetext", movetext(g) == "1.e4 e5 2.Bc4 Nc6 3.Qh5 Nf6 4.Qxf7# 1-0", movetext(g))
  check("PGN headers + result tag", Pgn.export(g, { white = "A", black = "B" }):find('%[White "A"%]') and Pgn.export(g, {}):find('%[Result "1%-0"%]'))
  local p = posFrom("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
  check("SAN castling O-O / O-O-O", Pgn.san(p, Board.findMove(p, "e1g1")) == "O-O" and Pgn.san(p, Board.findMove(p, "e1c1")) == "O-O-O")
  check("SAN capture with check marker (Rxa8+)", Pgn.san(p, Board.findMove(p, "a1a8")) == "Rxa8+")
  p = posFrom("4k3/8/8/8/8/8/4K3/R6R w - - 0 1")
  check("SAN rook disambiguation by file (Rad1 / Rhd1)", Pgn.san(p, Board.findMove(p, "a1d1")) == "Rad1" and Pgn.san(p, Board.findMove(p, "h1d1")) == "Rhd1")
  p = posFrom("4k3/8/8/8/8/8/8/R3K2R w - - 0 1")
  check("SAN with king in the way needs no disambiguation (Rd1)", Pgn.san(p, Board.findMove(p, "a1d1")) == "Rd1")
  p = posFrom("4k3/8/8/8/R7/8/8/R3K3 w - - 0 1")
  check("SAN rook disambiguation by rank (R4a2)", Pgn.san(p, Board.findMove(p, "a4a2")) == "R4a2", Pgn.san(p, Board.findMove(p, "a4a2")))
  p = posFrom("1n2k3/P7/8/8/8/8/8/4K3 w - - 0 1")
  check("SAN capture-promotion with check", Pgn.san(p, Board.findMove(p, "a7b8q")) == "axb8=Q+", Pgn.san(p, Board.findMove(p, "a7b8q")))
  p = posFrom("rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 3")
  check("SAN en passant (dxe3)", Pgn.san(p, Board.findMove(p, "d4e3")) == "dxe3")
  -- round trip: every SAN in a random game identifies exactly one legal move
  local rng, bad = 777, nil
  local function rand(n) rng = (rng * 1103515245 + 12345) & 0x7fffffff; return rng % n + 1 end
  for gi = 1, 15 do
    local gg = Game.new()
    for i = 1, 100 do
      if gg:status() then break end
      local ms = gg:legalMoves()
      gg:applyMove(ms[rand(#ms)])
    end
    local replay = Board.new(gg.startFEN)
    for i = 1, gg.pos.ply do
      local m = gg.pos.hMove[i]
      local san = Pgn.san(replay, m)
      local matches = 0
      for _, o in ipairs(Board.legalMoves(replay)) do if Pgn.san(replay, o) == san then matches = matches + 1 end end
      if matches ~= 1 then bad = "SAN '" .. san .. "' matches " .. matches .. " moves" end
      Board.make(replay, m)
    end
  end
  check("random games: every SAN is unambiguous (unique legal move)", not bad, bad)
  local g2 = Game.new("4k3/8/8/8/8/8/8/R3K3 b - - 0 7")
  g2:play("e8", "e7")
  check("PGN from a FEN start has SetUp/FEN headers and black-first numbering",
        Pgn.export(g2, {}):find('%[FEN "') and movetext(g2):find("^7%.%.%.Ke7"))
end

print(string.format("\n==== %d passed, %d failed ====", passed, failed))
if failed > 0 then os.exit(1) end
