--[[
	ActionLockService

	Server-side, authoritative mutual-exclusion lock shared by every "hands
	busy" player action (Food, Gun, Dome repair): only one of them may be
	active per player at a time. Mirrors ActionLockController's client-side
	shape, keyed per-player, so a modified client can't bypass the
	client-side check by firing requests directly.

	Each system acquires/releases this at the exact point it already
	starts/stops its own action (see DragFoodService, FoodContainerService,
	GunService, DomeService) -- there's no separately-tracked notion of "is
	this action active" here that could drift out of sync with reality.
]]

local Players = game:GetService("Players")

local ActionLockService = {}

local currentAction: { [Player]: string } = {}

-- Fails only if a *different* action already holds the lock for this
-- player; re-acquiring the same action always succeeds.
function ActionLockService.TryAcquire(player: Player, actionName: string): boolean
	local existing = currentAction[player]
	if existing and existing ~= actionName then
		return false
	end
	currentAction[player] = actionName
	return true
end

-- No-ops if a different action currently holds this player's lock, so a
-- stale/late release from an action that already lost the lock can't clear
-- someone else's.
function ActionLockService.Release(player: Player, actionName: string)
	if currentAction[player] == actionName then
		currentAction[player] = nil
	end
end

function ActionLockService.GetCurrentAction(player: Player): string?
	return currentAction[player]
end

function ActionLockService.Init()
	Players.PlayerRemoving:Connect(function(player)
		currentAction[player] = nil
	end)
end

return ActionLockService
