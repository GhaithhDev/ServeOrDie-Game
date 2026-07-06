--[[
	TablesService

	Owns every table's state. Customers are dumb instances moved around by this
	service — they never know their own state, matching BaseZombieService's
	registry-of-per-instance-state shape (`_tables[model] = state`), just keyed
	by table Model instead of zombie Model.

	States:
	  Idle                 -> HostCustomer seats a customer, enters Occupied.
	  Occupied             -> entered/exited synchronously inside HostCustomer:
	                          the customer is spawned already seated (no travel),
	                          then immediately falls into WaitingOrderDelivery.
	  WaitingOrderDelivery -> an order is created via OrdersService.CreateOrder;
	                          OrdersService reports back via OnOrderDelivered
	                          (tip awarded, back to Idle) or OnOrderExpired
	                          (customer becomes a zombie, back to Idle).
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local TablesConfig = require(ReplicatedStorage.Shared.Configs.Tables.TablesConfig)
local TableRingConfig = require(ReplicatedStorage.Shared.Configs.Tables.TableRingConfig)
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)

--//Packages
local Trove = require(ReplicatedStorage.Shared.Packages.Trove)

--//Assets
local ServerTableTemplate = ReplicatedStorage.Shared.Assets.Table.ServerTableTemplate

local TablesService = {}
TablesService._tables = {} -- [Model] = state
TablesService._surfaceToTable = {} -- [BasePart] = Model

local nextTableIndex = 0 -- how many tables exist so far (pre-placed + spawned), for naming + ring-slot assignment

local OrdersService = nil
local BaseZombieService = nil
local AppointmentService = nil
local DragFoodService = nil
local spawningEnabled = true

-- Logging
local DEBUG = false -- master switch: state transitions, order items, spawn/release

------------------------------------------------------------------------
-- LOGGING
------------------------------------------------------------------------

local function log(state, msg: string)
	if DEBUG then
		print(("[%s] %s"):format(state.tag, msg))
	end
end

-- Change state.mode, logging the transition only when it actually changes.
local function setMode(state, newMode: string, reason: string?)
	if state.mode ~= newMode then
		log(state, ("STATE: %s -> %s%s"):format(
			tostring(state.mode), newMode, reason and (" (" .. reason .. ")") or ""))
		state.mode = newMode
	end
end

local function formatItems(items: { [string]: number }): string
	local parts = {}
	for food, count in pairs(items) do
		table.insert(parts, count .. "x " .. food)
	end
	return table.concat(parts, ", ")
end

------------------------------------------------------------------------
-- HELPERS
------------------------------------------------------------------------

local function getCustomersFolder(): Folder?
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local assets = shared and shared:FindFirstChild("Assets")
	local npcs = assets and assets:FindFirstChild("NPCs")
	return npcs and npcs:FindFirstChild("Customers") :: Folder?
end

local function getOrCreateFolder(parent: Instance, name: string): Folder
	local folder = parent:FindFirstChild(name)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = name
		folder.Parent = parent
	end
	return folder :: Folder
end

local function getSpawnsFolder(): Folder
	return getOrCreateFolder(workspace, "Spawns")
end

local function getCustomersRuntimeFolder(): Folder
	return getOrCreateFolder(getSpawnsFolder(), "Customers")
end

-- Seat:Sit() parents a "SeatWeld" either onto the seat or the sitting
-- character's root part; setting Humanoid.Sit = false doesn't reliably clean
-- it up before we reparent the model, which otherwise leaves the waiter
-- visually yanked back toward its old seat.
local function destroySeatWeld(seat: Seat, character: Model)
	local weld = seat:FindFirstChild("SeatWeld")
	if not weld then
		local root = character:FindFirstChild("HumanoidRootPart")
		weld = root and root:FindFirstChild("SeatWeld")
	end
	if weld then
		weld:Destroy()
	end
end

-- The established "non-player friendly NPC" folder -- BaseZombieService
-- already excludes it from LOS/candidate scans, no new folder needed.
local function getAlliesRuntimeFolder(): Folder
	return getOrCreateFolder(getSpawnsFolder(), "Allies")
end

-- Flattens TableRingConfig.Levels into a single ordered list of slots (level
-- 1's slots first, then level 2's, ...), computed fresh each call so it
-- always reflects the dome's current position. Returns nil once slotIndex
-- (0-based) runs past every configured level.
local function getRingSlotCFrame(slotIndex: number): CFrame?
	local dome = workspace:FindFirstChild("DomeShield")
	local domeCenter = dome and dome.Position or Vector3.zero

	local remaining = slotIndex
	for _, level in TableRingConfig.Levels do
		if remaining < level.slots then
			local angle = (remaining / level.slots) * (2 * math.pi)
			local pos = domeCenter + Vector3.new(math.cos(angle) * level.radius, 0, math.sin(angle) * level.radius)
			local lookTarget = Vector3.new(domeCenter.X, pos.Y, domeCenter.Z)
			return CFrame.new(pos, lookTarget)
		end
		remaining -= level.slots
	end

	return nil
end

-- A Model qualifies as a table iff it has Functional.Seat (a Seat) and
-- Functional.DeliverOrderArea (a BasePart).
local function qualifiesAsTable(model: Instance): (Seat?, BasePart?)
	if not model:IsA("Model") then
		return nil
	end
	local functional = model:FindFirstChild("Functional")
	if not functional then
		return nil
	end
	local seat = functional:FindFirstChild("Seat")
	local deliverArea = functional:FindFirstChild("DeliverOrderArea")
	if not (seat and seat:IsA("Seat")) then
		return nil
	end
	if not (deliverArea and deliverArea:IsA("BasePart")) then
		return nil
	end
	return seat, deliverArea
end

local function registerTable(model: Model, seat: Seat, deliverArea: BasePart)
	deliverArea:SetAttribute(SHARED_NAMES.Attributes.DELIVERY_SURFACE_ATTRIBUTE, true)
	deliverArea:SetAttribute(SHARED_NAMES.Attributes.FOOD_SURFACE_ATTRIBUTE, true)
	local state = {
		table = model,
		seat = seat,
		tag = model.Name,

		mode = TablesConfig.States.Idle,
		customer = nil,
		orderId = nil,

		trove = Trove.new(),
	}

	TablesService._tables[model] = state
	TablesService._surfaceToTable[deliverArea] = model

	log(state, "REGISTERED (Idle)")
end

local function resolveCustomerModel(customerOrName): Model?
	if typeof(customerOrName) == "string" then
		local customersFolder = getCustomersFolder()
		local template = customersFolder and customersFolder:FindFirstChild(customerOrName)
		if not template then
			warn("TablesService: no customer template named", customerOrName)
			return nil
		end
		return template:Clone()
	elseif typeof(customerOrName) == "Instance" and customerOrName:IsA("Model") then
		return customerOrName
	end
	return nil
end

local function enterWaitingOrderDelivery(state)
	local duration = math.random(TablesConfig.ORDER_DURATION_MIN, TablesConfig.ORDER_DURATION_MAX)
	local orderId, items = OrdersService.CreateOrder(state.table, duration)
	state.orderId = orderId

	setMode(state, TablesConfig.States.WaitingOrderDelivery, "order created")
	log(state, ("ORDER: %s (expires in %ds)"):format(formatItems(items), duration))
end

-- Single exit path for delivered/expired/died outcomes.
local function releaseCustomer(state, becomeZombie: boolean, reason: string)
	state.orderId = nil

	if state.customer then
		if becomeZombie and BaseZombieService then
			BaseZombieService.AddZombie(state.customer:GetPivot())
		end
		state.customer:Destroy()
		state.customer = nil
	end

	state.trove:Clean()
	setMode(state, TablesConfig.States.Idle, reason)
end

-- Order served: hand off to AppointmentService instead of releasing the
-- customer immediately -- the delivering player's UI choice (bigger tip vs.
-- recruiting the customer as a waiter) decides the actual outcome.
local function handleOrderServed(state, player: Player)
	setMode(state, TablesConfig.States.AwaitingAppointment, "order served, awaiting appointment")
	AppointmentService.RequestAppointment(state.table, state.customer, player)
