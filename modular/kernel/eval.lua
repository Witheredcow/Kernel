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
