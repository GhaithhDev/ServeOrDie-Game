--//Services
local RunService        = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players           = game:GetService("Players")

--//Configs
local GunConfig = require(ReplicatedStorage.Shared.Configs.Gun.GunConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local SoundConfig = require(ReplicatedStorage.Shared.Configs.Sound.SoundConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Utils
local SoundUtils = require(ReplicatedStorage.Shared.Utils.SoundUtils)
local HitFlashUtils = require(ReplicatedStorage.Shared.Utils.HitFlashUtils)

local bulletFolder    = workspace:WaitForChild("Spawns"):WaitForChild("Bullets")
local bulletTemplates = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Assets"):WaitForChild("Gun"):WaitForChild("Bullets")

local activeBullets = {}

-- Guns only damage zombies -- every zombie BaseZombieService spawns lives
-- under workspace.Spawns.Zombies (also how PathfindingAgent/BuildLosParams
-- etc. already identify "is this a zombie" elsewhere), so membership in it
-- is a reliable check without needing a dedicated attribute.
local function isZombie(model: Instance?): boolean
	local spawns = workspace:FindFirstChild("Spawns")
	local zombiesFolder = spawns and spawns:FindFirstChild("Zombies")
	return model ~= nil and zombiesFolder ~= nil and model:IsDescendantOf(zombiesFolder)
end

RunService.Heartbeat:Connect(function(dt)
	for i = #activeBullets, 1, -1 do
		local b = activeBullets[i]

		if not b.model or not b.model.Parent then
			table.remove(activeBullets, i)
			continue
		end

		local prevPos = b.model:GetPivot().Position
		local delta   = b.direction * b.speed * dt
		local result  = workspace:Raycast(prevPos, delta, b.params)

		if result then
			local hit      = result.Instance
			local parent   = hit.Parent
			local humanoid = parent and (
				parent:FindFirstChildOfClass("Humanoid")
				or (parent.Parent and parent.Parent:FindFirstChildOfClass("Humanoid"))
			)
			if humanoid and humanoid.Health > 0 and isZombie(humanoid.Parent) then
				if b.shooterUserId then
					humanoid:SetAttribute("LastAttackerUserId", b.shooterUserId)
				end
				humanoid:TakeDamage(b.damage)
				SoundUtils.PlayProximitySound(result.Position, SoundConfig.Zombie.Damage)
				HitFlashUtils.Flash(humanoid.Parent)
				b.model:Destroy()
				table.remove(activeBullets, i)
				continue
			end
			-- Not a zombie (wall, player, prop, ...) -- pass through instead of
			-- stopping; only a zombie hit or running out of maxRange ends the bullet.
		end

		b.traveled += delta.Magnitude
		if b.traveled >= b.maxRange then
			b.model:Destroy()
			table.remove(activeBullets, i)
			continue
		end

		local nextPos = prevPos + delta
		b.model:PivotTo(CFrame.new(nextPos, nextPos + b.direction))
	end
end)

local function spawnBullet(player, shooterChar, origin, direction, gunData)
	local template = bulletTemplates:FindFirstChild(gunData.bulletTemplate)
	if not template then return end

	local hitbox = template:FindFirstChild("Hitbox")
	if not hitbox then return end

	local bullet          = template:Clone()
	bullet:PivotTo(CFrame.new(origin, origin + direction))
	bullet.Parent         = bulletFolder

	local params = RaycastParams.new()
	params.FilterDescendantsInstances = {bulletFolder, shooterChar}
	params.FilterType = Enum.RaycastFilterType.Exclude

	table.insert(activeBullets, {
		model         = bullet,
		direction     = direction,
		speed         = gunData.speed,
		maxRange      = gunData.maxRange,
		damage        = gunData.damage,
		traveled      = 0,
		params        = params,
		shooterUserId = player.UserId,
	})
end

local GunService = {}
local ActionLockService = nil

-- Mirrors GunController's own client-side ChildAdded/ChildRemoved equip
-- detection, server-side, so the mutual-exclusion lock is authoritative
-- regardless of what a (possibly modified) client does with its own copy.
local function setupCharacter(player: Player, character: Model)
	local currentGunTool = nil

	local function equip(tool: Tool)
		if not tool:GetAttribute("GunType") then
			return
		end
		if not ActionLockService.TryAcquire(player, "Gun") then
			local humanoid = character:FindFirstChildOfClass("Humanoid")
			if humanoid then
				humanoid:UnequipTools()
			end
			return
		end
		currentGunTool = tool
	end

	local function unequip(tool: Tool)
		if tool == currentGunTool then
			currentGunTool = nil
			ActionLockService.Release(player, "Gun")
		end
	end

	character.ChildAdded:Connect(function(child)
		if child:IsA("Tool") then
			equip(child)
		end
	end)
	character.ChildRemoved:Connect(function(child)
		if child:IsA("Tool") then
			unequip(child)
		end
	end)
	for _, child in character:GetChildren() do
		if child:IsA("Tool") then
			equip(child)
		end
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		-- Don't depend on ChildRemoved eventually firing off a dead/despawning
		-- character -- release immediately so a mid-fight death can't strand
		-- the lock on "Gun" for the rest of the player's session.
		humanoid.Died:Connect(function()
			ActionLockService.Release(player, "Gun")
		end)
	end
end

local function setupPlayer(player: Player)
	player.CharacterAdded:Connect(function(character)
		setupCharacter(player, character)
	end)
	if player.Character then
		setupCharacter(player, player.Character)
	end
end

function GunService.Init()
	for _, player in Players:GetPlayers() do
		setupPlayer(player)
	end
	Players.PlayerAdded:Connect(setupPlayer)

	Net:Connect(RemoteConfig.Gun.FireGun.Name, function(player, gunType, origin, directions)
		local gunData = GunConfig.Guns[gunType]
		if not gunData then return end
		if type(directions) ~= "table" or #directions > 10 then return end

		local char     = player.Character
		local rootPart = char and char:FindFirstChild("HumanoidRootPart")
		if not rootPart then return end
		if (rootPart.Position - origin).Magnitude > 15 then return end

		SoundUtils.PlayProximitySound(origin, SoundConfig.GunShots[gunType])

		for _, dir in ipairs(directions) do
			if typeof(dir) == "Vector3" then
				spawnBullet(player, char, origin, dir.Unit, gunData)
			end
		end
	end)
end

function GunService.Start(Services)
	ActionLockService = Services.ActionLockService
end

return GunService
