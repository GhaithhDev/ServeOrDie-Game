--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local FoodContainerService = {}
local ActionLockService = nil

function FoodContainerService.GivePlayerFoodItem(player, crate)
	if typeof(crate) ~= "Instance" or not crate:IsA("BasePart") then
		warn("ContainerService: invalid crate argument")
		return
	end

	local foodType = crate:GetAttribute(SHARED_NAMES.Attributes.FOOD_CONTAINER_ATTRIBUTE)
	if not foodType then
		warn("ContainerService: crate has no FOOD_CONTAINER_TYPE attribute")
		return
	end
	local template = ReplicatedStorage.Shared:FindFirstChild("Assets")
		and ReplicatedStorage.Shared.Assets:FindFirstChild("Food")
		and ReplicatedStorage.Shared.Assets.Food:FindFirstChild("Items")
		and ReplicatedStorage.Shared.Assets.Food.Items:FindFirstChild(foodType)

	if not template then
		warn("ContainerService: no FoodItem template for", foodType)
		return
	end

	-- A second grant path alongside DragFoodService.ValidateStartDragRequest
	-- (this is what powers the client's "pick up food from a crate" branch) --
	-- needs its own acquire so a modified client calling ContainerRequest
	-- directly can't bypass the lock DragFoodService enforces on the other path.
	if not ActionLockService.TryAcquire(player, "Food") then
		warn("ContainerService: request rejected; player is busy with another action")
		return
	end

	local food = template:Clone()
	local spawnY = crate.Position.Y + crate.Size.Y / 2 + food:GetExtentsSize().Y / 2 + 0.5
	local spawnPos = Vector3.new(crate.Position.X, spawnY, crate.Position.Z)
	food:PivotTo(CFrame.new(spawnPos))
	food.Parent = workspace

	food:SetAttribute("OriginalCFrame", food:GetPivot())
	food:SetAttribute("DraggingPlayerId", player.UserId)

	return food
end

function FoodContainerService.Init()
	Net:Handle(RemoteConfig.Food.Cooking.ContainerRequest.Name, FoodContainerService.GivePlayerFoodItem)
end

function FoodContainerService.Start(Services)
	ActionLockService = Services.ActionLockService
end

return FoodContainerService