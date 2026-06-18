local Workspace      = game:GetService("Workspace")
local TweenService   = game:GetService("TweenService")
local Players        = game:GetService("Players")

local CameraUtil = {}

local activeTween: Tween? = nil

local function cam(): Camera
	return Workspace.CurrentCamera
end

function CameraUtil.snapTo(cf: CFrame)
	if activeTween then
		activeTween:Cancel()
		activeTween = nil
	end
	local c = cam()
	c.CameraType = Enum.CameraType.Scriptable
	c.CFrame = cf
end

function CameraUtil.tweenTo(
	cf: CFrame,
	duration: number,
	style: Enum.EasingStyle?,
	dir: Enum.EasingDirection?
): Tween | nil
	local c = cam()
	if not c then
		warn("Camera not found")
		return
	end
	c.CameraType = Enum.CameraType.Scriptable
	if activeTween then
		activeTween:Cancel()
	end
	local info = TweenInfo.new(
		duration,
		style or Enum.EasingStyle.Quint,
		dir or Enum.EasingDirection.Out
	)
	activeTween = TweenService:Create(c, info, { CFrame = cf })
	if not activeTween then
		warn("Failed to create tween")
		return
	end
	activeTween:Play()
	return activeTween
end

function CameraUtil.cancelTween()
	if activeTween then
		activeTween:Cancel()
		activeTween = nil
	end
end

function CameraUtil.reset()
	CameraUtil.cancelTween()
	local c = cam()
	local char = Players.LocalPlayer.Character
	local hum  = char and char:FindFirstChildOfClass("Humanoid")
	c.CameraType = Enum.CameraType.Custom
	if hum then
		c.CameraSubject = hum
	end
end

return CameraUtil
