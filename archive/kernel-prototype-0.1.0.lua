-- KERNEL Chess Engine - Lua 5.4, dependency-free
-- Run: lua5.4 kernel.lua
-- Board: 0x88 mailbox. Squares 0..119; (sq & 0x88) ~= 0 means off-board.

local KERNEL = { VERSION = "0.1.0" }
local abs, floor, max, min = math.abs, math.floor, math.max, math.min
local clock = os.clock

local EMPTY, WP, WN, WB, WR, WQ, WK, BP, BN, BB, BR, BQ, BK = 0,1,2,3,4,5,6,-1,-2,-3,-4,-5,-6
local pieceName = {[WP]='P',[WN]='N',[WB]='B',[WR]='R',[WQ]='Q',[WK]='K',[BP]='p',[BN]='n',[BB]='b',[BR]='r',[BQ]='q',[BK]='k'}
local value = {[1]=100,[2]=320,[3]=335,[4]=500,[5]=900,[6]=0}
local knightD={-33,-31,-18,-14,14,18,31,33}
local bishopD={-17,-15,15,17}
local rookD={-16,-1,1,16}
local kingD={-17,-16,-15,-1,1,15,16,17}
local dirs = {[2]=knightD,[3]=bishopD,[4]=rookD,[5]={-17,-16,-15,-1,1,15,16,17},[6]=kingD}
local function color(p) return p>0 and 1 or (p<0 and -1 or 0) end
local function kind(p) return abs(p) end
local function valid(s) return s>=0 and s<128 and (s%16)<8 end
local function sqname(s) return string.char(97+s%16)..tostring(floor(s/16)+1) end
local function parseSq(s)
  if type(s)~='string' or #s~=2 then return nil end
  local f=s:byte(1)-97; local r=s:byte(2)-49
  if f<0 or f>7 or r<0 or r>7 then return nil end
  return r*16+f
end
local function sign(x) return x>0 and 1 or (x<0 and -1 or 0) end

local function newGame()
  local b={}
  for i=0,127 do b[i]=0 end
  local back={WR,WN,WB,WQ,WK,WB,WN,WR}
  for f=0,7 do b[f]=back[f+1]; b[16+f]=WP; b[96+f]=BP; b[112+f]=-back[f+1] end
  return {b=b,side=1,castle=15,ep=-1,half=0,full=1,history={},reps={},whitePieces={},blackPieces={},nodes=0}
end

