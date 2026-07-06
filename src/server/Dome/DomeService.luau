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
local SoundConfig = require(ReplicatedStorage.Shared.Configs.Sound.SoundConfig)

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

local APPROACH_ANGLE_STEPS = 12 -- points tried per ring (30° apart)

-- Other NPCs (zombies, allies/waiters, and whatever else ends up in these two
-- established NPC folders) to avoid overlapping with when picking an approach
-- spot. Not npcModel itself, in case it's already parented in one of these.
local function getOtherNpcOccupants(npcModel: Model): { { pos: Vector3, size: Vector3 } }
	local occupants = {}

	local function scan(folder: Instance?)
		if not folder then
			return
		end
		for _, model in folder:GetChildren() do
			if model ~= npcModel and model:IsA("Model") then
				local humanoid = model:FindFirstChildOfClass("Humanoid")
				if humanoid and humanoid.Health > 0 then
					table.insert(occupants, { pos = model:GetPivot().Position, size = model:GetExtentsSize() })
				end
			end
		end
	end

	local spawns = workspace:FindFirstChild("Spawns")
	scan(spawns and spawns:FindFirstChild("Zombies"))
	scan(spawns and spawns:FindFirstChild("Allies"))

	return occupants
end

--[[
	Finds an unoccupied spot around the dome for npcModel (a zombie, an
	engineer, any rig) to approach, sized by its own GetExtentsSize() so
	different NPC types naturally get different amounts of personal space.

	Searches concentric rings (DomeConfig.APPROACH_DOME_LEVELS, nearest
	first) around the dome's surface; within each ring, checks every
	candidate point around the full circle and returns the free one closest
	to npcModel's current position -- not just the first free point
	encountered. Only advances to the next (farther) ring if the current one
	has zero free points at all. Meant to be called repeatedly by a caller
	that's still walking toward its last result (e.g. EngineerService), so
	it can react if that spot gets claimed by someone else, or a closer one
	opens up, before arrival. Returns nil if every ring is fully occupied.
]]
function DomeService.GetFreeCFrameAroundDome(npcModel: Model): CFrame?
	local dome = workspace:FindFirstChild("DomeShield") :: BasePart?
	if not dome then
		return nil
	end
	local domeCenter = dome.Position
	local domeRadius = dome.Size.X / 2

	local npcPos = npcModel:GetPivot().Position
	local npcSize = npcModel:GetExtentsSize()

	local occupants = getOtherNpcOccupants(npcModel)
	local function isFree(candidatePos: Vector3): boolean
		for _, occupant in occupants do
			local minDist = (npcSize.X + occupant.size.X) / 2
			local dx = candidatePos.X - occupant.pos.X
			local dz = candidatePos.Z - occupant.pos.Z
			if (dx * dx + dz * dz) < (minDist * minDist) then
				return false
			end
		end
		return true
	end

	local angleStep = (2 * math.pi) / APPROACH_ANGLE_STEPS
	for _, levelOffset in DomeConfig.APPROACH_DOME_LEVELS do
		local ringRadius = domeRadius + levelOffset

		local closestPos: Vector3? = nil
		local closestDistSq = math.huge

		for step = 0, APPROACH_ANGLE_STEPS - 1 do
			local angle = step * angleStep
			local candidatePos = domeCenter + Vector3.new(math.cos(angle) * ringRadius, 0, math.sin(angle) * ringRadius)
			candidatePos = Vector3.new(candidatePos.X, npcPos.Y, candidatePos.Z)

			if isFree(candidatePos) then
				local dx = candidatePos.X - npcPos.X
				local dz = candidatePos.Z - npcPos.Z
				local distSq = dx * dx + dz * dz
				if distSq < closestDistSq then
					closestDistSq = distSq
					closestPos = candidatePos
				end
			end
		end

		if closestPos then
			local lookTarget = Vector3.new(domeCenter.X, closestPos.Y, domeCenter.Z)
			return CFrame.new(closestPos, lookTarget)
		end
	end

	return nil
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

-- Exposed so any server-driven repairer (e.g. EngineerService, which has no
-- client of its own to relay an animation marker through) can play the same
-- hammer-hit sound a repairing player triggers via RepairSoundMarker.
function DomeService.PlayRepairSound()
	SoundUtils.PlayProximitySound(workspace.DomeShield.Position, SoundConfig.RepairHammer)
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
			DomeService.PlayRepairSound()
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
