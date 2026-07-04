--[[
	ActionLockController

	Client-side mutual-exclusion lock shared by every "hands busy" player
	action (Food, Gun, Dome repair): only one of them may be active at a
	time. Pure shared state, no Init/Start needed -- usable the instant it's
	required, so callers can grab it via Controllers.ActionLockController in
	their own Start(Controllers) without any ordering concerns.

	This is the client-side, instant-feedback half of the lock; the matching
	server-side ActionLockService is the authoritative half.
]]

local ActionLockController = {}

local currentAction: string? = nil

-- Fails only if a *different* action already holds the lock; re-acquiring
-- the same action (e.g. a caller that calls this defensively more than
-- once) always succeeds.
function ActionLockController.TryAcquire(actionName: string): boolean
	if currentAction and currentAction ~= actionName then
		return false
	end
	currentAction = actionName
	return true
end

-- No-ops if a different action currently holds the lock, so a stale/late
-- Release from an action that already lost the lock can't clear someone
-- else's.
function ActionLockController.Release(actionName: string)
	if currentAction == actionName then
		currentAction = nil
	end
end

function ActionLockController.GetCurrentAction(): string?
	return currentAction
end

return ActionLockController
