-- CorruptionCore.lua  (gameplay; runs identically on every client)
-- Stateless: corruption is recomputed from game state and the hidden buildings are forced to the
-- desired value. No saved data, no randomness, no pairs() iteration.

include("CorruptionLib")
local C = CorruptionLib

local YIELD_BITS = { 1, 2, 4, 8, 16, 32 }   -- binary encoding of the % yield penalty
local HAPPY_BITS = { 1, 2, 4 }              -- binary encoding of the happiness penalty
local yieldIDs, happyIDs = {}, {}
local enabled = true

for i, bit in ipairs(YIELD_BITS) do
	yieldIDs[i] = GameInfoTypes["BUILDING_CORRUPTION_YIELD_" .. bit]
	if yieldIDs[i] == nil then enabled = false end
end
for i, bit in ipairs(HAPPY_BITS) do
	happyIDs[i] = GameInfoTypes["BUILDING_CORRUPTION_HAPPY_" .. bit]
	if happyIDs[i] == nil then enabled = false end
end
if not enabled then
	print("Corruption: dummy buildings missing from the database - script disabled.")
end

-- Report config typos once at load.
for i, e in ipairs(C.REDUCTION_TECHS) do
	if GameInfoTypes[e.Type] == nil then print("Corruption: unknown tech in config: " .. e.Type) end
end
for i, e in ipairs(C.REDUCTION_BUILDINGS) do
	if GameInfoTypes[e.Type] == nil then print("Corruption: unknown building in config: " .. e.Type) end
end

local function BitIsSet(value, bit)
	return (math.floor(value / bit) % 2) == 1
end

local function Apply(city, buildingID, want)
	if city:GetNumRealBuilding(buildingID) ~= want then
		city:SetNumRealBuilding(buildingID, want)
	end
end

-- Happiness is empire-wide, so it lives on exactly one city: the capital, else the lowest city ID.
local function FindHostCityID(player)
	local capital = player:GetCapitalCity()
	if capital ~= nil then return capital:GetID() end
	local lowest = nil
	for city in player:Cities() do
		local id = city:GetID()
		if lowest == nil or id < lowest then lowest = id end
	end
	return lowest
end

local function SyncPlayer(playerID)
	if not enabled then return end
	local player = Players[playerID]
	if player == nil then return end

	local yieldPenalty, happyPenalty = 0, 0
	if C.IsAffected(player) then
		local corruption = C.GetCorruptionForPlayer(player)
		yieldPenalty = C.GetYieldPenalty(corruption)
		happyPenalty = C.GetHappinessPenalty(corruption)
	end
	-- Unaffected / dead players fall through with zeros, which also strips leftover buildings.

	local hostID = (happyPenalty > 0) and FindHostCityID(player) or nil

	for city in player:Cities() do
		for i, bit in ipairs(YIELD_BITS) do
			Apply(city, yieldIDs[i], BitIsSet(yieldPenalty, bit) and 1 or 0)
		end
		local isHost = (hostID ~= nil and city:GetID() == hostID)
		for i, bit in ipairs(HAPPY_BITS) do
			Apply(city, happyIDs[i], (isHost and BitIsSet(happyPenalty, bit)) and 1 or 0)
		end
	end
end

-- Safety net: every player re-syncs at the start of their own turn.
local function OnPlayerDoTurn(playerID) SyncPlayer(playerID) end

-- Immediate updates (best effort; the per-turn sync fixes anything these miss).
local function OnCityFounded(playerID, x, y) SyncPlayer(playerID) end
local function OnCityCaptured(oldOwnerID, isCapital, x, y, newOwnerID)
	SyncPlayer(oldOwnerID)
	SyncPlayer(newOwnerID)
end
local function OnCityConstructed(playerID, cityID, buildingID) SyncPlayer(playerID) end
local function OnTechResearched(teamID, techID, change)
	for i = 0, GameDefines.MAX_MAJOR_CIVS - 1 do
		local p = Players[i]
		if p ~= nil and p:GetTeam() == teamID then SyncPlayer(i) end
	end
end

local function TryHook(eventName, fn)
	local ok, ev = pcall(function() return GameEvents[eventName] end)
	if ok and ev ~= nil and ev.Add ~= nil then
		ev.Add(fn)
	else
		print("Corruption: event not available: " .. eventName)
	end
end

TryHook("PlayerDoTurn", OnPlayerDoTurn)
TryHook("PlayerCityFounded", OnCityFounded)
TryHook("CityCaptureComplete", OnCityCaptured)
TryHook("CityConstructed", OnCityConstructed)
TryHook("TeamTechResearched", OnTechResearched)