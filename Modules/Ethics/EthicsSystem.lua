-- EthicsSystem.lua
-- Lua 5.1. Deterministic, MP-safe and crash-hardened. No custom DLL required.
-- Every gameplay effect is a database building or promotion (see EthicsData.sql).

local EthicsConfig = {
    EVAL_INTERVAL = 10, -- check conditions every N turns
    CATEGORIES = { "DIPLOMATIC", "WARFARE", "SCIENCE", "CULTURAL", "NEGATIVE" },
};

-- nil if the SQL failed to load; every use is guarded
local function ID(name) return GameInfoTypes and GameInfoTypes[name] or nil; end
local DOMAIN_SEA      = ID("DOMAIN_SEA") or 0;

local MAX_MAJOR_CIVS = GameDefines and GameDefines.MAX_MAJOR_CIVS or 22;
local MAX_CIV_PLAYERS = GameDefines and GameDefines.MAX_CIV_PLAYERS or 63;

-- ICON CONFIG (display only, never affects gameplay). Two formats:
--   { table = "Buildings", type = "BUILDING_GRANARY" }  borrows that entry's icon
--        (tables: Buildings, Technologies, UnitPromotions, Units)
--   { atlas = "MY_ATLAS", index = 0 }                   your own atlas (needs 80px; 64px is the fallback)
local EthicsIcons = {
    ENVOY_3        = { table = "Technologies", type = "TECH_GLOBALIZATION" },
    FRIENDS_2      = { table = "Technologies", type = "TECH_PHILOSOPHY" },
    RESEARCH_PACT  = { table = "Technologies", type = "TECH_EDUCATION" },
    TRADE_4        = { table = "Technologies", type = "TECH_CURRENCY" },
    ARMY_15        = { table = "Technologies", type = "TECH_BRONZE_WORKING" },
    ADMIRALTY      = { table = "Technologies", type = "TECH_SAILING" },
    STORMERS       = { table = "Technologies", type = "TECH_MATHEMATICS" },
    RESEARCH_ERA   = { table = "Technologies", type = "TECH_PRINTING_PRESS" },
    TECHS_20       = { table = "Technologies", type = "TECH_POTTERY" },
    TECHS_45       = { table = "Technologies", type = "TECH_PHYSICS" },
    INDUSTRY       = { table = "Technologies", type = "TECH_INDUSTRIALIZATION" },
    ENGINEERS      = { table = "Technologies", type = "TECH_ENGINEERING" },
    CULTURE_LEGACY = { table = "Technologies", type = "TECH_ACOUSTICS" },
    GREAT_WORKS_8  = { table = "Technologies", type = "TECH_ARCHAEOLOGY" },
    TOURISM_50     = { table = "Technologies", type = "TECH_RAILROAD" },
    INFLUENCE_2    = { table = "Technologies", type = "TECH_RADIO" },
    PROPHETS       = { table = "Technologies", type = "TECH_THEOLOGY" },
    WONDERS_5      = { table = "Technologies", type = "TECH_ARCHITECTURE" },
    CONQUEST_10    = { table = "Technologies", type = "TECH_STEEL" },
    OVERREACH      = { table = "Technologies", type = "TECH_CIVIL_SERVICE" },
    UNREST         = { table = "Technologies", type = "TECH_GUNPOWDER" },
    PUPPETS        = { table = "Technologies", type = "TECH_IRON_WORKING" },
    PARIAH         = { table = "Technologies", type = "TECH_WRITING" },
    WARMONGER      = { table = "Technologies", type = "TECH_MILITARY_SCIENCE" },
};

