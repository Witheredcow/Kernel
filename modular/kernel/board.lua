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