end

local function startCustomerSpawnLoop()
	task.spawn(function()
		while task.wait(TablesConfig.CUSTOMER_SPAWN_INTERVAL) and spawningEnabled do
			local customersFolder = getCustomersFolder()
			if not customersFolder then
				continue
			end

			local templates = customersFolder:GetChildren()
			if #templates == 0 then
				continue
			end

			for table, state in TablesService._tables do
				if state.mode == TablesConfig.States.Idle then
					local template = templates[math.random(1, #templates)]
					TablesService.HostCustomer(table, template.Name)
				end
			end
		end
	end)
end

------------------------------------------------------------------------
-- SERVICE
------------------------------------------------------------------------

function TablesService.Init()
	local tablesFolder = workspace:FindFirstChild("Tables")
	if not tablesFolder then
		warn("TablesService: workspace.Tables not found")
		return
	end

	for _, child in ipairs(tablesFolder:GetChildren()) do
		local seat, deliverArea = qualifiesAsTable(child)
		if seat and deliverArea then
			registerTable(child, seat, deliverArea)
			nextTableIndex += 1
		else
			warn("TablesService: skipping non-qualifying table entry", child:GetFullName())
		end
	end
end

function TablesService.Start(Services)
	OrdersService = Services.OrdersService
	BaseZombieService = Services.BaseZombieService
	AppointmentService = Services.AppointmentService
	DragFoodService = Services.DragFoodService

	startCustomerSpawnLoop()
end

function TablesService.HostCustomer(table: Model, customerOrName): boolean
	local state = TablesService._tables[table]
	if not state or state.mode ~= TablesConfig.States.Idle then
		return false
	end

	local customerModel = resolveCustomerModel(customerOrName)
	if not customerModel then
		return false
	end

	local humanoid = customerModel:FindFirstChildOfClass("Humanoid")
	if not humanoid then
		warn("TablesService: customer model has no Humanoid", customerModel:GetFullName())
		customerModel:Destroy()
		return false
	end

	customerModel.Parent = getCustomersRuntimeFolder()
	state.customer = customerModel
	setMode(state, TablesConfig.States.Occupied, "hosting " .. customerModel.Name)

	state.trove:Connect(humanoid.Died, function()
		releaseCustomer(state, false, "customer died")
	end)

	customerModel:PivotTo(state.seat.CFrame)
	state.seat:Sit(humanoid)

	enterWaitingOrderDelivery(state)
	return true
end

function TablesService.OnOrderDelivered(table: Model, player: Player)
	local state = TablesService._tables[table]
	if not state or state.mode ~= TablesConfig.States.WaitingOrderDelivery then
		return
	end
	handleOrderServed(state, player)
end

function TablesService.OnOrderExpired(table: Model)
	local state = TablesService._tables[table]
	if not state or state.mode ~= TablesConfig.States.WaitingOrderDelivery then
		return
	end
	releaseCustomer(state, true, "order expired")
end

-- Today's old behavior verbatim: destroy the customer, back to Idle. Guarded
-- on AwaitingAppointment (not just state existing) so a stale/late-resolving
-- appointment can't act on a table that's already moved on -- e.g. match end
-- or the customer dying reset it back to Idle (and possibly re-hosted a new
-- customer) while the appointment was still pending.
function TablesService.ResolveAppointment_NoAppoint(table: Model)
	local state = TablesService._tables[table]
	if not state or state.mode ~= TablesConfig.States.AwaitingAppointment then
		return
	end
	releaseCustomer(state, false, "no appoint")
end

-- Hands off the *live* customer instead of destroying it: releases it from
-- its seat and reparents it into workspace.Spawns.Allies for whichever
-- appointed role (WaiterService, EngineerService, ...) takes over from here.
-- state.trove:Clean() correctly disconnects the Humanoid.Died -> releaseCustomer
-- hook from HostCustomer -- that death is no longer this table's concern once
-- it's an ally.
--
-- Guarded on AwaitingAppointment for the same reason as ResolveAppointment_NoAppoint:
-- without it, a stale/late-resolving appointment could hand off whatever new
-- customer has since been re-hosted at this table, mid-order.
function TablesService.ResolveAppointment_Ally(table: Model): Model?
	local state = TablesService._tables[table]
	if not state or state.mode ~= TablesConfig.States.AwaitingAppointment or not state.customer then
		return nil
	end

	local customer = state.customer
	local humanoid = customer:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.Sit = false
	end
	destroySeatWeld(state.seat, customer)

	-- Customers default to whatever collision group keeps them contained at
	-- their table; the ally now needs to walk freely (including through
	-- the dome shield) exactly like a player does.
	DragFoodService.SetDomePassthroughCollision(customer)

	customer.Parent = getAlliesRuntimeFolder()

	state.customer = nil
	state.orderId = nil
	state.trove:Clean()
	setMode(state, TablesConfig.States.Idle, "handed off as ally")

	return customer
end

-- Spawns tables (cloned from ServerTableTemplate, placed on the next unused
-- TableRingConfig ring slot) until the total registered count reaches count.
-- Never removes tables if count is lower than what already exists -- days
-- only ever grow the table count.
function TablesService.EnsureTableCount(count: number)
	local tablesFolder = getOrCreateFolder(workspace, "Tables")

	while nextTableIndex < count do
		local slotCFrame = getRingSlotCFrame(nextTableIndex)
		if not slotCFrame then
			warn("TablesService: ran out of configured ring levels for table", nextTableIndex + 1)
			break
		end

		local tableModel = ServerTableTemplate:Clone()
		nextTableIndex += 1
		tableModel.Name = "Table" .. nextTableIndex
		tableModel.Parent = tablesFolder
		tableModel:PivotTo(slotCFrame)

		local seat, deliverArea = qualifiesAsTable(tableModel)
		if seat and deliverArea then
			registerTable(tableModel, seat, deliverArea)
		else
			warn("TablesService: spawned table doesn't qualify", tableModel:GetFullName())
		end
	end
end

function TablesService.GetTableByDeliverySurface(part: BasePart): Model?
	return TablesService._surfaceToTable[part]
end

function TablesService.GetTableState(table: Model): string?
	local state = TablesService._tables[table]
	return state and state.mode
end

function TablesService.StopCustomerSpawning()
	spawningEnabled = false
end

function TablesService.ResetAllTables()
	for _, state in TablesService._tables do
		if state.mode ~= TablesConfig.States.Idle then
			releaseCustomer(state, false, "match ended")
		end
	end
end

return TablesService
