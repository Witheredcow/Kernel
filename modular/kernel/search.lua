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
