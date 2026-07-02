--//Services
local RunService        = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local GunConfig = require(ReplicatedStorage.Shared.Configs.Gun.GunConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local bulletFolder    = workspace:WaitForChild("Spawns"):WaitForChild("Bullets")
local bulletTemplates = ReplicatedStorage:WaitForChild("Shared"):WaitForChild("Assets"):WaitForChild("Gun"):WaitForChild("Bullets")

local activeBullets = {}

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
			if humanoid and humanoid.Health > 0 then
				if b.shooterUserId then
					humanoid:SetAttribute("LastAttackerUserId", b.shooterUserId)
				end
				humanoid:TakeDamage(b.damage)
			end
			b.model:Destroy()
			table.remove(activeBullets, i)
			continue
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

function GunService.Init()
	Net:Connect(RemoteConfig.Gun.FireGun.Name, function(player, gunType, origin, directions)
		local gunData = GunConfig.Guns[gunType]
		if not gunData then return end
		if type(directions) ~= "table" or #directions > 10 then return end

		local char     = player.Character
		local rootPart = char and char:FindFirstChild("HumanoidRootPart")
		if not rootPart then return end
		if (rootPart.Position - origin).Magnitude > 15 then return end

		for _, dir in ipairs(directions) do
			if typeof(dir) == "Vector3" then
				spawnBullet(player, char, origin, dir.Unit, gunData)
			end
		end
	end)
end

return GunService