local function syncRegistries(g)
  local w,bl={},{}
  for s=0,119 do if valid(s) then local p=g.b[s]; if p~=0 then
    local entry={currentpos=s,pos=s,hori=s%16,Vert=floor(s/16),shortcut=s,type=kind(p),piece=p,gamevalue=value[kind(p)],Canpromote=(kind(p)==1)}
    if p>0 then w[#w+1]=entry else bl[#bl+1]=entry end
  end end end
  g.whitePieces=w; g.blackPieces=bl
end

local function attacked(g,s,by)
  local b=g.b
  -- Pawns attack diagonally toward their opponent.
  local pawnFrom = by==1 and (s-15) or (s+15)
  local pawnFrom2 = by==1 and (s-17) or (s+17)
  if valid(pawnFrom) and b[pawnFrom]==by*WP then return true end
  if valid(pawnFrom2) and b[pawnFrom2]==by*WP then return true end
  for _,d in ipairs(knightD) do local q=s+d; if valid(q) and b[q]==by*WN then return true end end
  for _,d in ipairs(kingD) do local q=s+d; if valid(q) and b[q]==by*WK then return true end end
  for _,d in ipairs(bishopD) do
    local q=s+d
    while valid(q) do local p=b[q]; if p~=0 then if color(p)==by and (kind(p)==3 or kind(p)==5) then return true end; break end; q=q+d end
  end
  for _,d in ipairs(rookD) do
    local q=s+d
    while valid(q) do local p=b[q]; if p~=0 then if color(p)==by and (kind(p)==4 or kind(p)==5) then return true end; break end; q=q+d end
  end
  return false
end

local function kingSquare(g,c)
  local target=c*WK
  for s=0,119 do if valid(s) and g.b[s]==target then return s end end
  return -1
end
local function inCheck(g,c)
  local k=kingSquare(g,c); return k<0 or attacked(g,k,-c)
end

-- Move layout: {from,to,promo,flags}. flags: 1 capture, 2 ep, 4 castle, 8 double pawn.
local function addMove(list,from,to,promo,flags)
  list[#list+1]={from=from,to=to,promo=promo or 0,flags=flags or 0}
end
local function pseudoMoves(g,onlyCaptures)
  local b,side=g.b,g.side; local out={}
  for s=0,119 do if valid(s) then
    local p=b[s]
    if p~=0 and color(p)==side then
      local k=kind(p)
      if k==1 then
        local step=side==1 and 16 or -16; local start=side==1 and 1 or 6; local promoRank=side==1 and 6 or 1
        local one=s+step
        if not onlyCaptures and valid(one) and b[one]==0 then
          if floor(s/16)==promoRank then for _,pr in ipairs({5,4,3,2}) do addMove(out,s,one,pr,0) end else
            addMove(out,s,one,0,0); local two=one+step; if floor(s/16)==start and b[two]==0 then addMove(out,s,two,0,8) end
          end
        end
        for _,df in ipairs({-1,1}) do local to=s+step+df
          if valid(to) then
            if b[to]~=0 and color(b[to])==-side then
              if floor(s/16)==promoRank then for _,pr in ipairs({5,4,3,2}) do addMove(out,s,to,pr,1) end else addMove(out,s,to,0,1) end
            elseif to==g.ep then addMove(out,s,to,0,3) end
          end
        end
      elseif k==2 then
        for _,d in ipairs(knightD) do local to=s+d; if valid(to) then local q=b[to]; if q==0 then if not onlyCaptures then addMove(out,s,to) end elseif color(q)==-side then addMove(out,s,to,0,1) end end end
      else
        local ds=dirs[k]
        for _,d in ipairs(ds) do local to=s+d
          while valid(to) do local q=b[to]
            if q==0 then if not onlyCaptures then addMove(out,s,to) end
            else if color(q)==-side then addMove(out,s,to,0,1) end; break end
            if k==2 or k==6 then break end
            to=to+d
          end
        end
        if k==6 and not onlyCaptures and not inCheck(g,side) then
          if side==1 and s==4 then
            if (g.castle&1)~=0 and b[5]==0 and b[6]==0 and b[7]==WR and not attacked(g,5,-1) and not attacked(g,6,-1) then addMove(out,4,6,0,4) end
            if (g.castle&2)~=0 and b[1]==0 and b[2]==0 and b[3]==0 and b[0]==WR and not attacked(g,3,-1) and not attacked(g,2,-1) then addMove(out,4,2,0,4) end
          elseif side==-1 and s==116 then
            if (g.castle&4)~=0 and b[117]==0 and b[118]==0 and b[119]==BR and not attacked(g,117,1) and not attacked(g,118,1) then addMove(out,116,118,0,4) end
            if (g.castle&8)~=0 and b[113]==0 and b[114]==0 and b[115]==0 and b[112]==BR and not attacked(g,115,1) and not attacked(g,114,1) then addMove(out,116,114,0,4) end
          end
        end
      end
    end
  end end
  return out
end

local castleMask={}
for s=0,127 do castleMask[s]=15 end
castleMask[4]=12; castleMask[0]=14; castleMask[7]=13
castleMask[116]=3; castleMask[112]=7; castleMask[119]=11
local function makeMove(g,m)
  local b=g.b; local from,to=m.from,m.to; local p=b[from]; local captured=b[to]
  local undo={captured=captured,ep=g.ep,castle=g.castle,half=g.half,full=g.full,side=g.side,from=from,to=to,piece=p,promo=m.promo,flags=m.flags}
  if (m.flags&2)~=0 then local cs=to-(g.side==1 and 16 or -16); undo.epCaptured=b[cs]; b[cs]=0 end
  b[from]=0; b[to]=(m.promo~=0 and g.side*m.promo or p)
  if (m.flags&4)~=0 then
    if to==6 then b[7]=0;b[5]=WR elseif to==2 then b[0]=0;b[3]=WR elseif to==118 then b[119]=0;b[117]=BR elseif to==114 then b[112]=0;b[115]=BR end
  end
  g.castle=g.castle & (castleMask[from] or 15) & (castleMask[to] or 15)
  g.ep=-1; if (m.flags&8)~=0 then g.ep=(from+to)//2 end
  if kind(p)==1 or captured~=0 or (m.flags&2)~=0 then g.half=0 else g.half=g.half+1 end
  if g.side==-1 then g.full=g.full+1 end
  g.side=-g.side
  undo.keyBefore=nil
  return undo
end
local function unmakeMove(g,u)
  local b=g.b; g.side=u.side; g.castle=u.castle; g.ep=u.ep; g.half=u.half; g.full=u.full
  b[u.from]=u.piece; b[u.to]=u.captured
  if (u.flags&2)~=0 then b[u.to-(u.side==1 and 16 or -16)]=u.epCaptured end
  if (u.flags&4)~=0 then
    if u.to==6 then b[7]=WR;b[5]=0 elseif u.to==2 then b[0]=WR;b[3]=0 elseif u.to==118 then b[119]=BR;b[117]=0 elseif u.to==114 then b[112]=BR;b[115]=0 end
  end
end
local function legalMoves(g)
  local pseudo=pseudoMoves(g,false); local legal={}; local us=g.side
  for _,m in ipairs(pseudo) do local u=makeMove(g,m); local ok=not inCheck(g,us); unmakeMove(g,u); if ok then legal[#legal+1]=m end end
  return legal
end
local function moveText(m)
  return sqname(m.from).." "..sqname(m.to)..(m.promo~=0 and ("="..({[2]='n',[3]='b',[4]='r',[5]='q'})[m.promo]) or "")
end
local function parseMove(g,line)
  local a,b,p=line:match("^%s*([a-h][1-8])%s+([a-h][1-8])%s*([qQrRbBnN]?)%s*$")
  if not a then return nil end
  local from,to=parseSq(a),parseSq(b); local promo=0
  if p~='' then promo=({q=5,r=4,b=3,n=2})[p:lower()] end
  local moves=legalMoves(g)
  for _,m in ipairs(moves) do if m.from==from and m.to==to and (m.promo==promo or (m.promo==0 and promo==0)) then return m end end
  if promo==0 then for _,m in ipairs(moves) do if m.from==from and m.to==to and m.promo==5 then return m end end end
  return nil
end

local function positionKey(g)
  local t={}
  for s=0,119 do if valid(s) then t[#t+1]=string.char(g.b[s]+6) end end
  return table.concat(t)..string.char(g.side+1,g.castle+1,(g.ep<0 and 0 or (g.ep+1)))
end
local function insufficient(g)
  local minors=0; local bishops=0; local bishopColor=nil
  for s=0,119 do if valid(s) then local p=g.b[s]; local k=kind(p)
    if k==1 or k==4 or k==5 then return false end
    if k==2 then minors=minors+1 end
    if k==3 then minors=minors+1; bishops=bishops+1; local c=((s%16)+floor(s/16))%2; if bishopColor==nil then bishopColor=c elseif bishopColor~=c then bishopColor=-1 end end
  end end
  return minors<=1 or (minors==bishops and bishopColor~=-1)
end
local function drawReason(g,legal)
  if g.half>=100 then return "fifty-move rule" end
  if insufficient(g) then return "insufficient material" end
  local key=positionKey(g); if (g.reps[key] or 0)>=3 then return "threefold repetition" end
  if #legal==0 and not inCheck(g,g.side) then return "stalemate" end
  return nil
end

-- Evaluation is white-relative, then converted to side-to-move perspective.
local function evaluate(g)
  local b=g.b; local score=0; local phase=0
  local phaseVal={[2]=1,[3]=1,[4]=2,[5]=4}
  local filesW,filesB={},{}
  for f=0,7 do filesW[f]=0;filesB[f]=0 end
  local material={0,0}
  for s=0,119 do if valid(s) then local p=b[s]; if p~=0 then
    local c=color(p); local k=kind(p); local rel= c==1 and floor(s/16) or 7-floor(s/16); local file=s%16
    local v=value[k]; score=score+c*v; material[c==1 and 1 or 2]=material[c==1 and 1 or 2]+v
    if phaseVal[k] then phase=phase+phaseVal[k] end
    if k==1 then if c==1 then filesW[file]=filesW[file]+1 else filesB[file]=filesB[file]+1 end
      score=score+c*(rel*rel*2 + (3-abs(3-file))*3)
    elseif k==2 then score=score+c*((3-abs(3-file))*7+(3-abs(3-rel))*7)
    elseif k==3 then score=score+c*((3-abs(3-file))*4+(3-abs(3-rel))*4)
    elseif k==4 then score=score+c*(rel>=5 and 12 or 0)
    elseif k==5 then score=score+c*((3-abs(3-file))*2+(3-abs(3-rel))*2)
    elseif k==6 then score=score+c*(rel<2 and 8 or -((3-abs(3-file))*5+(3-abs(3-rel))*5)) end
  end end end
  for f=0,7 do
    if filesW[f]>1 then score=score-12*(filesW[f]-1) end
    if filesB[f]>1 then score=score+12*(filesB[f]-1) end
    if filesW[f]==0 and ((f>0 and filesW[f-1]>0) or (f<7 and filesW[f+1]>0)) then score=score-10 end
    if filesB[f]==0 and ((f>0 and filesB[f-1]>0) or (f<7 and filesB[f+1]>0)) then score=score+10 end
  end
  local phaseScale=min(1,phase/24)
  -- King shelter in opening; central king activity in endings.
  for _,c in ipairs({1,-1}) do local ks=kingSquare(g,c); if ks>=0 then
    local r=c==1 and floor(ks/16) or 7-floor(ks/16); local shelter=0
    for df=-1,1 do local f=ks%16+df; if f>=0 and f<8 then local ps=ks+(c==1 and 16 or -16)+df; if valid(ps) and b[ps]==c*WP then shelter=shelter+1 end end end
    score=score+c*(floor(phaseScale*(shelter*10+(r<=1 and 12 or 0)))-(1-phaseScale)*((3-abs(3-(ks%16)))*8))
  end end
  -- Bishop pair.
  local bishopsW,bishopsB=0,0
  for s=0,119 do if valid(s) then if b[s]==WB then bishopsW=bishopsW+1 elseif b[s]==BB then bishopsB=bishopsB+1 end end end
  if bishopsW>=2 then score=score+28 end; if bishopsB>=2 then score=score-28 end
  -- Small mobility term, counting safe pseudo destinations.
  local oldSide=g.side; local wm,bm=0,0
  g.side=1; wm=#pseudoMoves(g,false); g.side=-1; bm=#pseudoMoves(g,false); g.side=oldSide
  score=score+(wm-bm)*2
  return g.side*score
end

local INF, MATE=1000000,900000
local TT={}; local TT_LIMIT=150000; local TT_COUNT=0
local killers={}; local historyHeur={}
local searchNodes,stopAt,stopped=0,math.huge,false
local function checkTime()
  if clock()>=stopAt then stopped=true; return true end
  return false
end
local function orderMoves(g,moves,ttMove,ply)
  local scored={}
  for i,m in ipairs(moves) do
    local p=g.b[m.from]; local victim=g.b[m.to]; local s=0
    if ttMove and m.from==ttMove.from and m.to==ttMove.to and m.promo==ttMove.promo then s=2000000
    elseif m.promo~=0 then s=1000000+value[m.promo]
    elseif (m.flags&1)~=0 or (m.flags&2)~=0 then local vk=(m.flags&2)~=0 and 1 or kind(victim); s=500000+value[vk]*10-value[kind(p)]
    elseif killers[ply] and killers[ply][1] and killers[ply][1].from==m.from and killers[ply][1].to==m.to then s=400000
    elseif killers[ply] and killers[ply][2] and killers[ply][2].from==m.from and killers[ply][2].to==m.to then s=390000
    else s=historyHeur[p*256+m.to] or 0 end
    scored[i]={m=m,s=s}
  end
  table.sort(scored,function(a,b) return a.s>b.s end)
  for i,v in ipairs(scored) do moves[i]=v.m end
  return moves
end
local function quiescence(g,alpha,beta,ply)
  searchNodes=searchNodes+1
  if searchNodes%1024==0 and checkTime() then return 0 end
  local check=inCheck(g,g.side)
  local stand=check and -INF or evaluate(g)
  if not check then if stand>=beta then return beta end; if stand>alpha then alpha=stand end end
  local moves=check and legalMoves(g) or pseudoMoves(g,true)
  if check and #moves==0 then return -MATE+ply end
  orderMoves(g,moves,nil,ply)
  for _,m in ipairs(moves) do
    local u=makeMove(g,m); local legal=not inCheck(g,u.side); local score=nil
    if legal then score=-quiescence(g,-beta,-alpha,ply+1) end
    unmakeMove(g,u)
    if stopped then return 0 end
    if score and score>=beta then return beta end
    if score and score>alpha then alpha=score end
  end
  return alpha
end
local function negamax(g,depth,alpha,beta,ply)
  searchNodes=searchNodes+1
  if searchNodes%1024==0 and checkTime() then return 0 end
  local check=inCheck(g,g.side)
  if depth<=0 then return quiescence(g,alpha,beta,ply) end
  if g.half>=100 or insufficient(g) then return 0 end
  local key=positionKey(g); local entry=TT[key]; local originalAlpha=alpha; local ttMove=nil
  if entry then
    ttMove=entry.move
    if entry.depth>=depth and ply>0 then
      if entry.flag==0 then return entry.score end
      if entry.flag==1 and entry.score<=alpha then return alpha end
      if entry.flag==2 and entry.score>=beta then return beta end
    end
  end
  local moves=legalMoves(g)
  if #moves==0 then return check and (-MATE+ply) or 0 end
  orderMoves(g,moves,ttMove,ply)
  local best=-INF; local bestMove=nil
  for _,m in ipairs(moves) do
    local u=makeMove(g,m)
    local score=-negamax(g,depth-1,-beta,-alpha,ply+1)
    unmakeMove(g,u)
    if stopped then return 0 end
    if score>best then best=score;bestMove=m end
    if score>alpha then alpha=score end
    if alpha>=beta then
      if (m.flags&1)==0 then
        killers[ply]=killers[ply] or {}; killers[ply][2]=killers[ply][1]; killers[ply][1]=m
        local p=g.b[m.from]; local idx=p*256+m.to; historyHeur[idx]=(historyHeur[idx] or 0)+depth*depth
      end
      break
    end
  end
  local flag=best<=originalAlpha and 1 or (best>=beta and 2 or 0)
  if not entry or depth>=entry.depth or entry.age~=g.searchAge then
    if not entry then TT_COUNT=TT_COUNT+1 end
    if TT_COUNT>TT_LIMIT then TT={}; TT_COUNT=0 end
    TT[key]={depth=depth,score=best,flag=flag,move=bestMove,age=g.searchAge}
  end
  return best
end
local function search(g,maxDepth,seconds)
  local moves=legalMoves(g); if #moves==0 then return nil,nil,0,0 end
  local best=moves[1]; local bestScore=0; local completed=0
  searchNodes=0; stopped=false; stopAt=clock()+seconds; g.searchAge=(g.searchAge or 0)+1
  for depth=1,maxDepth do
    local a,b=-INF,INF; local bestThis=nil
    local key=positionKey(g); local tt=TT[key]
    orderMoves(g,moves,tt and tt.move,nil)
    for _,m in ipairs(moves) do
      local u=makeMove(g,m); local v=-negamax(g,depth-1,-b,-a,1); unmakeMove(g,u)
      if stopped then break end
      if v>a then a=v;bestThis=m end
      if a>=b then break end
      if checkTime() then break end
    end
    if stopped then break end
    bestScore=a; if bestThis then best=bestThis end
    completed=depth
    if abs(bestScore)>=MATE-100 then break end
  end
  return best,bestScore,searchNodes,completed
end

local function boardString(g,flipped)
  local out={}
  for rr=0,7 do local r=flipped and rr or 7-rr; local row={}
    row[#row+1]=tostring(r+1).." "
    for ff=0,7 do local f=flipped and 7-ff or ff; local p=g.b[r*16+f]; row[#row+1]=p==0 and "_" or pieceName[p]; row[#row+1]=" " end
    out[#out+1]=table.concat(row)
  end
  out[#out+1]="  a b c d e f g h"
  out[#out+1]="Turn: "..(g.side==1 and "White" or "Black")
  return table.concat(out,"\n")
end
local function recordPosition(g)
  local k=positionKey(g); g.reps[k]=(g.reps[k] or 0)+1
end

local function loadFEN(fen)
  local placement,turn,cast,ep,half,full=fen:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%d+)%s+(%d+)$")
  assert(placement and turn and cast and ep and half and full,"Invalid FEN")
  local g=newGame(); for s=0,119 do if valid(s) then g.b[s]=0 end end
  local ranks={}; for r in placement:gmatch("[^/]+") do ranks[#ranks+1]=r end; assert(#ranks==8,"Invalid FEN ranks")
  for ri=1,8 do local file=0; local rank=8-ri
    for ch in ranks[ri]:gmatch(".") do
      local n=tonumber(ch)
      if n then file=file+n else
        local map={P=WP,N=WN,B=WB,R=WR,Q=WQ,K=WK,p=BP,n=BN,b=BB,r=BR,q=BQ,k=BK}
        assert(map[ch] and file<8,"Invalid FEN piece"); g.b[rank*16+file]=map[ch]; file=file+1
      end
    end
    assert(file==8,"Invalid FEN rank width")
  end
  g.side=turn=="w" and 1 or -1; g.castle=0
  if cast:find("K",1,true) then g.castle=g.castle|1 end
  if cast:find("Q",1,true) then g.castle=g.castle|2 end
  if cast:find("k",1,true) then g.castle=g.castle|4 end
  if cast:find("q",1,true) then g.castle=g.castle|8 end
  g.ep=ep=="-" and -1 or assert(parseSq(ep),"Invalid FEN en-passant square")
  g.half=tonumber(half); g.full=tonumber(full); g.reps={}; recordPosition(g); return g
end
local function unrecordPosition(g)
  local k=positionKey(g); if g.reps[k] then g.reps[k]=g.reps[k]-1; if g.reps[k]<=0 then g.reps[k]=nil end end
end
local function printHelp()
  print("Moves: e2 e4 | promotion: e7 e8 q | moves e2 | board | undo | help | menu | quit")
  print("Other: mode normal | mode move | depth N | time SECONDS | fen (display only)")
end
local function gameLoop(mode,playerColor,depth,seconds,moveOnly)
  local g=newGame(); syncRegistries(g); recordPosition(g); local undos={}; local running=true
  while running do
    if not moveOnly then print("\n"..boardString(g,false)) end
    local legal=legalMoves(g); local reason=drawReason(g,legal)
    if #legal==0 then
      if inCheck(g,g.side) then print((g.side==1 and "White" or "Black").." is checkmated. "..(g.side==1 and "Black" or "White").." wins.") else print("Stalemate.") end
      break
    elseif reason then print("Draw: "..reason); break end
    local human=(mode==1) or (g.side==playerColor)
    if not human then
      if not moveOnly then io.write("KERNEL thinking... ") end
      local m,sc,n,d=search(g,depth,seconds)
      if not m then print("No legal move."); break end
      if not moveOnly then print("depth "..d..", nodes "..n..", score "..string.format("%.2f",sc/100).." | ") end
      print(moveText(m))
      local u=makeMove(g,m); undos[#undos+1]=u; recordPosition(g); syncRegistries(g)
    else
      if not moveOnly then io.write("> ") end; local line=io.read()
      if not line then break end
      line=line:lower():gsub("%s+$","")
      if line=="quit" then return "quit" elseif line=="menu" then return "menu"
      elseif line=="help" then printHelp()
      elseif line=="board" then print(boardString(g,false))
      elseif line=="undo" then
        if #undos>0 then unrecordPosition(g); local u=table.remove(undos); unmakeMove(g,u); if mode==2 and #undos>0 then unrecordPosition(g); u=table.remove(undos); unmakeMove(g,u) end; syncRegistries(g) else print("Nothing to undo.") end
      elseif line:match("^moves%s+") then
        local s=parseSq(line:match("^moves%s+(%S+)")); if not s then print("Invalid square.") else local found={}; for _,m in ipairs(legal) do if m.from==s then found[#found+1]=sqname(m.to)..(m.promo~=0 and "="..pieceName[m.promo] or "") end end; print(#found>0 and table.concat(found,"  ") or "No legal moves.") end
      elseif line=="mode move" then moveOnly=true
      elseif line=="mode normal" then moveOnly=false
      elseif line:match("^depth%s+") then local n=tonumber(line:match("%d+")); if n and n>=1 and n<=20 then depth=n else print("Depth must be 1..20.") end
      elseif line:match("^time%s+") then local n=tonumber(line:match("[%d%.]+")); if n and n>=0.1 and n<=3600 then seconds=n else print("Time must be 0.1..3600 seconds.") end
      else
        local m=parseMove(g,line)
        if not m then print("Illegal or unrecognized move. Type help.") else
          local u=makeMove(g,m); undos[#undos+1]=u; recordPosition(g); syncRegistries(g)
        end
      end
    end
  end
  return "menu"
end

local function main()
  print("KERNEL Chess Engine "..KERNEL.VERSION.." | Lua 5.4")
  while true do
    print("\n1. Player vs Player\n2. Player vs KERNEL\n3. KERNEL vs KERNEL\n4. Quit")
    io.write("Select: "); local choice=io.read(); if not choice or choice=="4" then break end
    local mode=tonumber(choice); if mode<1 or mode>3 then print("Invalid selection.")
    else
      local playerColor=1; local depth=4; local seconds=5; local moveOnly=false
      if mode==2 then io.write("Play as White or Black? [w/b]: "); playerColor=(io.read() or "w"):lower():sub(1,1)=="b" and -1 or 1 end
      if mode~=1 then io.write("Search depth [4]: "); depth=tonumber(io.read()) or 4; depth=max(1,min(20,depth)); io.write("Thinking time in seconds [5]: "); seconds=tonumber(io.read()) or 5; seconds=max(0.1,min(3600,seconds)) end
      io.write("Display normal or move-only? [n/m]: "); moveOnly=(io.read() or "n"):lower():sub(1,1)=="m"
      local result
      if mode==3 then
        -- Engine-vs-engine is run through the same game loop with no human side.
        local g=newGame(); recordPosition(g); local ply=0
        while ply<300 do local legal=legalMoves(g); if #legal==0 then print(boardString(g,false)); print(inCheck(g,g.side) and "Checkmate." or "Stalemate."); break end
          local m,sc,n,d=search(g,depth,seconds); if not m then break end
          print((g.side==1 and "White: " or "Black: ")..moveText(m).." [d"..d..", "..n.." nodes]")
          makeMove(g,m); recordPosition(g); ply=ply+1
          local reason=drawReason(g,legalMoves(g)); if reason then print("Draw: "..reason); break end
        end
      else result=gameLoop(mode,playerColor,depth,seconds,moveOnly) end
      if result=="quit" then break end
    end
  end
end

-- Self-tests: perft is also callable with `lua5.4 kernel.lua --test`.
local function perft(g,d)
  if d==0 then return 1 end
  local n=0; local moves=legalMoves(g)
  for _,m in ipairs(moves) do local u=makeMove(g,m); n=n+perft(g,d-1); unmakeMove(g,u) end
  return n
end
local function runTests()
  local g=newGame()
  local expected={20,400,8902,197281}
  for d=1,4 do local got=perft(g,d); print("Start position perft "..d..": "..got..(got==expected[d] and " PASS" or " FAIL (expected "..expected[d]..")")); if got~=expected[d] then return false end end
  assert(not inCheck(g,1) and not inCheck(g,-1))
  local m=parseMove(g,"e2 e4"); assert(m and (m.flags&8)~=0); makeMove(g,m); assert(g.ep==36 and g.side==-1)
  print("Basic move, turn, en-passant target, and king-safety checks: PASS")
  local c=loadFEN("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
  local castle=false; for _,x in ipairs(legalMoves(c)) do if (x.flags&4)~=0 then castle=true end end
  assert(castle,"Castling generation failed")
  local ep=loadFEN("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1")
  local epMove=parseMove(ep,"e5 d6"); assert(epMove and (epMove.flags&2)~=0,"En-passant generation failed")
  local promo=loadFEN("4k3/P7/8/8/8/8/8/4K3 w - - 0 1")
  local promotions=0; for _,x in ipairs(legalMoves(promo)) do if x.from==parseSq("a7") and x.to==parseSq("a8") then promotions=promotions+1 end end
  assert(promotions==4,"Promotion generation failed")
  local mate=loadFEN("7k/6Q1/5K2/8/8/8/8/8 b - - 0 1")
  assert(inCheck(mate,-1) and #legalMoves(mate)==0,"Checkmate detection failed")
  local stale=loadFEN("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")
  assert(not inCheck(stale,-1) and #legalMoves(stale)==0,"Stalemate detection failed")
  print("Castling, en passant, four promotions, checkmate, and stalemate: PASS")
  return true
end

if arg and arg[1]=="--test" then local ok=runTests(); if not ok then os.exit(1) end
elseif arg and arg[1]=="--bench" then
  local g=newGame(); local t=clock(); local m,sc,n,d=search(g,5,3.0)
  print("Start-position search: "..(m and moveText(m) or "none")..", depth="..d..", nodes="..n..", score="..sc..", elapsed="..string.format("%.3f",clock()-t).."s")
else main() end
