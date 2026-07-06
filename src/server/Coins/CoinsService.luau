--[[
	CoinsService

	Physical coin pickups. A coin sits idle where it was dropped until a player
	gets within PICKUP_RADIUS, then homes toward them along a bezier arc and
	gets collected — anti-death-spiral drops (e.g. zombie kills) work this way
	so any nearby player can benefit, not just whoever landed the kill.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")

--//Configs
local CoinsConfig = require(ReplicatedStorage.Shared.Configs.Coins.CoinsConfig)
local SpinConfig = require(ReplicatedStorage.Shared.Configs.Spin.SpinConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local CoinsService = {}
local activeCoins = {} -- list of { model, value, target, startPos, homingStart }

local Manager = nil
local MatchStatsService = nil

------------------------------------------------------------------------
-- HELPERS
------------------------------------------------------------------------

local function getCoinTemplate(): Model?
	local shared = ReplicatedStorage:FindFirstChild("Shared")
	local assets = shared and shared:FindFirstChild("Assets")
	local coinsFolder = assets and assets:FindFirstChild("Coins")
	return coinsFolder and coinsFolder:FindFirstChild("Coin") :: Model?
end

local function getCoinsRuntimeFolder(): Folder
	local spawns = workspace:FindFirstChild("Spawns")
	if not spawns then
		spawns = Instance.new("Folder")
		spawns.Name = "Spawns"
		spawns.Parent = workspace
	end

	local folder = spawns:FindFirstChild("Coins")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "Coins"
		folder.Parent = spawns
	end
	return folder :: Folder
end

local function findNearestPlayer(position: Vector3): (Player?, Vector3?)
	local bestPlayer, bestPos, bestDist = nil, nil, CoinsConfig.PICKUP_RADIUS
	for _, plr in Players:GetPlayers() do
		local char = plr.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if root then
			local dist = (root.Position - position).Magnitude
			if dist < bestDist then
				bestPlayer, bestPos, bestDist = plr, root.Position, dist
			end
		end
	end
	return bestPlayer, bestPos
end

-- Drops are meant to land on the ground, not float at the root height they were
-- computed from (e.g. a zombie's HumanoidRootPart sits ~feet-height above the floor).
-- ignoreInstance lets the caller exclude itself (e.g. its own dying body) from the raycast.
local function resolveGroundPosition(position: Vector3, ignoreInstance: Instance?): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local exclude = { getCoinsRuntimeFolder() }
	if ignoreInstance then
		table.insert(exclude, ignoreInstance)
	end
	params.FilterDescendantsInstances = exclude

	local result = workspace:Raycast(position, Vector3.new(0, -50, 0), params)
	return result and result.Position or position
end

------------------------------------------------------------------------
-- SERVICE
------------------------------------------------------------------------

function CoinsService.DropCoins(position: Vector3, amount: number, ignoreInstance: Instance?)
	local template = getCoinTemplate()
	if not template then
		warn("CoinsService: no Coin asset template found, dropping nothing")
		return
	end

	local groundPosition = resolveGroundPosition(position, ignoreInstance)
	local runtimeFolder = getCoinsRuntimeFolder()

	-- Split the total value into pickups worth CoinsConfig.COIN_VALUE each (the physical-coin
	-- <-> currency "equation" the caller doesn't need to know about), folding any remainder
	-- from an uneven split onto the last coin so the total awarded is always exact.
	local coinCount = math.max(1, math.floor(amount / CoinsConfig.COIN_VALUE))
	local remainder = amount - (coinCount * CoinsConfig.COIN_VALUE)

	for i = 1, coinCount do
		local value = CoinsConfig.COIN_VALUE
		if i == coinCount then
			value += remainder
		end

		local offset = Vector3.new(
			(math.random() * 2 - 1) * CoinsConfig.DROP_SCATTER_RADIUS,
			template.PrimaryPart.Size.Y / 2,
			(math.random() * 2 - 1) * CoinsConfig.DROP_SCATTER_RADIUS
		)

		local model = template:Clone()
		model:PivotTo(CFrame.new(groundPosition + offset))
		model.Parent = runtimeFolder

		CollectionService:AddTag(model, SpinConfig.TAG_NAME)
		model:SetAttribute(SpinConfig.SPEED_ATTRIBUTE, CoinsConfig.COIN_SPIN_SPEED)

		table.insert(activeCoins, {
			model = model,
			value = value,
			target = nil,
			startPos = nil,
			homingStart = nil,
			arcHeight = nil,
		})
	end
end

function CoinsService.Start(Services)
	Manager = Services.Manager
	MatchStatsService = Services.MatchStatsService

	RunService.Heartbeat:Connect(function()
		for i = #activeCoins, 1, -1 do
			local coin = activeCoins[i]

			if not coin.model or not coin.model.Parent then
				table.remove(activeCoins, i)
				continue
			end

			local pos = coin.model:GetPivot().Position

			if not coin.target then
				local plr = findNearestPlayer(pos)
				if plr then
					coin.target = plr
					coin.startPos = pos
					coin.homingStart = os.clock()
					coin.arcHeight = math.random(CoinsConfig.ARC_HEIGHT_MIN, CoinsConfig.ARC_HEIGHT_MAX)
				end
				continue
			end

			local char = coin.target.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			if not root then
				-- target left/died mid-flight; let another player claim it
				coin.target = nil
				continue
			end

			local targetPos = root.Position
			local totalDist = (targetPos - coin.startPos).Magnitude
			local duration = math.max(totalDist / CoinsConfig.FLIGHT_SPEED, 0.05)
			local t = math.clamp((os.clock() - coin.homingStart) / duration, 0, 1)

			local control = (coin.startPos + targetPos) / 2 + Vector3.new(0, coin.arcHeight, 0)
			local a = coin.startPos:Lerp(control, t)
			local b = control:Lerp(targetPos, t)
			local nextPos = a:Lerp(b, t)

			coin.model:PivotTo(CFrame.new(nextPos))

			if t >= 1 or (targetPos - nextPos).Magnitude <= CoinsConfig.COLLECT_DISTANCE then
				if Manager then
					Manager.Add(coin.target, "Coins", coin.value)
				end
				if MatchStatsService then
					MatchStatsService.RecordCoinsEarned(coin.target, coin.value)
				end
				-- Local-only, not a proximity sound -- only the collecting player
				-- should hear it, regardless of where on the map it happened.
				Net:RemoteEvent(RemoteConfig.Coins.Collected.Name):FireClient(coin.target)
				coin.model:Destroy()
				table.remove(activeCoins, i)
			end
		end
	end)
end

return CoinsService
