--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local DragFoodService = {}
local OrdersService = nil
local TablesService = nil

local function resolveDeliveryTable(position: Vector3)
	if not TablesService then
		return nil
	end
	local parts = workspace:GetPartBoundsInBox(CFrame.new(position), Vector3.new(6, 12, 6))
	for _, part in parts do
		local table = TablesService.GetTableByDeliverySurface(part)
		if table then
			return table
		end
	end
	return nil
end

local function GetTrayDescendant(object)
	while object do
		if object:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) then
			return object
		end
		object = object.Parent
	end
    return nil
end

local function ValidateStartDragRequest(player: Player, item)
	if not item or not item:GetAttribute(SHARED_NAMES.Attributes.DRAGGABLE_ATTRIBUTE) then
		warn("requested rejected, item doesnt' exist or is not draggable")
		return
	end

	if item:GetAttribute("DraggingPlayerId") then
		warn("request rejected; item is already being dragged by another player ")
		return
	end

	local tray = GetTrayDescendant(item)
	if tray then
		item.Parent = tray.Parent
	end

	item:SetAttribute("OriginalCFrame", item:GetPivot())
	item:SetAttribute("DraggingPlayerId", player.UserId)
	return true
end

local function ValidateEndDragRequest(player: Player, item, cframe)
	if not item or not item:GetAttribute(SHARED_NAMES.Attributes.DRAGGABLE_ATTRIBUTE) then
		warn("requested rejected, item doesnt' exist or is not draggable")
		return
	end

	if item:GetAttribute("DraggingPlayerId") ~= player.UserId then
		return
	end

	if not cframe then
		warn("request rejected; cframe is nil")
		return
	end

	item:SetAttribute("DraggingPlayerId", nil)
	item:PivotTo(cframe)

	if item:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) then
		local table = resolveDeliveryTable(cframe.Position)
		if table then
			OrdersService.DeliverOrder(player, item, table)
		end
	end

	return true
end

local function GetFoodItemDescendant(object) : (BasePart | Model) | nil
	while object do
		if object:GetAttribute(SHARED_NAMES.Attributes.FOOD_ITEM_ATTRIBUTE) then
			return object
		end
		object = object.Parent
	end
    return nil
end

local function ValidateAddOnTrayRequest(player, item: Model, itemCFrame, tray)
	if typeof(tray) ~= "Instance" or not tray:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) then
		warn("invalid tray")
		return
	end

	if typeof(item) ~= "Instance" or not item:GetAttribute(SHARED_NAMES.Attributes.FOOD_ITEM_ATTRIBUTE) then
		warn("Invalid tray item")
		return
	end

	if item:GetAttribute("DraggingPlayerId") ~= player.UserId then
		warn("Player is not currently dragging the item; can't add it to the tray")
		return
	end

    if not item:IsA("Model") then
        warn("Item is not a model")
        return
    end

	local itemSize = item:GetExtentsSize()
	local parts = workspace:GetPartBoundsInBox(itemCFrame, itemSize)
	local sharesSpaceWithFoodItem = false
	for _, part in parts do
		local foodItem = GetFoodItemDescendant(part)
		if foodItem then
			sharesSpaceWithFoodItem = true
		end
	end

	if sharesSpaceWithFoodItem then
		warn("too close to another food item on the tray, can't add it")
        local originalCFrame = item:GetAttribute("OriginalCFrame")
        if originalCFrame then
		    item:PivotTo(originalCFrame)
        else
            warn("No original CFrame found for item; can't reset position")
        end
		item:SetAttribute("DraggingPlayerId", nil)
		return
	end

	item.Parent = tray
	item:PivotTo(itemCFrame)
	item:SetAttribute("DraggingPlayerId", nil)
	return true
end

function DragFoodService.Init()
    Net:Handle(RemoteConfig.Food.Cooking.AddOnTray.Name, ValidateAddOnTrayRequest)
    Net:Handle(RemoteConfig.Food.Cooking.StartDragRequest.Name, ValidateStartDragRequest)
    Net:Connect(RemoteConfig.Food.Cooking.EndDrag.Name, ValidateEndDragRequest)
end

function DragFoodService.Start(Services)
	OrdersService = Services.OrdersService
	TablesService = Services.TablesService
end

return DragFoodService