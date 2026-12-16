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
