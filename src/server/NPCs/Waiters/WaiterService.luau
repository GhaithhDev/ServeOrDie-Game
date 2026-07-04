--[[
	WaiterService

	An appointed waiter is the served customer's own model, repurposed: find a
	tray staged in the kitchen matching an active order, carry it to the
	table, then return home -- indefinitely, not a one-shot errand. Built on
	PathfindingAgent for movement/spawn-despawn/loop plumbing (identical
	primitives BaseZombieService uses); only the scan/deliver decision logic
	below is waiter-specific.

	States: WalkingToDome -> Scanning -> WalkingToTray -> CarryingToTable -> WalkingToDome
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Packages
local PathfindingAgent = require(script.Parent.Parent.PathfindingAgent)

--//Configs
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)
local WaitersConfig = require(ReplicatedStorage.Shared.Configs.Waiters.WaitersConfig)

--//Utils
local DirectionUtils = require(ReplicatedStorage.Shared.Utils.DirectionUtils)

local WaiterService = {}
WaiterService._waiters = {} -- [Model] = state

local DragFoodService = nil
local OrdersService = nil
local AppointmentService = nil

local nextWaiterId = 0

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
-- FOOD SURFACE CACHE (kitchen staging surfaces are static at runtime)
------------------------------------------------------------------------

local cachedSurfaces: { BasePart } = {}
local surfacesCached = false

local function cacheFoodSurfaces()
	if surfacesCached then
		return
	end
	surfacesCached = true
	for _, inst in workspace:GetDescendants() do
		if inst:IsA("BasePart")
			and inst:GetAttribute(SHARED_NAMES.Attributes.FOOD_SURFACE_ATTRIBUTE)
			and not inst:GetAttribute(SHARED_NAMES.Attributes.DELIVERY_SURFACE_ATTRIBUTE) then
			table.insert(cachedSurfaces, inst)
		end
	end
end

------------------------------------------------------------------------
-- HELPERS
------------------------------------------------------------------------

-- Just a sensible idle spot near the middle of the play area -- unlike
-- zombies, a waiter's whole job (kitchen staging surfaces -> tables) happens
-- entirely inside the dome, so it never needs the zombies' outside-the-
-- shield approach-point formula.
local function getHomePoint(): Vector3
	local dome = workspace:FindFirstChild("DomeShield")
	local center = (dome :: BasePart?) and (dome :: BasePart).Position or Vector3.zero
	local angle = math.random() * math.pi * 2
	local radius = math.random() * WaitersConfig.HOME_JITTER_RADIUS
	return center + Vector3.new(math.cos(angle) * radius, 0, math.sin(angle) * radius)
end

local function buildLosParams(waiterModel: Model): RaycastParams
	return PathfindingAgent.BuildLosParams(waiterModel, PathfindingAgent.BuildDefaultExcludeList())
end

-- Clears both directions of the tray<->surface occupancy link for whatever
-- surface the tray currently sits on, looked up from the tray itself -- so
-- callers never need to separately track/pass which surface a tray came
-- from (and a cleanup path can't clear the wrong one, or forget to clear it
-- at all because it didn't have that surface reference at hand).
local function clearSurfaceOccupancy(tray: Model)
	local surfaceValue = tray:FindFirstChild(SHARED_NAMES.ObjectValues.TRAY_SURFACE_VALUE_NAME)
	local surface = surfaceValue and (surfaceValue :: ObjectValue).Value
	if surface then
		local occupiedValue = (surface :: Instance):FindFirstChild(SHARED_NAMES.ObjectValues.TRAY_OCCUPIED_VALUE_NAME)
		if occupiedValue then
			(occupiedValue :: ObjectValue).Value = nil
		end
	end
	if surfaceValue then
		(surfaceValue :: ObjectValue).Value = nil
	end
end

-- The only FOOD_SURFACE part clearly meant as a staging/home spot by name.
local function getReadyOrderHolder(): BasePart?
	local kitchen = workspace:FindFirstChild("Kitchen")
	local holder = kitchen and kitchen:FindFirstChild("ReadyOrderHolder")
	return holder :: BasePart?
end

local function releaseClaim(tray: Model?)
	if tray then
		tray:SetAttribute(SHARED_NAMES.Attributes.WAITER_CLAIM_ATTRIBUTE, nil)
	end
end

-- Empty + reposition the one existing tray back onto its kitchen staging
-- spot -- there's no tray template anywhere in the game, so "respawn" is
-- always this, never a real spawn. Also clears whatever surface the tray
-- still thinks it's occupying: if the waiter died/got removed before ever
-- reaching the tray (still WalkingToTray), the tray never left its original
-- staging surface and that surface's occupancy was never cleared -- without
-- this, both the original surface AND the new ReadyOrderHolder spot would
-- claim to be occupied by the same tray, permanently blocking a player from
-- ever placing a tray back on the original surface.
local function resetTrayToKitchen(tray: Model, waiterModel: Model)
	DragFoodService.DetachTrayFromArm(tray, waiterModel)
	clearSurfaceOccupancy(tray)
	OrdersService.ClearTrayFoodItems(tray)
	local holder = getReadyOrderHolder()
	if holder then
		DragFoodService.SnapTrayOntoSurface(tray, holder)
	end
end

------------------------------------------------------------------------
-- THINK: scan for a matching tray while idle at the dome
------------------------------------------------------------------------

local function think(state)
	if state.mode ~= "Scanning" then
		return
	end

	for _, surfacePart in cachedSurfaces do
		local tray = DragFoodService.GetOccupyingTray(surfacePart)
		if tray
			and not tray:GetAttribute(SHARED_NAMES.Attributes.WAITER_CLAIM_ATTRIBUTE)
			and not tray:GetAttribute("DraggingPlayerId") then
			local trayItems = OrdersService.CountTrayItems(tray)
			local table_, order = OrdersService.FindMatchingOrder(trayItems)
			if table_ and order then
				-- Claimed at scan/decision time (before walking over), not just at
				-- physical pickup -- stops two waiters racing the same tray and stops
				-- a player grabbing a tray that's already spoken for.
				tray:SetAttribute(SHARED_NAMES.Attributes.WAITER_CLAIM_ATTRIBUTE, state.id)
				state.targetTray = tray
				state.targetTable = table_
				setMode(state, "WalkingToTray", "found matching tray")
				return
			end
		end
	end
end

------------------------------------------------------------------------
-- LOCOMOTE: move + arrival handling (state transitions happen here, driven
-- by arrival, since a waiter's destinations are fixed points, not moving
-- targets like a zombie's chase)
------------------------------------------------------------------------
local function getDeliveryPosition(state, table_: Model): Vector3?
	local functional = table_:FindFirstChild("Functional")
	local deliverArea : BasePart? = functional and functional:FindFirstChild("DeliverOrderArea")
	if not deliverArea then
		warn(("[WaiterService] table %s has no DeliverOrderArea"):format(table_.Name))
		return nil
	end
	local directionToDelivery = DirectionUtils.GetHorizontalDirection(state.root.Position, deliverArea.Position)
	local deliverySurfaceGround = deliverArea.Position - Vector3.new(0, deliverArea.Size.Y/2, 0)
	local offset = directionToDelivery * (WaitersConfig.DELIVERY_APPROACH_OFFSET + deliverArea.Size.X/2)
	local deliveryPos = deliverySurfaceGround - offset

	local tempPart = Instance.new("Part",workspace)
	tempPart.Anchored = true
	tempPart.CanCollide = false
	tempPart.Size = Vector3.new(1, 1, 1)
	tempPart.CFrame = CFrame.new(deliveryPos)
	
	return deliveryPos
end
local function arrivedAt(state, pos: Vector3): boolean
	local dist = (state.root.Position - pos).Magnitude
	log(state, ("distance left to reach target: " .. dist))
	return dist <= WaitersConfig.ARRIVE_EPSILON
end

local function locomote(state)
	local root = state.root
	if not root or not root.Parent then
		return
	end
	-- Rebuilt every tick rather than cached per-think like zombies: waiters
	-- are a handful of NPCs, not a horde, so this isn't perf-sensitive.
	state._losParams = buildLosParams(state.model)

	if state.mode == "WalkingToDome" then
		if arrivedAt(state, state.homePoint) then
			PathfindingAgent.StopPath(state)
			setMode(state, "Scanning", "arrived home")
		else
			PathfindingAgent.MoveToward(state, state.homePoint)
		end

	elseif state.mode == "Scanning" then
		-- idle in place; think() picks a target and switches modes

	elseif state.mode == "WalkingToTray" then
		local tray = state.targetTray
		if not tray or not tray.Parent or tray:GetAttribute(SHARED_NAMES.Attributes.WAITER_CLAIM_ATTRIBUTE) ~= state.id then
			state.targetTray = nil
			setMode(state, "Scanning", "tray no longer valid")
			return
		end

		local trayPos = tray:GetPivot().Position
		if arrivedAt(state, trayPos) then
			PathfindingAgent.StopPath(state)

			-- Re-validate fresh: contents may no longer match the current order
			-- state after the walk over.
			local trayItems = OrdersService.CountTrayItems(tray)
			local table_, order = OrdersService.FindMatchingOrder(trayItems)
			if not (table_ == state.targetTable and order) then
				releaseClaim(tray)
				state.targetTray = nil
				setMode(state, "Scanning", "order no longer matches on arrival")
				return
			end

			clearSurfaceOccupancy(tray)
			DragFoodService.AttachTrayToArm(tray, state.model)
			state.deliverPos = getDeliveryPosition(state, state.targetTable)
			setMode(state, "CarryingToTable", "picked up tray")
		else
			PathfindingAgent.MoveToward(state, trayPos)
		end

	elseif state.mode == "CarryingToTable" then
		local tray = state.targetTray
		local table_ = state.targetTable
		if not tray or not tray.Parent or not table_ or not table_.Parent then
			if tray then
				resetTrayToKitchen(tray, state.model)
				releaseClaim(tray)
			end
			state.targetTray = nil
			state.targetTable = nil
			state.homePoint = getHomePoint()
			setMode(state, "WalkingToDome", "tray or table gone")
			return
		end

		local functional = table_:FindFirstChild("Functional")
		local deliverArea = functional and functional:FindFirstChild("DeliverOrderArea")
		if not deliverArea then
			resetTrayToKitchen(tray, state.model)
			releaseClaim(tray)
			state.targetTray = nil
			state.targetTable = nil
			state.homePoint = getHomePoint()
			setMode(state, "WalkingToDome", "table has no delivery area")
			return
		end

		local deliverPos = state.deliverPos
		if arrivedAt(state, deliverPos) then
			PathfindingAgent.StopPath(state)

			-- Re-validate again: the order could've expired, or been delivered
			-- some other way, while walking over.
			local trayItems = OrdersService.CountTrayItems(tray)
			local matchTable, order = OrdersService.FindMatchingOrder(trayItems)
			if matchTable == table_ and order then
				local owner = AppointmentService.ResolveWaiterOwner(state.model)
				if owner then
					DragFoodService.DetachTrayFromArm(tray, state.model)
					OrdersService.DeliverOrder(owner, tray, table_)
					local holder = getReadyOrderHolder()
					if holder then
						DragFoodService.SnapTrayOntoSurface(tray, holder)
					end
				else
					resetTrayToKitchen(tray, state.model)
				end
			else
				resetTrayToKitchen(tray, state.model)
			end
			releaseClaim(tray)

			state.targetTray = nil
			state.targetTable = nil
			state.homePoint = getHomePoint()
			setMode(state, "WalkingToDome", "delivery resolved")
		else
			PathfindingAgent.MoveToward(state, deliverPos)
		end
	end
end

------------------------------------------------------------------------
-- SERVICE
------------------------------------------------------------------------

-- customerModel is already parented into workspace.Spawns.Allies by
-- TablesService.ResolveAppointment_Waiter -- no cloning, no separate carry
-- mechanic (the customer template is R6, same rig DragFoodService's carry
-- functions already target).
function WaiterService.AppointAsWaiter(customerModel: Model, ownerPlayer: Player): Model
	nextWaiterId += 1
	local id = nextWaiterId

	local state = PathfindingAgent.SpawnNPC({
		model = customerModel,
		tag = "Waiter_" .. id,
		registry = WaiterService._waiters,
		onDied = function(deadState)
			log(deadState, "DIED")
			if deadState.targetTray then
				resetTrayToKitchen(deadState.targetTray, deadState.model)
				releaseClaim(deadState.targetTray)
			end
			if AppointmentService then
				AppointmentService.OnWaiterRemoved(deadState.model)
			end
		end,
	})

	state.id = id
	state.mode = "WalkingToDome"
	state.targetTray = nil
	state.targetTable = nil
	state.homePoint = getHomePoint()

	log(state, ("APPOINTED as waiter for %s"):format(ownerPlayer.Name))

	task.spawn(PathfindingAgent.RunLoop, state, think, locomote, WaitersConfig.THINK_INTERVAL, WaitersConfig.LOCOMOTE_STEP)

	return state.model
end

function WaiterService.RemoveAllWaiters()
	local models = {}
	for model in WaiterService._waiters do
		table.insert(models, model)
	end
	for _, model in models do
		local state = WaiterService._waiters[model]
		if state then
			if state.targetTray then
				resetTrayToKitchen(state.targetTray, state.model)
				releaseClaim(state.targetTray)
			end
			if AppointmentService then
				AppointmentService.OnWaiterRemoved(model)
			end
			PathfindingAgent.DespawnNPC(state, WaiterService._waiters)
		end
	end
end

function WaiterService.Init()
	cacheFoodSurfaces()
end

function WaiterService.Start(Services)
	DragFoodService = Services.DragFoodService
	OrdersService = Services.OrdersService
	AppointmentService = Services.AppointmentService
end

return WaiterService
