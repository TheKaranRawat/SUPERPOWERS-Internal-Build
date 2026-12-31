-- Dynamic Weather: visual only. Weather is a pure function of (map, turn).
-- Art technique and clouds.gr2 adapted from Tekamthi's Maritime Weather+.

include("FLuaVector")

---------------- settings (must match for all players) ----------------
local PLOTS_PER_SYSTEM = 200  -- higher = fewer cloud groups (try 250 to 600)
local MIN_LIFETIME = 12        -- shortest life of a cloud group, in turns
local MAX_LIFETIME = 18       -- longest life (not below MIN_LIFETIME)
local TURNS_PER_MOVE = 3      -- turns a group stays put before moving (1 or more)
local LAND_PERCENT = 50       -- share of groups that start over land (0 to 100)
local DRAW_ON_ALL_TILES = true -- test: also cities, improvements, resources, mountains
local MIN_SIZE = 4            -- smallest group, in tiles (1 or more)
local MAX_SIZE = 9           -- largest group, in tiles (not below MIN_SIZE)
local FADE_TURNS = 3          -- turns to grow at birth and shrink at the end (0 = off)
local START_SIZE = 2          -- tiles on the first and last turn (1 or more)
local GLIDE_SECONDS = 4       -- seconds a move takes on screen (0 = instant)
------------------------------------------------------------------------

-- engine art IDs: a wrong number may show the wrong graphic or crash
local CLOUD_ART, BIG_ART = 60, 61

-- bad settings are corrected instead of breaking the script
local function whole(v, default, low)
  return math.max(low, math.floor(tonumber(v) or default))
end
PLOTS_PER_SYSTEM = whole(PLOTS_PER_SYSTEM, 350, 50)
MIN_LIFETIME = whole(MIN_LIFETIME, 5, 1)
MAX_LIFETIME = whole(MAX_LIFETIME, 15, MIN_LIFETIME)
GLIDE_SECONDS = math.max(0, math.min(30, tonumber(GLIDE_SECONDS) or 4))
FADE_TURNS = whole(FADE_TURNS, 3, 0)
START_SIZE = whole(START_SIZE, 2, 1)
TURNS_PER_MOVE = whole(TURNS_PER_MOVE, 3, 1)
MIN_SIZE = math.min(40, whole(MIN_SIZE, 6, 1))
MAX_SIZE = math.min(40, whole(MAX_SIZE, 10, MIN_SIZE))

local W, H = Map.GetGridSize()
local systems = math.max(3, math.floor(W * H / PLOTS_PER_SYSTEM))

local function mix(...)
  local h = 17
  for _, v in ipairs({...}) do
    h = ((h + v + 1) * 48271) % 2147483647
    h = (h * 69621) % 2147483647
  end
  return h
end

local seed = mix(W, H)
for i = 0, Map.GetNumPlots() - 1, 7 do
  seed = mix(seed, Map.GetPlotByIndex(i):GetPlotType())
end

-- axial hex neighbours
local STEPS = { {1,0}, {-1,0}, {0,1}, {-1,1}, {0,-1}, {1,-1} }

