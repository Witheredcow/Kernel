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
