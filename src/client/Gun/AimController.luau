--//Services
local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")

local player = Players.LocalPlayer
local mouse  = player:GetMouse()

local AimController = {}

local currentConn = nil

local function setupCharacter(character)
	if currentConn then
		currentConn:Disconnect()
		currentConn = nil
	end

	local humanoid = character:WaitForChild("Humanoid")
	local rootPart = character:WaitForChild("HumanoidRootPart")

	humanoid.AutoRotate = false

	currentConn = RunService.RenderStepped:Connect(function()
		local aimPos     = mouse.Hit.Position
		local rootPos    = rootPart.Position
		local lookTarget = Vector3.new(aimPos.X, rootPos.Y, aimPos.Z)

		if (lookTarget - rootPos).Magnitude > 0.1 then
			rootPart.CFrame = CFrame.new(rootPos, lookTarget)
		end
	end)
end

function AimController.Start()
	player.CharacterAdded:Connect(setupCharacter)
	if player.Character then
		task.spawn(setupCharacter, player.Character)
	end
end

return AimController
