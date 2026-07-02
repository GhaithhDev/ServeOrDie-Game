--[[
	DomeUIController

	Always-visible dome health bar. Built in code (like GunController's
	crosshair) since it's a live-updating readout with no static template to
	author in Studio ahead of time.
]]

local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local TweenService = game:GetService('TweenService')

local player = Players.LocalPlayer

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local DomeConfig = require(ReplicatedStorage.Shared.Configs.Dome.DomeConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local screenGui = Instance.new('ScreenGui')
screenGui.Name = 'DomeHealthUI'
screenGui.ResetOnSpawn = false
screenGui.Parent = player:WaitForChild('PlayerGui')

local bg = Instance.new('Frame')
bg.Name = 'DomeHealthBg'
bg.AnchorPoint = Vector2.new(0.5, 0)
bg.Position = UDim2.new(0.5, 0, 0, 16)
bg.Size = UDim2.new(0, 300, 0, 20)
bg.BackgroundColor3 = Color3.fromRGB(40, 40, 40)
bg.BorderSizePixel = 0
bg.Parent = screenGui
Instance.new('UICorner', bg).CornerRadius = UDim.new(1, 0)

local fill = Instance.new('Frame')
fill.Name = 'Fill'
fill.Size = UDim2.new(1, 0, 1, 0)
fill.BackgroundColor3 = Color3.fromRGB(60, 170, 220)
fill.BorderSizePixel = 0
fill.Parent = bg
Instance.new('UICorner', fill).CornerRadius = UDim.new(1, 0)

local label = Instance.new('TextLabel')
label.Size = UDim2.new(1, 0, 1, 0)
label.BackgroundTransparency = 1
label.Text = 'Dome'
label.TextColor3 = Color3.fromRGB(255, 255, 255)
label.Font = Enum.Font.GothamBold
label.TextScaled = true
label.ZIndex = 2
label.Parent = bg

local function onHealthChanged(health: number, maxHealth: number)
	local ratio = maxHealth > 0 and math.clamp(health / maxHealth, 0, 1) or 0
	TweenService:Create(fill, TweenInfo.new(0.25, Enum.EasingStyle.Quad), {
		Size = UDim2.new(ratio, 0, 1, 0),
	}):Play()
	label.Text = ('Dome %d / %d'):format(health, maxHealth)
end

Net:Connect(RemoteConfig.Dome.HealthChanged.Name, onHealthChanged)

onHealthChanged(DomeConfig.MAX_HEALTH, DomeConfig.MAX_HEALTH)

return {}
