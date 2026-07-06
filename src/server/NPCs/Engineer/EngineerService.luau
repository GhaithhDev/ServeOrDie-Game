--[[
	EngineerService

	An appointed engineer is the served customer's own model, re-costumed
	(hat swapped for a hard hat) and repurposed: walk to a free spot around
	the dome and repair it from there, indefinitely, until it dies. Built on
	PathfindingAgent for movement/spawn-despawn/loop plumbing (identical
	primitives BaseZombieService/WaiterService use); only the walk-then-settle
	decision logic below is engineer-specific.

	States: WalkingToSpot -> Repairing
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Packages
local PathfindingAgent = require(script.Parent.Parent.PathfindingAgent)

--//Configs
local EngineerConfig = require(ReplicatedStorage.Shared.Configs.Engineer.EngineerConfig)
local DomeConfig = require(ReplicatedStorage.Shared.Configs.Dome.DomeConfig)

--//Assets
local EngineerHardHat = ReplicatedStorage.Shared.Assets.NPCs.Engineer.TBCHardHat

local EngineerService = {}
EngineerService._engineers = {} -- [Model] = state

local DomeService = nil
local AnimationService = nil

local nextEngineerId = 0

local DEBUG = true

local function log(state, msg: string)
	if DEBUG then
		print(("[%s] %s"):format(state.tag, msg))
	end
end

local function setMode(state, newMode: string, reason: string?)
	if state.mode ~= newMode then
		log(state, ("STATE: %s -> %s%s"):format(
			tostring(state.mode), newMode, reason and (" (" .. reason .. ")") or ""))
		state.mode = newMode
	end
end

------------------------------------------------------------------------
-- HELPERS
------------------------------------------------------------------------

local function buildLosParams(engineerModel: Model): RaycastParams
	return PathfindingAgent.BuildLosParams(engineerModel, PathfindingAgent.BuildDefaultExcludeList())
end

local function arrivedAt(state, pos: Vector3): boolean
	local rootPosition = state.root.Position
	return (Vector3.new(rootPosition.X,0,rootPosition.Z) - Vector3.new(pos.X,0,pos.Z)).Magnitude <= EngineerConfig.ARRIVE_EPSILON
end

-- Swaps whatever's currently in the hat slot (found by attachment name, not
-- AccessoryType -- TBCHardHat itself is tagged Unknown, so filtering on
-- AccessoryType would miss it) for the engineer's hard hat, leaving other
-- accessories (glasses, chains, ...) untouched.
local function equipHardHat(customerModel: Model)
	for _, child in customerModel:GetChildren() do
		if child:IsA("Accessory") then
			local handle = child:FindFirstChild("Handle")
			if handle and handle:FindFirstChild("HatAttachment") then
				child:Destroy()
			end
		end
	end

	local humanoid = customerModel:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid:AddAccessory(EngineerHardHat:Clone())
	end
end

------------------------------------------------------------------------
-- THINK: refresh the approach target while walking; heal on interval once settled
------------------------------------------------------------------------

local function think(state)
	if state.mode == "WalkingToSpot" then
		-- Re-queried every tick (not just once at appointment time) so the
		-- engineer reroutes if this spot gets claimed by someone else, or a
		-- closer one opens up, before it actually arrives.
		state.targetCFrame = DomeService.GetFreeCFrameAroundDome(state.model) or state.targetCFrame

	elseif state.mode == "Repairing" then
		local now = os.clock()
		if now - state.lastHealTime >= DomeConfig.REPAIR_HEAL_INTERVAL then
			state.lastHealTime = now
			DomeService.Heal(DomeConfig.REPAIR_HEAL_AMOUNT)
			-- Players trigger this via an animation marker relayed by their own
			-- client (DomeRepairController -> RepairSoundMarker); the engineer
			-- has no client to relay through, so it just plays directly here,
			-- synced to the same heal tick instead of a marker frame.
			DomeService.PlayRepairSound()
		end
	end
end

-- Called once, right as the engineer arrives at its approach spot. Nothing
-- ever moves state.mode back to "WalkingToSpot", so the only thing that can
-- invalidate the delayed BuildingLoop below is death -- hence just the
-- state._alive guard, no mode re-check needed.
local function startRepairing(state)
	PathfindingAgent.StopPath(state)
	state.model:PivotTo(state.targetCFrame) -- clean final facing toward the dome
	state.lastHealTime = os.clock()
	setMode(state, "Repairing", "arrived at approach spot")

	if not AnimationService then
		return
	end
	AnimationService.Play(state.model, "StartBuilding", false, Enum.AnimationPriority.Action)
	task.delay(DomeConfig.REPAIR_START_ANIMATION_DURATION, function()
		if state._alive then
			AnimationService.Play(state.model, "BuildingLoop", true, Enum.AnimationPriority.Action)
		end
	end)
end

------------------------------------------------------------------------
-- LOCOMOTE: walk to the target; settle + start repairing on arrival
------------------------------------------------------------------------

local function locomote(state)
	local root = state.root
	if not root or not root.Parent then
		return
	end
	if state.mode ~= "WalkingToSpot" then
		print("engineer already repairing")
		return -- Repairing: stationary -- nothing to do here, healing happens in think()
	end
	state._losParams = buildLosParams(state.model)

	print("trying to walk to targetCFrame", state.targetCFrame)
	if not state.targetCFrame then
		return -- dome fully surrounded right now; think() keeps retrying
	end

	local targetPos = state.targetCFrame.Position
	if not arrivedAt(state, targetPos) then
		print("not yet arrived at targetPos", targetPos)
		PathfindingAgent.MoveToward(state, targetPos)
		return
	end

	startRepairing(state)
end

------------------------------------------------------------------------
-- SERVICE
------------------------------------------------------------------------

-- customerModel is already parented into workspace.Spawns.Allies by
-- TablesService.ResolveAppointment_Ally -- no cloning, no separate rig (the
-- customer template is R6, same as the dedicated Engineer template, so the
-- hard hat -- authored against a HatAttachment, not a specific rig -- welds
-- on cleanly via Humanoid:AddAccessory).
function EngineerService.AppointAsEngineer(customerModel: Model, ownerPlayer: Player): Model
	equipHardHat(customerModel)

	nextEngineerId += 1
	local id = nextEngineerId

	local state = PathfindingAgent.SpawnNPC({
		model = customerModel,
		tag = "Engineer_" .. id,
		registry = EngineerService._engineers,
		onDied = function(deadState)
			log(deadState, "DIED")
		end,
	})

	state.id = id
	state.mode = "WalkingToSpot"
	state.targetCFrame = DomeService.GetFreeCFrameAroundDome(state.model)
	state.lastHealTime = 0

	log(state, ("APPOINTED as engineer for %s"):format(ownerPlayer.Name))

	task.spawn(PathfindingAgent.RunLoop, state, think, locomote, EngineerConfig.THINK_INTERVAL, EngineerConfig.LOCOMOTE_STEP)

	return state.model
end

function EngineerService.RemoveAllEngineers()
	local models = {}
	for model in EngineerService._engineers do
		table.insert(models, model)
	end
	for _, model in models do
		local state = EngineerService._engineers[model]
		if state then
			PathfindingAgent.DespawnNPC(state, EngineerService._engineers)
		end
	end
end

function EngineerService.Start(Services)
	DomeService = Services.DomeService
	AnimationService = Services.AnimationService
end

return EngineerService
