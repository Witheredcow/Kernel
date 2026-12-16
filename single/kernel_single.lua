-- kernel_single.lua : KERNEL chess engine, ALL-IN-ONE FILE (Lua 5.4).
-- Run:  lua5.4 kernel_single.lua   (Termux: pkg install lua54, then run lua5.4 kernel_single.lua)
-- Generated from the multi-file project: modules are embedded below as package.preload entries.
-- Extra CLI:  bench [depth] | perft N [fen] | help.  (The test-suite lives in the multi-file version.)

package.preload["kernel.tables"] = function(...)
-- kernel/tables.lua
-- Shared constants: piece codes, material values, piece-square tables (PST).
--
-- PIECE CODES (single integers, fast to compare and to index tables with):
--   white: 1=P 2=N 3=B 4=R 5=Q 6=K          black = white + 8  (9..14)
--   type  = piece & 7          colour index = (piece >> 3) + 1   (1=white, 2=black)
--   0 = empty square, 15 = off-board sentinel
--
-- SQUARES use a 10x12 mailbox: sq = 22 + rank*10 + file  (a1 = 22, h8 = 99).
-- The two sentinel columns/rows around the board make "is this on the board?" a
-- single table lookup (value 15) instead of bounds arithmetic in the hot loops.

local T = {}

T.WHITE, T.BLACK = 1, 2
T.PAWN, T.KNIGHT, T.BISHOP, T.ROOK, T.QUEEN, T.KING = 1, 2, 3, 4, 5, 6
T.OFF = 15

-- COLOR[piece] -> 0 (empty), 1 (white), 2 (black), 3 (off-board)
local COLOR = { [0] = 0, [15] = 3 }
for t = 1, 6 do COLOR[t] = 1; COLOR[t + 8] = 2 end
T.COLOR = COLOR

