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
