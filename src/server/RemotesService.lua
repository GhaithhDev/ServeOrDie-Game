local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Net          = require(ReplicatedStorage.Shared.Packages.Net)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

local RemotesService = {}

function RemotesService.Init()
    for _, remote in RemoteConfig do
        if remote.type == "Event" then
            Net:RemoteEvent(remote.name)
        elseif remote.type == "Function" then
            Net:RemoteFunction(remote.name)
        end
    end
end

return RemotesService