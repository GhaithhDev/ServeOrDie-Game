--[[
	AppointingUIController

	Wires up the Studio-built StarterGui.AppointingUI hierarchy. Shows on
	Match.ShowAppointingUI; each enabled button fires the matching choice
	back and hides the UI. Buttons not yet implemented (per
	AppointmentConfig.Enabled) are disabled and dimmed instead of hardcoding
	which 2 of the 5 roles work.
]]

local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')

local player = Players.LocalPlayer

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local AppointmentConfig = require(ReplicatedStorage.Shared.Configs.Match.AppointmentConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local screenGui = player:WaitForChild('PlayerGui'):WaitForChild('AppointingUI')
local mainFrame = screenGui:WaitForChild('MainFrame')
local buttonsRow = mainFrame:WaitForChild('ButtonsRow')

local BUTTONS = {
	{ name = 'WaiterButton', choice = AppointmentConfig.Choices.Waiter },
	{ name = 'ChefButton', choice = AppointmentConfig.Choices.Chef },
	{ name = 'EngineerButton', choice = AppointmentConfig.Choices.Engineer },
	{ name = 'HunterButton', choice = AppointmentConfig.Choices.Hunter },
	{ name = 'NoAppointButton', choice = AppointmentConfig.Choices.NoAppoint },
}

for _, entry in BUTTONS do
	local button = buttonsRow:WaitForChild(entry.name)
	if AppointmentConfig.Enabled[entry.choice] then
		button.Activated:Connect(function()
			screenGui.Enabled = false
			Net:RemoteEvent(RemoteConfig.Match.AppointmentChoice.Name):FireServer(entry.choice)
		end)
	else
		button.Active = false
		button.AutoButtonColor = false
		button.BackgroundTransparency = 0.6
		button.TextTransparency = 0.5
	end
end

Net:Connect(RemoteConfig.Match.ShowAppointingUI.Name, function(show: boolean)
	screenGui.Enabled = show
end)

return {}
