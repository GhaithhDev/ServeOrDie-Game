local Players = game:GetService("Players")
local Leaderstats = require(script.Leaderstats)
local DataService = {}
DataService.Profiles = {}
DataService.Initialized = false

local ProfileService
local ProfileStore
local Template
local Manager

local KICK_MESSAGE = "Data Issue Try Again Shortly. If Issue Persists, Contact Us."
local LOAD_ATTEMPTS = 3
local LOAD_RETRY_DELAY = 1
local KEY = "Test1"
local LoadingPlayers = {}

local function LoadProfile(Player)
	if DataService.Profiles[Player] then return end
	if LoadingPlayers[Player] then return end

	LoadingPlayers[Player] = true

	local Profile
	for Attempt = 1, LOAD_ATTEMPTS do
		if not Player:IsDescendantOf(Players) then
			LoadingPlayers[Player] = nil
			return
		end

		Profile = ProfileStore:LoadProfileAsync("Player_" .. Player.UserId)

		if Profile then
			break
		end

		if Attempt < LOAD_ATTEMPTS then
			task.wait(LOAD_RETRY_DELAY)
		end
	end

	if not Profile then
		local RunService = game:GetService("RunService")
		if RunService:IsStudio() then
			warn("Studio mode: creating mock profile for " .. Player.Name)
			local MockData = {}
			for K, V in Template do
				if typeof(V) == "table" then
					MockData[K] = table.clone(V)
				else
					MockData[K] = V
				end
			end
			DataService.Profiles[Player] = {Data = MockData}
			LoadingPlayers[Player] = nil
			local Success, Error = pcall(function()
				Manager.SyncAllToClient(Player)
			end)
			if not Success then
				warn("Failed to sync mock data for " .. Player.Name .. ": " .. tostring(Error))
			end
			return
		end
		LoadingPlayers[Player] = nil
		Player:Kick(KICK_MESSAGE)
		return
	end

	Profile:AddUserId(Player.UserId)
	Profile:Reconcile()

	Profile:ListenToRelease(function()
		DataService.Profiles[Player] = nil
		LoadingPlayers[Player] = nil
		if Player and Player.Parent then
			Player:Kick(KICK_MESSAGE)
		end
	end)

	if not Player:IsDescendantOf(Players) then
		Profile:Release()
		LoadingPlayers[Player] = nil
		return
	end

	Leaderstats.MakeStats(Player)

	DataService.Profiles[Player] = Profile
	LoadingPlayers[Player] = nil

	local Success, Error = pcall(function()
		Manager.SyncAllToClient(Player)
	end)

	if not Success then
		warn("Failed to sync data for " .. Player.Name .. ": " .. tostring(Error))
	end
end

function DataService.Init()
	if DataService.Initialized then
		warn("DataService already initialized")
		return false
	end

	Template = require(script.Template)
	Manager = require(script.Manager)
	ProfileService = require(script.Parent:WaitForChild("Libs").ProfileService)

	Manager.Profiles = DataService.Profiles

	ProfileStore = ProfileService.GetProfileStore(KEY, Template)

	Players.PlayerAdded:Connect(function(Player)
		task.spawn(LoadProfile, Player)
	end)

	Players.PlayerRemoving:Connect(function(Player)
		local Profile = DataService.Profiles[Player]
		if Profile then
			Profile:Release()
		end
	end)

	for _, Player in Players:GetPlayers() do
		task.spawn(LoadProfile, Player)
	end

	DataService.Initialized = true
	return true
end

function DataService.GetProfile(Player)
	if not Player or not Player:IsDescendantOf(Players) then
		return nil
	end
	return DataService.Profiles[Player]
end

function DataService.IsLoaded(Player)
	if not Player or not Player:IsDescendantOf(Players) then
		return false
	end
	return DataService.Profiles[Player] ~= nil
end

function DataService.WaitForProfile(Player, Timeout)
	if not Player or not Player:IsDescendantOf(Players) then
		return nil
	end

	local StartTime = tick()
	Timeout = Timeout or 10

	while not DataService.Profiles[Player] do
		if not Player:IsDescendantOf(Players) then
			return nil
		end
		if tick() - StartTime > Timeout then
			return nil
		end
		task.wait()
	end

	return DataService.Profiles[Player]
end

function DataService.Shutdown()
	if not DataService.Initialized then
		return
	end

	for Player, Profile in pairs(DataService.Profiles) do
		if Profile then
			Profile:Release()
		end
	end

	DataService.Profiles = {}
	DataService.Initialized = false
end

return DataService