-- Ordered array (never use pairs() in simulation logic).
-- metric(f) reads the facts table; returning nil means "unknown, keep current status".
local EthicsDefs = {
    -- DIPLOMATIC
    { id = "ENVOY_3", category = "DIPLOMATIC", title = "Concert of Nations",
      conditionText = "City-State allies[NEWLINE]{p}/8",
      effectText = "+2 [ICON_DIPLOMAT] Delegates[NEWLINE]+3 [ICON_CULTURE] Culture/city",
      target = 8, metric = function(f) return f.allies end,
      building = ID("BUILDING_ETHIC_ALLIANCE_CULTURE"),
      capitalBuilding = ID("BUILDING_ETHIC_ENVOY_VOTES") },
    { id = "FRIENDS_2", category = "DIPLOMATIC", title = "Bonds of Amity",
      conditionText = "Declarations of[NEWLINE]Friendship: {p}/3",
      effectText = "+3 [ICON_HAPPINESS_1] Happiness",
      target = 3, metric = function(f) return f.friends end,
      capitalBuilding = ID("BUILDING_ETHIC_FRIENDS_2") },
    { id = "RESEARCH_PACT", category = "SCIENCE", title = "Shared Inquiry",
      conditionText = "Research Agreements[NEWLINE]{p}/3",
      effectText = "+10% [ICON_RESEARCH] Science/city",
      target = 3, metric = function(f) return f.researchPacts end,
      building = ID("BUILDING_ETHIC_RESEARCH_PACT") },
    { id = "TRADE_4", category = "DIPLOMATIC", title = "Merchant Diplomacy",
      conditionText = "Trade routes[NEWLINE]{p}/14",
      effectText = "+2 Trade Routes",
      target = 14, metric = function(f) return f.tradeRoutes end,
      capitalBuilding = ID("BUILDING_ETHIC_TRADE_4") },
    -- WARFARE
    { id = "ARMY_15", category = "WARFARE", title = "Arsenal State",
      conditionText = "Military units[NEWLINE]{p}/80",
      effectText = "-25% unit[NEWLINE]maintenance",
      target = 80, metric = function(f) return f.units end },
    { id = "ADMIRALTY", category = "WARFARE", title = "Admiralty",
      conditionText = "Naval units[NEWLINE]{p}/40",
      effectText = "-25% naval[NEWLINE]maintenance",
      target = 40, metric = function(f) return f.navy end },
    { id = "STORMERS", category = "WARFARE", title = "Wall Breakers",
      conditionText = "Cities conquered[NEWLINE]{p}/10",
      effectText = "+10% [ICON_STRENGTH] Combat Strength",
      target = 10, metric = function(f) return f.conquered end,
      promotion = ID("PROMOTION_ETHIC_WAR_FERVOR") },
    -- SCIENCE
    { id = "RESEARCH_ERA", category = "SCIENCE", title = "Republic of Letters",
      conditionText = "Artist specialists[NEWLINE]{p}/60",
      effectText = "+10% [ICON_CULTURE] Culture/city",
      target = 60, metric = function(f) return f.artists end,
      building = ID("BUILDING_ETHIC_SCHOLAR_SCIENCE") },
    { id = "TECHS_20", category = "SCIENCE", title = "Curious Minds",
      conditionText = "Writer specialists[NEWLINE]{p}/60",
      effectText = "+10% [ICON_CULTURE] Culture/city",
      target = 60, metric = function(f) return f.writers end,
      building = ID("BUILDING_ETHIC_TECHS_20") },
    { id = "TECHS_45", category = "SCIENCE", title = "Scientific Method",
      conditionText = "Scientist specialists[NEWLINE]{p}/60",
      effectText = "+10% [ICON_RESEARCH] Science/city",
      target = 60, metric = function(f) return f.scientists end,
      building = ID("BUILDING_ETHIC_TECHS_45") },
    { id = "INDUSTRY", category = "SCIENCE", title = "Spirit of Industry",
      conditionText = "Engineer specialists[NEWLINE]{p}/60",
      effectText = "+10% [ICON_PRODUCTION] Production[NEWLINE]per city",
      target = 60, metric = function(f) return f.engineers end,
      building = ID("BUILDING_ETHIC_INDUSTRY") },
    { id = "ENGINEERS", category = "SCIENCE", title = "Corps of Engineers",
      conditionText = "Cities[NEWLINE]{p}/20",
      effectText = "+10% [ICON_FOOD] Food/city",
      target = 20, metric = function(f) return f.cities end,
      building = ID("BUILDING_ETHIC_ENGINEERS") },
    -- CULTURAL
    { id = "CULTURE_LEGACY", category = "CULTURAL", title = "Patronage of Arts",
      conditionText = "World Wonders[NEWLINE]{p}/40",
      effectText = "+10% [ICON_CULTURE] Culture/city",
      target = 40, metric = function(f) return f.wonders end,
      building = ID("BUILDING_ETHIC_CULTURE_LEGACY") },
    { id = "GREAT_WORKS_8", category = "CULTURAL", title = "Living Museum",
      conditionText = "Great Works[NEWLINE]{p}/20",
      effectText = "+10% [ICON_CULTURE] Culture/city",
      target = 20, metric = function(f) return f.greatWorks end,
      building = ID("BUILDING_ETHIC_GREAT_WORKS_8") },
    { id = "TOURISM_50", category = "CULTURAL", title = "Grand Tour",
      conditionText = "Tourism per turn[NEWLINE]{p}/50",
      effectText = "+20% [ICON_GOLDEN_AGE] Golden[NEWLINE]Age length",
      target = 50, metric = function(f) return f.tourism end,
      capitalBuilding = ID("BUILDING_ETHIC_TOURISM_50") },
    { id = "INFLUENCE_2", category = "CULTURAL", title = "Cultural Radiance",
      conditionText = "Civs you influence[NEWLINE]{p}/2",
      effectText = "+10 [ICON_HAPPINESS_1] Happiness[NEWLINE]per city",
      target = 2, metric = function(f) return f.influential end,
      building = ID("BUILDING_ETHIC_INFLUENCE_2") },
    { id = "PROPHETS", category = "CULTURAL", title = "Keepers of the Word",
      conditionText = "Found a religion[NEWLINE]{p}/1",
      effectText = "+2 [ICON_PEACE] Faith per city",
      target = 1, metric = function(f) return f.religion end,
      building = ID("BUILDING_ETHIC_PROPHETS") },
    { id = "WONDERS_5", category = "CULTURAL", title = "Age of Marvels",
      conditionText = "World Wonders[NEWLINE]{p}/5",
      effectText = "+10% [ICON_GREAT_PEOPLE] Great[NEWLINE]People rate",
      target = 5, metric = function(f) return f.wonders end,
      capitalBuilding = ID("BUILDING_ETHIC_WONDERS_5") },
    -- NEGATIVE
    { id = "CONQUEST_10", category = "NEGATIVE", title = "Bloodied Crown",
      conditionText = "Cities conquered[NEWLINE]{p}/10",
      effectText = "-10 [ICON_HAPPINESS_4] Happiness",
      target = 10, metric = function(f) return f.conquered end,
      capitalBuilding = ID("BUILDING_ETHIC_CONQUEST_UNHAPPY") },
    { id = "OVERREACH", category = "NEGATIVE", title = "Imperial Overreach",
      conditionText = "Cities[NEWLINE]{p}/15",
      effectText = "+5% Social Policy[NEWLINE]cost",
      target = 15, metric = function(f) return f.cities end,
      capitalBuilding = ID("BUILDING_ETHIC_OVERREACH") },
    { id = "UNREST", category = "NEGATIVE", title = "Civil Unrest",
      conditionText = "Unhappiness deficit[NEWLINE]{p}/1",
      effectText = "-10% [ICON_PRODUCTION] Production[NEWLINE]per city",
      target = 1, metric = function(f) return (f.happiness and math.max(0, -f.happiness)) end,
      building = ID("BUILDING_ETHIC_UNREST") },
    { id = "PUPPETS", category = "NEGATIVE", title = "Restless Subjects",
      conditionText = "Puppet cities[NEWLINE]{p}/4",
      effectText = "-4 [ICON_HAPPINESS_4] Happiness",
      target = 4, metric = function(f) return f.puppets end,
      capitalBuilding = ID("BUILDING_ETHIC_PUPPETS") },
    { id = "PARIAH", category = "NEGATIVE", title = "Pariah State",
      conditionText = "Civs denouncing you[NEWLINE]{p}/2",
      effectText = "-8% [ICON_GOLD] Gold per city",
      target = 2, metric = function(f) return f.denouncedBy end,
      building = ID("BUILDING_ETHIC_PARIAH") },
    { id = "WARMONGER", category = "NEGATIVE", title = "War on All Sides",
      conditionText = "Major civs at war[NEWLINE]with you: {p}/3",
      effectText = "-1 [ICON_FOOD] Food per city",
      target = 3, metric = function(f) return f.wars end,
      building = ID("BUILDING_ETHIC_WARMONGER") },
};

