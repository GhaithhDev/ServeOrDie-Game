local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net = require(ReplicatedStorage.Shared.Packages.Net)

local NetUtils = {}

function NetUtils.fireToPlayers(eventName, players, ...)
    for _, player in players do
        if player and player.Parent then
            Net:RemoteEvent(eventName):FireClient(player, ...)
        end
    end
end

return NetUtils
