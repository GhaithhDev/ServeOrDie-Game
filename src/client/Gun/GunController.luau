--//Services
local Players          = game:GetService("Players")
local RunService       = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local GunConfig = require(ReplicatedStorage.Shared.Configs.Gun.GunConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local player = Players.LocalPlayer
local mouse  = player:GetMouse()

local GunController = {}

local currentTool = nil

-- Exposed so other controllers (e.g. AimController) can react to live gun
-- equip state without owning their own Tool.Equipped bookkeeping.
function GunController.IsGunEquipped(): boolean
	return currentTool ~= nil
end

function GunController.Start(Controllers)
	local ActionLockController = Controllers.ActionLockController

	-- IgnoreGuiInset = true so UDim2 offsets are in absolute screen space,
	-- matching GetMouseLocation() and ScreenPointToRay's coordinate space.
	local screenGui             = Instance.new("ScreenGui")
	screenGui.Name              = "GunHUD"
	screenGui.ResetOnSpawn      = false
	screenGui.IgnoreGuiInset    = false
	screenGui.Enabled           = false
	screenGui.ZIndexBehavior    = Enum.ZIndexBehavior.Sibling
	screenGui.Parent            = player:WaitForChild("PlayerGui")

	local function makeBar(w, h)
		local f                  = Instance.new("Frame")
		f.AnchorPoint            = Vector2.new(0.5, 0.5)
		f.Size                   = UDim2.fromOffset(w, h)
		f.BackgroundColor3       = Color3.fromRGB(255, 255, 255)
		f.BorderSizePixel        = 0
		f.BackgroundTransparency = 0.2
		f.Parent                 = screenGui
		return f
	end

	local crossH = makeBar(20, 2)
	local crossV = makeBar(2, 20)
	local dot    = makeBar(4, 4)

	-- GetMouseLocation() returns absolute screen coords — same space as
	-- IgnoreGuiInset=true ScreenGui, so the crosshair sits exactly on the cursor.
	RunService.RenderStepped:Connect(function()
		if not screenGui.Enabled then return end
		local loc = UserInputService:GetMouseLocation()
		local pos = UDim2.fromOffset(loc.X, loc.Y)
		crossH.Position = pos
		crossV.Position = pos
		dot.Position    = pos
	end)

	local function getAimDir(origin, aimPos)
		local char     = player.Character
		local bestRoot = nil
		local bestDist = GunConfig.AIM_ASSIST_RADIUS

		local function checkModel(model)
			if model == char then return end
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			local root     = model:FindFirstChild("HumanoidRootPart")
			if humanoid and humanoid.Health > 0 and root then
				local d = (root.Position - aimPos).Magnitude
				if d < bestDist then
					bestDist = d
					bestRoot = root
				end
			end
		end

		for _, obj in ipairs(workspace:GetChildren()) do
			if obj:IsA("Model") then checkModel(obj) end
		end

		local spawns  = workspace:FindFirstChild("Spawns")
		local zombies = spawns and spawns:FindFirstChild("Zombies")
		if zombies then
			for _, obj in ipairs(zombies:GetChildren()) do
				if obj:IsA("Model") then checkModel(obj) end
			end
		end

		if bestRoot then
			return (bestRoot.Position - origin).Unit
		end
		return (aimPos - origin).Unit
	end

	local function getDirections(baseDir, pellets, spreadDeg)
		if pellets == 1 then return {baseDir} end
		local dirs    = {}
		local halfRad = math.rad(spreadDeg / 2)
		for i = 1, pellets do
			local t     = (i - 1) / (pellets - 1)
			local angle = (t * 2 - 1) * halfRad
			local cos, sin = math.cos(angle), math.sin(angle)
			local x = baseDir.X * cos - baseDir.Z * sin
			local z = baseDir.X * sin + baseDir.Z * cos
			table.insert(dirs, Vector3.new(x, baseDir.Y, z).Unit)
		end
		return dirs
	end

	local lastShotTime = 0
	local toolConns    = {}

	local function onFire(tool)
		local gunType = tool:GetAttribute("GunType")
		if not gunType then return end
		local gunData = GunConfig.Guns[gunType]
		if not gunData then return end

		local now = tick()
		if now - lastShotTime < gunData.fireRate then return end
		lastShotTime = now

		local char     = player.Character
		local rootPart = char and char:FindFirstChild("HumanoidRootPart")
		if not rootPart then return end

		local muz    = tool:FindFirstChild("Muz")
		local origin = muz and muz.Position or (rootPart.Position + Vector3.new(0, 1, 0))

		-- GetMouseLocation() + ScreenPointToRay: both use absolute screen pixels,
		-- so the ray goes through exactly where the crosshair is rendered.
		local loc     = UserInputService:GetMouseLocation()
		local camera  = workspace.CurrentCamera
		local unitRay = camera:ScreenPointToRay(loc.X, loc.Y)

		local aimParams = RaycastParams.new()
		aimParams.FilterDescendantsInstances = {char,workspace.DomeShield}
		aimParams.FilterType = Enum.RaycastFilterType.Exclude
		local aimResult = workspace:Raycast(unitRay.Origin, unitRay.Direction * 1000, aimParams)
		local aimPos    = aimResult and aimResult.Position
			or (unitRay.Origin + unitRay.Direction * 1000)

		local baseDir = getAimDir(origin, aimPos)
		local dirs    = getDirections(baseDir, gunData.pellets, gunData.spread)

		Net:RemoteEvent(RemoteConfig.Gun.FireGun.Name):FireServer(gunType, origin, dirs)
	end

	local function equip(tool)
		if not tool:GetAttribute("GunType") then return end

		if not ActionLockController.TryAcquire("Gun") then
			-- Already physically parented into the character by native
			-- Roblox equip (backpack/hotbar) before this fires -- bounce it
			-- straight back out rather than doing any of the crosshair/fire
			-- wiring below. UnequipTools() (not a targeted reparent) also
			-- cleans up a cheat client that force-parented multiple guns at
			-- once to bypass the normal one-at-a-time equip flow.
			local character = tool.Parent
			local humanoid = character and character:FindFirstChildOfClass("Humanoid")
			if humanoid then
				humanoid:UnequipTools()
			end
			return
		end

		currentTool = tool
		UserInputService.MouseIconEnabled = false
		screenGui.Enabled = true

		local conn = tool.Activated:Connect(function()
			onFire(tool)
		end)
		table.insert(toolConns, conn)
	end

	local function unequip()
		for _, c in ipairs(toolConns) do c:Disconnect() end
		toolConns = {}
		currentTool = nil
		ActionLockController.Release("Gun")
		UserInputService.MouseIconEnabled = true
		screenGui.Enabled = false
	end

	local function setupCharacter(char)
		-- Respawn safety net: a tool not cleanly leaving a dying character
		-- before ChildRemoved fires would otherwise leave currentTool (and
		-- the shared lock) stuck holding "Gun" forever.
		currentTool = nil
		ActionLockController.Release("Gun")

		char.ChildAdded:Connect(function(child)
			if child:IsA("Tool") then equip(child) end
		end)
		char.ChildRemoved:Connect(function(child)
			if child:IsA("Tool") and child == currentTool then unequip() end
		end)
		for _, child in ipairs(char:GetChildren()) do
			if child:IsA("Tool") then equip(child) end
		end
	end

	player.CharacterAdded:Connect(setupCharacter)
	if player.Character then
		task.spawn(setupCharacter, player.Character)
	end
end

return GunController
