--[[
	DomeService

	Tracks the dome's HP and fires Dome.HealthChanged on change. Does not touch
	the physical DomeShield part itself — it stays as a collidable obstacle for
	zombie pathing and gun aim regardless of HP.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

--//Configs
local DomeConfig = require(ReplicatedStorage.Shared.Configs.Dome.DomeConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Utils
local SoundUtils = require(ReplicatedStorage.Shared.Utils.SoundUtils)

local DomeService = {}

local health = DomeConfig.MAX_HEALTH
local destroyed = false

local MatchService = nil
local AnimationService = nil
local ActionLockService = nil

local repairing = {} -- [Player] = { active: boolean } -- active only once BuildingLoop has actually started
local hookedPlayers = {} -- [Player] = true, guards against double-hooking CharacterAdded/Died per player

local function OnPlayerAdded(player: Player)
	Net:RemoteEvent(RemoteConfig.Dome.HealthChanged.Name):FireClient(player, health, DomeConfig.MAX_HEALTH)
end

local function isEligible(player: Player): boolean
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and root) or humanoid.Health <= 0 then
		return false
	end

	local dome = workspace:FindFirstChild("DomeShield")
	if not dome then
		return false
	end

	local distToCenter = (root.Position - dome.Position).Magnitude
	local domeRadius = dome.Size.X / 2
	return (distToCenter - domeRadius) <= DomeConfig.REPAIR_RANGE
end

-- Hooks a player's current+future characters so a respawn or death cleanly drops
-- any in-progress repair session instead of leaving it dangling on a stale character.
local function ensureHooked(player: Player)
	if hookedPlayers[player] then
		return
	end
	hookedPlayers[player] = true

	local function hookCharacter(character: Model)
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			humanoid.Died:Connect(function()
				repairing[player] = nil
				ActionLockService.Release(player, "Dome")
			end)
		end
	end

	player.CharacterAdded:Connect(function(character)
		repairing[player] = nil
		ActionLockService.Release(player, "Dome")
		hookCharacter(character)
	end)

	if player.Character then
		hookCharacter(player.Character)
	end
end

function DomeService.TakeDamage(amount: number)
	if destroyed then
		return
	end

	health = math.max(health - amount, 0)
	Net:RemoteEvent(RemoteConfig.Dome.HealthChanged.Name):FireAllClients(health, DomeConfig.MAX_HEALTH)

	if health <= 0 then
		destroyed = true
		if MatchService then
			MatchService.EndMatch("dome_destroyed")
		end
	end
end

function DomeService.Heal(amount: number)
	if destroyed then
		return
	end

	health = math.min(health + amount, DomeConfig.MAX_HEALTH)
	Net:RemoteEvent(RemoteConfig.Dome.HealthChanged.Name):FireAllClients(health, DomeConfig.MAX_HEALTH)
end

function DomeService.StartRepair(player: Player)
	if repairing[player] or not AnimationService then
		return
	end
	if not isEligible(player) then
		return
	end
	if not ActionLockService.TryAcquire(player, "Dome") then
		return
	end

	ensureHooked(player)
	repairing[player] = { active = false }

	local character = player.Character
	AnimationService.Play(character, "StartBuilding", false, Enum.AnimationPriority.Action)

	task.delay(DomeConfig.REPAIR_START_ANIMATION_DURATION, function()
		local session = repairing[player]
		if not session then
			return -- released before the wind-up finished
		end
		session.active = true
		AnimationService.Play(character, "BuildingLoop", true, Enum.AnimationPriority.Action)
	end)
end

function DomeService.StopRepair(player: Player)
	local session = repairing[player]
	if not session then
		return
	end
	repairing[player] = nil
	ActionLockService.Release(player, "Dome")

	local character = player.Character
	if character and session.active and AnimationService then
		AnimationService.Stop(character, "BuildingLoop")
		AnimationService.Play(character, "EndBuilding", false, Enum.AnimationPriority.Action)
	end
end

function DomeService.Start(Services)
	MatchService = Services.MatchService
	AnimationService = Services.AnimationService
	ActionLockService = Services.ActionLockService
end

function DomeService.Init()
	workspace:WaitForChild("DomeShield")
	health = DomeConfig.MAX_HEALTH

	for _, player in Players:GetPlayers() do
		OnPlayerAdded(player)
	end
	Players.PlayerAdded:Connect(OnPlayerAdded)

	Players.PlayerRemoving:Connect(function(player)
		repairing[player] = nil
	end)

	Net:Connect(RemoteConfig.Dome.RepairStarted.Name, function(player)
		DomeService.StartRepair(player)
	end)

	Net:Connect(RemoteConfig.Dome.RepairStopped.Name, function(player)
		DomeService.StopRepair(player)
	end)

	Net:Connect(RemoteConfig.Dome.RepairSoundMarker.Name, function(player)
		local session = repairing[player]
		if session and session.active then
			SoundUtils.PlayProximitySound(workspace.DomeShield.Position, DomeConfig.REPAIR_SOUND_ID)
		end
	end)

	task.spawn(function()
		while true do
			task.wait(DomeConfig.REPAIR_HEAL_INTERVAL)
			if destroyed then
				continue
			end

			local players = {}
			for player in repairing do
				table.insert(players, player)
			end

			local activeCount = 0
			for _, player in players do
				if isEligible(player) then
					local session = repairing[player]
					if session and session.active then
						activeCount += 1
					end
				else
					DomeService.StopRepair(player)
				end
			end

			if activeCount > 0 then
				DomeService.Heal(activeCount * DomeConfig.REPAIR_HEAL_AMOUNT)
			end
		end
	end)
end

return DomeService
