--[[
	MatchResultController

	Wires up the Studio-built StarterGui.MatchResultUI hierarchy. On
	Match.MatchResult, shows the screen with a button per player plus a Total
	button; defaults to showing Total so the screen isn't blank on appearance.
]]

local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local player = Players.LocalPlayer

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local screenGui = player:WaitForChild('PlayerGui'):WaitForChild('MatchResultUI')
local mainFrame = screenGui:WaitForChild('MainFrame')
local buttonsRow = mainFrame:WaitForChild('ButtonsRow')
local totalButton = buttonsRow:WaitForChild('TotalButton')
local playerButtonTemplate = buttonsRow:WaitForChild('PlayerButtonTemplate')
local statsFrame = mainFrame:WaitForChild('StatsFrame')
local coinsLabel = statsFrame:WaitForChild('CoinsLabel')
local killsLabel = statsFrame:WaitForChild('KillsLabel')
local ordersLabel = statsFrame:WaitForChild('OrdersLabel')

local spawnedButtons = {}
local currentResult = nil

local function showStats(stats)
	coinsLabel.Text = ('Coins Earned: %d'):format(stats.CoinsEarned)
	killsLabel.Text = ('Zombies Killed: %d'):format(stats.ZombiesKilled)
	ordersLabel.Text = ('Orders Delivered: %d'):format(stats.OrdersDelivered)
end

local function clearPlayerButtons()
	for _, button in spawnedButtons do
		button:Destroy()
	end
	spawnedButtons = {}
end

totalButton.Activated:Connect(function()
	if currentResult then
		showStats(currentResult.Total)
	end
end)

local function onMatchResult(result)
	currentResult = result
	clearPlayerButtons()

	for userId, stats in result.Players do
		local button = playerButtonTemplate:Clone()
		button.Name = 'PlayerButton_' .. userId
		button.Text = stats.Name
		button.Visible = true
		button.Parent = buttonsRow
		button.Activated:Connect(function()
			showStats(stats)
		end)
		table.insert(spawnedButtons, button)
	end

	showStats(result.Total)
	screenGui.Enabled = true
end

Net:Connect(RemoteConfig.Match.MatchResult.Name, onMatchResult)

return {}
