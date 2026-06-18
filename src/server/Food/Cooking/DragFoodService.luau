--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local DragFoodService = {}
local OrdersService = nil
local deliverySurface = nil
for _, obj in ipairs(workspace:GetDescendants()) do
	if obj:GetAttribute(SHARED_NAMES.Attributes.DELIVERY_SURFACE_ATTRIBUTE) then
		deliverySurface = obj
		break
	end
end

local function isOnDeliverySurface(position)
	if not deliverySurface then return false end
	local localPos = deliverySurface.CFrame:PointToObjectSpace(position)
	local half = deliverySurface.Size / 2
	local tolerance = 3
	return math.abs(localPos.X) <= half.X + tolerance
		and math.abs(localPos.Z) <= half.Z + tolerance
		and localPos.Y >= -(half.Y + tolerance)
		and localPos.Y <= half.Y + 6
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

	if item:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) and isOnDeliverySurface(cframe.Position) then
		OrdersService.DeliverOrder(player,item)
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
    Net:Handle("AddOnTray", ValidateAddOnTrayRequest)
    Net:Handle("StartDragRequest", ValidateStartDragRequest)
    Net:Connect("EndDrag", ValidateEndDragRequest)
end

function DragFoodService.Start(Services)
	OrdersService = Services.OrdersService
end

return DragFoodService