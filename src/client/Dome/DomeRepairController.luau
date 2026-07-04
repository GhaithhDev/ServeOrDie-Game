--[[
	DomeRepairController

	Shows a cross-platform "repair the dome" prompt (keyboard text hint, mobile
	button, or gamepad text hint) when the local player is near the dome and
	looking at it, and drives the hold-to-repair input across all three.
]]

--//Services
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local DomeConfig = require(ReplicatedStorage.Shared.Configs.Dome.DomeConfig)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local player = Players.LocalPlayer

local DomeRepairController = {}

local function classifyInputType(inputType: Enum.UserInputType): string
	if inputType == Enum.UserInputType.Touch then
		return "Touch"
	elseif inputType.Name:match("^Gamepad") then
		return "Gamepad"
	else
		return "Keyboard"
	end
end

function DomeRepairController.Start(Controllers)
	local AnimationController = Controllers.AnimationController
	local ActionLockController = Controllers.ActionLockController

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "DomeRepairUI"
	screenGui.ResetOnSpawn = false
	screenGui.Enabled = false
	screenGui.Parent = player:WaitForChild("PlayerGui")

	local promptLabel = Instance.new("TextLabel")
	promptLabel.AnchorPoint = Vector2.new(0.5, 1)
	promptLabel.Position = UDim2.new(0.5, 0, 1, -160)
	promptLabel.Size = UDim2.fromOffset(300, 40)
	promptLabel.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
	promptLabel.BackgroundTransparency = 0.3
	promptLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	promptLabel.Font = Enum.Font.GothamBold
	promptLabel.TextScaled = true
	promptLabel.Text = "Press [T] to Repair"
	promptLabel.Visible = false
	promptLabel.Parent = screenGui
	Instance.new("UICorner", promptLabel).CornerRadius = UDim.new(0, 8)

	local mobileButton = Instance.new("TextButton")
	mobileButton.AnchorPoint = Vector2.new(0.5, 1)
	mobileButton.Position = UDim2.new(0.5, 0, 1, -160)
	mobileButton.Size = UDim2.fromOffset(160, 60)
	mobileButton.BackgroundColor3 = Color3.fromRGB(60, 120, 200)
	mobileButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	mobileButton.Font = Enum.Font.GothamBold
	mobileButton.TextScaled = true
	mobileButton.Text = "Repair"
	mobileButton.Visible = false
	mobileButton.Parent = screenGui
	Instance.new("UICorner", mobileButton).CornerRadius = UDim.new(0, 12)

	local inputMode = UserInputService.TouchEnabled and "Touch" or classifyInputType(UserInputService:GetLastInputType())
	UserInputService.LastInputTypeChanged:Connect(function(inputType)
		inputMode = classifyInputType(inputType)
	end)

	local isEligible = false
	local isRepairing = false

	local function checkEligibility(): boolean
		local character = player.Character
		local root = character and character:FindFirstChild("HumanoidRootPart")
		local dome = workspace:FindFirstChild("DomeShield")
		local camera = workspace.CurrentCamera
		if not (root and dome and camera) then
			return false
		end

		local toDome = dome.Position - root.Position
		local dist = toDome.Magnitude
		local isInside = dist < dome.Size.X / 2
		if (dist - dome.Size.X / 2) > DomeConfig.REPAIR_RANGE or isInside then
			return false
		end
		if dist < 1e-3 then
			return true -- degenerate case: standing exactly at the dome's center
		end

		local dot = camera.CFrame.LookVector:Dot(toDome.Unit)
		local angle = math.deg(math.acos(math.clamp(dot, -1, 1)))
		return angle <= DomeConfig.REPAIR_LOOK_ANGLE
	end

	local function startRepairing()
		if isRepairing or not isEligible then
			return
		end
		if not ActionLockController.TryAcquire("Dome") then
			return
		end
		isRepairing = true
		Net:RemoteEvent(RemoteConfig.Dome.RepairStarted.Name):FireServer()
	end

	local function stopRepairing()
		if not isRepairing then
			return
		end
		isRepairing = false
		ActionLockController.Release("Dome")
		Net:RemoteEvent(RemoteConfig.Dome.RepairStopped.Name):FireServer()
	end

	-- Bound once for the controller's whole lifetime, never rebound based on
	-- eligibility: ContextActionService:UnbindAction doesn't synthesize an End
	-- call, so toggling the binding while T is held would strand isRepairing
	-- true with no way to release it. Ineligible presses are just a no-op inside
	-- startRepairing itself.
	local function handleRepairAction(_actionName, inputState, _inputObject)
		if inputState == Enum.UserInputState.Begin then
			startRepairing()
		elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
			stopRepairing()
		end
		return Enum.ContextActionResult.Pass
	end

	ContextActionService:BindAction("DomeRepair", handleRepairAction, false, Enum.KeyCode.T, Enum.KeyCode.ButtonX)

	mobileButton.MouseButton1Down:Connect(startRepairing)
	mobileButton.MouseButton1Up:Connect(stopRepairing)

	RunService.Heartbeat:Connect(function()
		isEligible = checkEligibility()

		local showPrompt = isEligible and inputMode ~= "Touch"
		local showButton = isEligible and inputMode == "Touch"

		promptLabel.Visible = showPrompt
		if showPrompt then
			promptLabel.Text = inputMode == "Gamepad" and "Press [X] to Repair" or "Press [T] to Repair"
		end
		mobileButton.Visible = showButton

		screenGui.Enabled = isEligible
	end)

	player.CharacterAdded:Connect(function()
		stopRepairing()
	end)

	if AnimationController then
		AnimationController.OnMarkerReached("BuildingLoop", "RepairSound", function(character)
			if character == player.Character then
				Net:RemoteEvent(RemoteConfig.Dome.RepairSoundMarker.Name):FireServer()
			end
		end)
	end
end

return DomeRepairController