-- grow a solid blob of hexes, as offsets from its centre: each new hex is
-- one that touches the blob well, so there are no thin arms or holes
local function Shape(s, gen)
  local size = MIN_SIZE + mix(seed, s, gen, 5) % (MAX_SIZE - MIN_SIZE + 1)
  local cells, used = {}, {}
  local function add(q, r)
    cells[#cells + 1] = { q, r }
    used[q * 1000 + r] = true
  end
  add(0, 0)
  while #cells < size do
    local open, seen, best = {}, {}, 0
    for _, c in ipairs(cells) do
      for _, d in ipairs(STEPS) do
        local q, r = c[1] + d[1], c[2] + d[2]
        local key = q * 1000 + r
        if not used[key] and not seen[key] then
          seen[key] = true
          local n = 0
          for _, e in ipairs(STEPS) do
            if used[(q + e[1]) * 1000 + r + e[2]] then n = n + 1 end
          end
          open[#open + 1] = { q, r, n }
          best = math.max(best, n)
        end
      end
    end
    -- fill near-enclosed gaps first, otherwise any hex touching two or more
    local need = best >= 4 and best or math.min(2, best)
    local pick = {}
    for _, c in ipairs(open) do
      if c[3] >= need then pick[#pick + 1] = c end
    end
    local c = pick[mix(seed, s, gen, 100 + #cells) % #pick + 1]
    add(c[1], c[2])
  end
  return cells
end

-- the most central of the first n hexes gets the big cloud
local function Middle(cells, n)
  local mq, mr = 0, 0
  for i = 1, n do mq, mr = mq + cells[i][1] / n, mr + cells[i][2] / n end
  local mid, near = 1, math.huge
  for i = 1, n do
    local dq, dr = cells[i][1] - mq, cells[i][2] - mr
    local dist = dq * dq + dr * dr + dq * dr
    if dist < near then mid, near = i, dist end
  end
  return mid
end

-- tiles showing at this age. Hexes are kept in the order they grew, so the
-- first n are always one connected mass
local function VisibleSize(full, age, life)
  local fade = math.min(FADE_TURNS, math.floor(life / 2))
  local phase = math.min(age + 1, life - age)
  if phase > fade then return full end
  local start = math.min(START_SIZE, full)
  return start + math.floor((full - start) * (phase - 1) / fade)
end

-- a group's shape never changes, so build it once
local shapes = {}
local function CachedShape(s, gen)
  local c = shapes[s]
  if not c or c.gen ~= gen then
    c = { gen = gen, cells = Shape(s, gen) }
    shapes[s] = c
  end
  return c.cells
end

-- returns { [plotIndex] = kind } for any turn, ignoring fog
local function Forecast(turn)
  local out = {}
  for s = 1, systems do
    local life = MIN_LIFETIME + mix(seed, s, 7) % (MAX_LIFETIME - MIN_LIFETIME + 1)
    local t = turn + mix(seed, s) % life
    local gen, age = math.floor(t / life), t % life
    local x = mix(seed, s, gen, 1) % W
    local y = mix(seed, s, gen, 2) % H
    local kind = 1
    -- some groups look for a land tile to start on (same result everywhere)
    if mix(seed, s, gen, 8) % 100 < LAND_PERCENT then
      for try = 1, 30 do
        if not Map.GetPlot(x, y):IsWater() then break end
        x = mix(seed, s, gen, 20, try) % W
        y = mix(seed, s, gen, 60, try) % H
      end
    end
    -- wind bands: tropics and poles blow west, mid-latitudes east
    local lat = math.abs(y - (H - 1) / 2) / (H / 2)
    local moves = math.floor(age / TURNS_PER_MOVE)
    x = x + ((lat > 0.33 and lat < 0.66) and moves or -moves)
    -- each group keeps one slant for its whole life, so its path is smooth
    local slant = (mix(seed, s, gen, 4) % 5 - 2) / 4
    y = y + math.floor(slant * moves + 0.5)
    y = math.max(3, math.min(H - 4, y))
    local q = x - math.floor(y / 2)
    local cells = CachedShape(s, gen)
    local count = VisibleSize(#cells, age, life)
    -- very small wisps have no big centre cloud
    local mid = count >= 4 and Middle(cells, count)
    for n = 1, count do
      local c = cells[n]
      local r = y + c[2]
      local col = q + c[1] + math.floor(r / 2)
      if Map.IsWrapX() then col = col % W end
      if col >= 0 and col < W and r >= 0 and r < H then
        local i = Map.GetPlot(col, r):GetPlotIndex()
        -- where groups overlap, the stronger weather wins
        out[i] = math.max(out[i] or 0, n == mid and 2 or kind)
      end
    end
  end
  return out
end

-- computed once per turn and shared; callers must not change the table
local cacheTurn, cache = nil, nil
local function Weather()
  local turn = Game.GetGameTurn()
  if turn ~= cacheTurn then
    cache = Forecast(turn)
    cacheTurn = turn
  end
  return cache
end

-- an error is logged instead of stopping the game's event
local function Safe(name, f)
  return function(...)
    local ok, err = pcall(f, ...)
    if not ok then print("DW: " .. name .. " failed: " .. tostring(err)) end
  end
end

-- drawing: same tiles on every computer (fog is ignored)
local artID, drawn, ready = { CLOUD_ART, BIG_ART }, {}, false

local function CanDraw(p)
  if DRAW_ON_ALL_TILES then return true end
  return p:GetImprovementType() == -1 and p:GetResourceType() == -1
     and not p:IsCity() and not p:IsMountain()
end

local function Hex(p)
  return ToHexFromGrid({ x = p:GetX(), y = p:GetY() })
end

-- ground shadow: needs the "DWShadow" style in Highlights.xml and
-- dw_shadow.dds, which sets how dark it is
local SHADOW_STYLE, SHADOW_COLOR = "DWShadow", Vector4(0, 0, 0, 1)

local function Shade(h)
  Events.SerialEventHexHighlight(h, true, SHADOW_COLOR, SHADOW_STYLE)
end

-- clears every shadow, then shades what is on screen now
local function Reshade()
  Events.ClearHexHighlightStyle(SHADOW_STYLE)
  for i in pairs(drawn) do Shade(Hex(Map.GetPlotByIndex(i))) end
end

local function Remove(i)
  local p = Map.GetPlotByIndex(i)
  -- never remove the graphic of a real improvement built since
  if DRAW_ON_ALL_TILES or p:GetImprovementType() == -1 then
    local h = Hex(p)
    Events.SerialEventImprovementDestroyed(h.x, h.y)
  end
  drawn[i] = nil
end

local function Add(i, kind)
  local h = Hex(Map.GetPlotByIndex(i))
  Events.SerialEventImprovementCreated(h.x, h.y, 1, 1, 63, artID[kind], -1, -1, 0, nil)
  drawn[i] = kind
  Shade(h)
end

-- changes waiting to be shown, spread over GLIDE_SECONDS (display only)
local queue, nextStep, clock = {}, 1, 0

local function Step(step)
  if drawn[step.i] then Remove(step.i) end
  if step.kind then Add(step.i, step.kind) end
end

local OnUpdate = Safe("Glide", function(dt)
  clock = clock + math.min(dt, 0.1) -- a stall must not show everything at once
  while queue[nextStep] and queue[nextStep].at <= clock do
    local step = queue[nextStep]
    nextStep = nextStep + 1
    Step(step)
  end
  if not queue[nextStep] then
    ContextPtr:ClearUpdate()
    Reshade() -- drops the shadows of tiles the clouds have left
  end
end)

-- spread a list of tiles evenly between two moments
local function Schedule(list, from, to)
  table.sort(list, function(a, b) return a.i < b.i end)
  for n, step in ipairs(list) do
    step.at = GLIDE_SECONDS * (from + (to - from) * (n - 1) / #list)
    queue[#queue + 1] = step
  end
end

local function Refresh(instant)
  if not ready then return end
  local want = {}
  for i, kind in pairs(Weather()) do
    if artID[kind] and CanDraw(Map.GetPlotByIndex(i)) then want[i] = kind end
  end
  -- anything still queued is replaced by the difference from what is on screen
  local adds, removes = {}, {}
  for i, kind in pairs(want) do
    if drawn[i] ~= kind then adds[#adds + 1] = { i = i, kind = kind } end
  end
  for i in pairs(drawn) do
    if not want[i] then removes[#removes + 1] = { i = i } end
  end
  queue, nextStep, clock = {}, 1, 0
  ContextPtr:ClearUpdate()
  Schedule(adds, 0, 0.7)      -- new puffs lead
  Schedule(removes, 0.35, 1)  -- old ones trail behind
  table.sort(queue, function(a, b)
    if a.at ~= b.at then return a.at < b.at end
    return a.i < b.i
  end)
  if instant == true or GLIDE_SECONDS == 0 then
    for _, step in ipairs(queue) do Step(step) end
    queue = {}
  elseif queue[1] then
    ContextPtr:SetUpdate(OnUpdate)
  else
    Reshade()
  end
end

local SafeRefresh = Safe("Refresh", Refresh)

Events.LoadScreenClose.Add(function()
  ready = true
  ContextPtr:SetHide(false) -- a hidden context gets no update calls
  SafeRefresh(true)
end)
Events.ActivePlayerTurnStart.Add(SafeRefresh)
Events.GameplaySetActivePlayer.Add(SafeRefresh)
-- other screens can wipe highlights, so redraw on the next frame
local RequestReshade = Safe("Reshade", function()
  if ready then ContextPtr:SetUpdate(OnUpdate) end
end)
Events.ClearHexHighlights.Add(RequestReshade)
Events.SerialEventExitCityScreen.Add(RequestReshade)

---------------- unit penalties (changes game state) ----------------
-- GameEvents run on every computer as part of the game itself. Never
-- apply these from the Events.* drawing callbacks above.
local DW_PENALTY = GameInfoTypes["PROMOTION_DW_CLOUD"]
local DW_RANGE = GameInfoTypes["PROMOTION_DW_RANGE"]
local function InCloud(p)
  return Weather()[p:GetPlotIndex()] ~= nil and CanDraw(p)
end

local function Set(unit, promotion, on)
  if unit:IsHasPromotion(promotion) ~= on then
    unit:SetHasPromotion(promotion, on)
  end
end

local function UpdateUnit(unit)
  local p = unit and unit:GetPlot()
  if not p then return end
  local on = unit:GetDomainType() ~= DomainTypes.DOMAIN_AIR and InCloud(p)
  Set(unit, DW_PENALTY, on)
  -- base range, so range-1 units can still attack
  local info = GameInfo.Units[unit:GetUnitType()]
  Set(unit, DW_RANGE, on and info ~= nil and (info.Range or 0) >= 2)
end

local function UpdatePlayer(player)
  if player and player:IsAlive() then
    for unit in player:Units() do UpdateUnit(unit) end
  end
end

-- decided from game data only, so a rejoining player does the same work
local function FirstAlivePlayer()
  for i = 0, GameDefines.MAX_CIV_PLAYERS do
    if Players[i] and Players[i]:IsAlive() then return i end
  end
end

if DW_PENALTY and DW_RANGE then
  -- the clouds move for everyone when the turn changes, so the first player
  -- updates all units; later players only refresh their own
  GameEvents.PlayerDoTurn.Add(Safe("PlayerDoTurn", function(iPlayer)
    if iPlayer == FirstAlivePlayer() then
      for i = 0, GameDefines.MAX_CIV_PLAYERS do UpdatePlayer(Players[i]) end
    else
      UpdatePlayer(Players[iPlayer])
    end
  end))

  GameEvents.UnitSetXY.Add(Safe("UnitSetXY", function(iPlayer, iUnit)
    local player = Players[iPlayer]
    if player then UpdateUnit(player:GetUnitByID(iUnit)) end
  end))
else
  print("DW: cloud promotions not found, unit penalties are off")
end

-- lets other screens (WorldView) ask whether a plot is under a cloud
LuaEvents.DynamicWeatherQuery.Add(Safe("Query", function(plotIndex, answer)
  local p = Map.GetPlotByIndex(plotIndex)
  answer.clouded = p ~= nil and InCloud(p)
end))