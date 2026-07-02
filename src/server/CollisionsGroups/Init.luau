--//.Services
local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")

local CollisionsGroups = {}

local function OnPlayerAdded(player : Player)

	local function onDescendantAdded(descendant)
		if descendant:IsA("BasePart") or descendant:IsA("MeshPart") then
			descendant.CollisionGroup = "Players"
		end
	end

	player.CharacterAppearanceLoaded:Connect(function(character)
		for _, descendant in character:GetDescendants() do
			onDescendantAdded(descendant)
		end
		character.DescendantAdded:Connect(onDescendantAdded)
	end)

end

function CollisionsGroups.Start()
	pcall(function()
		PhysicsService:RegisterCollisionGroup("Players")
	end)

	for _, player in Players:GetPlayers() do
		OnPlayerAdded(player)
	end
	Players.PlayerAdded:Connect(OnPlayerAdded)
end
return CollisionsGroups