-- Flat effect lists, built once, so syncing does not walk every definition field
local BuildingEffects, PromotionEffects = {}, {};
for i = 1, #EthicsDefs do
    local def = EthicsDefs[i];
    if def.building then
        BuildingEffects[#BuildingEffects + 1] = { ethic = def.id, id = def.building, capitalOnly = false };
    end
    if def.capitalBuilding then
        BuildingEffects[#BuildingEffects + 1] = { ethic = def.id, id = def.capitalBuilding, capitalOnly = true };
    end
    if def.promotion then
        PromotionEffects[#PromotionEffects + 1] = { ethic = def.id, id = def.promotion };
    end
end

local function IsValidPlayer(iPlayer, pPlayer)
    if iPlayer == nil or iPlayer < 0 or iPlayer >= MAX_MAJOR_CIVS then
        return false;
    end
    if not pPlayer then
        return false;
    end
    if not pPlayer:IsAlive() or not pPlayer:IsHuman() then
        return false;
    end
    return true;
end

local function DefaultState()
    return {
        peaceTurns = 0,
        warTurns = 0,
        conqueredCities = 0,
        lastEvalTurn = -1,
        active = {},
    };
end

-- Deterministic fixed-schema serialization (Lua 5.1 safe, no pairs(), no loadstring())
-- Format: peace|war|conquered|lastEval|id1=1,id2=0,...
local function SerializeState(state)
    local activeParts = {};
    for i = 1, #EthicsDefs do
        local id = EthicsDefs[i].id;
        activeParts[i] = id .. "=" .. (state.active[id] and "1" or "0");
    end
    return string.format(
        "%d|%d|%d|%d|%s",
        state.peaceTurns or 0,
        state.warTurns or 0,
        state.conqueredCities or 0,
        state.lastEvalTurn or -1,
        table.concat(activeParts, ",")
    );
end

local function DeserializeState(raw)
    local state = DefaultState();
    if type(raw) ~= "string" or raw == "" then
        return state;
    end
    local peace, war, conquered, lastEval, rest = string.match(
        raw, "^(%-?%d+)|(%-?%d+)|(%-?%d+)|(%-?%d+)|(.*)$"
    );
    if peace then
        state.peaceTurns = tonumber(peace) or 0;
        state.warTurns = tonumber(war) or 0;
        state.conqueredCities = tonumber(conquered) or 0;
        state.lastEvalTurn = tonumber(lastEval) or -1;
        if rest and rest ~= "" then
            for id, val in string.gmatch(rest, "([^,=]+)=([01])") do
                state.active[id] = (val == "1");
            end
        end
    end
    return state;
end

-- ScriptData is one string shared by every mod, so only touch our tagged block.
-- No Lua-side cache: the saved string is the single source of truth on every machine.
local TAG_OPEN, TAG_CLOSE = "[ETHICS]", "[/ETHICS]";

local function SplitScriptData(raw)
    if type(raw) ~= "string" or raw == "" then return "", "", ""; end
    local a, b = string.find(raw, TAG_OPEN, 1, true);
    if a then
        local c, d = string.find(raw, TAG_CLOSE, b + 1, true);
        if c then
            return string.sub(raw, 1, a - 1), string.sub(raw, b + 1, c - 1), string.sub(raw, d + 1);
        end
    end
    -- data written by the previous version of this script (untagged)
    if string.find(raw, "^%-?%d+|%-?%d+|%-?%d+|%-?%d+|[%u%d_=,]*$") then
        return "", raw, "";
    end
    return raw, "", "";
end

local function GetState(iPlayer, pPlayer)
    local _, body = SplitScriptData(pPlayer:GetScriptData());
    return DeserializeState(body);
end

local function SaveState(iPlayer, pPlayer, state)
    local before, _, after = SplitScriptData(pPlayer:GetScriptData());
    pPlayer:SetScriptData(before .. TAG_OPEN .. SerializeState(state) .. TAG_CLOSE .. after);
end

local function IsPlayerAtWar(iPlayer, pPlayer)
    local pTeam = Teams[pPlayer:GetTeam()];
    if not pTeam then return false; end
    for iOther = 0, MAX_MAJOR_CIVS - 1 do
        if iOther ~= iPlayer then
            local pOther = Players[iOther];
            if pOther and pOther:IsAlive() and pTeam:IsAtWar(pOther:GetTeam()) then
                return true;
            end
        end
    end
    return false;
end

----------------------------------------------------------------------------
-- Facts: each value is read from synced game state ONCE per evaluation.
-- Collectors are read-only and isolated: if one fails, only the ethics that
-- depend on it freeze; nothing else breaks.
----------------------------------------------------------------------------
local function Flag(b) return b and 1 or 0; end

local FactCollectors = {
    { "state", function(f, iPlayer, pPlayer, state)
        f.peaceTurns, f.warTurns, f.conquered = state.peaceTurns, state.warTurns, state.conqueredCities;
    end },
    { "cities", function(f, iPlayer, pPlayer)
        local cities, population, maxPop, puppets, works = 0, 0, 0, 0, 0;
        for pCity in pPlayer:Cities() do
            local size = pCity:GetPopulation();
            cities, population = cities + 1, population + size;
            if size > maxPop then maxPop = size; end
            if pCity:IsPuppet() then puppets = puppets + 1; end
            works = works + pCity:GetNumGreatWorks();
        end
        f.cities, f.population, f.maxPop, f.puppets, f.greatWorks = cities, population, maxPop, puppets, works;
    end },
    { "units", function(f, iPlayer, pPlayer)
        local units, navy = 0, 0;
        for pUnit in pPlayer:Units() do
            if pUnit:IsCombatUnit() then
                units = units + 1;
                if pUnit:GetDomainType() == DOMAIN_SEA then navy = navy + 1; end
            end
        end
        f.units, f.navy = units, navy;
    end },
    { "minors", function(f, iPlayer)
        local allies, friends = 0, 0;
        for iMinor = MAX_MAJOR_CIVS, MAX_CIV_PLAYERS - 1 do
            local pMinor = Players[iMinor];
            if pMinor and pMinor:IsAlive() and pMinor:IsMinorCiv() then
                if pMinor:GetAlly() == iPlayer then allies = allies + 1; end
                if pMinor:IsFriends(iPlayer) then friends = friends + 1; end
            end
        end
        f.allies, f.minorFriends = allies, friends;
    end },
    { "diplomacy", function(f, iPlayer, pPlayer)
        local iTeam = pPlayer:GetTeam();
        local pTeam = Teams[iTeam];
        local met, wars, friends, denounced, embassies, borders, pacts, research = 0, 0, 0, 0, 0, 0, 0, 0;
        for iOther = 0, MAX_MAJOR_CIVS - 1 do
            local pOther = Players[iOther];
            if iOther ~= iPlayer and pOther and pOther:IsAlive() and pOther:GetTeam() ~= iTeam then
                local iOtherTeam = pOther:GetTeam();
                if pTeam:IsHasMet(iOtherTeam) then
                    met = met + 1;
                    if pTeam:IsAtWar(iOtherTeam) then wars = wars + 1; end
                    if pPlayer:IsDoF(iOther) then friends = friends + 1; end
                    if pOther:IsDenouncedPlayer(iPlayer) then denounced = denounced + 1; end
                    if pTeam:IsHasEmbassyAtTeam(iOtherTeam) then embassies = embassies + 1; end
                    if Teams[iOtherTeam]:IsAllowsOpenBordersToTeam(iTeam) then borders = borders + 1; end
                    if pTeam:IsDefensePact(iOtherTeam) then pacts = pacts + 1; end
                    if pTeam:IsHasResearchAgreement(iOtherTeam) then research = research + 1; end
                end
            end
        end
        f.met, f.wars, f.friends, f.denouncedBy = met, wars, friends, denounced;
        f.embassies, f.openBorders, f.defPacts, f.researchPacts = embassies, borders, pacts, research;
    end },
    { "artists", function(f, _, p)
        local n, id = 0, ID("SPECIALIST_ARTIST");
        for pCity in p:Cities() do n = n + pCity:GetSpecialistCount(id); end
        f.artists = n;
    end },
    { "writers", function(f, _, p)
        local n, id = 0, ID("SPECIALIST_WRITER");
        for pCity in p:Cities() do n = n + pCity:GetSpecialistCount(id); end
        f.writers = n;
    end },
    { "scientists", function(f, _, p)
        local n, id = 0, ID("SPECIALIST_SCIENTIST");
        for pCity in p:Cities() do n = n + pCity:GetSpecialistCount(id); end
        f.scientists = n;
    end },
    { "engineers", function(f, _, p)
        local n, id = 0, ID("SPECIALIST_ENGINEER");
        for pCity in p:Cities() do n = n + pCity:GetSpecialistCount(id); end
        f.engineers = n;
    end },
    { "science",     function(f, _, p) f.science = p:GetScience(); end },
    { "culture",     function(f, _, p) f.culture = p:GetTotalJONSCulturePerTurn(); end },
    { "tourism",     function(f, _, p) f.tourism = p:GetTourism(); end },
    { "influential", function(f, _, p) f.influential = p:GetNumCivsInfluentialOn(); end },
    { "policies",    function(f, _, p) f.policies = p:GetNumPolicies(); end },
    { "branches",    function(f, _, p) f.branches = p:GetNumPolicyBranchesFinished(); end },
    { "wonders",     function(f, _, p) f.wonders = p:GetNumWorldWonders(); end },
    { "pantheon",    function(f, _, p) f.pantheon = Flag(p:HasCreatedPantheon()); end },
    { "religion",    function(f, _, p) f.religion = Flag(p:HasCreatedReligion()); end },
    { "goldenAge",   function(f, _, p) f.goldenAge = Flag(p:IsGoldenAge()); end },
    { "happiness",   function(f, _, p) f.happiness = p:GetExcessHappiness(); end },
    { "gold",        function(f, _, p) f.gold = p:GetGold(); end },
    { "goldRate",    function(f, _, p) f.goldRate = p:CalculateGoldRate(); end },
    { "tradeRoutes", function(f, _, p) f.tradeRoutes = p:GetNumInternationalTradeRoutesUsed(); end },
};

local reported = {}; -- log each failure once, never every turn
local function ReportOnce(key, err)
    if not reported[key] then
        reported[key] = true;
        print("Ethics: " .. key .. " failed: " .. tostring(err));
    end
end

local function GatherFacts(iPlayer, pPlayer, state)
    local facts = {};
    for i = 1, #FactCollectors do
        local entry = FactCollectors[i];
        local ok, err = pcall(entry[2], facts, iPlayer, pPlayer, state);
        if not ok then ReportOnce("fact " .. entry[1], err); end
    end
    return facts;
end

local function Measure(def, facts)
    local ok, value = pcall(def.metric, facts);
    if ok and type(value) == "number" then return value; end
    if not ok then ReportOnce("metric " .. def.id, value); end
    return nil;
end

----------------------------------------------------------------------------
-- Effects
----------------------------------------------------------------------------
local function SyncAllEffectsForCity(pCity, state)
    if not pCity or not state then return; end
    local bCapital = pCity:IsCapital();
    for i = 1, #BuildingEffects do
        local effect = BuildingEffects[i];
        local count = (state.active[effect.ethic] == true and (bCapital or not effect.capitalOnly)) and 1 or 0;
        if pCity:GetNumRealBuilding(effect.id) ~= count then
            pCity:SetNumRealBuilding(effect.id, count);
        end
    end
end

local function SyncAllEffectsForUnit(pUnit, state)
    if not pUnit or not state or not pUnit:IsCombatUnit() then return; end
    for i = 1, #PromotionEffects do
        local effect = PromotionEffects[i];
        local bActive = state.active[effect.ethic] == true;
        if pUnit:IsHasPromotion(effect.id) ~= bActive then
            pUnit:SetHasPromotion(effect.id, bActive);
        end
    end
end

-- Idempotent: only writes what differs, so it also repairs gifted cities/units,
-- moved capitals and anything missed earlier.
local function SyncEmpire(pPlayer, state)
    for pCity in pPlayer:Cities() do
        SyncAllEffectsForCity(pCity, state);
    end
    for pUnit in pPlayer:Units() do
        SyncAllEffectsForUnit(pUnit, state);
    end
end

local function BuildSnapshot(pPlayer, state)
    local items = {};
    local facts = GatherFacts(pPlayer:GetID(), pPlayer, state);
    for i = 1, #EthicsDefs do
        local def = EthicsDefs[i];
        local progress = Measure(def, facts) or 0;
        items[i] = {
            id = def.id,
            icon = EthicsIcons[def.id],
            category = def.category,
            title = def.title,
            conditionText = def.conditionText,
            effectText = def.effectText,
            progress = progress,
            target = def.target,
            active = state.active[def.id] == true,
        };
    end
    return {
        interval = EthicsConfig.EVAL_INTERVAL,
        lastEvalTurn = state.lastEvalTurn,
        peaceTurns = state.peaceTurns,
        warTurns = state.warTurns,
        conqueredCities = state.conqueredCities,
        categories = EthicsConfig.CATEGORIES,
        items = items,
    };
end

-- Maintenance discounts: hand back part of the unit upkeep as gold each turn.
-- The naval share is estimated from the fraction of military units that are ships.
local function RefundMaintenance(iPlayer, pPlayer, state)
    local bAll, bNavy = state.active.ARMY_15, state.active.ADMIRALTY;
    if not bAll and not bNavy then return; end
    local cost = pPlayer:CalculateUnitCost();
    local share = bAll and 0.25 or 0;
    if bNavy then
        local f = GatherFacts(iPlayer, pPlayer, state);
        if f.units and f.units > 0 then share = share + 0.25 * f.navy / f.units; end
    end
    pPlayer:ChangeGold(math.floor(cost * share));
end

local function OnPlayerDoTurn(iPlayer)
    local pPlayer = (iPlayer ~= nil) and Players[iPlayer] or nil;
    if not IsValidPlayer(iPlayer, pPlayer) then return; end

    local state = GetState(iPlayer, pPlayer);
    if IsPlayerAtWar(iPlayer, pPlayer) then
        state.warTurns = state.warTurns + 1;
        state.peaceTurns = 0;
    else
        state.peaceTurns = state.peaceTurns + 1;
        state.warTurns = 0;
    end

    local iTurn = Game.GetGameTurn();
    local interval = math.max(1, math.floor(tonumber(EthicsConfig.EVAL_INTERVAL) or 10));
    if iTurn % interval == 0 then
        state.lastEvalTurn = iTurn;
        local facts = GatherFacts(iPlayer, pPlayer, state);
        for i = 1, #EthicsDefs do
            local def = EthicsDefs[i];
            local value = Measure(def, facts);
            if value then
                state.active[def.id] = (value >= def.target);
            end
        end
    end

    SaveState(iPlayer, pPlayer, state);
    SyncEmpire(pPlayer, state);
    RefundMaintenance(iPlayer, pPlayer, state);
    if iPlayer == Game.GetActivePlayer() then
        LuaEvents.EthicsStateUpdated(iPlayer, BuildSnapshot(pPlayer, state));
    end
end

local function OnCityFounded(iPlayer, iCityX, iCityY)
    local pPlayer = (iPlayer ~= nil) and Players[iPlayer] or nil;
    if not IsValidPlayer(iPlayer, pPlayer) then return; end
    local pPlot = Map.GetPlot(iCityX, iCityY);
    local pCity = pPlot and pPlot:GetPlotCity() or nil;
    if pCity then
        SyncAllEffectsForCity(pCity, GetState(iPlayer, pPlayer));
    end
end

local function OnCityCaptureComplete(iOldOwner, bIsCapital, iX, iY, iNewOwner, iPop, bConquest)
    local pNewOwner = (iNewOwner ~= nil) and Players[iNewOwner] or nil;
    if IsValidPlayer(iNewOwner, pNewOwner) then
        local state = GetState(iNewOwner, pNewOwner);
        if bConquest then
            state.conqueredCities = state.conqueredCities + 1;
            SaveState(iNewOwner, pNewOwner, state);
        end
        SyncEmpire(pNewOwner, state);
    end
    -- the loser's capital may have moved
    local pOldOwner = (iOldOwner ~= nil) and Players[iOldOwner] or nil;
    if IsValidPlayer(iOldOwner, pOldOwner) then
        SyncEmpire(pOldOwner, GetState(iOldOwner, pOldOwner));
    end
end

-- GameEvents run identically on every machine; Events.SerialEvent* are local
-- graphics events and must never change game state.
local function OnCityTrained(iPlayer, iCityID, iUnitID)
    local pPlayer = (iPlayer ~= nil) and Players[iPlayer] or nil;
    if not IsValidPlayer(iPlayer, pPlayer) then return; end
    local pUnit = (iUnitID ~= nil) and pPlayer:GetUnitByID(iUnitID) or nil;
    if pUnit then
        SyncAllEffectsForUnit(pUnit, GetState(iPlayer, pPlayer));
    end
end

local function Safe(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...);
        if not ok then print("Ethics: error in " .. name .. ": " .. tostring(err)); end
    end
end

GameEvents.PlayerDoTurn.Add(Safe("PlayerDoTurn", OnPlayerDoTurn));
GameEvents.PlayerCityFounded.Add(Safe("PlayerCityFounded", OnCityFounded));
GameEvents.CityCaptureComplete.Add(Safe("CityCaptureComplete", OnCityCaptureComplete));
GameEvents.CityTrained.Add(Safe("CityTrained", OnCityTrained));

LuaEvents.EthicsRequestState.Add(function()
    local iActive = Game.GetActivePlayer();
    local pPlayer = (iActive ~= nil) and Players[iActive] or nil;
    if IsValidPlayer(iActive, pPlayer) then
        LuaEvents.EthicsStateUpdated(iActive, BuildSnapshot(pPlayer, GetState(iActive, pPlayer)));
    end
end);