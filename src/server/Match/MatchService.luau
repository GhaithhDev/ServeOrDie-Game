--[[
	MatchService

	Orchestrates match start/end. Starts day-based table progression on boot
	(DayService); on dome destruction, ends the match once and stays ended:
	stops day progression, clears zombies/waiters/engineers, stops/reset
	tables, freezes players, strips tools, and fires the final MatchResult to
	every client.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local MatchService = {}

local DayService = nil
local BaseZombieService = nil
local WaiterService = nil
local EngineerService = nil
local TablesService = nil
local MatchStatsService = nil
local AppointmentService = nil

local active = false

local function freezePlayer(player: Player)
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.WalkSpeed = 0
		humanoid.JumpPower = 0
		humanoid.JumpHeight = 0
	end
end

local function stripTools(player: Player)
	local backpack = player:FindFirstChild("Backpack")
	if backpack then
		for _, tool in backpack:GetChildren() do
			if tool:IsA("Tool") then
				tool:Destroy()
			end
		end
	end

	local character = player.Character
	if character then
		for _, tool in character:GetChildren() do
			if tool:IsA("Tool") then
				tool:Destroy()
			end
		end
	end
end

local function buildResultPayload()
	local players = {}
	for player, entry in MatchStatsService.GetAllStats() do
		players[tostring(player.UserId)] = {
			Name = player.Name,
			CoinsEarned = entry.CoinsEarned,
			ZombiesKilled = entry.ZombiesKilled,
			OrdersDelivered = entry.OrdersDelivered,
		}
	end

	return {
		Players = players,
		Total = MatchStatsService.GetTotals(),
	}
end

function MatchService.EndMatch(reason: string)
	if not active then
		return
	end
	active = false

	print("[MatchService] Match ended:", reason)

	DayService.StopProgression()
	BaseZombieService.RemoveAllZombies()
	WaiterService.RemoveAllWaiters()
	EngineerService.RemoveAllEngineers()
	-- Resolve any in-flight appointment (and credit its coins) before the
	-- stats snapshot below and before ResetAllTables tears down its table
	-- out from under it.
	AppointmentService.ResolveAllPending()
	TablesService.StopCustomerSpawning()
	TablesService.ResetAllTables()

	for _, player in Players:GetPlayers() do
		freezePlayer(player)
		stripTools(player)
	end

	local result = buildResultPayload()
	Net:RemoteEvent(RemoteConfig.Match.MatchResult.Name):FireAllClients(result)
end

function MatchService.Start(Services)
	DayService = Services.DayService
	BaseZombieService = Services.BaseZombieService
	WaiterService = Services.WaiterService
	EngineerService = Services.EngineerService
	TablesService = Services.TablesService
	MatchStatsService = Services.MatchStatsService
	AppointmentService = Services.AppointmentService

	active = true
	DayService.StartProgression()
end

return MatchService
