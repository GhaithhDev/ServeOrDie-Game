--[[
	AppointmentService

	Resolves the AppointingUI choice a player makes after delivering an
	order: either a bigger "no appoint" tip, or handing the served customer
	off to WaiterService/EngineerService as a new ally under that player's
	ownership. Only Waiter, Engineer, and NoAppoint are implemented; Chef/Hunter
	are inert placeholders the client already visually disables.

	One in-flight appointment per player: a second delivery completing for
	the same player before they respond auto-resolves the first to NoAppoint
	rather than queuing. Un-answered appointments also auto-resolve to
	NoAppoint after a timeout, and immediately if the player leaves.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local AppointmentConfig = require(ReplicatedStorage.Shared.Configs.Match.AppointmentConfig)
local OrdersConfigs = require(ReplicatedStorage.Shared.Configs.Food.OrdersConfigs)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local AppointmentService = {}

local TablesService = nil
local WaiterService = nil
local EngineerService = nil
local Manager = nil
local MatchStatsService = nil

local PENDING_TIMEOUT = 15

local pending = {} -- [Player] = { table = Model, customer = Model, timeoutThread = thread }
local waiterOwners = {} -- [Model] = Player

local function clearPending(player: Player)
	local entry = pending[player]
	if not entry then
		return
	end
	pending[player] = nil
	-- Never cancel the thread we're currently running inside of: when this
	-- fires from the PENDING_TIMEOUT callback itself, entry.timeoutThread IS
	-- the running thread, and task.cancel on your own thread halts execution
	-- immediately -- silently skipping every line after this call, including
	-- the actual NoAppoint resolution below.
	if entry.timeoutThread and entry.timeoutThread ~= coroutine.running() then
		task.cancel(entry.timeoutThread)
	end
end

local function resolveChoice(player: Player, choice: string)
	local entry = pending[player]
	if not entry then
		return
	end
	clearPending(player)
	Net:RemoteEvent(RemoteConfig.Match.ShowAppointingUI.Name):FireClient(player, false)

	if choice == AppointmentConfig.Choices.NoAppoint then
		local amount = OrdersConfigs.COINS_PER_ORDER + OrdersConfigs.NO_APPOINT_EXTRA_TIP
		Manager.Add(player, "Coins", amount)
		if MatchStatsService then
			MatchStatsService.RecordCoinsEarned(player, amount)
		end
		TablesService.ResolveAppointment_NoAppoint(entry.table)

	elseif choice == AppointmentConfig.Choices.Waiter then
		-- Base pay for completing the order stays regardless of the tip-vs-appoint
		-- choice; only the extra tip is exclusive to NoAppoint.
		Manager.Add(player, "Coins", OrdersConfigs.COINS_PER_ORDER)
		if MatchStatsService then
			MatchStatsService.RecordCoinsEarned(player, OrdersConfigs.COINS_PER_ORDER)
		end
		local customer = TablesService.ResolveAppointment_Ally(entry.table)
		if customer then
			local waiter = WaiterService.AppointAsWaiter(customer, player)
			AppointmentService.RegisterWaiterOwner(waiter, player)
		end

	elseif choice == AppointmentConfig.Choices.Engineer then
		Manager.Add(player, "Coins", OrdersConfigs.COINS_PER_ORDER)
		if MatchStatsService then
			MatchStatsService.RecordCoinsEarned(player, OrdersConfigs.COINS_PER_ORDER)
		end
		local customer = TablesService.ResolveAppointment_Ally(entry.table)
		if customer then
			EngineerService.AppointAsEngineer(customer, player)
		end
	end
	-- any other choice is a no-op: not yet implemented, client also disables those buttons
end

function AppointmentService.RequestAppointment(table: Model, customer: Model, deliveringPlayer: Player)
	if pending[deliveringPlayer] then
		-- A second delivery completing before the player answered the first:
		-- resolve the old one now instead of discarding it, or that table is
		-- stuck in AwaitingAppointment (never re-hosts) for the rest of the match.
		resolveChoice(deliveringPlayer, AppointmentConfig.Choices.NoAppoint)
	end

	local timeoutThread = task.delay(PENDING_TIMEOUT, function()
		resolveChoice(deliveringPlayer, AppointmentConfig.Choices.NoAppoint)
	end)

	pending[deliveringPlayer] = { table = table, customer = customer, timeoutThread = timeoutThread }
	Net:RemoteEvent(RemoteConfig.Match.ShowAppointingUI.Name):FireClient(deliveringPlayer, true)
end

-- Auto-resolves every still-pending appointment to NoAppoint. Called by
-- MatchService before it forcibly resets tables at match end, so a pending
-- appointment is never left to resolve later against a table that's already
-- moved on -- and so the coin credit lands before the final stats snapshot.
function AppointmentService.ResolveAllPending()
	local players = {}
	for player in pending do
		table.insert(players, player)
	end
	for _, player in players do
		resolveChoice(player, AppointmentConfig.Choices.NoAppoint)
	end
end

function AppointmentService.RegisterWaiterOwner(waiterModel: Model, player: Player)
	waiterOwners[waiterModel] = player
end

function AppointmentService.OnWaiterRemoved(waiterModel: Model)
	waiterOwners[waiterModel] = nil
end

-- Falls back to any connected player if the appointer has left -- no other
-- reassignment criterion is implied by the request.
function AppointmentService.ResolveWaiterOwner(waiterModel: Model): Player?
	local owner = waiterOwners[waiterModel]
	if owner and owner.Parent then
		return owner
	end
	return Players:GetPlayers()[1]
end

Players.PlayerRemoving:Connect(function(player)
	if pending[player] then
		resolveChoice(player, AppointmentConfig.Choices.NoAppoint)
	end
end)

function AppointmentService.Init()
	Net:Connect(RemoteConfig.Match.AppointmentChoice.Name, function(player, choice)
		if typeof(choice) ~= "string" then
			return
		end
		-- Defense in depth: only these 3 are implemented, beyond the client's own disabled buttons.
		if choice ~= AppointmentConfig.Choices.Waiter
			and choice ~= AppointmentConfig.Choices.NoAppoint
			and choice ~= AppointmentConfig.Choices.Engineer then
			return
		end
		resolveChoice(player, choice)
	end)
end

function AppointmentService.Start(Services)
	TablesService = Services.TablesService
	WaiterService = Services.WaiterService
	EngineerService = Services.EngineerService
	Manager = Services.Manager
	MatchStatsService = Services.MatchStatsService
end

return AppointmentService
