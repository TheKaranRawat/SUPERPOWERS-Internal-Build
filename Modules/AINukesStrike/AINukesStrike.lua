--==========================================================
-- AI Nuclear Retaliation (with fading top-of-screen banner)
--                 + Tactical strikes on massed armies/fleets
--                 (patched version)
--
-- PART 1 - RETALIATION
-- When an AI loses a city to a human (or another AI), it
-- announces a strike, then tries to nuke the captor's cities
-- on the following turn. Banners are drawn by the matching
-- .xml file (same name, same folder).
--
-- Targeting:
--  * Cities the AI has lost (this war or any earlier one), cities it
--    originally founded, and cities whose previous owner was the AI are
--    NEVER nuked, and neither is any target whose blast area touches one.
--  * Targets whose blast area holds non-hostile units/cities (own, allied,
--    neutral) are skipped.
--  * Among the remaining cities, the AI prefers the ones with the most
--    enemy units within UNIT_SEARCH_RADIUS tiles.
--
-- PART 2 - TACTICAL STRIKES
-- An AI that has EVER lost a city to a player remembers that player as a
-- "grudge". While at war with a grudge player, every
-- TACTICAL_SCAN_INTERVAL turns it scans that player's visible key units
-- for a massed group. If all conditions pass, the targeted player gets a
-- WARNING this turn, and the nuke is dropped at the start of the AI's NEXT
-- turn provided the group is still (about) there and conditions still hold.
--
-- Notifications are plain engine ALERT MESSAGES (Events.GameplayAlertMessage).
-- There is no banner any more, so the matching .xml file is NOT needed.
-- Add this file to your mod as InGameUIAddin content, ONCE.
--
-- CHANGES IN THIS VERSION
--  * Banner popups removed; every notification is a one-line alert message.
--  * One city lost = one nuke. Stale/accumulated counters can no longer
--    inflate a strike; a new capture adds exactly one nuke to a plan.
--  * A nuke used by a city strike can never be reused by a tactical strike
--    on the same turn, and a tactical strike never runs on a turn the city
--    strike ran.
--  * Lost cities are remembered per AI and are protected from blast damage.
--  * Blast radius is read from the engine (GameDefines.NUKE_BLAST_RADIUS)
--    and used for all safety checks.
--  * Retaliation now has the same friendly-fire checks as tactical strikes.
--  * Strike state is updated after every launch and the turn logic is
--    wrapped in pcall, so an error can't cause half-applied state/re-launch.
--  * Save strings are sanitized; stale counters in old saves are discarded.
--  * Tactical re-check evaluates the WARNED spot instead of the global best.
--  * Hidden (invisible) units are not targeted or counted.
--  * Tactical scan: war check before nuke list; plot-bucketed grouping.
--  * DEBUG_LOG prints one line per launch so you can see which part of the
--    script fired a nuke (a nuke with NO log line came from the engine AI).
--==========================================================
print("AINuke> loading script (tracing build)")

------------------------- CONFIG -------------------------
local MAX_NUKES_PER_STRIKE = 4    -- 1 city lost = 1 nuke ... 4+ cities = 4 nukes
local RETRY_DELAY          = 5    -- turns to wait after an abandoned strike
local MAX_RETRIES          = 10   -- stop retrying after this many
local MAX_PREP_ATTEMPTS    = 3    -- max rebase turns before giving up for now
local REBASE_RANGE_MULT    = 2    -- air rebase range = unit range * this
local AI_VS_AI             = true -- AI also retaliates against AI captors
local AI_ALERT_ONLY_IF_MET = true -- AI-vs-AI banners only for players who have met either civ
local UNIT_SEARCH_RADIUS   = 2    -- tiles around a target city scanned for enemy units
local SPARE_ORIGINAL_CITIES = true -- never nuke cities the striking AI originally founded, even if lost long ago
local DEBUG_LOG            = true -- print one line per launch / skipped strike to the Lua log
local DEBUG_TRACE          = true -- breadcrumb trace: a line BEFORE every risky engine/UI call. The LAST "AINuke>" line in Lua.log before a crash shows where it died
local TRACE_UNITS          = true -- also trace per-unit / per-plot calls (verbose, but only on strike/scan turns)
local TRACE_EVERY_TURN     = true -- one line per PlayerDoTurn, so you can tell if the crash happened after this script returned
local BLAST_SAFETY_MARGIN  = 1    -- extra tiles added to every blast-area SAFETY check (friendlies, protected cities, own territory), in case the real blast is wider than the engine value
local USE_CANNUKE_PRECHECK = true -- ask the engine (unit:CanNukeAt) before counting a launch. If nukes stop firing entirely, set false

-- Retaliation safety (blast-area checks for city strikes)
local RETALIATION_SAFETY_RADIUS         = 1     -- tiles around the target checked (raised to the engine blast radius if larger)
local RETALIATION_MAX_FRIENDLY          = 0     -- non-hostile units allowed in that area before the target is skipped
local RETALIATION_PROTECT_OWN_TERRITORY = false -- skip targets whose blast area touches the launcher's own territory

