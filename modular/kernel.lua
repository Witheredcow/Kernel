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
