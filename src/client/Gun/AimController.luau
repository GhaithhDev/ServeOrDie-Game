--//Services
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local mouse  = player:GetMouse()

local AimController = {}

local currentConn = nil
local GunController = nil

local function setupCharacter(character)
	if currentConn then
		currentConn:Disconnect()
		currentConn = nil
	end

	local humanoid = character:WaitForChild("Humanoid")
	local rootPart = character:WaitForChild("HumanoidRootPart")

	currentConn = RunService.RenderStepped:Connect(function()
		local equipped = GunController.IsGunEquipped()
		-- Only exclusive to gun-equipped: otherwise restore Roblox's default
		-- rotate-to-movement-direction behavior instead of freezing the
		-- character facing wherever it last aimed.
		humanoid.AutoRotate = not equipped
		if not equipped then
			return
		end

		local aimPos     = mouse.Hit.Position
		local rootPos    = rootPart.Position
		local lookTarget = Vector3.new(aimPos.X, rootPos.Y, aimPos.Z)

		if (lookTarget - rootPos).Magnitude > 0.1 then
			rootPart.CFrame = CFrame.new(rootPos, lookTarget)
		end
	end)
end

function AimController.Start(Controllers)
	GunController = Controllers.GunController

	player.CharacterAdded:Connect(setupCharacter)
	if player.Character then
		task.spawn(setupCharacter, player.Character)
	end
end

return AimController