-- Tactical strikes on massed armies / fleets
local TACTICAL_ENABLED            = true  -- master switch for the whole tactical feature
local TACTICAL_SCAN_INTERVAL      = 15    -- turns between scans (per AI; staggered by player ID)
local TACTICAL_GROUP_RADIUS       = 2     -- tiles: key units within this radius of each other count as one group
local TACTICAL_MIN_GROUP_UNITS    = 3     -- KEY units needed inside the group radius (escorts are not counted)
local TACTICAL_BLAST_RADIUS       = 1     -- tiles hit by the nuke (raised to the engine blast radius if larger)
local TACTICAL_MIN_UNITS_IN_BLAST = 2     -- KEY units that must actually be inside the blast (don't waste a nuke)
local TACTICAL_FRIENDLY_RADIUS    = 2     -- tiles around the aim point checked for friendly units/cities
local TACTICAL_MAX_FRIENDLY       = 0     -- strike cancelled if MORE than this many friendly units are in the area
local TACTICAL_INCLUDE_LAND       = true  -- consider land armies
local TACTICAL_INCLUDE_SEA        = true  -- consider fleets
local TACTICAL_IGNORE_UNITS_IN_CITIES = true -- units in cities are not "groups" (retaliation handles cities)
local TACTICAL_REQUIRE_VISIBLE    = true  -- the AI only sees units on plots visible to its team (and not invisible units)
local TACTICAL_MAX_UNITS_SCANNED  = 300   -- safety cap on units examined per target per scan
local TACTICAL_MAX_SCAN_RANGE     = 15    -- only units within this many tiles (and within the nuke's own range) of one of the AI's nukes are scanned; keep below 16
local TACTICAL_SCAN_TARGET_TERRITORY = true  -- scan plots owned by the player being hit
local TACTICAL_SCAN_UNOWNED_LAND    = false -- scan unowned land (wilderness). OFF: units there are ignored
local TACTICAL_SCAN_UNOWNED_WATER   = true  -- scan unowned open water. Leave ON or fleets at sea are never found
-- (plots owned by anyone else - other civs, city-states, the AI itself - are never scanned)

-- Which units count as "key" units (see original notes: UnitCombat class names for land, unit TYPE names for naval)
local TACTICAL_LAND_COMBAT_CLASSES = { "UNITCOMBAT_MELEE", "UNITCOMBAT_SIEGE" }
local TACTICAL_NAVAL_UNIT_TYPES    = { "UNIT_BATTLESHIP", "UNIT_CARRIER" }
local TACTICAL_NUKE_RESERVE       = 0     -- nukes the AI keeps back (never used tactically)
local TACTICAL_RETARGET_RADIUS    = 2     -- on strike turn, nuke the group if it is still within this many tiles of the warned spot
local TACTICAL_PROTECT_OWN_TERRITORY = true -- NEVER drop a tactical nuke if the aim area touches the launcher's own territory
local TACTICAL_OWN_TERRITORY_RADIUS  = 1    -- tiles around the aim point checked for own territory (raised to the blast radius if larger)

-- Alert messages (the strikes themselves are unaffected by these)
local SHOW_PREPARING_ALERT        = true  -- "X is preparing a nuclear strike after Y captured Z"
local SHOW_DETONATION_ALERT       = true  -- "Nuclear detonation over ..." (sent when the detonation event fires)
local SHOW_TACTICAL_WARNING_ALERT = true   -- warning to the player whose forces are about to be nuked
local TACTICAL_WARNING_LOOKAT     = true  -- also move the camera to the threatened spot (extra UI call; keep false while hunting crashes)
local SAVE_KEY         = "AINukesStrike_State_v1"
local GRUDGE_KEY       = "AINukesStrike_Grudges_v1"
local TACTICAL_KEY     = "AINukesStrike_Tactical_v1"
local LOST_KEY         = "AINukesStrike_LostCities_v1"
-----------------------------------------------------------

local PHASE_ALERT = 1   -- waiting to (re)announce
local PHASE_ACT   = 2   -- announced; launch / rebase on this turn

local PlotDistance = Map.PlotDistance
local PlotXYWithRangeCheck = Map.PlotXYWithRangeCheck
local mathFloor, mathMax, mathMin = math.floor, math.max, math.min

-- Effective radii: never smaller than what the engine's nuke really hits.
local ENGINE_BLAST = tonumber(GameDefines.NUKE_BLAST_RADIUS) or 1
local BLAST_T      = mathMax(TACTICAL_BLAST_RADIUS, ENGINE_BLAST)
local GROUP_R      = mathMax(TACTICAL_GROUP_RADIUS, BLAST_T)
local FRIENDLY_R   = mathMax(TACTICAL_FRIENDLY_RADIUS, BLAST_T + BLAST_SAFETY_MARGIN)
local OWN_TERR_R   = mathMax(TACTICAL_OWN_TERRITORY_RADIUS, BLAST_T + BLAST_SAFETY_MARGIN)
local RETAL_R      = mathMax(RETALIATION_SAFETY_RADIUS, ENGINE_BLAST + BLAST_SAFETY_MARGIN)

local function Log(msg)
    if DEBUG_LOG then print("AI Nuclear Retaliation: " .. msg) end
end
Log("engine nuke blast radius = " .. tostring(ENGINE_BLAST))

local traceTag = ""
local function Trace(msg)
    if DEBUG_TRACE then print("AINuke> " .. traceTag .. msg) end
end
local function TraceU(msg)
    if DEBUG_TRACE and TRACE_UNITS then print("AINuke>   " .. traceTag .. msg) end
end
Trace("config: blast=" .. tostring(ENGINE_BLAST) .. " tactical=" .. tostring(TACTICAL_ENABLED)
      .. " alerts(prep/det/warn)=" .. tostring(SHOW_PREPARING_ALERT) .. "/" .. tostring(SHOW_DETONATION_ALERT)
      .. "/" .. tostring(SHOW_TACTICAL_WARNING_ALERT)
      .. " canNukePrecheck=" .. tostring(USE_CANNUKE_PRECHECK))

-- Synced game-logic state (saved with the game, see Persist/LoadState)
local plans    = {}         -- [aiID] = { phase, turn, target, remaining, preps, retries, cityKey, cityX, cityY }
local grudges  = {}         -- [aiID] = { [playerID] = true } players this AI has lost a city to, ever
local tactical = {}         -- [aiID] = { turn, target, x, y } warned tactical strike awaiting execution
local lostCities = {}       -- [aiID] = { {x=,y=}, ... } cities this AI lost by conquest and has not retaken
local spent    = {}         -- [owner*1000000+unitID] = turn the unit was committed (same-turn only, not saved)
local dirtyPlans, dirtyTac = false, false

-- Local, UI-only state (never read by game logic)
local pendingStrikes = {}   -- launched nukes waiting to detonate
local HAS_DETONATION_EVENT = (GameEvents.NuclearDetonation ~= nil)

-- Cache which unit types are nukes (done once at load)
local nukeTypes = {}
for row in GameInfo.Units() do
    if (row.NukeDamageLevel and row.NukeDamageLevel > 0)
       or row.Type == "UNIT_ATOMIC_BOMB"
       or row.Type == "UNIT_NUCLEAR_MISSILE" then
        nukeTypes[row.ID] = true
        print("AINuke> nuke unit type: " .. tostring(row.Type))
    end
end

----------------------------------------------------------
-- Lost-city memory (small arrays, linear scans, fixed order)
----------------------------------------------------------
local function IsLostCity(iAI, x, y)
    local l = lostCities[iAI]
    if not l then return false end
    for i = 1, #l do
        if l[i].x == x and l[i].y == y then return true end
    end
    return false
end

local function AddLostCity(iAI, x, y)
    if IsLostCity(iAI, x, y) then return false end
    local l = lostCities[iAI]
    if not l then l = {}; lostCities[iAI] = l end
    l[#l + 1] = { x = x, y = y }
    return true
end

local function RemoveLostCity(iAI, x, y)
    local l = lostCities[iAI]
    if not l then return false end
    local removed = false
    for i = #l, 1, -1 do
        if l[i].x == x and l[i].y == y then
            table.remove(l, i)
            removed = true
        end
    end
    return removed
end

-- A city the striking AI must never damage: lost by it (any war), originally
-- founded by it (optional), or last owned by it.
local function IsSparedCity(city, iAI, x, y)
    if SPARE_ORIGINAL_CITIES and city:GetOriginalOwner() == iAI then return true end
    if city.GetPreviousOwner and city:GetPreviousOwner() == iAI then return true end
    return IsLostCity(iAI, x, y)
end

----------------------------------------------------------
-- Persistence (keeps every client's logic state identical
-- across save/load and rejoin). Safe no-op if unavailable.
-- All reads/writes go through ReadBlob/WriteBlob so the backend
-- can be swapped in one place if you ever need to.
-- Record layout: id,(unused),phase,turn,target,remaining,
--                preps,retries,cityKey,cityX,cityY
-- Grudges:  id:target|target|...;id:target|...
-- Tactical: id,turn,target,x,y;...
-- Lost:     id:x_y|x_y;id:x_y;...
----------------------------------------------------------
local function ReadBlob(key)
    Trace("ReadBlob " .. key)
    local ok, v = pcall(function() return Modding.OpenSaveData().GetValue(key) end)
    if ok then return v end
    return nil
end

local function WriteBlob(key, value)
    Trace("WriteBlob " .. key .. " (" .. #tostring(value) .. " chars)")
    pcall(function() Modding.OpenSaveData().SetValue(key, value) end)
end

local function SafeField(s)
    return (tostring(s or ""):gsub("[,;|:]", "_"))
end

local function Persist()
    local parts = {}
    for id = 0, GameDefines.MAX_MAJOR_CIVS - 1 do
        local p = plans[id]
        if p then
            parts[#parts + 1] = table.concat({
                id, 0,
                p.phase or 0, p.turn or 0, p.target or -1,
                p.remaining or 0, p.preps or 0, p.retries or 0,
                SafeField(p.cityKey),
                p.cityX or "", p.cityY or "",
            }, ",")
        end
    end
    WriteBlob(SAVE_KEY, table.concat(parts, ";"))
end

local function PersistTactical()
    local g, t, lc = {}, {}, {}
    local maxID = GameDefines.MAX_MAJOR_CIVS - 1
    for id = 0, maxID do
        local gt = grudges[id]
        if gt then
            local ids = {}
            for tid = 0, maxID do
                if gt[tid] then ids[#ids + 1] = tid end
            end
            if #ids > 0 then g[#g + 1] = id .. ":" .. table.concat(ids, "|") end
        end
        local tr = tactical[id]
        if tr then
            t[#t + 1] = table.concat({ id, tr.turn, tr.target, tr.x, tr.y }, ",")
        end
        local l = lostCities[id]
        if l and #l > 0 then
            local c = {}
            for i = 1, #l do c[i] = l[i].x .. "_" .. l[i].y end
            lc[#lc + 1] = id .. ":" .. table.concat(c, "|")
        end
    end
    WriteBlob(GRUDGE_KEY, table.concat(g, ";"))
    WriteBlob(TACTICAL_KEY, table.concat(t, ";"))
    WriteBlob(LOST_KEY, table.concat(lc, ";"))
end

local function LoadState()
    pcall(function()
        local s = ReadBlob(SAVE_KEY)
        if not s or s == "" then return end
        for rec in string.gmatch(s, "[^;]+") do
            local f = {}
            for v in string.gmatch(rec .. ",", "([^,]*),") do f[#f + 1] = v end
            local id = tonumber(f[1])
            if id and id >= 0 then
                -- f[2] was the old "captures" counter; it is deliberately ignored now
                local phase, target = tonumber(f[3]) or 0, tonumber(f[5]) or -1
                local remaining = mathMin(tonumber(f[6]) or 0, MAX_NUKES_PER_STRIKE)
                if phase > 0 and target >= 0 and remaining > 0 then
                    plans[id] = { phase = phase, turn = tonumber(f[4]) or 0, target = target,
                                  remaining = remaining, preps = tonumber(f[7]) or 0,
                                  retries = tonumber(f[8]) or 0,
                                  cityKey = (f[9] and f[9] ~= "") and f[9] or nil,
                                  cityX = tonumber(f[10]), cityY = tonumber(f[11]) }
                end
            end
        end
    end)

    pcall(function()
        local g = ReadBlob(GRUDGE_KEY)
        if g and g ~= "" then
            for rec in string.gmatch(g, "[^;]+") do
                local id, list = string.match(rec, "^(%d+):(.*)$")
                id = tonumber(id)
                if id and list then
                    local gt = {}
                    for v in string.gmatch(list, "%d+") do gt[tonumber(v)] = true end
                    grudges[id] = gt
                end
            end
        end

        local t = ReadBlob(TACTICAL_KEY)
        if t and t ~= "" then
            for rec in string.gmatch(t, "[^;]+") do
                local f = {}
                for v in string.gmatch(rec .. ",", "([^,]*),") do f[#f + 1] = v end
                local id, turn, target = tonumber(f[1]), tonumber(f[2]), tonumber(f[3])
                local x, y = tonumber(f[4]), tonumber(f[5])
                if id and turn and target and x and y then
                    tactical[id] = { turn = turn, target = target, x = x, y = y }
                end
            end
        end

        local l = ReadBlob(LOST_KEY)
        if l and l ~= "" then
            for rec in string.gmatch(l, "[^;]+") do
                local id, list = string.match(rec, "^(%d+):(.*)$")
                id = tonumber(id)
                if id and list then
                    local arr = {}
                    for x, y in string.gmatch(list, "(%d+)_(%d+)") do
                        arr[#arr + 1] = { x = tonumber(x), y = tonumber(y) }
                    end
                    if #arr > 0 then lostCities[id] = arr end
                end
            end
        end
    end)
end
LoadState()
Trace("state loaded")

local function ClearPlan(iAI)
    plans[iAI] = nil
    dirtyPlans = true
end

----------------------------------------------------------
-- Generic helpers
----------------------------------------------------------
local function CivName(pPlayer)
    return Locale.ConvertTextKey(pPlayer:GetCivilizationShortDescription())
end

local function CityName(key, fallback)
    if key then return Locale.ConvertTextKey(key) end
    return fallback
end

-- Civ's own "real population" figure (pop^2.8 * 1000), with a fallback formula
local function RealPop(city)
    local ok, v = pcall(city.GetRealPopulation, city)
    if ok and v then return v end
    return mathFloor(city:GetPopulation() ^ 2.8) * 1000
end

local function FormatNumber(n)
    local s = tostring(mathFloor(n))
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

local function SpentKey(unit)
    return unit:GetOwner() * 1000000 + unit:GetID()
end

local launchLedger = {}   -- nukes THIS script launched: { iAI, x, y, turn, kind }
local function RecordLaunch(iAI, x, y, kind)
    launchLedger[#launchLedger + 1] = { iAI = iAI, x = x, y = y, turn = Game.GetGameTurn(), kind = kind }
    if #launchLedger > 24 then table.remove(launchLedger, 1) end
end

local function MarkSpent(unit)
    spent[SpentKey(unit)] = Game.GetGameTurn()
end

-- Nukes that are still available: not already committed this turn and not dying.
local function GetNukes(pPlayer)
    local list, turn = {}, Game.GetGameTurn()
    Trace("GetNukes: iterating units of player " .. tostring(pPlayer:GetID()))
    for unit in pPlayer:Units() do
        if nukeTypes[unit:GetUnitType()]
           and spent[SpentKey(unit)] ~= turn
           and not (unit.IsDelayedDeath and unit:IsDelayedDeath()) then
            list[#list + 1] = unit
        end
    end
    Trace("GetNukes: found " .. #list)
    return list
end

-- Engine check that a nuke can hit a plot (guarded: if the method is missing or
-- errors we assume yes, so a missing API can never block all strikes).
local function CanNukeTarget(unit, x, y)
    if not USE_CANNUKE_PRECHECK or not unit.CanNukeAt then return true end
    TraceU("CanNukeAt: unit " .. unit:GetID() .. " -> (" .. x .. "," .. y .. ")")
    local ok, r = pcall(unit.CanNukeAt, unit, x, y)
    TraceU("CanNukeAt returned ok=" .. tostring(ok) .. " r=" .. tostring(r))
    if not ok then return true end
    return r and true or false
end

-- True if the unit is invisible to that team (guarded against a missing method).
local function HiddenFrom(unit, teamID)
    if not unit.IsInvisible then return false end
    TraceU("IsInvisible: unit " .. unit:GetID() .. " team " .. tostring(teamID))
    local ok, r = pcall(unit.IsInvisible, unit, teamID, false)
    return (ok and r) and true or false
end

-- The AI's own cities (positions only)
local function GetCityList(pPlayer)
    local list = {}
    for city in pPlayer:Cities() do
        list[#list + 1] = { x = city:GetX(), y = city:GetY() }
    end
    return list
end

-- Cities of the captor that may be hit: never the city just captured, never a
-- city the AI lost / founded / last owned.
local function BuildTargets(pTarget, iAI, plan)
    local list = {}
    for city in pTarget:Cities() do
        local cx, cy = city:GetX(), city:GetY()
        if not (cx == plan.cityX and cy == plan.cityY)
           and not IsSparedCity(city, iAI, cx, cy) then
            list[#list + 1] = { x = cx, y = cy,
                                pop = city:GetPopulation(), nameKey = city:GetNameKey() }
        end
    end
    return list
end

-- Number of visible units belonging to teams at war with the AI within
-- UNIT_SEARCH_RADIUS of a plot. Fixed loop order and a plain count.
local function CountEnemyUnits(x, y, aiTeam, aiTeamID)
    local R     = UNIT_SEARCH_RADIUS
    local count = 0
    for dx = -R, R do
        for dy = -R, R do
            local plot = PlotXYWithRangeCheck(x, y, dx, dy, R)
            if plot then
                for i = 0, plot:GetNumUnits() - 1 do
                    local u = plot:GetUnit(i)
                    if u and aiTeam:IsAtWar(u:GetTeam()) and not HiddenFrom(u, aiTeamID) then
                        count = count + 1
                    end
                end
            end
        end
    end
    return count
end

-- Blast-area scan used by BOTH strike types.
--   friendly   = number of units NOT at war with the AI within friendlyR
--   cityBlocked= a non-hostile city within friendlyR
--   spared     = a city the AI must not damage within spareR
local function AreaScan(x, y, friendlyR, spareR, iAI, aiTeam)
    local R = mathMax(friendlyR, spareR)
    local count, cityBlocked, spared = 0, false, false
    TraceU("AreaScan at (" .. x .. "," .. y .. ") R=" .. R)
    for dx = -R, R do
        for dy = -R, R do
            local plot = PlotXYWithRangeCheck(x, y, dx, dy, R)
            if plot then
                local px, py = plot:GetX(), plot:GetY()
                local d = PlotDistance(x, y, px, py)
                TraceU("  plot (" .. px .. "," .. py .. ") IsCity/GetPlotCity/units")
                local isCity = plot:IsCity()
                local city = isCity and plot:GetPlotCity() or nil
                if d <= friendlyR then
                    if city and not aiTeam:IsAtWar(city:GetTeam()) then
                        cityBlocked = true
                    end
                    for i = 0, plot:GetNumUnits() - 1 do
                        local u = plot:GetUnit(i)
                        if u and not aiTeam:IsAtWar(u:GetTeam()) then
                            count = count + 1
                        end
                    end
                end
                if city and d <= spareR and IsSparedCity(city, iAI, px, py) then
                    spared = true
                end
            end
        end
    end
    return count, cityBlocked, spared
end

-- True if any plot within R of the point is owned by the AI's team. plot:GetTeam()
-- is synced map state (-1 = unowned), so this is deterministic.
local function TouchesOwnTerritory(x, y, aiTeamID, R)
    for dx = -R, R do
        for dy = -R, R do
            local plot = PlotXYWithRangeCheck(x, y, dx, dy, R)
            if plot and plot:GetTeam() == aiTeamID then return true end
        end
    end
    return false
end

----------------------------------------------------------
-- Tactical strike helpers (synced game logic, deterministic)
----------------------------------------------------------
local landClassIDs, navalTypeIDs = {}, {}
for i = 1, #TACTICAL_LAND_COMBAT_CLASSES do
    local name = TACTICAL_LAND_COMBAT_CLASSES[i]
    local row = GameInfo.UnitCombatInfos[name]
    if row then landClassIDs[row.ID] = true
    else print("AI Nuclear Retaliation: unknown combat class " .. tostring(name)) end
end
for i = 1, #TACTICAL_NAVAL_UNIT_TYPES do
    local name = TACTICAL_NAVAL_UNIT_TYPES[i]
    local row = GameInfo.Units[name]
    if row then navalTypeIDs[row.ID] = true
    else print("AI Nuclear Retaliation: unknown unit type " .. tostring(name)) end
end

local function BuildNukeReach(nukes)
    local reach = { x = {}, y = {}, r = {}, n = #nukes }
    for i = 1, #nukes do
        local u = nukes[i]
        reach.x[i], reach.y[i] = u:GetX(), u:GetY()
        reach.r[i] = mathMin(u:Range(), TACTICAL_MAX_SCAN_RANGE)
    end
    return reach
end

local function InNukeReach(reach, x, y)
    for i = 1, reach.n do
        if PlotDistance(reach.x[i], reach.y[i], x, y) <= reach.r[i] then return true end
    end
    return false
end

-- Collect the target's KEY units, bucketed by plot: parallel arrays of distinct
-- plots (first-seen order) with a unit count per plot, plus the total.
local function GatherTargetUnits(pTarget, aiTeamID, reach)
    local targetTeamID = pTarget:GetTeam()
    local px, py, pc, np, total = {}, {}, {}, 0, 0
    local index = {}
    Trace("Gather: iterating units of player " .. tostring(pTarget:GetID()))
    for unit in pTarget:Units() do
        TraceU("unit id " .. unit:GetID() .. " type/combat-class")
        local isKey = false
        if TACTICAL_INCLUDE_SEA and navalTypeIDs[unit:GetUnitType()] then
            isKey = true
        elseif TACTICAL_INCLUDE_LAND and landClassIDs[unit:GetUnitCombatType()] then
            isKey = true
        end

        if isKey then
            local x, y = unit:GetX(), unit:GetY()
            TraceU("  key unit at (" .. x .. "," .. y .. ") reach check + plot queries")
            if InNukeReach(reach, x, y) then
                local plot = Map.GetPlot(x, y)
                if plot and not (TACTICAL_IGNORE_UNITS_IN_CITIES and plot:IsCity()) then
                    local owner = plot:GetTeam()   -- -1 = unowned
                    local allowed = false
                    if owner == targetTeamID then
                        allowed = TACTICAL_SCAN_TARGET_TERRITORY
                    elseif owner == -1 then
                        if plot:IsWater() then
                            allowed = TACTICAL_SCAN_UNOWNED_WATER
                        else
                            allowed = TACTICAL_SCAN_UNOWNED_LAND
                        end
                    end
                    TraceU("    owner=" .. tostring(owner) .. " allowed=" .. tostring(allowed) .. " -> visibility check")
                    if allowed and (not TACTICAL_REQUIRE_VISIBLE
                                    or (plot:IsVisible(aiTeamID, false) and not HiddenFrom(unit, aiTeamID))) then
                        local k = x * 100000 + y
                        local idx = index[k]
                        if idx then
                            pc[idx] = pc[idx] + 1
                        else
                            np = np + 1
                            px[np], py[np], pc[np] = x, y, 1
                            index[k] = np
                        end
                        total = total + 1
                        if total >= TACTICAL_MAX_UNITS_SCANNED then break end
                    end
                end
            end
        end
    end
    Trace("Gather done: " .. total .. " key units on " .. np .. " plots")
    return px, py, pc, np, total
end

-- A nuke from the list that can reach the plot right now (closest wins; first on ties).
local function FindNukeInRange(nukes, x, y)
    if #nukes <= TACTICAL_NUKE_RESERVE then return nil end
    local best, bestD
    for n = 1, #nukes do
        local u = nukes[n]
        local d = PlotDistance(u:GetX(), u:GetY(), x, y)
        if d <= u:Range() and (not bestD or d < bestD) and CanNukeTarget(u, x, y) then
            best, bestD = u, d
        end
    end
    return best
end

-- Find the best aim point against one target player, or nil.
-- anchorX/anchorY (optional): only consider aim points within
-- TACTICAL_RETARGET_RADIUS of that spot (used when executing a warned strike).
-- Returns x, y, groupCount, blastCount
local function FindTacticalGroup(pAI, pTarget, nukes, reach, anchorX, anchorY)
    local aiTeamID = pAI:GetTeam()
    local aiTeam   = Teams[aiTeamID]
    local iAI      = pAI:GetID()
    Trace("FindTacticalGroup: AI " .. iAI .. " vs player " .. tostring(pTarget:GetID()))
    local px, py, pc, np, total = GatherTargetUnits(pTarget, aiTeamID, reach)
    if total < TACTICAL_MIN_GROUP_UNITS then return nil end

    local bx, by, bGroup, bBlast
    for i = 1, np do
        local cx, cy = px[i], py[i]
        if not anchorX or PlotDistance(cx, cy, anchorX, anchorY) <= TACTICAL_RETARGET_RADIUS then
            local group, blast = 0, 0
            for j = 1, np do
                local d = PlotDistance(cx, cy, px[j], py[j])
                if d <= GROUP_R then
                    group = group + pc[j]
                    if d <= BLAST_T then blast = blast + pc[j] end
                end
            end

            if group >= TACTICAL_MIN_GROUP_UNITS
               and blast >= TACTICAL_MIN_UNITS_IN_BLAST
               and (not bx or blast > bBlast or (blast == bBlast and group > bGroup)) then
                if not (TACTICAL_PROTECT_OWN_TERRITORY and TouchesOwnTerritory(cx, cy, aiTeamID, OWN_TERR_R)) then
                    local friendly, cityBlocked, spared = AreaScan(cx, cy, FRIENDLY_R, BLAST_T + BLAST_SAFETY_MARGIN, iAI, aiTeam)
                    if friendly <= TACTICAL_MAX_FRIENDLY and not cityBlocked and not spared
                       and FindNukeInRange(nukes, cx, cy) then
                        bx, by, bGroup, bBlast = cx, cy, group, blast
                    end
                end
            end
        end
    end
    return bx, by, bGroup, bBlast
end

-- Scan every grudge player this AI is currently at war with; best overall wins.
-- The war check happens BEFORE the (expensive) nuke list is built.
local function ScanForTactical(iAI, pAI)
    local gt = grudges[iAI]
    if not gt then return nil end

    local aiTeam = Teams[pAI:GetTeam()]
    local ids, ni = {}, 0
    for id = 0, GameDefines.MAX_MAJOR_CIVS - 1 do
        if gt[id] then
            local pT = Players[id]
            if pT and pT:IsAlive() and aiTeam:IsAtWar(pT:GetTeam()) then
                ni = ni + 1
                ids[ni] = id
            end
        end
    end
    if ni == 0 then return nil end
    Trace("ScanForTactical: AI " .. iAI .. " has " .. ni .. " war target(s)")

    local nukes = GetNukes(pAI)
    if #nukes <= TACTICAL_NUKE_RESERVE then return nil end
    local reach = BuildNukeReach(nukes)

    local best
    for k = 1, ni do
        local id = ids[k]
        local x, y, group, blast = FindTacticalGroup(pAI, Players[id], nukes, reach)
        if x and (not best or blast > best.blast
                  or (blast == best.blast and group > best.group)) then
            best = { target = id, x = x, y = y, group = group, blast = blast }
        end
    end
    return best
end

----------------------------------------------------------
-- Alert messages (local only; nothing here may affect game logic)
----------------------------------------------------------
local function SendAlert(text)
    if not Events.GameplayAlertMessage then return end
    Trace("UI: calling Events.GameplayAlertMessage")
    -- the alert line is single-line: no [NEWLINE] markup
    Events.GameplayAlertMessage((text:gsub("%[NEWLINE%]", " ")))
    Trace("UI: GameplayAlertMessage returned")
end

local function IsVisibleToLocal(iAI, iTarget)
    local iActive = Game.GetActivePlayer()
    local pActive = Players[iActive]
    if not pActive or not pActive:IsAlive() then return false end
    if iActive == iAI or iActive == iTarget then return true end
    if Players[iTarget]:IsHuman() or not AI_ALERT_ONLY_IF_MET then return true end
    local team = Teams[pActive:GetTeam()]
    return team:IsHasMet(Players[iAI]:GetTeam()) or team:IsHasMet(Players[iTarget]:GetTeam())
end

local function QueuePreparing(iAI, plan)
    if not SHOW_PREPARING_ALERT then return end
    if not IsVisibleToLocal(iAI, plan.target) then return end
    SendAlert(CivName(Players[iAI]) .. " is preparing a nuclear strike after "
              .. CivName(Players[plan.target]) .. " captured "
              .. CityName(plan.cityKey, "one of its cities") .. ".")
end

-- Pre-emptive warning: shown only to the player (and teammates) whose forces
-- are about to be hit.
local function QueueTacticalWarning(iAI, rec)
    if not SHOW_TACTICAL_WARNING_ALERT then return end
    local iActive = Game.GetActivePlayer()
    local pActive = Players[iActive]
    if not pActive or not pActive:IsAlive() then return end
    local pTarget = Players[rec.target]
    if not pTarget or pActive:GetTeam() ~= pTarget:GetTeam() then return end

    SendAlert("NUCLEAR WARNING! " .. CivName(Players[iAI])
              .. " is preparing a tactical nuclear strike on your massed forces near ("
              .. rec.x .. ", " .. rec.y .. "). It launches at the start of next turn - disperse your units now!")

    if TACTICAL_WARNING_LOOKAT then
        Trace("UI: calling UI.LookAt")
        local plot = Map.GetPlot(rec.x, rec.y)
        if plot then UI.LookAt(plot) end
        Trace("UI: LookAt returned")
    end
end

local function QueueDetonation(rec)
    if not SHOW_DETONATION_ALERT then return end
    if not IsVisibleToLocal(rec.iAI, rec.target) then return end
    local plot = Map.GetPlot(rec.x, rec.y)
    local city = plot and plot:GetPlotCity()
    local after = city and RealPop(city) or 0
    local lost = mathMax((rec.realBefore or 0) - after, 0)

    local text = "Nuclear detonation over " .. CityName(rec.toKey, "a city") .. "! Launched by "
                 .. CivName(Players[rec.iAI]) .. " from " .. CityName(rec.fromKey, "a naval unit") .. "."
    if lost > 0 then text = text .. " " .. FormatNumber(lost) .. " lives lost." end
    SendAlert(text)
end

local function SafeUI(fn, a, b)
    local label = (fn == QueuePreparing and "QueuePreparing")
                  or (fn == QueueTacticalWarning and "QueueTacticalWarning")
                  or (fn == QueueDetonation and "QueueDetonation") or "ui"
    Trace("UI begin: " .. label)
    local ok, err = pcall(fn, a, b)
    Trace("UI end: " .. label .. " ok=" .. tostring(ok))
    if not ok then print("AI Nuclear Retaliation (alert): " .. tostring(err)) end
end

----------------------------------------------------------
-- Strike execution (synced game logic)
----------------------------------------------------------
local function PrunePending(turn)
    for i = #pendingStrikes, 1, -1 do
        if turn - pendingStrikes[i].turn > 5 then table.remove(pendingStrikes, i) end
    end
end

local function ScheduleRetry(iAI, plan, turn)
    plan.retries = plan.retries + 1
    if plan.retries > MAX_RETRIES then
        Log("AI " .. iAI .. " gave up its strike after " .. MAX_RETRIES .. " retries")
        ClearPlan(iAI)
        return
    end
    plan.phase = PHASE_ALERT
    plan.turn  = turn + RETRY_DELAY
    plan.preps = 0
end

-- Is this target city safe to hit (blast area free of friendlies and protected cities)?
local function TargetIsSafe(tc, iAI, aiTeam, aiTeamID)
    local friendly, cityBlocked, spared = AreaScan(tc.x, tc.y, RETAL_R, RETAL_R, iAI, aiTeam)
    if spared or cityBlocked then return false end
    if friendly > RETALIATION_MAX_FRIENDLY then return false end
    if RETALIATION_PROTECT_OWN_TERRITORY and TouchesOwnTerritory(tc.x, tc.y, aiTeamID, RETAL_R) then
        return false
    end
    return true
end

local function ExecutePlan(iAI, plan, turn)
    Trace("ExecutePlan: AI " .. iAI .. " -> player " .. tostring(plan.target) .. ", remaining " .. tostring(plan.remaining))
    local pAI     = Players[iAI]
    local pTarget = Players[plan.target]

    if not pAI or not pTarget or not pAI:IsAlive() or pAI:GetNumCities() == 0
       or not pTarget:IsAlive()
       or not Teams[pAI:GetTeam()]:IsAtWar(pTarget:GetTeam()) then
        ClearPlan(iAI)
        return
    end

    local nukes = GetNukes(pAI)
    if #nukes == 0 then ClearPlan(iAI) return end

    Trace("ExecutePlan: BuildTargets")
    local targets = BuildTargets(pTarget, iAI, plan)
    Trace("ExecutePlan: " .. #targets .. " candidate target(s)")
    if #targets == 0 then ClearPlan(iAI) return end

    PrunePending(turn)

    local aiTeamID = pAI:GetTeam()
    local aiTeam   = Teams[aiTeamID]
    local launched = 0
    local used     = {}
    local assigned = {}

    -- Safety is evaluated lazily, once per target
    local function Safe(tc)
        if tc.safe == nil then
            Trace("ExecutePlan: safety check (" .. tc.x .. "," .. tc.y .. ")")
            tc.safe = TargetIsSafe(tc, iAI, aiTeam, aiTeamID)
            if not tc.safe then
                Log("AI " .. iAI .. " skips (" .. tc.x .. "," .. tc.y .. "): blast area not safe")
            end
        end
        return tc.safe
    end

    -- Pass 1: launch every nuke that already has a target in range
    for n = 1, #nukes do
        if plan.remaining <= 0 then break end
        local unit  = nukes[n]
        local range = unit:Range()
        local ux, uy = unit:GetX(), unit:GetY()

        local skip = {}
        local best
        for _ = 1, 4 do   -- a few tries in case the engine refuses a target
            best = nil
            local bestCount, bestUnits, bestPop
            for t = 1, #targets do
                local tc = targets[t]
                if not skip[t] and PlotDistance(ux, uy, tc.x, tc.y) <= range and Safe(tc) then
                    if not tc.units then
                        Trace("ExecutePlan: CountEnemyUnits (" .. tc.x .. "," .. tc.y .. ")")
                        tc.units = CountEnemyUnits(tc.x, tc.y, aiTeam, aiTeamID)
                    end
                    local c = assigned[t] or 0
                    if not best
                       or c < bestCount
                       or (c == bestCount and (tc.units > bestUnits
                           or (tc.units == bestUnits and tc.pop > bestPop))) then
                        best, bestCount, bestUnits, bestPop = t, c, tc.units, tc.pop
                    end
                end
            end
            if not best then break end
            if CanNukeTarget(unit, targets[best].x, targets[best].y) then break end
            skip[best] = true
            best = nil
        end

        if best then
            local tc = targets[best]

            local fromPlot = Map.GetPlot(ux, uy)
            local fromCity = fromPlot and fromPlot:GetPlotCity()
            local fromKey  = fromCity and fromCity:GetNameKey() or nil
            local realBefore = 0
            if SHOW_DETONATION_ALERT then
                local toPlot = Map.GetPlot(tc.x, tc.y)
                local toCity = toPlot and toPlot:GetPlotCity()
                realBefore = toCity and RealPop(toCity) or 0
            end

            Trace("PushMission NUKE (city strike): unit " .. unit:GetID() .. " from (" .. ux .. "," .. uy .. ") to (" .. tc.x .. "," .. tc.y .. ")")
            local ok = pcall(unit.PushMission, unit, MissionTypes.MISSION_NUKE, tc.x, tc.y, 0, 0, 1)
            Trace("PushMission NUKE returned ok=" .. tostring(ok))
            if ok then
                -- Counted as launched (PushMission gives no failure signal). Counting
                -- optimistically is the safe direction: undercounting could fire extra nukes.
                used[n] = true
                MarkSpent(unit)
                launched = launched + 1
                plan.remaining = plan.remaining - 1     -- state is correct even if a later step errors
                dirtyPlans = true
                assigned[best] = (assigned[best] or 0) + 1
                RecordLaunch(iAI, tc.x, tc.y, "city strike")
                Log("AI " .. iAI .. " CITY STRIKE nuke " .. unit:GetID() .. " -> (" .. tc.x .. "," .. tc.y
                    .. ") turn " .. turn .. ", remaining " .. plan.remaining)

                if SHOW_DETONATION_ALERT then
                    local rec = { iAI = iAI, target = plan.target, x = tc.x, y = tc.y,
                                  fromKey = fromKey, toKey = tc.nameKey,
                                  realBefore = realBefore, turn = turn }
                    if HAS_DETONATION_EVENT then
                        pendingStrikes[#pendingStrikes + 1] = rec
                    else
                        SafeUI(QueueDetonation, rec)
                    end
                end
            end
        end
    end

    -- Pass 2: rebase out-of-range nukes to an AI city that can reach a safe target
    local need  = plan.remaining
    local moved = 0
    if need > 0 then
        local myCities = GetCityList(pAI)
        for n = 1, #nukes do
            if moved >= need then break end
            if not used[n] then
                local unit  = nukes[n]
                local range = unit:Range()
                local rebaseRange = range * REBASE_RANGE_MULT
                local ux, uy = unit:GetX(), unit:GetY()

                local bestBase, bestDist
                for m = 1, #myCities do
                    local mc = myCities[m]
                    if (mc.x ~= ux or mc.y ~= uy)
                       and PlotDistance(ux, uy, mc.x, mc.y) <= rebaseRange then
                        for t = 1, #targets do
                            local d = PlotDistance(mc.x, mc.y, targets[t].x, targets[t].y)
                            if d <= range and (not bestDist or d < bestDist) and Safe(targets[t]) then
                                bestBase, bestDist = mc, d
                            end
                        end
                    end
                end

                if bestBase then
                    Trace("PushMission REBASE: unit " .. unit:GetID() .. " to (" .. bestBase.x .. "," .. bestBase.y .. ")")
                    local ok = pcall(unit.PushMission, unit, MissionTypes.MISSION_REBASE,
                                     bestBase.x, bestBase.y)
                    if ok then
                        moved = moved + 1
                        MarkSpent(unit)
                    end
                end
            end
        end
    end

    Trace("ExecutePlan: done, launched " .. launched .. ", moved " .. moved .. ", remaining " .. plan.remaining)
    dirtyPlans = true
    if plan.remaining <= 0 then
        ClearPlan(iAI)
    elseif moved > 0 and plan.preps < MAX_PREP_ATTEMPTS then
        plan.preps = plan.preps + 1
        plan.phase = PHASE_ACT
        plan.turn  = turn + 1
    else
        ScheduleRetry(iAI, plan, turn)
    end
end

-- Carry out a warned tactical strike. Everything is re-validated from scratch
-- AROUND THE WARNED SPOT; if anything changed the strike is simply cancelled.
local function ExecuteTactical(iAI, rec)
    Trace("ExecuteTactical: AI " .. iAI .. " warned spot (" .. rec.x .. "," .. rec.y .. ")")
    local pAI = Players[iAI]
    if not pAI or not pAI:IsAlive() or pAI:GetNumCities() == 0 then return end
    if plans[iAI] then return end                      -- city retaliation has priority on the nukes

    local pTarget = Players[rec.target]
    if not pTarget or not pTarget:IsAlive()
       or not Teams[pAI:GetTeam()]:IsAtWar(pTarget:GetTeam()) then return end

    local nukes = GetNukes(pAI)
    if #nukes <= TACTICAL_NUKE_RESERVE then return end
    local reach = BuildNukeReach(nukes)

    local x, y = FindTacticalGroup(pAI, pTarget, nukes, reach, rec.x, rec.y)
    if not x then
        Log("AI " .. iAI .. " tactical strike cancelled (group gone or area no longer safe)")
        return
    end

    local unit = FindNukeInRange(nukes, x, y)
    if not unit then return end

    Trace("PushMission NUKE (tactical): unit " .. unit:GetID() .. " to (" .. x .. "," .. y .. ")")
    local ok = pcall(unit.PushMission, unit, MissionTypes.MISSION_NUKE, x, y, 0, 0, 1)
    Trace("PushMission NUKE returned ok=" .. tostring(ok))
    if ok then
        MarkSpent(unit)
        RecordLaunch(iAI, x, y, "tactical strike")
        Log("AI " .. iAI .. " TACTICAL STRIKE nuke " .. unit:GetID() .. " -> (" .. x .. "," .. y
            .. ") turn " .. Game.GetGameTurn())
    end
end

----------------------------------------------------------
-- Event handlers
----------------------------------------------------------
local function OnCityCaptured(iOldOwner, bIsCapital, iX, iY, iNewOwner, iPop, bConquest)
    traceTag = "T" .. tostring(Game.GetGameTurn()) .. " capture " .. tostring(iOldOwner) .. "->" .. tostring(iNewOwner) .. " "
    Trace("CityCaptureComplete at (" .. tostring(iX) .. "," .. tostring(iY) .. ") conquest=" .. tostring(bConquest))
    if bConquest == false then return end
    if iOldOwner == iNewOwner then return end

    -- The new owner has this city (back): it is no longer one it "lost"
    if RemoveLostCity(iNewOwner, iX, iY) then PersistTactical() end

    local pOld = Players[iOldOwner]
    local pNew = Players[iNewOwner]
    if not pOld or not pNew then return end

    if pOld:IsHuman() or pOld:IsMinorCiv() or pOld:IsBarbarian() then return end

    -- Remember the loss for good: this city must never be hit by this AI's nukes
    if AddLostCity(iOldOwner, iX, iY) then PersistTactical() end

    if pNew:IsMinorCiv() or pNew:IsBarbarian() then return end
    if not pNew:IsHuman() and not AI_VS_AI then return end

    if TACTICAL_ENABLED then
        local gt = grudges[iOldOwner]
        if not gt then gt = {}; grudges[iOldOwner] = gt end
        if not gt[iNewOwner] then
            gt[iNewOwner] = true
            PersistTactical()
        end
    end

    Trace("OnCityCaptured: reading captured city")
    local plot = Map.GetPlot(iX, iY)
    local city = plot and plot:GetPlotCity()
    local cityKey = city and city:GetNameKey() or nil

    local plan = plans[iOldOwner]
    if plan then
        -- one more city lost = exactly one more nuke on the existing plan
        plan.remaining = mathMin(plan.remaining + 1, MAX_NUKES_PER_STRIKE)
        plan.target    = iNewOwner
        plan.cityKey   = cityKey
        plan.cityX, plan.cityY = iX, iY
    else
        plan = { phase = PHASE_ACT, turn = Game.GetGameTurn() + 1, target = iNewOwner,
                 remaining = 1, preps = 0, retries = 0, cityKey = cityKey,
                 cityX = iX, cityY = iY }
        plans[iOldOwner] = plan
        SafeUI(QueuePreparing, iOldOwner, plan)
    end
    Log("AI " .. iOldOwner .. " lost a city at (" .. iX .. "," .. iY .. "); strike plan now "
        .. plan.remaining .. " nuke(s)")
    Persist()
    Trace("OnCityCaptured: done")
    traceTag = ""
end

local function DoTurnLogic(iPlayer, turn)
    local plan   = plans[iPlayer]
    local tac    = tactical[iPlayer]
    local grudge = TACTICAL_ENABLED and grudges[iPlayer]
    local planRan = false

    -- 1) City retaliation
    if plan and turn >= plan.turn then
        dirtyPlans = true
        if plan.phase == PHASE_ALERT then
            SafeUI(QueuePreparing, iPlayer, plan)
            plan.phase = PHASE_ACT
            plan.turn  = turn + 1
        else
            planRan = true
            Trace("DoTurnLogic: running city plan")
            ExecutePlan(iPlayer, plan, turn)
        end
    end

    if not TACTICAL_ENABLED then return end
    if planRan then return end   -- never mix a city strike and a tactical strike on one turn

    -- 2) Tactical strike: execute last turn's warned strike, or scan for a new one
    tac = tactical[iPlayer]
    if tac then
        if turn >= tac.turn then
            tactical[iPlayer] = nil
            dirtyTac = true
            Trace("DoTurnLogic: executing warned tactical strike")
            ExecuteTactical(iPlayer, tac)
        end
    elseif grudge and not plans[iPlayer]
           and (turn + iPlayer) % TACTICAL_SCAN_INTERVAL == 0 then
        local pAI = Players[iPlayer]
        if pAI and pAI:IsAlive() and pAI:GetNumCities() > 0 then
            Trace("DoTurnLogic: tactical scan")
            local found = ScanForTactical(iPlayer, pAI)
            Trace("DoTurnLogic: scan finished, found=" .. tostring(found ~= nil))
            if found then
                local rec = { turn = turn + 1, target = found.target, x = found.x, y = found.y }
                tactical[iPlayer] = rec
                dirtyTac = true
                Log("AI " .. iPlayer .. " warns player " .. found.target .. " of a tactical strike at ("
                    .. found.x .. "," .. found.y .. ")")
                SafeUI(QueueTacticalWarning, iPlayer, rec)
            end
        end
    end
end

local function TraceError(e)
    local tb = ""
    if debug and debug.traceback then tb = "\n" .. debug.traceback("", 2) end
    return tostring(e) .. tb
end

local function OnPlayerDoTurn(iPlayer)
    local turn = Game.GetGameTurn()
    traceTag = "T" .. tostring(turn) .. " P" .. tostring(iPlayer) .. " "
    if TRACE_EVERY_TURN then Trace("PlayerDoTurn: script entered") end
    if #pendingStrikes > 0 then PrunePending(turn) end

    if not plans[iPlayer] and not tactical[iPlayer]
       and not (TACTICAL_ENABLED and grudges[iPlayer]) then
        if TRACE_EVERY_TURN then Trace("PlayerDoTurn: nothing to do, script returned") end
        traceTag = ""
        return   -- fast exit for almost every call
    end

    Trace("PlayerDoTurn: logic start (plan=" .. tostring(plans[iPlayer] ~= nil)
          .. " warned=" .. tostring(tactical[iPlayer] ~= nil)
          .. " grudge=" .. tostring(grudges[iPlayer] ~= nil) .. ")")
    local ok, err = xpcall(function() DoTurnLogic(iPlayer, turn) end, TraceError)
    if not ok then print("AI Nuclear Retaliation (turn logic ERROR): " .. tostring(err)) end

    -- Always save what changed, even after an error, so state stays consistent
    if dirtyPlans then dirtyPlans = false; Persist() end
    if dirtyTac   then dirtyTac   = false; PersistTactical() end
    Trace("PlayerDoTurn: script returned (ok=" .. tostring(ok) .. ")")
    traceTag = ""
end

-- Logs EVERY nuclear detonation and says whether this script launched it.
-- "NOT launched by this script" = the engine's own AI (or another mod) fired it.
local function OnNuclearDetonation(iPlayer, iX, iY)
    local ok, err = pcall(function()
        local turn = Game.GetGameTurn()
        local ours
        for i = 1, #launchLedger do
            local r = launchLedger[i]
            if r.iAI == iPlayer and r.turn >= turn - 1 and PlotDistance(r.x, r.y, iX, iY) <= 1 then
                ours = r
                break
            end
        end

        local info = ""
        local plot = Map.GetPlot(iX, iY)
        local city = plot and plot:GetPlotCity()
        if city then
            info = " | city there: original owner " .. tostring(city:GetOriginalOwner())
                   .. ", now owned by " .. tostring(city:GetOwner())
                   .. ", lost-by-launcher=" .. tostring(IsLostCity(iPlayer, iX, iY))
        end
        if ours then
            print("AINuke> DETONATION T" .. turn .. " by player " .. tostring(iPlayer) .. " at (" .. iX .. "," .. iY
                  .. ") = launched by THIS SCRIPT (" .. ours.kind .. " aimed at (" .. ours.x .. "," .. ours.y .. "))" .. info)
        else
            print("AINuke> DETONATION T" .. turn .. " by player " .. tostring(iPlayer) .. " at (" .. iX .. "," .. iY
                  .. ") = NOT launched by this script (engine AI or another mod)" .. info)
        end
    end)
    if not ok then print("AINuke> detonation log error: " .. tostring(err)) end

    for i = 1, #pendingStrikes do
        local rec = pendingStrikes[i]
        if rec.iAI == iPlayer and rec.x == iX and rec.y == iY then
            table.remove(pendingStrikes, i)
            SafeUI(QueueDetonation, rec)
            return
        end
    end
end

GameEvents.CityCaptureComplete.Add(OnCityCaptured)
GameEvents.PlayerDoTurn.Add(OnPlayerDoTurn)
if HAS_DETONATION_EVENT then
    GameEvents.NuclearDetonation.Add(OnNuclearDetonation)   -- always on: needed for the launch attribution log
else
    print("AINuke> NOTE: this build has no NuclearDetonation event; detonations cannot be attributed")
end

Trace("script loaded OK; events registered")