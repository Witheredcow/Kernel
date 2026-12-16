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
