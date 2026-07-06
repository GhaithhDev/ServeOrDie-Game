--[[
	CoinsController

	Plays SoundService.SFX.Coin.Collect as a local (non-proximity) sound via
	SoundUtils.PlayLocalSound -- collecting a coin should always be audible to
	whoever collected it regardless of where on the map it happened.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

--//Utils
local SoundUtils = require(ReplicatedStorage.Shared.Utils.SoundUtils)

local CoinsController = {}

function CoinsController.Init()
	Net:Connect(RemoteConfig.Coins.Collected.Name, function()
		local sfx = SoundService:FindFirstChild("SFX")
		local coinGroup = sfx and sfx:FindFirstChild("Coin")
		local sound = coinGroup and coinGroup:FindFirstChild("Collect")
		SoundUtils.PlayLocalSound(sound)
	end)
end

return CoinsController
