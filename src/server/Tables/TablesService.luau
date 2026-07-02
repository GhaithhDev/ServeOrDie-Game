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
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)

--//Packages
local Trove = require(ReplicatedStorage.Shared.Packages.Trove)

local TablesService = {}
TablesService._tables = {} -- [Model] = state
TablesService._surfaceToTable = {} -- [BasePart] = Model

local OrdersService = nil
local BaseZombieService = nil
local spawningEnabled = true

-- Logging
local DEBUG = true -- master switch: state transitions, order items, spawn/release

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

local function getCustomersRuntimeFolder(): Folder
	local spawns = workspace:FindFirstChild("Spawns")
	if not spawns then
		spawns = Instance.new("Folder")
		spawns.Name = "Spawns"
		spawns.Parent = workspace
	end

	local folder = spawns:FindFirstChild("Customers")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Customers"
		folder.Parent = spawns
	end
	return folder :: Folder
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

-- Single named extension point for the future appoint-as-ally choice.
local function handleOrderServed(state, _player: Player)
	releaseCustomer(state, false, "order served")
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
		else
			warn("TablesService: skipping non-qualifying table entry", child:GetFullName())
		end
	end
end

function TablesService.Start(Services)
	OrdersService = Services.OrdersService
	BaseZombieService = Services.BaseZombieService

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