-- All 64 real squares, used for board scans
local SQ64 = {}
for r = 0, 7 do for f = 0, 7 do SQ64[#SQ64 + 1] = 22 + r * 10 + f end end
T.SQ64 = SQ64

-- Material (middlegame / endgame) indexed by piece TYPE
T.MG_VALUE = { 100, 320, 330, 500, 900, 0 }
T.EG_VALUE = { 110, 315, 335, 520, 940, 0 }
-- Values used for move ordering / delta pruning (king is "huge")
T.ORDER_VALUE = { 100, 320, 330, 500, 900, 20000 }
-- Game phase weights (total 24 at the start position)
T.PHASE_WEIGHT = { 0, 1, 1, 2, 4, 0 }

-- Piece-square tables, written as a human would read them: first row = rank 8.
local PST = {}
PST.P_MG = {
   0,  0,  0,  0,  0,  0,  0,  0,
  50, 50, 50, 50, 50, 50, 50, 50,
  10, 10, 20, 30, 30, 20, 10, 10,
   5,  5, 10, 25, 25, 10,  5,  5,
   0,  0,  0, 20, 20,  0,  0,  0,
   5, -5,-10,  0,  0,-10, -5,  5,
   5, 10, 10,-20,-20, 10, 10,  5,
   0,  0,  0,  0,  0,  0,  0,  0 }
-- Endgame pawns: reward advancement only (file-neutral); passed-pawn bonus is separate.
local pawnEgRank = { [0] = 0, 0, 4, 10, 20, 35, 55, 0 }   -- by rank index 0..7 (rank 1..8)
PST.N = {
 -50,-40,-30,-30,-30,-30,-40,-50,
 -40,-20,  0,  0,  0,  0,-20,-40,
 -30,  0, 10, 15, 15, 10,  0,-30,
 -30,  5, 15, 20, 20, 15,  5,-30,
 -30,  0, 15, 20, 20, 15,  0,-30,
 -30,  5, 10, 15, 15, 10,  5,-30,
 -40,-20,  0,  5,  5,  0,-20,-40,
 -50,-40,-30,-30,-30,-30,-40,-50 }
PST.B = {
 -20,-10,-10,-10,-10,-10,-10,-20,
 -10,  0,  0,  0,  0,  0,  0,-10,
 -10,  0,  5, 10, 10,  5,  0,-10,
 -10,  5,  5, 10, 10,  5,  5,-10,
 -10,  0, 10, 10, 10, 10,  0,-10,
 -10, 10, 10, 10, 10, 10, 10,-10,
 -10,  5,  0,  0,  0,  0,  5,-10,
 -20,-10,-10,-10,-10,-10,-10,-20 }
PST.R = {
   0,  0,  0,  0,  0,  0,  0,  0,
   5, 10, 10, 10, 10, 10, 10,  5,
  -5,  0,  0,  0,  0,  0,  0, -5,
  -5,  0,  0,  0,  0,  0,  0, -5,
  -5,  0,  0,  0,  0,  0,  0, -5,
  -5,  0,  0,  0,  0,  0,  0, -5,
  -5,  0,  0,  0,  0,  0,  0, -5,
   0,  0,  0,  5,  5,  0,  0,  0 }
PST.Q = {
 -20,-10,-10, -5, -5,-10,-10,-20,
 -10,  0,  0,  0,  0,  0,  0,-10,
 -10,  0,  5,  5,  5,  5,  0,-10,
  -5,  0,  5,  5,  5,  5,  0, -5,
   0,  0,  5,  5,  5,  5,  0, -5,
 -10,  5,  5,  5,  5,  5,  0,-10,
 -10,  0,  5,  0,  0,  0,  0,-10,
 -20,-10,-10, -5, -5,-10,-10,-20 }
PST.K_MG = {
 -30,-40,-40,-50,-50,-40,-40,-30,
 -30,-40,-40,-50,-50,-40,-40,-30,
 -30,-40,-40,-50,-50,-40,-40,-30,
 -30,-40,-40,-50,-50,-40,-40,-30,
 -20,-30,-30,-40,-40,-30,-30,-20,
 -10,-20,-20,-20,-20,-20,-20,-10,
  20, 20,  0,  0,  0,  0, 20, 20,
  20, 30, 10,  0,  0, 10, 30, 20 }
PST.K_EG = {
 -50,-40,-30,-20,-20,-30,-40,-50,
 -30,-20,-10,  0,  0,-10,-20,-30,
 -30,-10, 20, 30, 30, 20,-10,-30,
 -30,-10, 30, 40, 40, 30,-10,-30,
 -30,-10, 30, 40, 40, 30,-10,-30,
 -30,-10, 20, 30, 30, 20,-10,-30,
 -30,-30,  0,  0,  0,  0,-30,-30,
 -50,-30,-30,-30,-30,-30,-30,-50 }

-- Build MG[piece][sq] / EG[piece][sq]: material + PST from the OWNER's point of view
-- (always positive = good for the owner). Black uses the vertically mirrored table.
local MG, EG = {}, {}
for p = 1, 14 do
  MG[p], EG[p] = {}, {}
  for i = 1, 120 do MG[p][i] = 0; EG[p][i] = 0 end
end
local mgTables = { PST.P_MG, PST.N, PST.B, PST.R, PST.Q, PST.K_MG }
local egTables = { false, PST.N, PST.B, PST.R, PST.Q, PST.K_EG }
for t = 1, 6 do
  for r = 0, 7 do
    for f = 0, 7 do
      local sq = 22 + r * 10 + f
      local whiteIdx = (7 - r) * 8 + f + 1   -- row 1 of table is rank 8
      local blackIdx = r * 8 + f + 1         -- mirrored
      MG[t][sq]     = T.MG_VALUE[t] + mgTables[t][whiteIdx]
      MG[t + 8][sq] = T.MG_VALUE[t] + mgTables[t][blackIdx]
      if t == 1 then
        EG[1][sq] = T.EG_VALUE[1] + pawnEgRank[r]
        EG[9][sq] = T.EG_VALUE[1] + pawnEgRank[7 - r]
      else
        EG[t][sq]     = T.EG_VALUE[t] + egTables[t][whiteIdx]
        EG[t + 8][sq] = T.EG_VALUE[t] + egTables[t][blackIdx]
      end
    end
  end
end
T.MG, T.EG = MG, EG

return T

end

package.preload["kernel.board"] = function(...)
-- kernel/board.lua
-- Position representation, move generation, make/unmake, hashing, FEN, perft.
--
-- ARCHITECTURE NOTE
-- The search core uses a 10x12 mailbox of plain integers (see tables.lua) instead of
-- a table-of-tables, because creating/reading small tables is the main cost in Lua.
-- Everything the search needs is maintained INCREMENTALLY by put()/take():
--   Zobrist hash, pawn-only hash, material+PST (mg/eg), game phase, piece counts,
--   per-file pawn counts, king squares, non-pawn material.
-- The human-friendly structured board (currentpos / white & black piece registries)
-- lives in registry.lua and is rebuilt from this core after every REAL move.
--
-- MOVE ENCODING (one integer, no allocation):
--   bits 0-7  from square | bits 8-15 to square | bits 16-19 promotion piece type
--   bits 20+  flags: 1 = capture, 2 = pawn double push, 4 = en passant (also has 1), 8 = castle

local T = require("kernel.tables")
local Board = {}

local COLOR, SQ64, MG, EG = T.COLOR, T.SQ64, T.MG, T.EG
local PHASE, ORDER_VALUE = T.PHASE_WEIGHT, T.ORDER_VALUE

Board.START_FEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

local FLAG_CAP, FLAG_DOUBLE, FLAG_EP, FLAG_CASTLE = 1, 2, 4, 8
Board.FLAG_CAP, Board.FLAG_DOUBLE, Board.FLAG_EP, Board.FLAG_CASTLE = 1, 2, 4, 8

local KNIGHT_OFF = { -21, -19, -12, -8, 8, 12, 19, 21 }
local KING_OFF   = { -11, -10, -9, -1, 1, 9, 10, 11 }
local DIAG       = { -11, -9, 9, 11 }
local ORTH       = { -10, -1, 1, 10 }
local ALL8       = { -11, -10, -9, -1, 1, 9, 10, 11 }
local SLIDE_DIRS = { [3] = DIAG, [4] = ORTH, [5] = ALL8 }

-- Castling-right bits: 1 = white O-O, 2 = white O-O-O, 4 = black O-O, 8 = black O-O-O.
-- Moving from or capturing on one of these squares removes the matching rights.
local CASTLE_MASK = {}
for i = 1, 120 do CASTLE_MASK[i] = 15 end
CASTLE_MASK[26] = 12; CASTLE_MASK[22] = 13; CASTLE_MASK[29] = 14   -- e1 a1 h1
CASTLE_MASK[96] = 3;  CASTLE_MASK[92] = 7;  CASTLE_MASK[99] = 11   -- e8 a8 h8

------------------------------------------------------------------------------
-- Zobrist keys (deterministic xorshift64 so runs are reproducible)
------------------------------------------------------------------------------
local seed = 0x2545F4914F6CDD1D
local function rnd()
  seed = seed ~ (seed << 13); seed = seed ~ (seed >> 7); seed = seed ~ (seed << 17)
  return seed
end
local Z = {}
for p = 1, 14 do
  Z[p] = {}
  for sq = 1, 120 do Z[p][sq] = 0 end
  for _, sq in ipairs(SQ64) do Z[p][sq] = rnd() end
end
local ZC = {}; for i = 0, 15 do ZC[i] = rnd() end     -- castling rights (16 combos)
local ZE = {}; for f = 0, 11 do ZE[f] = rnd() end     -- en-passant file (sq % 10)
local ZSIDE = rnd()                                    -- toggled when black is to move
Board.ZOBRIST = { piece = Z, castle = ZC, ep = ZE, side = ZSIDE }

------------------------------------------------------------------------------
-- Names / conversions
------------------------------------------------------------------------------
local PIECE_CHAR = { [1]="P",[2]="N",[3]="B",[4]="R",[5]="Q",[6]="K",
                     [9]="p",[10]="n",[11]="b",[12]="r",[13]="q",[14]="k" }
local CHAR_PIECE = {}
for p, c in pairs(PIECE_CHAR) do CHAR_PIECE[c] = p end
Board.PIECE_CHAR = PIECE_CHAR
local PROMO_CHAR = { [2]="n", [3]="b", [4]="r", [5]="q" }
local CHAR_PROMO = { n=2, b=3, r=4, q=5 }
Board.CHAR_PROMO = CHAR_PROMO

function Board.sqName(sq)
  return string.char(95 + sq % 10) .. tostring(sq // 10 - 1)
end
function Board.parseSq(s)
  if type(s) ~= "string" or #s ~= 2 then return nil end
  local f, r = s:byte(1) - 95, tonumber(s:sub(2, 2))
  if f < 2 or f > 9 or not r or r < 1 or r > 8 then return nil end
  return (r + 1) * 10 + f
end
function Board.moveToString(m)
  if m == 0 or m == nil then return "0000" end
  local s = Board.sqName(m & 255) .. Board.sqName((m >> 8) & 255)
  local promo = (m >> 16) & 15
  if promo ~= 0 then s = s .. PROMO_CHAR[promo] end
  return s
end
function Board.moveFrom(m) return m & 255 end
function Board.moveTo(m) return (m >> 8) & 255 end
function Board.movePromo(m) return (m >> 16) & 15 end
function Board.moveFlags(m) return m >> 20 end

------------------------------------------------------------------------------
-- Incremental piece add/remove. Every state update that depends on a piece
-- standing on a square lives here so make/unmake can never get out of sync.
------------------------------------------------------------------------------
local function put(pos, p, sq)
  pos.board[sq] = p
  local c = COLOR[p]
  pos.hash = pos.hash ~ Z[p][sq]
  pos.mg[c] = pos.mg[c] + MG[p][sq]
  pos.eg[c] = pos.eg[c] + EG[p][sq]
  local t = p & 7
  pos.phase = pos.phase + PHASE[t]
  pos.cnt[p] = pos.cnt[p] + 1
  if t == 1 then
    pos.pawnhash = pos.pawnhash ~ Z[p][sq]
    local pc, f = pos.pawnCnt[c], sq % 10
    pc[f] = pc[f] + 1
  elseif t == 6 then
    pos.king[c] = sq
  else
    pos.npm[c] = pos.npm[c] + ORDER_VALUE[t]
  end
end

local function take(pos, p, sq)
  pos.board[sq] = 0
  local c = COLOR[p]
  pos.hash = pos.hash ~ Z[p][sq]
  pos.mg[c] = pos.mg[c] - MG[p][sq]
  pos.eg[c] = pos.eg[c] - EG[p][sq]
  local t = p & 7
  pos.phase = pos.phase - PHASE[t]
  pos.cnt[p] = pos.cnt[p] - 1
  if t == 1 then
    pos.pawnhash = pos.pawnhash ~ Z[p][sq]
    local pc, f = pos.pawnCnt[c], sq % 10
    pc[f] = pc[f] - 1
  elseif t ~= 6 then
    pos.npm[c] = pos.npm[c] - ORDER_VALUE[t]
  end
end

------------------------------------------------------------------------------
-- Position creation / FEN
------------------------------------------------------------------------------
local function resetPosition(pos)
  local b = pos.board
  for i = 1, 120 do b[i] = 15 end
  for _, sq in ipairs(SQ64) do b[sq] = 0 end
  pos.side, pos.castle, pos.ep, pos.half = 1, 0, 0, 0
  pos.hash, pos.pawnhash, pos.phase = 0, 0, 0
  pos.mg[1], pos.mg[2], pos.eg[1], pos.eg[2] = 0, 0, 0, 0
  pos.npm[1], pos.npm[2] = 0, 0
  pos.king[1], pos.king[2] = 0, 0
  for p = 1, 14 do pos.cnt[p] = 0 end
  for c = 1, 2 do for f = 0, 11 do pos.pawnCnt[c][f] = 0 end end
  pos.ply = 0
  pos.fullBase = 1
end

function Board.new(fen)
  local pos = {
    board = {}, mg = {0, 0}, eg = {0, 0}, npm = {0, 0}, king = {0, 0},
    cnt = {}, pawnCnt = { {}, {} },
    hKey = {}, hPawn = {}, hMove = {}, hCap = {}, hCastle = {}, hEp = {}, hHalf = {},
  }
  Board.setFEN(pos, fen or Board.START_FEN)
  return pos
end

function Board.setFEN(pos, fen)
  resetPosition(pos)
  local placement, stm, castling, ep, half, full =
    fen:match("^%s*(%S+)%s+([wb])%s*(%S*)%s*(%S*)%s*(%d*)%s*(%d*)")
  if not placement then return false, "bad FEN" end
  local rank, file = 7, 0
  for ch in placement:gmatch(".") do
    if ch == "/" then
      if file ~= 8 then resetPosition(pos); return false, "bad FEN rank length" end
      rank = rank - 1; file = 0
    elseif ch:match("%d") then
      file = file + tonumber(ch)
    else
      local p = CHAR_PIECE[ch]
      if not p or rank < 0 or file > 7 then resetPosition(pos); return false, "bad FEN piece" end
      put(pos, p, 22 + rank * 10 + file)
      file = file + 1
    end
  end
  if rank ~= 0 or file ~= 8 then resetPosition(pos); return false, "bad FEN board" end
  if pos.cnt[6] ~= 1 or pos.cnt[14] ~= 1 then resetPosition(pos); return false, "need exactly one king per side" end
  pos.side = (stm == "w") and 1 or 2
  pos.startSide = pos.side
  local c = 0
  if castling and castling ~= "-" then
    if castling:find("K") then c = c | 1 end
    if castling:find("Q") then c = c | 2 end
    if castling:find("k") then c = c | 4 end
    if castling:find("q") then c = c | 8 end
  end
  -- discard rights that the placement contradicts (robustness against sloppy FENs)
  local b = pos.board
  if b[26] ~= 6 or b[29] ~= 4 then c = c & ~1 end
  if b[26] ~= 6 or b[22] ~= 4 then c = c & ~2 end
  if b[96] ~= 14 or b[99] ~= 12 then c = c & ~4 end
  if b[96] ~= 14 or b[92] ~= 12 then c = c & ~8 end
  pos.castle = c
  pos.ep = 0
  if ep and ep ~= "-" then
    local sq = Board.parseSq(ep)
    if sq then
      -- keep only if a pawn of the side to move can actually capture there
      local mover = pos.side
      local pawn = (mover == 1) and 1 or 9
      local behind = (mover == 1) and sq - 10 or sq + 10     -- the pawn that just double-pushed
      local enemyPawn = (mover == 1) and 9 or 1
      if b[sq] == 0 and b[behind] == enemyPawn and
         (b[behind - 1] == pawn or b[behind + 1] == pawn) then pos.ep = sq end
    end
  end
  pos.half = tonumber(half) or 0
  pos.fullBase = tonumber(full) or 1
  if pos.fullBase < 1 then pos.fullBase = 1 end
  pos.hash = pos.hash ~ ZC[pos.castle]
  if pos.ep ~= 0 then pos.hash = pos.hash ~ ZE[pos.ep % 10] end
  if pos.side == 2 then pos.hash = pos.hash ~ ZSIDE end
  pos.ply = 0
  pos.hKey[0] = pos.hash
  pos.hPawn[0] = pos.pawnhash
  return true
end

function Board.toFEN(pos)
  local rows = {}
  for r = 7, 0, -1 do
    local s, empty = "", 0
    for f = 0, 7 do
      local p = pos.board[22 + r * 10 + f]
      if p == 0 then empty = empty + 1
      else
        if empty > 0 then s = s .. empty; empty = 0 end
        s = s .. PIECE_CHAR[p]
      end
    end
    if empty > 0 then s = s .. empty end
    rows[#rows + 1] = s
  end
  local c = pos.castle
  local cs = (c & 1 ~= 0 and "K" or "") .. (c & 2 ~= 0 and "Q" or "") ..
             (c & 4 ~= 0 and "k" or "") .. (c & 8 ~= 0 and "q" or "")
  if cs == "" then cs = "-" end
  -- fullBase is the move number of the FEN we started from; black-to-move starts mid-move
  local full = pos.fullBase + (pos.ply + ((pos.startSide == 2) and 1 or 0)) // 2
  return table.concat(rows, "/") .. " " .. (pos.side == 1 and "w" or "b") .. " " .. cs .. " " ..
         (pos.ep ~= 0 and Board.sqName(pos.ep) or "-") .. " " .. pos.half .. " " .. full
end

------------------------------------------------------------------------------
-- Attack detection: is square `sq` attacked by colour `by` ?
------------------------------------------------------------------------------
local function isAttacked(board, sq, by)
  if by == 1 then
    if board[sq - 9] == 1 or board[sq - 11] == 1 then return true end
  else
    if board[sq + 9] == 9 or board[sq + 11] == 9 then return true end
  end
  local base = (by == 1) and 0 or 8
  local kn, bi, ro, qu, ki = base + 2, base + 3, base + 4, base + 5, base + 6
  for i = 1, 8 do
    if board[sq + KNIGHT_OFF[i]] == kn then return true end
    if board[sq + KING_OFF[i]] == ki then return true end
  end
  for i = 1, 4 do
    local d = DIAG[i]
    local s = sq + d
    local x = board[s]
    while x == 0 do s = s + d; x = board[s] end
    if x == bi or x == qu then return true end
    d = ORTH[i]
    s = sq + d
    x = board[s]
    while x == 0 do s = s + d; x = board[s] end
    if x == ro or x == qu then return true end
  end
  return false
end
Board.isAttacked = isAttacked

function Board.inCheck(pos)
  return isAttacked(pos.board, pos.king[pos.side], 3 - pos.side)
end

------------------------------------------------------------------------------
-- Pseudo-legal move generation into a caller-supplied array (no allocation).
-- capsOnly = true produces captures + queen promotions (used by quiescence).
-- Castling legality (not in check, not through check) is verified here; all other
-- "king left in check" cases are filtered by makeLegal().
------------------------------------------------------------------------------
function Board.generate(pos, moves, capsOnly)
  local board, side = pos.board, pos.side
  local enemy = 3 - side
  local n = 0
  local ep = pos.ep
  for idx = 1, 64 do
    local sq = SQ64[idx]
    local p = board[sq]
    if COLOR[p] == side then
      local t = p & 7
      if t == 1 then
        local up, promoFrom, startFrom
        if side == 1 then up = 10; promoFrom = sq >= 82; startFrom = sq <= 39
        else up = -10; promoFrom = sq <= 39; startFrom = sq >= 82 end
        local to = sq + up
        if board[to] == 0 then
          if promoFrom then
            local base = sq | (to << 8)
            moves[n + 1] = base | (5 << 16)
            n = n + 1
            if not capsOnly then
              moves[n + 1] = base | (4 << 16); moves[n + 2] = base | (3 << 16); moves[n + 3] = base | (2 << 16)
              n = n + 3
            end
          elseif not capsOnly then
            n = n + 1; moves[n] = sq | (to << 8)
            if startFrom and board[to + up] == 0 then
              n = n + 1; moves[n] = sq | ((to + up) << 8) | (FLAG_DOUBLE << 20)
            end
          end
        end
        for k = -1, 1, 2 do
          local to2 = sq + up + k
          local x = board[to2]
          if COLOR[x] == enemy then
            local base = sq | (to2 << 8) | (FLAG_CAP << 20)
            if promoFrom then
              moves[n + 1] = base | (5 << 16); n = n + 1
              if not capsOnly then
                moves[n + 1] = base | (4 << 16); moves[n + 2] = base | (3 << 16); moves[n + 3] = base | (2 << 16)
                n = n + 3
              end
            else
              n = n + 1; moves[n] = base
            end
          elseif to2 == ep and x == 0 then
            n = n + 1; moves[n] = sq | (to2 << 8) | ((FLAG_CAP | FLAG_EP) << 20)
          end
        end
      elseif t == 2 then
        for i = 1, 8 do
          local to = sq + KNIGHT_OFF[i]
          local x = board[to]
          if x == 0 then
            if not capsOnly then n = n + 1; moves[n] = sq | (to << 8) end
          elseif COLOR[x] == enemy then
            n = n + 1; moves[n] = sq | (to << 8) | (FLAG_CAP << 20)
          end
        end
      elseif t == 6 then
        for i = 1, 8 do
          local to = sq + KING_OFF[i]
          local x = board[to]
          if x == 0 then
            if not capsOnly then n = n + 1; moves[n] = sq | (to << 8) end
          elseif COLOR[x] == enemy then
            n = n + 1; moves[n] = sq | (to << 8) | (FLAG_CAP << 20)
          end
        end
        if not capsOnly then
          local c = pos.castle
          if side == 1 and sq == 26 then
            if c & 1 ~= 0 and board[27] == 0 and board[28] == 0 and board[29] == 4
               and not isAttacked(board, 26, 2) and not isAttacked(board, 27, 2) and not isAttacked(board, 28, 2) then
              n = n + 1; moves[n] = 26 | (28 << 8) | (FLAG_CASTLE << 20)
            end
            if c & 2 ~= 0 and board[25] == 0 and board[24] == 0 and board[23] == 0 and board[22] == 4
               and not isAttacked(board, 26, 2) and not isAttacked(board, 25, 2) and not isAttacked(board, 24, 2) then
              n = n + 1; moves[n] = 26 | (24 << 8) | (FLAG_CASTLE << 20)
            end
          elseif side == 2 and sq == 96 then
            if c & 4 ~= 0 and board[97] == 0 and board[98] == 0 and board[99] == 12
               and not isAttacked(board, 96, 1) and not isAttacked(board, 97, 1) and not isAttacked(board, 98, 1) then
              n = n + 1; moves[n] = 96 | (98 << 8) | (FLAG_CASTLE << 20)
            end
            if c & 8 ~= 0 and board[95] == 0 and board[94] == 0 and board[93] == 0 and board[92] == 12
               and not isAttacked(board, 96, 1) and not isAttacked(board, 95, 1) and not isAttacked(board, 94, 1) then
              n = n + 1; moves[n] = 96 | (94 << 8) | (FLAG_CASTLE << 20)
            end
          end
        end
      else
        local dirs = SLIDE_DIRS[t]
        for i = 1, #dirs do
          local d = dirs[i]
          local to = sq + d
          local x = board[to]
          while x == 0 do
            if not capsOnly then n = n + 1; moves[n] = sq | (to << 8) end
            to = to + d
            x = board[to]
          end
          if COLOR[x] == enemy then
            n = n + 1; moves[n] = sq | (to << 8) | (FLAG_CAP << 20)
          end
        end
      end
    end
  end
  return n
end

------------------------------------------------------------------------------
-- make / unmake
-- Undo information lives in per-ply arrays inside `pos` (hCap, hCastle, ...), so no
-- tables are created while searching.  hKey[i] is the hash AFTER i moves; it doubles
-- as the repetition history.
------------------------------------------------------------------------------
function Board.make(pos, m)
  local board = pos.board
  local from, to = m & 255, (m >> 8) & 255
  local promo, flag = (m >> 16) & 15, m >> 20
  local side = pos.side
  local p = board[from]
  local ply = pos.ply + 1
  pos.ply = ply
  pos.hMove[ply] = m
  pos.hCastle[ply] = pos.castle
  pos.hEp[ply] = pos.ep
  pos.hHalf[ply] = pos.half

  -- remove old ep / castle keys; the new ones are added at the end
  if pos.ep ~= 0 then pos.hash = pos.hash ~ ZE[pos.ep % 10] end
  pos.hash = pos.hash ~ ZC[pos.castle]

  local captured = board[to]
  if flag & FLAG_EP ~= 0 then
    local capsq = (side == 1) and to - 10 or to + 10
    captured = board[capsq]
    take(pos, captured, capsq)
  elseif captured ~= 0 then
    take(pos, captured, to)
  end
  pos.hCap[ply] = captured

  take(pos, p, from)
  if promo ~= 0 then
    put(pos, promo + ((side == 2) and 8 or 0), to)
  else
    put(pos, p, to)
  end

  if flag & FLAG_CASTLE ~= 0 then
    local rook = (side == 1) and 4 or 12
    if to > from then take(pos, rook, to + 1); put(pos, rook, from + 1)
    else take(pos, rook, to - 2); put(pos, rook, from - 1) end
  end

  pos.ep = 0
  if flag & FLAG_DOUBLE ~= 0 then
    -- only record an e.p. square when an enemy pawn could actually capture there
    local enemyPawn = (side == 1) and 9 or 1
    if board[to - 1] == enemyPawn or board[to + 1] == enemyPawn then
      pos.ep = (from + to) // 2
      pos.hash = pos.hash ~ ZE[pos.ep % 10]
    end
  end

  pos.castle = pos.castle & CASTLE_MASK[from] & CASTLE_MASK[to]
  pos.hash = pos.hash ~ ZC[pos.castle] ~ ZSIDE
  if (p & 7) == 1 or captured ~= 0 then pos.half = 0 else pos.half = pos.half + 1 end
  pos.side = 3 - side
  pos.hKey[ply] = pos.hash
  pos.hPawn[ply] = pos.pawnhash
end

function Board.unmake(pos)
  local ply = pos.ply
  local m = pos.hMove[ply]
  local board = pos.board
  local from, to = m & 255, (m >> 8) & 255
  local promo, flag = (m >> 16) & 15, m >> 20
  local side = 3 - pos.side               -- the side that made the move
  local moved = board[to]
  take(pos, moved, to)
  if promo ~= 0 then put(pos, (side == 1) and 1 or 9, from) else put(pos, moved, from) end
  local captured = pos.hCap[ply]
  if captured ~= 0 then
    if flag & FLAG_EP ~= 0 then put(pos, captured, (side == 1) and to - 10 or to + 10)
    else put(pos, captured, to) end
  end
  if flag & FLAG_CASTLE ~= 0 then
    local rook = (side == 1) and 4 or 12
    if to > from then take(pos, rook, from + 1); put(pos, rook, to + 1)
    else take(pos, rook, from - 1); put(pos, rook, to - 2) end
  end
  pos.castle = pos.hCastle[ply]
  pos.ep = pos.hEp[ply]
  pos.half = pos.hHalf[ply]
  pos.side = side
  pos.ply = ply - 1
  pos.hash = pos.hKey[ply - 1]
  pos.pawnhash = pos.hPawn[ply - 1]
end

-- Null move (pass): used by null-move pruning in the search.
function Board.makeNull(pos)
  local ply = pos.ply + 1
  pos.ply = ply
  pos.hMove[ply] = 0
  pos.hCastle[ply] = pos.castle
  pos.hEp[ply] = pos.ep
  pos.hHalf[ply] = pos.half
  pos.hCap[ply] = 0
  if pos.ep ~= 0 then pos.hash = pos.hash ~ ZE[pos.ep % 10]; pos.ep = 0 end
  pos.hash = pos.hash ~ ZSIDE
  pos.half = pos.half + 1
  pos.side = 3 - pos.side
  pos.hKey[ply] = pos.hash
  pos.hPawn[ply] = pos.pawnhash
end

function Board.unmakeNull(pos)
  local ply = pos.ply
  pos.ep = pos.hEp[ply]
  pos.half = pos.hHalf[ply]
  pos.side = 3 - pos.side
  pos.ply = ply - 1
  pos.hash = pos.hKey[ply - 1]
end

-- Make a pseudo-legal move; if it leaves our own king attacked, undo it and return false.
local make, unmake = Board.make, Board.unmake
function Board.makeLegal(pos, m)
  make(pos, m)
  -- after make, pos.side is the opponent; the mover is 3 - pos.side
  if isAttacked(pos.board, pos.king[3 - pos.side], pos.side) then
    unmake(pos)
    return false
  end
  return true
end

------------------------------------------------------------------------------
-- Convenience: fully legal move list, string parsing, draws, perft
------------------------------------------------------------------------------
function Board.legalMoves(pos, out)
  out = out or {}
  local buf = {}
  local n = Board.generate(pos, buf, false)
  local k = 0
  for i = 1, n do
    if Board.makeLegal(pos, buf[i]) then
      unmake(pos)
      k = k + 1; out[k] = buf[i]
    end
  end
  for i = k + 1, #out do out[i] = nil end
  return out, k
end

function Board.findMove(pos, str)
  local moves = Board.legalMoves(pos)
  for _, m in ipairs(moves) do
    if Board.moveToString(m) == str then return m end
  end
  return nil
end

-- Number of times the current position has occurred (including now).
function Board.repetitionCount(pos)
  local count, h, hk = 1, pos.hash, pos.hKey
  local lim = pos.ply - pos.half
  if lim < 0 then lim = 0 end
  for i = pos.ply - 2, lim, -2 do
    if hk[i] == h then count = count + 1 end
  end
  return count
end

function Board.insufficientMaterial(pos)
  local c = pos.cnt
  if c[1] + c[9] + c[4] + c[12] + c[5] + c[13] > 0 then return false end
  local minors = c[2] + c[3] + c[10] + c[11]
  if minors <= 1 then return true end                       -- K v K, K+minor v K
  if c[2] + c[10] == 0 then                                  -- only bishops: same-colour squares?
    local colour = -1
    for idx = 1, 64 do
      local sq = SQ64[idx]
      local p = pos.board[sq]
      if p == 3 or p == 11 then
        local sc = (sq % 10 + sq // 10) % 2
        if colour == -1 then colour = sc elseif colour ~= sc then return false end
      end
    end
    return true
  end
  return false
end

function Board.perft(pos, depth)
  local bufs = {}
  local function rec(d)
    local buf = bufs[d]
    if not buf then buf = {}; bufs[d] = buf end
    local n = Board.generate(pos, buf, false)
    local total = 0
    for i = 1, n do
      if Board.makeLegal(pos, buf[i]) then
        if d == 1 then total = total + 1 else total = total + rec(d - 1) end
        unmake(pos)
      end
    end
    return total
  end
  if depth == 0 then return 1 end
  return rec(depth)
end

function Board.divide(pos, depth)
  local buf, res = {}, {}
  local n = Board.generate(pos, buf, false)
  for i = 1, n do
    if Board.makeLegal(pos, buf[i]) then
      res[#res + 1] = { Board.moveToString(buf[i]), depth <= 1 and 1 or Board.perft(pos, depth - 1) }
      unmake(pos)
    end
  end
  table.sort(res, function(a, b) return a[1] < b[1] end)
  return res
end

-- Debug helper: recompute every incremental field from scratch and compare.
function Board.verify(pos)
  local clone = Board.new()
  local ok, err = Board.setFEN(clone, Board.toFEN(pos))
  if not ok then return false, err end
  local keys = { "side", "castle", "ep", "phase", "pawnhash" }
  for _, k in ipairs(keys) do
    if clone[k] ~= pos[k] then return false, k .. " mismatch" end
  end
  if clone.hash ~= pos.hash then return false, "hash mismatch" end
  for c = 1, 2 do
    if clone.mg[c] ~= pos.mg[c] or clone.eg[c] ~= pos.eg[c] then return false, "material/PST mismatch" end
    if clone.npm[c] ~= pos.npm[c] then return false, "npm mismatch" end
    if clone.king[c] ~= pos.king[c] then return false, "king square mismatch" end
    for f = 0, 11 do if clone.pawnCnt[c][f] ~= pos.pawnCnt[c][f] then return false, "pawn count mismatch" end end
  end
  for p = 1, 14 do if clone.cnt[p] ~= pos.cnt[p] then return false, "piece count mismatch" end end
  for i = 1, 120 do if clone.board[i] ~= pos.board[i] then return false, "board mismatch" end end
  return true
end

return Board

end

package.preload["kernel.eval"] = function(...)
-- kernel/eval.lua
-- Static evaluation, returned from the point of view of the SIDE TO MOVE (negamax style).
--
-- Design: a TAPERED evaluation.  Every term has a middlegame (mg) and endgame (eg)
-- value; the final score blends them by the game phase (24 = full material, 0 = bare kings).
--
-- Cost control:
--   * material + piece-square tables are maintained incrementally in make/unmake (board.lua)
--   * pawn structure (doubled / isolated / passed / supported / phalanx) is cached in a
--     pawn hash table keyed by the pawn-only Zobrist key, so it is recomputed only when pawns move
--   * one scan over the board handles mobility, centre control, rook activity and the
--     king-zone attack count in a single pass.

local T = require("kernel.tables")
local Eval = {}

local COLOR, SQ64 = T.COLOR, T.SQ64
local KNIGHT_OFF = { -21, -19, -12, -8, 8, 12, 19, 21 }
local KING_OFF   = { -11, -10, -9, -1, 1, 9, 10, 11 }
local DIAG       = { -11, -9, 9, 11 }
local ORTH       = { -10, -1, 1, 10 }

-- Tunable weights ------------------------------------------------------------
local BISHOP_PAIR_MG, BISHOP_PAIR_EG = 30, 50
local DOUBLED_MG, DOUBLED_EG = 10, 20
local ISOLATED_MG, ISOLATED_EG = 12, 18
local SUPPORTED_MG, SUPPORTED_EG = 6, 4
local PHALANX_MG, PHALANX_EG = 4, 4
-- passed pawn bonus indexed by relative rank 1..6 (rank 2 .. rank 7)
local PASSED_MG = { [0] = 0, 5, 10, 20, 35, 60, 100, 0 }
local PASSED_EG = { [0] = 0, 10, 20, 40, 70, 120, 180, 0 }
local TEMPO = 10
local KNIGHT_MOB_MG, KNIGHT_MOB_EG = 4, 4
local BISHOP_MOB_MG, BISHOP_MOB_EG = 3, 4
local ROOK_MOB_MG, ROOK_MOB_EG = 2, 4
local QUEEN_MOB_MG, QUEEN_MOB_EG = 1, 2
local ROOK_OPEN_MG, ROOK_OPEN_EG = 20, 10
local ROOK_SEMI_MG, ROOK_SEMI_EG = 10, 5
local ROOK_7TH_MG, ROOK_7TH_EG = 10, 20
local CENTER_ATTACK_MG = 3
local UNDEVELOPED_MG = 8
local KING_STUCK_MG = 20
local ATTACK_UNITS = { [2] = 2, [3] = 2, [4] = 3, [5] = 5 }

-- Squares whose control matters most (d4 e4 d5 e5)
local CENTER = { [54] = 1, [55] = 1, [64] = 1, [65] = 1 }

-- King zone: the king square and its 8 neighbours
local ZONE = {}
for _, sq in ipairs(SQ64) do
  local z = { [sq] = true }
  for i = 1, 8 do z[sq + KING_OFF[i]] = true end
  ZONE[sq] = z
end

-- Distance of each square to the centre (for mop-up in won endgames)
local CENTER_DIST = {}
for _, sq in ipairs(SQ64) do
  local f, r = sq % 10 - 2, sq // 10 - 2
  local df = (f < 4) and (3 - f) or (f - 4)
  local dr = (r < 4) and (3 - r) or (r - 4)
  CENTER_DIST[sq] = df + dr
end

------------------------------------------------------------------------------
-- Pawn structure with pawn-hash cache
------------------------------------------------------------------------------
local PAWN_BITS = 15
local PAWN_MASK = (1 << PAWN_BITS) - 1
local pKey, pMg, pEg = {}, {}, {}
Eval.pawnCacheHits, Eval.pawnCacheMisses = 0, 0

local function pawnStructure(pos)
  local key = pos.pawnhash
  local idx = (key & PAWN_MASK) + 1
  if pKey[idx] == key then
    Eval.pawnCacheHits = Eval.pawnCacheHits + 1
    return pMg[idx], pEg[idx]
  end
  Eval.pawnCacheMisses = Eval.pawnCacheMisses + 1
  local board = pos.board
  local wc, bc = pos.pawnCnt[1], pos.pawnCnt[2]
  local mg, eg = 0, 0
  for f = 2, 9 do
    local n = wc[f]
    if n > 1 then mg = mg - (n - 1) * DOUBLED_MG; eg = eg - (n - 1) * DOUBLED_EG end
    n = bc[f]
    if n > 1 then mg = mg + (n - 1) * DOUBLED_MG; eg = eg + (n - 1) * DOUBLED_EG end
  end
  for idx2 = 1, 64 do
    local sq = SQ64[idx2]
    local p = board[sq]
    if p == 1 then
      local f = sq % 10
      local rel = sq // 10 - 2                    -- 1..6 for white pawns
      if wc[f - 1] == 0 and wc[f + 1] == 0 then mg = mg - ISOLATED_MG; eg = eg - ISOLATED_EG end
      local passed = true
      local s = sq + 10
      while board[s] ~= 15 do
        if board[s - 1] == 9 or board[s] == 9 or board[s + 1] == 9 then passed = false; break end
        s = s + 10
      end
      local supported = board[sq - 9] == 1 or board[sq - 11] == 1
      if passed then
        mg = mg + PASSED_MG[rel]; eg = eg + PASSED_EG[rel]
        if supported then mg = mg + 5; eg = eg + 10 end
      end
      if supported then mg = mg + SUPPORTED_MG; eg = eg + SUPPORTED_EG end
      if board[sq + 1] == 1 then mg = mg + PHALANX_MG; eg = eg + PHALANX_EG end
    elseif p == 9 then
      local f = sq % 10
      local rel = 7 - (sq // 10 - 2)              -- relative rank for black
      if bc[f - 1] == 0 and bc[f + 1] == 0 then mg = mg + ISOLATED_MG; eg = eg + ISOLATED_EG end
      local passed = true
      local s = sq - 10
      while board[s] ~= 15 do
        if board[s - 1] == 1 or board[s] == 1 or board[s + 1] == 1 then passed = false; break end
        s = s - 10
      end
      local supported = board[sq + 9] == 9 or board[sq + 11] == 9
      if passed then
        mg = mg - PASSED_MG[rel]; eg = eg - PASSED_EG[rel]
        if supported then mg = mg - 5; eg = eg - 10 end
      end
      if supported then mg = mg - SUPPORTED_MG; eg = eg - SUPPORTED_EG end
      if board[sq + 1] == 9 then mg = mg - PHALANX_MG; eg = eg - PHALANX_EG end
    end
  end
  pKey[idx], pMg[idx], pEg[idx] = key, mg, eg
  return mg, eg
end

-- Pawn shield + open files in front of the king (middlegame only; positive = safe)
local function kingShield(board, ksq, pawn, up, ownCnt)
  local score = 0
  local kf = ksq % 10
  for d = -1, 1 do
    local s = ksq + d
    if board[s] ~= 15 then
      if board[s + up] == pawn then score = score + 12
      elseif board[s + 2 * up] == pawn then score = score + 6
      else score = score - 8 end
      if ownCnt[kf + d] == 0 then score = score - 12 end
    end
  end
  return score
end

local function manhattan(a, b)
  local df = a % 10 - b % 10
  local dr = a // 10 - b // 10
  if df < 0 then df = -df end
  if dr < 0 then dr = -dr end
  return df + dr
end

------------------------------------------------------------------------------
-- Main evaluation
------------------------------------------------------------------------------
function Eval.evaluate(pos)
  local board = pos.board
  local phase = pos.phase
  if phase > 24 then phase = 24 end
  local mgS = pos.mg[1] - pos.mg[2]
  local egS = pos.eg[1] - pos.eg[2]
  local pm, pe = pawnStructure(pos)
  mgS = mgS + pm; egS = egS + pe

  local cnt = pos.cnt
  if cnt[3] >= 2 then mgS = mgS + BISHOP_PAIR_MG; egS = egS + BISHOP_PAIR_EG end
  if cnt[11] >= 2 then mgS = mgS - BISHOP_PAIR_MG; egS = egS - BISHOP_PAIR_EG end

  local wk, bk = pos.king[1], pos.king[2]
  local wcnt, bcnt = pos.pawnCnt[1], pos.pawnCnt[2]
  local zoneOnBlack, zoneOnWhite = ZONE[bk], ZONE[wk]   -- zone each side's pieces attack
  local wAtk, wUnits, bAtk, bUnits = 0, 0, 0, 0

  for idx = 1, 64 do
    local sq = SQ64[idx]
    local p = board[sq]
    if p ~= 0 then
      local t = p & 7
      if t >= 2 and t <= 5 then
        local isW = p < 8
        local ec = isW and 2 or 1
        local zone = isW and zoneOnBlack or zoneOnWhite
        local mob, atk, ctr = 0, false, 0
        if t == 2 then
          for i = 1, 8 do
            local to = sq + KNIGHT_OFF[i]
            local x = board[to]
            if x == 0 or COLOR[x] == ec then
              mob = mob + 1
              if zone[to] then atk = true end
              ctr = ctr + (CENTER[to] or 0)
            end
          end
          local v = (mob - 4)
          if isW then mgS = mgS + v * KNIGHT_MOB_MG; egS = egS + v * KNIGHT_MOB_EG
          else mgS = mgS - v * KNIGHT_MOB_MG; egS = egS - v * KNIGHT_MOB_EG end
        elseif t == 3 then
          for i = 1, 4 do
            local d = DIAG[i]
            local to = sq + d
            local x = board[to]
            while x == 0 do
              mob = mob + 1
              if zone[to] then atk = true end
              ctr = ctr + (CENTER[to] or 0)
              to = to + d; x = board[to]
            end
            if COLOR[x] == ec then
              mob = mob + 1
              if zone[to] then atk = true end
              ctr = ctr + (CENTER[to] or 0)
            end
          end
          local v = (mob - 6)
          if isW then mgS = mgS + v * BISHOP_MOB_MG; egS = egS + v * BISHOP_MOB_EG
          else mgS = mgS - v * BISHOP_MOB_MG; egS = egS - v * BISHOP_MOB_EG end
        else
          -- rook (t == 4) and queen (t == 5) share the orthogonal rays; queen adds diagonals
          for i = 1, 4 do
            local d = ORTH[i]
            local to = sq + d
            local x = board[to]
            while x == 0 do
              mob = mob + 1
              if zone[to] then atk = true end
              to = to + d; x = board[to]
            end
            if COLOR[x] == ec then mob = mob + 1; if zone[to] then atk = true end end
          end
          if t == 5 then
            for i = 1, 4 do
              local d = DIAG[i]
              local to = sq + d
              local x = board[to]
              while x == 0 do
                mob = mob + 1
                if zone[to] then atk = true end
                to = to + d; x = board[to]
              end
              if COLOR[x] == ec then mob = mob + 1; if zone[to] then atk = true end end
            end
            local v = (mob - 13)
            if isW then mgS = mgS + v * QUEEN_MOB_MG; egS = egS + v * QUEEN_MOB_EG
            else mgS = mgS - v * QUEEN_MOB_MG; egS = egS - v * QUEEN_MOB_EG end
          else
            local v = (mob - 7)
            local f = sq % 10
            local own, opp
            if isW then own, opp = wcnt[f], bcnt[f] else own, opp = bcnt[f], wcnt[f] end
            local bmg, beg = v * ROOK_MOB_MG, v * ROOK_MOB_EG
            if own == 0 then
              if opp == 0 then bmg = bmg + ROOK_OPEN_MG; beg = beg + ROOK_OPEN_EG
              else bmg = bmg + ROOK_SEMI_MG; beg = beg + ROOK_SEMI_EG end
            end
            if (isW and sq >= 82) or ((not isW) and sq <= 39) then
              bmg = bmg + ROOK_7TH_MG; beg = beg + ROOK_7TH_EG
            end
            if isW then mgS = mgS + bmg; egS = egS + beg else mgS = mgS - bmg; egS = egS - beg end
          end
        end
        if ctr > 0 then
          if isW then mgS = mgS + ctr * CENTER_ATTACK_MG else mgS = mgS - ctr * CENTER_ATTACK_MG end
        end
        if atk then
          if isW then wAtk = wAtk + 1; wUnits = wUnits + ATTACK_UNITS[t]
          else bAtk = bAtk + 1; bUnits = bUnits + ATTACK_UNITS[t] end
        end
      end
    end
  end

  -- King safety (middlegame): pawn shield + attackers in the king zone
  mgS = mgS + kingShield(board, wk, 1, 10, wcnt) - kingShield(board, bk, 9, -10, bcnt)
  if wAtk >= 2 then mgS = mgS + wUnits * wUnits // 4 end
  if bAtk >= 2 then mgS = mgS - bUnits * bUnits // 4 end

  -- Development / early king (middlegame only)
  local dev = 0
  if board[23] == 2 then dev = dev - UNDEVELOPED_MG end
  if board[28] == 2 then dev = dev - UNDEVELOPED_MG end
  if board[24] == 3 then dev = dev - UNDEVELOPED_MG end
  if board[27] == 3 then dev = dev - UNDEVELOPED_MG end
  if board[93] == 10 then dev = dev + UNDEVELOPED_MG end
  if board[98] == 10 then dev = dev + UNDEVELOPED_MG end
  if board[94] == 11 then dev = dev + UNDEVELOPED_MG end
  if board[97] == 11 then dev = dev + UNDEVELOPED_MG end
  if wk == 26 and pos.castle & 3 == 0 then dev = dev - KING_STUCK_MG end
  if bk == 96 and pos.castle & 12 == 0 then dev = dev + KING_STUCK_MG end
  mgS = mgS + dev

  -- Mop-up: in a won pawnless ending, drive the lone king to the edge and bring ours closer
  if phase <= 12 then
    local wMat = pos.npm[1] + 100 * cnt[1]
    local bMat = pos.npm[2] + 100 * cnt[9]
    if wMat - bMat >= 300 and cnt[9] == 0 then
      egS = egS + 10 * CENTER_DIST[bk] + 4 * (14 - manhattan(wk, bk))
    elseif bMat - wMat >= 300 and cnt[1] == 0 then
      egS = egS - 10 * CENTER_DIST[wk] - 4 * (14 - manhattan(wk, bk))
    end
  end

  -- Taper between middlegame and endgame (symmetric rounding keeps eval(mirror) == eval)
  local s = mgS * phase + egS * (24 - phase)
  if s >= 0 then s = s // 24 else s = -((-s) // 24) end
  if pos.side == 1 then return s + TEMPO end
  return -s + TEMPO
end

Eval.TEMPO = TEMPO
return Eval

end

package.preload["kernel.search"] = function(...)
-- kernel/search.lua
-- Iterative-deepening negamax with alpha-beta (PVS), transposition table,
-- quiescence search, null-move pruning, late-move reductions, futility /
-- reverse-futility pruning, killer + history move ordering, and a time limit.
--
-- All scores are from the point of view of the side to move (negamax convention).
-- Mate scores: MATE - plyFromRoot, so shorter mates score higher.

local Board = require("kernel.board")
local Eval  = require("kernel.eval")
local T     = require("kernel.tables")

local Search = {}

local MATE = 30000
local INF = 32000
local MAXPLY = 96
local MATE_IN_MAX = MATE - MAXPLY

local generate, make, unmake, makeLegal = Board.generate, Board.make, Board.unmake, Board.makeLegal
local makeNull, unmakeNull = Board.makeNull, Board.unmakeNull
local isAttacked = Board.isAttacked
local evaluate = Eval.evaluate
local ORDER_VALUE = T.ORDER_VALUE
local clock = os.clock

Search.MATE, Search.INF = MATE, INF
-- Feature switches (tests turn these off to compare against plain minimax)
Search.options = { nullMove = true, lmr = true, futility = true, rfp = true,
                   checkExt = true, aspiration = true, useTT = true }

------------------------------------------------------------------------------
-- Transposition table: parallel arrays indexed by (hash & mask) + 1.
--   flag 1 = exact, 2 = lower bound (fail-high), 3 = upper bound (fail-low)
-- Replacement: always replace entries from older searches; within the current
-- search keep the deeper entry unless the key is the same position.
------------------------------------------------------------------------------
local ttBits, ttMask = 18, 0
local ttKey, ttMove, ttScore, ttDepth, ttFlag, ttAge = {}, {}, {}, {}, {}, {}
local ttGen = 0

function Search.setHashBits(bits)
  ttBits = bits
  ttMask = (1 << bits) - 1
  local size = 1 << bits
  ttKey, ttMove, ttScore, ttDepth, ttFlag, ttAge = {}, {}, {}, {}, {}, {}
  for i = 1, size do
    ttKey[i] = 0; ttMove[i] = 0; ttScore[i] = 0; ttDepth[i] = -1; ttFlag[i] = 0; ttAge[i] = 0
  end
end
Search.setHashBits(18)

------------------------------------------------------------------------------
-- Per-search state (module-level upvalues = fast access)
------------------------------------------------------------------------------
local pos, board
local nodes, stopped, startTime, hardLimit = 0, false, 0, nil
local rootBestMove, rootScore = 0, 0
local moveBuf, scoreBuf, pvTable, pvLen = {}, {}, {}, {}
local killer1, killer2 = {}, {}
local history = {}
for i = 1, 2 * 16384 do history[i] = 0 end
for ply = 0, MAXPLY + 2 do
  moveBuf[ply] = {}; scoreBuf[ply] = {}; pvTable[ply] = {}; pvLen[ply] = ply
  killer1[ply] = 0; killer2[ply] = 0
end

-- LMR reduction table: reduction[depth][moveNumber]
local LMR = {}
for d = 1, 64 do
  LMR[d] = {}
  for m = 1, 64 do LMR[d][m] = math.floor(0.75 + math.log(d) * math.log(m) / 2.25) end
end
local FUTILITY_MARGIN = { 130, 280 }
local MVV = { 1, 3, 3, 5, 9, 10 }   -- victim ranking for MVV-LVA

local function timeCheck()
  if hardLimit and clock() - startTime >= hardLimit then stopped = true end
end

local function isRepetition()
  local h, hk = pos.hash, pos.hKey
  local lim = pos.ply - pos.half
  if lim < 0 then lim = 0 end
  for i = pos.ply - 2, lim, -2 do
    if hk[i] == h then return true end
  end
  return false
end

------------------------------------------------------------------------------
-- Move ordering. Score layout (higher = searched first):
--   3,000,000 TT / previous-best move
--   2,000,000+ captures that do not lose material by MVV-LVA, queen promotions
--   900,000 / 800,000 killer moves
--   500,000+ captures of a more valuable piece by a less valuable one is "good";
--            the reverse ("bad" captures) are scored below the killers
--   0..400,000 quiet moves by history heuristic
------------------------------------------------------------------------------
local function scoreMoves(moves, scores, n, ttm, ply, capsOnly)
  local side = pos.side
  local hbase = (side - 1) * 16384
  local k1, k2 = killer1[ply], killer2[ply]
  for i = 1, n do
    local m = moves[i]
    local s
    if m == ttm then
      s = 3000000
    else
      local from, to = m & 255, (m >> 8) & 255
      local flag, promo = m >> 20, (m >> 16) & 15
      local victim
      if flag & 4 ~= 0 then victim = 1
      else
        victim = board[to] & 7
        if victim == 0 then victim = nil end
      end
      if victim then
        local attacker = board[from] & 7
        local mv = MVV[victim] * 16 - attacker
        if ORDER_VALUE[victim] + 50 >= ORDER_VALUE[attacker] then s = 2000000 + mv
        else s = 500000 + mv end
        if promo == 5 then s = s + 100000 end
      elseif promo ~= 0 then
        s = 1900000 + promo
      elseif m == k1 then s = 900000
      elseif m == k2 then s = 800000
      else s = history[hbase + (from << 7) + to] end
    end
    scores[i] = s
  end
end

------------------------------------------------------------------------------
-- Quiescence search: only captures / queen promotions, with stand-pat.
-- Keeps the static evaluation from being applied in the middle of an exchange.
------------------------------------------------------------------------------
local function qsearch(alpha, beta, ply)
  pvLen[ply] = ply
  nodes = nodes + 1
  if (nodes & 2047) == 0 then timeCheck() end
  if stopped then return 0 end
  local stand = evaluate(pos)
  if ply >= MAXPLY - 1 then return stand end
  if stand >= beta then return stand end
  if stand > alpha then alpha = stand end
  local best = stand

  local moves, scores = moveBuf[ply], scoreBuf[ply]
  local n = generate(pos, moves, true)
  scoreMoves(moves, scores, n, 0, ply, true)
  for i = 1, n do
    local bi, bs = i, scores[i]
    for j = i + 1, n do
      if scores[j] > bs then bs = scores[j]; bi = j end
    end
    if bi ~= i then
      moves[i], moves[bi] = moves[bi], moves[i]
      scores[i], scores[bi] = scores[bi], scores[i]
    end
    local m = moves[i]
    -- delta pruning: even winning the victim cannot raise alpha
    local skip = false
    if (m >> 16) & 15 == 0 then
      local victim = (m >> 20) & 4 ~= 0 and 1 or (board[(m >> 8) & 255] & 7)
      if stand + ORDER_VALUE[victim] + 200 < alpha then skip = true end
    end
    if not skip and makeLegal(pos, m) then
      local score = -qsearch(-beta, -alpha, ply + 1)
      unmake(pos)
      if stopped then return 0 end
      if score > best then
        best = score
        if score > alpha then
          alpha = score
          if score >= beta then return score end
        end
      end
    end
  end
  return best
end

------------------------------------------------------------------------------
-- Main negamax / PVS search
------------------------------------------------------------------------------
local function negamax(depth, alpha, beta, ply, isPV, allowNull)
  pvLen[ply] = ply
  nodes = nodes + 1
  if (nodes & 2047) == 0 then timeCheck() end
  if stopped then return 0 end

  local opts = Search.options
  local isRoot = (ply == 0)
  local side = pos.side
  local inCheck = isAttacked(board, pos.king[side], 3 - side)

  if not isRoot then
    -- Draw detection. The 50-move rule is ignored while in check (could be mate).
    if isRepetition() then return 0 end
    if pos.half >= 100 and not inCheck then return 0 end
    if pos.phase <= 2 and Board.insufficientMaterial(pos) then return 0 end
    -- Mate-distance pruning: no line can beat a mate we already have closer to the root
    if alpha < -MATE + ply then alpha = -MATE + ply end
    if beta > MATE - ply - 1 then beta = MATE - ply - 1 end
    if alpha >= beta then return alpha end
  end
  if ply >= MAXPLY - 1 then return evaluate(pos) end

  if inCheck and opts.checkExt then depth = depth + 1 end
  if depth <= 0 then return qsearch(alpha, beta, ply) end

  -- Transposition table probe
  local hash = pos.hash
  local ttIdx = (hash & ttMask) + 1
  local ttm = 0
  if opts.useTT and ttKey[ttIdx] == hash then
    ttm = ttMove[ttIdx]
    if not isPV and ttDepth[ttIdx] >= depth then
      local s = ttScore[ttIdx]
      if s > MATE_IN_MAX then s = s - ply elseif s < -MATE_IN_MAX then s = s + ply end
      local fl = ttFlag[ttIdx]
      if fl == 1 or (fl == 2 and s >= beta) or (fl == 3 and s <= alpha) then return s end
    end
  end
  if isRoot and rootBestMove ~= 0 then ttm = rootBestMove end

  local staticEval = -INF
  if not inCheck and not isPV then
    staticEval = evaluate(pos)
    -- Reverse futility: static eval is so far above beta that the node will fail high
    if opts.rfp and depth <= 3 and beta > -MATE_IN_MAX and beta < MATE_IN_MAX
       and staticEval - 100 * depth >= beta then
      return staticEval - 100 * depth
    end
    -- Null-move pruning: give the opponent a free move; if we still beat beta, cut.
    -- Disabled without non-pawn material (zugzwang risk).
    if opts.nullMove and allowNull and depth >= 3 and staticEval >= beta and pos.npm[side] > 0
       and beta > -MATE_IN_MAX then
      local R = 2 + (depth >= 6 and 1 or 0)
      makeNull(pos)
      local s = -negamax(depth - 1 - R, -beta, -beta + 1, ply + 1, false, false)
      unmakeNull(pos)
      if stopped then return 0 end
      if s >= beta then
        if s > MATE_IN_MAX then s = beta end
        return s
      end
    end
  end

  local futile = opts.futility and not isPV and not inCheck and depth <= 2
                 and staticEval + FUTILITY_MARGIN[depth] <= alpha and alpha > -MATE_IN_MAX

  local moves, scores = moveBuf[ply], scoreBuf[ply]
  local n = generate(pos, moves, false)
  scoreMoves(moves, scores, n, ttm, ply, false)

  local bestScore, bestMove, origAlpha, legal = -INF, 0, alpha, 0
  local hbase = (side - 1) * 16384

  for i = 1, n do
    -- selection sort step: bring the best remaining move to slot i
    local bi, bs = i, scores[i]
    for j = i + 1, n do
      if scores[j] > bs then bs = scores[j]; bi = j end
    end
    if bi ~= i then
      moves[i], moves[bi] = moves[bi], moves[i]
      scores[i], scores[bi] = scores[bi], scores[i]
    end
    local m = moves[i]
    if makeLegal(pos, m) then
      legal = legal + 1
      local quiet = (m >> 20) == 0 or (m >> 20) == 2 or (m >> 20) == 8   -- no capture flag
      quiet = quiet and ((m >> 16) & 15) == 0
      local newDepth = depth - 1
      local score
      local skip = false
      local givesCheck = false

      if quiet and legal > 1 and (futile or (opts.lmr and depth >= 3 and legal >= 4 and not inCheck)) then
        givesCheck = isAttacked(board, pos.king[pos.side], side)
        if futile and not givesCheck then skip = true end
      end

      if skip then
        unmake(pos)
      else
        if legal == 1 then
          score = -negamax(newDepth, -beta, -alpha, ply + 1, isPV, true)
        else
          local r = 0
          if opts.lmr and depth >= 3 and legal >= 4 and quiet and not inCheck and not givesCheck then
            r = LMR[depth > 63 and 63 or depth][legal > 63 and 63 or legal]
            if isPV then r = r - 1 end
            if m == killer1[ply] or m == killer2[ply] then r = r - 1 end
            if r < 0 then r = 0 end
            if r > newDepth - 1 then r = newDepth - 1 end
          end
          score = -negamax(newDepth - r, -alpha - 1, -alpha, ply + 1, false, true)
          if score > alpha and r > 0 then
            score = -negamax(newDepth, -alpha - 1, -alpha, ply + 1, false, true)
          end
          if score > alpha and score < beta then
            score = -negamax(newDepth, -beta, -alpha, ply + 1, true, true)
          end
        end
        unmake(pos)
        if stopped then return 0 end

        if score > bestScore then
          bestScore = score
          bestMove = m
          if score > alpha then
            alpha = score
            -- principal variation: this move followed by the child's PV
            local pv, child = pvTable[ply], pvTable[ply + 1]
            pv[ply] = m
            local len = pvLen[ply + 1]
            for k = ply + 1, len - 1 do pv[k] = child[k] end
            pvLen[ply] = len
            if isRoot then rootBestMove = m; rootScore = score end
            if alpha >= beta then
              if quiet then
                if killer1[ply] ~= m then killer2[ply] = killer1[ply]; killer1[ply] = m end
                local hi = hbase + ((m & 255) << 7) + ((m >> 8) & 255)
                local v = history[hi] + depth * depth
                history[hi] = v
                if v > 400000 then
                  for k = 1, 2 * 16384 do history[k] = history[k] >> 1 end
                end
              end
              break
            end
          end
        end
      end
    end
  end

  if legal == 0 then
    if inCheck then return -MATE + ply end
    return 0
  end

  if opts.useTT then
    local flag = 1
    if bestScore <= origAlpha then flag = 3 elseif bestScore >= beta then flag = 2 end
    local old = ttKey[ttIdx]
    if old ~= hash and ttAge[ttIdx] == ttGen and ttDepth[ttIdx] > depth + 2 then
      -- keep a much deeper entry from this same search
    else
      local s = bestScore
      if s > MATE_IN_MAX then s = s + ply elseif s < -MATE_IN_MAX then s = s - ply end
      ttKey[ttIdx], ttMove[ttIdx], ttScore[ttIdx] = hash, bestMove, s
      ttDepth[ttIdx], ttFlag[ttIdx], ttAge[ttIdx] = depth, flag, ttGen
    end
  end
  return bestScore
end

------------------------------------------------------------------------------
-- Public API
------------------------------------------------------------------------------
local function pvToStrings(len)
  local t = {}
  for i = 0, len - 1 do t[#t + 1] = Board.moveToString(pvTable[0][i]) end
  return t
end

function Search.scoreToString(score)
  if score > MATE_IN_MAX then return "mate " .. ((MATE - score + 1) // 2) end
  if score < -MATE_IN_MAX then return "mate -" .. ((MATE + score + 1) // 2) end
  return string.format("%+.2f", score / 100)
end

function Search.clear()
  Search.setHashBits(ttBits)
  for i = 1, #history do history[i] = 0 end
  ttGen = 0
end

--- Search `position` and return a result table:
---   { move = int, score = cp, depth = completed depth, nodes = n, time = s, pv = {strings} }
--- opts: maxDepth (default 6), timeLimit (seconds, nil = unlimited), onInfo(info) callback.
function Search.go(position, o)
  o = o or {}
  pos, board = position, position.board
  local maxDepth = o.maxDepth or 6
  if maxDepth > MAXPLY - 4 then maxDepth = MAXPLY - 4 end
  hardLimit = o.timeLimit
  startTime = clock()
  nodes, stopped = 0, false
  rootBestMove, rootScore = 0, 0
  ttGen = ttGen + 1
  for ply = 0, MAXPLY + 2 do killer1[ply] = 0; killer2[ply] = 0 end
  for i = 1, #history do history[i] = history[i] >> 2 end   -- age history between searches

  local legal = Board.legalMoves(pos)
  if #legal == 0 then return nil end
  if #legal == 1 then maxDepth = math.min(maxDepth, 1) end   -- forced move: don't burn time

  local result = { move = legal[1], score = 0, depth = 0, nodes = 0, time = 0, pv = {} }
  local prevScore = 0
  for depth = 1, maxDepth do
    local alpha, beta = -INF, INF
    local window = 30
    if depth >= 5 and Search.options.aspiration and math.abs(prevScore) < MATE_IN_MAX then
      alpha, beta = prevScore - window, prevScore + window
    end
    local score
    while true do
      score = negamax(depth, alpha, beta, 0, true, false)
      if stopped then break end
      if score <= alpha and alpha > -INF then
        alpha = (alpha - window * 2 < -INF) and -INF or alpha - window * 2
        window = window * 3
        if window > 1000 then alpha = -INF end
      elseif score >= beta and beta < INF then
        beta = (beta + window * 2 > INF) and INF or beta + window * 2
        window = window * 3
        if window > 1000 then beta = INF end
      else
        break
      end
    end
    if rootBestMove ~= 0 then result.move = rootBestMove end
    if stopped then
      -- interrupted mid-iteration: keep the PV consistent with the move we return
      if #result.pv == 0 or result.pv[1] ~= Board.moveToString(result.move) then
        result.pv = { Board.moveToString(result.move) }
      end
      break
    end
    -- iteration completed
    prevScore = score
    result.score, result.depth = score, depth
    result.pv = pvToStrings(pvLen[0])
    local elapsed = clock() - startTime
    result.nodes, result.time = nodes, elapsed
    if o.onInfo then
      o.onInfo({ depth = depth, score = score, nodes = nodes, time = elapsed, pv = result.pv,
                 nps = elapsed > 0 and math.floor(nodes / elapsed) or nodes })
    end
    if math.abs(score) > MATE_IN_MAX then break end              -- forced mate found
    if hardLimit and elapsed > hardLimit * 0.4 then break end     -- next iteration won't finish
  end
  result.nodes = nodes
  result.time = clock() - startTime
  if result.depth == 0 then result.score = rootScore end
  -- never return an illegal/zero move
  if result.move == 0 or result.move == nil then result.move = legal[1] end
  return result
end

-- Exposed for tests: exact quiescence value and a plain (no-pruning) negamax reference.
function Search.quiesce(position)
  pos, board = position, position.board
  nodes, stopped, hardLimit = 0, false, nil
  return qsearch(-INF, INF, 0)
end

function Search.plainMinimax(position, depth, ply)
  pos, board = position, position.board
  ply = ply or 0
  local function rec(d, pl)
    if d == 0 then return qsearch(-INF, INF, pl) end
    local moves = {}
    local n = generate(pos, moves, false)
    local best, legal = -INF, 0
    for i = 1, n do
      if makeLegal(pos, moves[i]) then
        legal = legal + 1
        local s = -rec(d - 1, pl + 1)
        unmake(pos)
        if s > best then best = s end
      end
    end
    if legal == 0 then
      if Board.inCheck(pos) then return -MATE + pl end
      return 0
    end
    return best
  end
  nodes, stopped, hardLimit = 0, false, nil
  return rec(depth, ply)
end

-- Search with a fixed depth, no time limit, for tests / benchmarks; returns result
function Search.fixedDepth(position, depth)
  return Search.go(position, { maxDepth = depth })
end

return Search

end

package.preload["kernel.registry"] = function(...)
-- kernel/registry.lua
-- The structured, human-readable board you asked for, built from the fast core.
--
--   reg.currentpos[1..64]   every square (index = (rank-1)*8 + file, a1 = 1 ... h8 = 64)
--       { pos = "e2", hori = "e", Vert = 2, occupied = true|false, piece = <record>|nil }
--   reg.whitepieces / reg.blackpieces   lists of piece records
--       { type = "pawn", shortcut = "P", color = "white", pos = "e2", hori = "e", Vert = 2,
--         gamevalue = 100, Canpromote = true }
--
-- Canpromote is true for pawns (the only piece type that can promote); gamevalue is the
-- conventional material value (pawn 100 ... queen 900, king 0 = not capturable).
--
-- WHY A SEPARATE VIEW? The search makes/unmakes millions of moves.  Keeping
-- "table of squares + two piece-record registries" synchronised inside that loop would
-- mean allocating and mutating tables per move.  Instead the search core uses integers,
-- and this registry is regenerated from the core after every REAL move/undo, so the two
-- can never drift apart.  Registry.verify() cross-checks them (used by the tests).

local Board = require("kernel.board")
local T = require("kernel.tables")
local Registry = {}

local NAMES = { "pawn", "knight", "bishop", "rook", "queen", "king" }
local VALUES = { 100, 320, 330, 500, 900, 0 }

function Registry.build(pos)
  local reg = { currentpos = {}, whitepieces = {}, blackpieces = {} }
  for r = 0, 7 do
    for f = 0, 7 do
      local sq = 22 + r * 10 + f
      local name = Board.sqName(sq)
      local entry = { pos = name, hori = name:sub(1, 1), Vert = r + 1, occupied = false, piece = nil }
      local p = pos.board[sq]
      if p ~= 0 then
        local t = p & 7
        local rec = {
          type = NAMES[t], shortcut = Board.PIECE_CHAR[p],
          color = (p < 8) and "white" or "black",
          pos = name, hori = entry.hori, Vert = entry.Vert,
          gamevalue = VALUES[t], Canpromote = (t == 1),
        }
        entry.occupied = true
        entry.piece = rec
        local list = (p < 8) and reg.whitepieces or reg.blackpieces
        list[#list + 1] = rec
      end
      reg.currentpos[r * 8 + f + 1] = entry
    end
  end
  return reg
end

-- Independent consistency check between the core board and a registry.
function Registry.verify(pos, reg)
  local seen = 0
  for r = 0, 7 do
    for f = 0, 7 do
      local sq = 22 + r * 10 + f
      local entry = reg.currentpos[r * 8 + f + 1]
      local p = pos.board[sq]
      if (p ~= 0) ~= entry.occupied then return false, "occupancy mismatch at " .. entry.pos end
      if entry.pos ~= Board.sqName(sq) then return false, "square name mismatch" end
      if p ~= 0 then
        seen = seen + 1
        local rec = entry.piece
        if not rec or rec.shortcut ~= Board.PIECE_CHAR[p] then return false, "piece mismatch at " .. entry.pos end
        if rec.pos ~= entry.pos or rec.hori ~= entry.hori or rec.Vert ~= entry.Vert then
          return false, "piece coordinates mismatch at " .. entry.pos
        end
      end
    end
  end
  if seen ~= #reg.whitepieces + #reg.blackpieces then return false, "registry piece count mismatch" end
  for _, list in ipairs({ reg.whitepieces, reg.blackpieces }) do
    for _, rec in ipairs(list) do
      local sq = Board.parseSq(rec.pos)
      local entry = reg.currentpos[(rec.Vert - 1) * 8 + (rec.hori:byte() - 96)]
      if entry.piece ~= rec then return false, "registry record not on its square: " .. rec.pos end
    end
  end
  return true
end

return Registry

end

package.preload["kernel.game"] = function(...)
-- kernel/game.lua
-- Game-level rules on top of the board core: legal-move queries, move entry from
-- coordinate notation, undo, and game-end detection
-- (checkmate, stalemate, insufficient material, threefold repetition, fifty-move rule).

local Board = require("kernel.board")
local Registry = require("kernel.registry")

local Game = {}
Game.__index = Game

function Game.new(fen)
  local g = setmetatable({}, Game)
  g.pos = Board.new()
  g.lastMove = nil
  g.moveLog = {}            -- coordinate strings of the moves played, for display
  g:setFEN(fen or Board.START_FEN)
  return g
end

function Game:setFEN(fen)
  local ok, err = Board.setFEN(self.pos, fen)
  if not ok then return false, err end
  self.moveLog = {}
  self.lastMove = nil
  self.startFEN = Board.toFEN(self.pos)     -- needed by the PGN exporter
  self.registry = Registry.build(self.pos)
  return true
end

function Game:sideToMove() return self.pos.side == 1 and "white" or "black" end

function Game:legalMoves() return (Board.legalMoves(self.pos)) end

-- All legal destinations for a square name like "e2" -> { "e3", "e4" } (promotions merged)
function Game:movesFrom(sqName)
  local sq = Board.parseSq(sqName)
  if not sq then return nil, "bad square" end
  local out, seen = {}, {}
  for _, m in ipairs(self:legalMoves()) do
    if Board.moveFrom(m) == sq then
      local dest = Board.sqName(Board.moveTo(m))
      if not seen[dest] then seen[dest] = true; out[#out + 1] = dest end
    end
  end
  table.sort(out)
  return out
end

function Game:needsPromotion(fromName, toName)
  local from, to = Board.parseSq(fromName), Board.parseSq(toName)
  if not from or not to then return false end
  for _, m in ipairs(self:legalMoves()) do
    if Board.moveFrom(m) == from and Board.moveTo(m) == to and Board.movePromo(m) ~= 0 then return true end
  end
  return false
end

function Game:applyMove(m)
  Board.make(self.pos, m)
  self.lastMove = m
  self.moveLog[#self.moveLog + 1] = Board.moveToString(m)
  self.registry = Registry.build(self.pos)
end

-- Play a move given as from/to square names (+ optional promotion letter). Returns ok, err.
function Game:play(fromName, toName, promoChar)
  local from, to = Board.parseSq(fromName), Board.parseSq(toName)
  if not from or not to then return false, "unknown square" end
  local wantPromo = promoChar and Board.CHAR_PROMO[promoChar:lower()] or nil
  local pieceFound = false
  for _, m in ipairs(self:legalMoves()) do
    if Board.moveFrom(m) == from and Board.moveTo(m) == to then
      pieceFound = true
      local promo = Board.movePromo(m)
      if promo == 0 or promo == wantPromo then
        self:applyMove(m)
        return true
      end
    end
  end
  if pieceFound then return false, "promotion piece required (q, r, b or n)" end
  return false, "illegal move"
end

function Game:undo()
  if self.pos.ply == 0 then return false end
  Board.unmake(self.pos)
  self.moveLog[#self.moveLog] = nil
  -- recover last move for highlighting
  local ply = self.pos.ply
  self.lastMove = ply > 0 and self.pos.hMove[ply] or nil
  self.registry = Registry.build(self.pos)
  return true
end

--- Returns nil while the game is on, otherwise a table:
---   { over = true, result = "checkmate"|"stalemate"|"insufficient"|"threefold"|"fiftymove",
---     winner = "white"|"black"|nil, text = "..." }
function Game:status()
  local pos = self.pos
  local _, n = Board.legalMoves(pos)
  if n == 0 then
    if Board.inCheck(pos) then
      local winner = (pos.side == 1) and "black" or "white"
      return { over = true, result = "checkmate", winner = winner, text = "Checkmate - " .. winner .. " wins" }
    end
    return { over = true, result = "stalemate", text = "Stalemate - draw" }
  end
  if Board.insufficientMaterial(pos) then
    return { over = true, result = "insufficient", text = "Draw - insufficient material" }
  end
  if Board.repetitionCount(pos) >= 3 then
    return { over = true, result = "threefold", text = "Draw - threefold repetition" }
  end
  if pos.half >= 100 then
    return { over = true, result = "fiftymove", text = "Draw - fifty-move rule" }
  end
  return nil
end

function Game:inCheck() return Board.inCheck(self.pos) end
function Game:fen() return Board.toFEN(self.pos) end

return Game

end

package.preload["kernel.pgn"] = function(...)
-- kernel/pgn.lua  --  SAN generation and PGN export.
local Board = require("kernel.board")
local Pgn = {}

local LETTER = { [2] = "N", [3] = "B", [4] = "R", [5] = "Q", [6] = "K" }

--- Standard algebraic notation of move `m` in position `pos` (position is left unchanged).
function Pgn.san(pos, m)
  local from, to = m & 255, (m >> 8) & 255
  local promo, flag = (m >> 16) & 15, m >> 20
  local p = pos.board[from] & 7
  local s
  if flag & 8 ~= 0 then
    s = (to > from) and "O-O" or "O-O-O"
  else
    local dest, cap = Board.sqName(to), (flag & 1) ~= 0
    local fromName = Board.sqName(from)
    if p == 1 then
      s = cap and (fromName:sub(1, 1) .. "x" .. dest) or dest
      if promo ~= 0 then s = s .. "=" .. LETTER[promo] end
    else
      s = LETTER[p]
      local other, sameFile, sameRank = false, false, false
      for _, o in ipairs(Board.legalMoves(pos)) do
        local of = o & 255
        if of ~= from and ((o >> 8) & 255) == to and (pos.board[of] & 7) == p then
          other = true
          if of % 10 == from % 10 then sameFile = true end
          if of // 10 == from // 10 then sameRank = true end
        end
      end
      if other then
        if not sameFile then s = s .. fromName:sub(1, 1)
        elseif not sameRank then s = s .. fromName:sub(2, 2)
        else s = s .. fromName end
      end
      if cap then s = s .. "x" end
      s = s .. dest
    end
  end
  Board.make(pos, m)
  if Board.inCheck(pos) then
    local _, n = Board.legalMoves(pos)
    s = s .. (n == 0 and "#" or "+")
  end
  Board.unmake(pos)
  return s
end

--- Export a Game (kernel.game) as PGN text.
--- opts: white, black (names), event, result (override), site
function Pgn.export(game, opts)
  opts = opts or {}
  local replay = Board.new(game.startFEN)
  local sans = {}
  for i = 1, game.pos.ply do
    local m = game.pos.hMove[i]
    sans[i] = Pgn.san(replay, m)
    Board.make(replay, m)
  end
  local result = opts.result or "*"
  local st = game:status()
  if st then
    if st.result == "checkmate" then result = (st.winner == "white") and "1-0" or "0-1"
    else result = "1/2-1/2" end
  end
  local h = {
    { "Event", opts.event or "KERNEL game" }, { "Site", opts.site or "KERNEL engine" },
    { "Date", os.date("%Y.%m.%d") }, { "Round", "-" },
    { "White", opts.white or "White" }, { "Black", opts.black or "Black" },
    { "Result", result },
  }
  if game.startFEN ~= Board.START_FEN then
    h[#h + 1] = { "SetUp", "1" }; h[#h + 1] = { "FEN", game.startFEN }
  end
  local out = {}
  for _, kv in ipairs(h) do out[#out + 1] = string.format('[%s "%s"]', kv[1], tostring(kv[2])) end
  out[#out + 1] = ""
  -- movetext
  local startBlack = (game.pos.startSide == 2)
  local num = game.pos.fullBase
  local tokens = {}
  for i, san in ipairs(sans) do
    local whiteMove = ((i % 2 == 1) ~= startBlack)
    if whiteMove then tokens[#tokens + 1] = num .. "." .. san; 
    else
      if i == 1 then tokens[#tokens + 1] = num .. "..." .. san else tokens[#tokens + 1] = san end
    end
    if not whiteMove then num = num + 1 end
  end
  tokens[#tokens + 1] = result
  local line = ""
  for _, t in ipairs(tokens) do
    if #line + #t + 1 > 78 and line ~= "" then out[#out + 1] = line; line = t
    else line = (line == "") and t or (line .. " " .. t) end
  end
  out[#out + 1] = line
  return table.concat(out, "\n") .. "\n"
end

return Pgn

end

-- kernel.lua  --  KERNEL chess engine: interactive terminal front-end.
-- Run:  lua5.4 kernel.lua            (menu)
--       lua5.4 kernel.lua test       (run the test-suite; add --full for deep perft)
--       lua5.4 kernel.lua bench      (search benchmark)
--       lua5.4 kernel.lua perft N [fen]
--       lua5.4 kernel.lua help

local script = arg and arg[0] or "kernel.lua"
local dir = script:match("^(.*)[/\\]") or "."
package.path = dir .. "/?.lua;" .. package.path

local Board  = require("kernel.board")
local Eval   = require("kernel.eval")
local Search = require("kernel.search")
local Game   = require("kernel.game")
local Pgn    = require("kernel.pgn")

------------------------------------------------------------------------------
-- Command-line tools
------------------------------------------------------------------------------
local BENCH_POSITIONS = {
  { "start position",  Board.START_FEN },
  { "Kiwipete",        "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1" },
  { "open middlegame", "r1bq1rk1/pp2bppp/2n1pn2/2pp4/3P1B2/2PBPN2/PP1N1PPP/R2QK2R w KQ - 0 9" },
  { "tactical",        "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10" },
  { "rook endgame",    "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1" },
  { "queen middlegame","r2q1rk1/ppp2ppp/2n1bn2/3pp3/1b1PP3/2NB1N2/PPP2PPP/R1BQ1RK1 w - - 0 8" },
}

local function runBench(depth)
  depth = depth or 6
  print(string.format("KERNEL benchmark - fixed depth %d (TT cleared before each position)", depth))
  print(string.format("%-18s %-7s %10s %8s %9s %s", "position", "move", "nodes", "time(s)", "nps", "score"))
  local totalNodes, totalTime = 0, 0
  for _, e in ipairs(BENCH_POSITIONS) do
    Search.clear()
    local p = Board.new(e[2])
    local r = Search.go(p, { maxDepth = depth })
    totalNodes = totalNodes + r.nodes; totalTime = totalTime + r.time
    print(string.format("%-18s %-7s %10d %8.2f %9d %s", e[1], Board.moveToString(r.move), r.nodes, r.time,
          r.time > 0 and math.floor(r.nodes / r.time) or 0, Search.scoreToString(r.score)))
  end
  print(string.format("TOTAL: %d nodes in %.2fs = %d nps", totalNodes, totalTime, math.floor(totalNodes / totalTime)))
end

if arg and arg[1] == "test" then
  local tf = io.open(dir .. "/tests.lua")
  if not tf then print("The test-suite is only in the multi-file version (tests.lua)."); return end
  tf:close()
  local rest = {}
  for i = 2, #arg do rest[#rest + 1] = arg[i] end
  arg = rest; arg[0] = dir .. "/tests.lua"
  dofile(dir .. "/tests.lua")
  return
elseif arg and arg[1] == "bench" then
  runBench(tonumber(arg[2]))
  return
elseif arg and arg[1] == "perft" then
  local depth = tonumber(arg[2]) or 4
  local fen = arg[3] and table.concat(arg, " ", 3) or Board.START_FEN
  local p = Board.new(fen)
  local t = os.clock()
  local n = Board.perft(p, depth)
  local dt = os.clock() - t
  print(string.format("perft(%d) = %d   (%.2fs, %d nodes/s)", depth, n, dt, math.floor(n / math.max(dt, 1e-9))))
  return
elseif arg and (arg[1] == "help" or arg[1] == "--help" or arg[1] == "-h") then
  print("usage: lua5.4 kernel.lua [test [--full] | bench [depth] | perft N [fen] | help]")
  print("       (no argument starts the interactive menu)")
  return
end

------------------------------------------------------------------------------
-- Settings and I/O helpers
------------------------------------------------------------------------------
local cfg = {
  display = "normal",   -- "normal" or "move" (coordinates only)
  empty = "_",          -- symbol for empty squares
  depth = 6,            -- maximum search depth
  time = 5,             -- seconds per move, 0 = unlimited
  hashBits = 18,        -- transposition table = 2^hashBits entries
}

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

local function readLine(promptText)
  if promptText and promptText ~= "" then io.write(promptText); io.flush() end
  local l = io.read("l")
  if l == nil then return nil end
  return trim(l)
end

local function normal() return cfg.display == "normal" end
local function say(s) if normal() then print(s) end end

local function formatMove(m)
  local s = Board.sqName(Board.moveFrom(m)) .. " " .. Board.sqName(Board.moveTo(m))
  local promo = Board.movePromo(m)
  if promo ~= 0 then s = s .. " " .. Board.PIECE_CHAR[promo + 8] end   -- lowercase letter
  return s
end

local function boardString(game, flipped)
  local reg = game.registry
  local lines = {}
  local first, last, step = 8, 1, -1
  local ffirst, flast, fstep = 1, 8, 1
  if flipped then first, last, step = 1, 8, 1; ffirst, flast, fstep = 8, 1, -1 end
  for r = first, last, step do
    local row = { tostring(r) }
    for f = ffirst, flast, fstep do
      local e = reg.currentpos[(r - 1) * 8 + f]
      row[#row + 1] = e.occupied and e.piece.shortcut or cfg.empty
    end
    lines[#lines + 1] = table.concat(row, " ")
  end
  local fl = { " " }
  for f = ffirst, flast, fstep do fl[#fl + 1] = string.char(96 + f) end
  lines[#lines + 1] = table.concat(fl, " ")
  return table.concat(lines, "\n")
end

local function showBoard(game, flipped)
  print(boardString(game, flipped))
end

local function statusLine(game)
  local moveNo = game.pos.fullBase + (game.pos.ply + ((game.pos.startSide == 2) and 1 or 0)) // 2
  local s = string.format("Move %d - %s to move", moveNo, game:sideToMove():gsub("^%l", string.upper))
  if game:inCheck() then s = s .. "  ** CHECK **" end
  if game.lastMove then s = s .. "\nLast move: " .. formatMove(game.lastMove) end
  return s
end

local HELP = [[
Commands:
  e2 e4 | e2e4   make a move (promotion: e7 e8 q)
  o-o | o-o-o    castle king-side / queen-side
  moves [sq]     legal moves (for one square, or all)
  board          show the board
  undo           take back a move (vs KERNEL: your move + reply)
  hint           ask KERNEL for its suggestion
  eval           static evaluation (+ = White better)
  pgn [file]     print the game as PGN, or save it to a file
  fen [string]   show the FEN / set a new position
  flip           flip the board
  display normal|move   switch display mode
  depth N | time N      AI depth / seconds per move (0 = no limit)
  empty <char>   symbol for empty squares
  help | menu | quit]]

------------------------------------------------------------------------------
-- AI turn
------------------------------------------------------------------------------
local function aiTurn(game, params)
  params = params or cfg
  if normal() then print("KERNEL is thinking...") end
  local onInfo = nil
  if normal() then
    onInfo = function(i)
      local pv = {}
      for k = 1, math.min(5, #i.pv) do pv[k] = i.pv[k] end
      print(string.format("  d%-2d %7s  %8d nodes  %5.2fs  %s", i.depth, Search.scoreToString(i.score), i.nodes, i.time, table.concat(pv, " ")))
    end
  end
  local res = Search.go(game.pos, { maxDepth = params.depth, timeLimit = (params.time > 0) and params.time or nil, onInfo = onInfo })
  if not res then return false end
  game:applyMove(res.move)
  if normal() then
    print(string.format("KERNEL plays: %s   [eval %s | depth %d | %d nodes | %.2fs | %dk nps]",
      formatMove(res.move), Search.scoreToString(res.score), res.depth, res.nodes, res.time,
      res.time > 0 and math.floor(res.nodes / res.time / 1000) or 0))
  else
    print(formatMove(res.move))
  end
  return true
end

------------------------------------------------------------------------------
-- Human input
------------------------------------------------------------------------------
local function askPromotion(game, fromName, toName)
  while true do
    local a = readLine(normal() and "Promote to (q/r/b/n)? " or "promote? ")
    if a == nil then return nil end
    a = a:lower():sub(1, 1)
    if a == "q" or a == "r" or a == "b" or a == "n" then return a end
    say("Please answer q, r, b or n.")
  end
end

local function listMoves(game, sqName)
  if sqName then
    local dests, err = game:movesFrom(sqName)
    if not dests then print(err); return end
    if #dests == 0 then print(sqName .. ": no legal moves") else print(sqName .. ": " .. table.concat(dests, " ")) end
  else
    local ms = game:legalMoves()
    local t = {}
    for _, m in ipairs(ms) do t[#t + 1] = Board.moveToString(m) end
    table.sort(t)
    print(#t .. " legal moves: " .. table.concat(t, " "))
  end
end

local lastGame = nil   -- { game = Game, names = {white, black} } for "export last game"

local function exportPgn(game, names, target)
  local text = Pgn.export(game, { white = names[1], black = names[2] })
  if target == nil or target == "" or target == "-" then
    print(text)
  else
    local f, err = io.open(target, "w")
    if not f then print("Could not write file: " .. tostring(err)); return end
    f:write(text); f:close()
    print("PGN saved to " .. target)
  end
end

-- Returns "moved", "menu", "quit" or nil (command handled, still this player's turn)
local function handleHumanInput(game, ctx)
  local prompt = ""
  if normal() then prompt = (game.pos.side == 1 and "White" or "Black") .. "> " end
  local line = readLine(prompt)
  if line == nil then return "quit" end
  if line == "" then return nil end
  local low = line:lower()
  local cmd, rest = low:match("^(%S+)%s*(.*)$")
  local restRaw = line:match("^%S+%s*(.*)$") or ""    -- original case (FENs are case-sensitive)

  if cmd == "quit" or cmd == "exit" then return "quit"
  elseif cmd == "menu" then return "menu"
  elseif cmd == "help" or cmd == "?" then print(HELP)
  elseif cmd == "board" then showBoard(game, ctx.flipped); say(statusLine(game))
  elseif cmd == "pgn" then exportPgn(game, ctx.names, restRaw)
  elseif cmd == "flip" then ctx.flipped = not ctx.flipped; showBoard(game, ctx.flipped)
  elseif cmd == "moves" then listMoves(game, rest:match("^([a-h][1-8])"))
  elseif cmd == "undo" then
    if ctx.mode == "pvk" then
      local undone = 0
      while game.pos.ply > 0 do
        game:undo(); undone = undone + 1
        if ctx.players[game.pos.side] == "human" then break end
      end
      if undone == 0 then say("Nothing to undo.") else showBoard(game, ctx.flipped); say(statusLine(game)) end
    else
      if game:undo() then showBoard(game, ctx.flipped); say(statusLine(game)) else say("Nothing to undo.") end
    end
  elseif cmd == "hint" then
    local res = Search.go(game.pos, { maxDepth = cfg.depth, timeLimit = (cfg.time > 0) and cfg.time or nil })
    if res then print("hint: " .. formatMove(res.move) .. (normal() and ("   (" .. Search.scoreToString(res.score) .. ")") or "")) end
  elseif cmd == "eval" then
    local e = Eval.evaluate(game.pos)
    if game.pos.side == 2 then e = -e end
    print(string.format("static eval (White's view): %+.2f", e / 100))
  elseif cmd == "fen" then
    if restRaw ~= "" then
      local ok, err = game:setFEN(restRaw)
      if ok then ctx.fenChanged = true; showBoard(game, ctx.flipped); say(statusLine(game)) else print("bad FEN: " .. tostring(err)) end
    else print(game:fen()) end
  elseif cmd == "display" then
    if rest:sub(1, 1) == "m" then cfg.display = "move" elseif rest:sub(1, 1) == "n" then cfg.display = "normal"
    else print("usage: display normal|move") end
    if normal() then print("display: normal") end
  elseif cmd == "depth" then
    local n = tonumber(rest)
    if n and n >= 1 and n <= 30 then cfg.depth = math.floor(n); say("depth = " .. cfg.depth) else print("usage: depth 1-30") end
  elseif cmd == "time" then
    local n = tonumber(rest)
    if n and n >= 0 then cfg.time = n; say("time per move = " .. (n == 0 and "unlimited" or (n .. "s"))) else print("usage: time SECONDS (0 = unlimited)") end
  elseif cmd == "empty" then
    if #restRaw >= 1 then cfg.empty = restRaw:sub(1, 1); showBoard(game, ctx.flipped) else print("usage: empty <char>") end
  else
    -- a move?
    local compact = low:gsub("[%s%-x=]", "")
    local from, to, promo
    if compact == "oo" or compact == "00" then
      from, to = (game.pos.side == 1) and "e1" or "e8", (game.pos.side == 1) and "g1" or "g8"
    elseif compact == "ooo" or compact == "000" then
      from, to = (game.pos.side == 1) and "e1" or "e8", (game.pos.side == 1) and "c1" or "c8"
    else
      from, to, promo = compact:match("^([a-h][1-8])([a-h][1-8])([qrbn]?)$")
    end
    if not from then
      if normal() then print("Unrecognised input. Type 'help' for commands.") else print("?") end
      return nil
    end
    if promo == "" then promo = nil end
    if not promo and game:needsPromotion(from, to) then
      promo = askPromotion(game, from, to)
      if not promo then return "quit" end
    end
    local ok, err = game:play(from, to, promo)
    if ok then return "moved" end
    if normal() then
      if err:find("promotion") then print(err) else print("Illegal move. Try 'moves " .. from .. "' to see legal moves.") end
    else print("illegal") end
  end
  return nil
end

------------------------------------------------------------------------------
-- Game loop (shared by all modes)
------------------------------------------------------------------------------
-- ctx.players = { [1] = "human"|"ai", [2] = "human"|"ai" }
local function runGame(ctx)
  local game = Game.new()
  ctx.names = ctx.names or { "White", "Black" }
  lastGame = { game = game, names = ctx.names }
  ctx.flipped = ctx.flipped or false
  Search.clear()
  local plies = 0
  while true do
    local st = game:status()
    local who = ctx.players[game.pos.side]
    if normal() and (st or who == "human" or ctx.mode == "kvk") then
      print("")
      showBoard(game, ctx.flipped)
      print(statusLine(game))
    end
    if st then
      print(normal() and st.text or (st.result == "checkmate" and "checkmate" or "draw"))
      if normal() then
        local t = readLine("Save PGN? file name, '-' to print, Enter to skip: ")
        if t and t ~= "" then exportPgn(game, ctx.names, t) end
      end
      return "menu"
    end
    if who == "ai" then
      if ctx.mode == "kvk" and plies >= ctx.maxPlies then
        say("Stopped after " .. plies .. " plies.")
        if normal() then readLine("Press Enter to return to the menu...") end
        return "menu"
      end
      local params = ctx.ai and ctx.ai[game.pos.side] or cfg
      if ctx.ai and (ctx.ai[1].depth ~= ctx.ai[2].depth or ctx.ai[1].time ~= ctx.ai[2].time) then
        Search.clear()   -- different strengths must not share table entries
      end
      if not aiTurn(game, params) then return "menu" end
      plies = plies + 1
    else
      local act
      repeat act = handleHumanInput(game, ctx) until act
      if act == "menu" or act == "quit" then return act end
    end
  end
end

------------------------------------------------------------------------------
-- Menu and setup
------------------------------------------------------------------------------
local function askDisplay()
  local a = readLine("Display mode - (n)ormal or (m)ove-only [" .. cfg.display:sub(1, 1) .. "]: ")
  if a == nil then return false end
  a = a:lower():sub(1, 1)
  if a == "m" then cfg.display = "move" elseif a == "n" then cfg.display = "normal" end
  return true
end

local function askNumber(promptText, default, lo, hi)
  while true do
    local a = readLine(promptText .. " [" .. default .. "]: ")
    if a == nil then return nil end
    if a == "" then return default end
    local n = tonumber(a)
    if n and n >= lo and n <= hi then return n end
    print("Enter a number from " .. lo .. " to " .. hi .. ".")
  end
end

local function setupAI()
  local d = askNumber("Search depth (1-30)", cfg.depth, 1, 30)
  if not d then return false end
  cfg.depth = math.floor(d)
  local t = askNumber("Thinking time per move in seconds (0 = unlimited)", cfg.time, 0, 3600)
  if not t then return false end
  cfg.time = t
  return true
end

local function settingsMenu()
  while true do
    print("\n--- Settings ---")
    print("1. Display mode: " .. cfg.display)
    print("2. Empty-square symbol: '" .. cfg.empty .. "'")
    print("3. Default depth: " .. cfg.depth)
    print("4. Default time per move: " .. (cfg.time == 0 and "unlimited" or (cfg.time .. "s")))
    print("5. Hash table: 2^" .. cfg.hashBits .. " entries")
    print("6. Back")
    local c = readLine("> ")
    if c == nil or c == "6" or c == "" then return end
    if c == "1" then askDisplay()
    elseif c == "2" then
      local a = readLine("Symbol: ")
      if a and #a >= 1 then cfg.empty = a:sub(1, 1) end
    elseif c == "3" then cfg.depth = math.floor(askNumber("Depth", cfg.depth, 1, 30) or cfg.depth)
    elseif c == "4" then cfg.time = askNumber("Seconds", cfg.time, 0, 3600) or cfg.time
    elseif c == "5" then
      cfg.hashBits = math.floor(askNumber("Hash bits (14-22)", cfg.hashBits, 14, 22) or cfg.hashBits)
      Search.setHashBits(cfg.hashBits)
    end
  end
end

-- Ask depth/time for one KERNEL side; Enter keeps the defaults shown.
local function askSide(label, base)
  local d = askNumber(label .. " depth (1-30)", base.depth, 1, 30)
  if not d then return nil end
  local t = askNumber(label .. " time per move, seconds (0 = unlimited)", base.time, 0, 3600)
  if not t then return nil end
  return { depth = math.floor(d), time = t }
end

local function sideName(p) return string.format("KERNEL (depth %d, %s)", p.depth, p.time == 0 and "no limit" or (p.time .. "s")) end

-- Several KERNEL-vs-KERNEL games between settings A and B, colours alternating.
-- Every game is appended to a PGN file and a score table is printed at the end.
local function runMatch()
  print("Engine A vs Engine B (colours alternate each game)")
  local A = askSide("A", cfg); if not A then return end
  local B = askSide("B", { depth = cfg.depth, time = cfg.time }); if not B then return end
  local games = askNumber("Number of games", 4, 1, 200); if not games then return end
  local maxPlies = askNumber("Maximum plies per game", 300, 20, 1000); if not maxPlies then return end
  local file = readLine("PGN file [kernel_match.pgn]: "); if file == nil then return end
  if file == "" then file = "kernel_match.pgn" end
  local f = io.open(file, "a")
  if not f then print("Cannot write " .. file); return end
  -- openings give the games variety (KERNEL is otherwise deterministic)
  local book = { {}, { "e2e4", "e7e5" }, { "d2d4", "d7d5" }, { "e2e4", "c7c5" }, { "c2c4", "e7e5" },
                 { "g1f3", "g8f6" }, { "d2d4", "g8f6" }, { "e2e4", "e7e6" } }
  local score = { A = 0, B = 0, D = 0 }
  local aPts, bPts = 0, 0
  for g = 1, math.floor(games) do
    local aWhite = (g % 2 == 1)
    local white, black = aWhite and A or B, aWhite and B or A
    local game = Game.new()
    for _, m in ipairs(book[((g - 1) // 2) % #book + 1]) do game:play(m:sub(1, 2), m:sub(3, 4)) end
    local names = { sideName(white) .. (aWhite and " [A]" or " [B]"), sideName(black) .. (aWhite and " [B]" or " [A]") }
    print(string.format("Game %d/%d: A is %s ...", g, games, aWhite and "White" or "Black")); io.flush()
    Search.clear()
    local plies = 0
    while not game:status() and plies < maxPlies do
      local params = (game.pos.side == 1) and white or black
      if A.depth ~= B.depth or A.time ~= B.time then Search.clear() end
      local res = Search.go(game.pos, { maxDepth = params.depth, timeLimit = (params.time > 0) and params.time or nil })
      if not res then break end
      game:applyMove(res.move); plies = plies + 1
    end
    local st = game:status()
    local outcome, text = "D", "draw"
    if st and st.result == "checkmate" then
      outcome = ((st.winner == "white") == aWhite) and "A" or "B"
      text = "checkmate, " .. (outcome == "A" and "A" or "B") .. " wins"
    elseif st then text = st.text:gsub("^Draw %- ", "draw: ")
    else text = "draw: ply limit" end
    score[outcome] = score[outcome] + 1
    print(string.format("   -> %s (%d plies)", text, plies))
    f:write(Pgn.export(game, { white = names[1], black = names[2], event = "KERNEL match", result = (not st) and "1/2-1/2" or nil }), "\n")
    f:flush()
  end
  f:close()
  print(string.format("\nFinal: A (%s) %d - %d B (%s), draws %d",
        sideName(A), score.A, score.B, sideName(B), score.D))
  print(string.format("Score A: %.1f / %d.   PGNs appended to %s", score.A + score.D / 2, games, file))
end

local function mainMenu()
  Search.setHashBits(cfg.hashBits)
  print("========================================")
  print("  KERNEL chess engine  (Lua 5.4)")
  print("========================================")
  while true do
    print("\n1. Player vs Player")
    print("2. Player vs KERNEL")
    print("3. KERNEL vs KERNEL")
    print("4. Quit")
    print("5. Settings")
    print("6. KERNEL match (A vs B, many games)")
    print("7. Export last game (PGN)")
    local c = readLine("> ")
    if c == nil or c == "4" or c:lower() == "quit" or c:lower() == "q" then return end
    local result
    if c == "1" then
      if askDisplay() then result = runGame({ mode = "pvp", players = { "human", "human" }, names = { "Player 1", "Player 2" } }) end
    elseif c == "2" then
      local side
      repeat
        local a = readLine("Play as (w)hite or (b)lack [w]: ")
        if a == nil then return end
        a = a:lower():sub(1, 1)
        if a == "" or a == "w" then side = 1 elseif a == "b" then side = 2 end
      until side
      if askDisplay() and setupAI() then
        local players = { "ai", "ai" }
        players[side] = "human"
        local names = { "Player", "Player" }
        names[3 - side] = sideName(cfg)
        say("Type 'help' for commands. Enter moves like: e2 e4")
        result = runGame({ mode = "pvk", players = players, flipped = (side == 2), names = names })
      end
    elseif c == "3" then
      if askDisplay() then
        print("Settings for each side (Enter keeps the default):")
        local W = askSide("White", cfg); local Bk = W and askSide("Black", cfg)
        if W and Bk then
          local m = askNumber("Maximum plies (half-moves)", 200, 2, 1000)
          if m then
            result = runGame({ mode = "kvk", players = { "ai", "ai" }, ai = { W, Bk }, maxPlies = math.floor(m),
                               names = { sideName(W), sideName(Bk) } })
          end
        end
      end
    elseif c == "5" then settingsMenu()
    elseif c == "6" then runMatch()
    elseif c == "7" then
      if not lastGame then print("No game played yet.")
      else
        local t = readLine("File name ('-' or Enter = print): ")
        exportPgn(lastGame.game, lastGame.names, t)
      end
    else print("Please choose 1-7.") end
    if result == "quit" then return end
  end
end

mainMenu()
