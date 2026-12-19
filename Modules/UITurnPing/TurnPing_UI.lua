-- Add to your mod as an InGameUIAddin (UI context), or any UI-context script.
-- Fires when it becomes the active player's turn (after AI turns finish).
local lastTurn = -1
Events.ActivePlayerTurnStart.Add(function()
    local turn = Game.GetGameTurn()
    if turn ~= lastTurn then          -- once per turn
        lastTurn = turn
        print("CIV_TURN_READY " .. turn)
    end
end)
