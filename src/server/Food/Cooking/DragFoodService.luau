--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local DragConfigs = require(ReplicatedStorage.Shared.Configs.Food.DragConfigs)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local DragFoodService = {}
local AnimationService = nil
local OrdersService = nil
local TablesService = nil

local function GetTrayDescendant(object)
	while object do
		if object:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) then
			return object
		end
		object = object.Parent
	end
    return nil
end

local function getOrCreateObjectValue(parent: Instance, name: string): ObjectValue
	local value = parent:FindFirstChild(name) :: ObjectValue?
	if not value then
		value = Instance.new("ObjectValue")
		value.Name = name
		value.Parent = parent
	end
	return value
end

local function GetOccupyingTray(surfacePart: BasePart): Model?
	local value = surfacePart:FindFirstChild(SHARED_NAMES.ObjectValues.TRAY_OCCUPIED_VALUE_NAME)
	return value and (value :: ObjectValue).Value :: Model?
end

local function ValidateStartDragRequest(player: Player, item)
	local char = player.Character
	if not char then
		warn("request rejected; player has no character")
		return
	end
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

	if item:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) then
		local surfaceValue = item:FindFirstChild(SHARED_NAMES.ObjectValues.TRAY_SURFACE_VALUE_NAME) :: ObjectValue?
		local previousSurface = surfaceValue and surfaceValue.Value
		if previousSurface then
			local occupiedValue = previousSurface:FindFirstChild(SHARED_NAMES.ObjectValues.TRAY_OCCUPIED_VALUE_NAME) :: ObjectValue?
			if occupiedValue then
				occupiedValue.Value = nil
			end
			(surfaceValue :: ObjectValue).Value = nil
		end

		for _, d in item:GetDescendants() do
			if d:IsA('BasePart') then
				d.CanCollide = false
				d.CanQuery = false
				d.Anchored = false
				d.Massless = true
				if d ~= item.PrimaryPart then
					local weld = d:FindFirstChildWhichIsA("WeldConstraint") or Instance.new("WeldConstraint")
					weld.Part0 = item.PrimaryPart
					weld.Part1 = d
					weld.Parent = d
				end
			end
		end
		local rigidConstraint = item.PrimaryPart:FindFirstChildWhichIsA("RigidConstraint") or Instance.new("RigidConstraint")
		rigidConstraint.Attachment0 = char:FindFirstChild("Right Arm"):FindFirstChild("RightGripAttachment")
		rigidConstraint.Attachment1 = item.PrimaryPart:FindFirstChildWhichIsA("Attachment")
		rigidConstraint.Parent = char:FindFirstChild("Right Arm")
		AnimationService.Play(char, "CarryTray", true, Enum.AnimationPriority.Action)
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

	return true
end

-- Validates fully before mutating anything, so a rejection leaves the tray exactly
-- as it was (still attached to the arm, still animating) — nothing to snap back.
local function ValidatePlaceTrayRequest(player: Player, tray: Model, surfacePart: BasePart)
	if typeof(tray) ~= "Instance" or not tray:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) then
		warn("invalid tray")
		return
	end
	if tray:GetAttribute("DraggingPlayerId") ~= player.UserId then
		warn("Player is not currently dragging the tray")
		return
	end
	if typeof(surfacePart) ~= "Instance" or not surfacePart:IsA("BasePart")
		or not surfacePart:GetAttribute(SHARED_NAMES.Attributes.FOOD_SURFACE_ATTRIBUTE) then
		warn("invalid food surface")
		tray:SetAttribute("DraggingPlayerId", nil)
		return
	end
	if GetOccupyingTray(surfacePart) then
		warn("food surface already has a tray")
		tray:SetAttribute("DraggingPlayerId", nil)
		return
	end

	local primaryPart = tray.PrimaryPart :: BasePart
	local trayAttachment = primaryPart:FindFirstChildWhichIsA("Attachment")
	local char = player.Character
	local rightArm = char and char:FindFirstChild("Right Arm")
	if rightArm and trayAttachment then
		for _, inst in rightArm:GetChildren() do
			if inst:IsA("RigidConstraint") and inst.Attachment1 == trayAttachment then
				inst:Destroy()
				break
			end
		end
	end
	if char then
		AnimationService.Stop(char, "CarryTray", 0.2)
	end

	-- 2) Destroy the tray's own internal welds and reset Massless — safe now that
	-- the tray is no longer linked to the character.
	for _, d in tray:GetDescendants() do
		if d:IsA('BasePart') then
			d.Massless = false
			local weld = d:FindFirstChildWhichIsA("WeldConstraint")
			if weld then
				weld:Destroy()
			end
		end
	end

	-- 3) Move the tray to its resting spot WHILE STILL NON-COLLIDABLE. At this
	-- point it's still sitting at its held position, directly overlapping the
	-- character — re-enabling CanCollide before this move would make it solid
	-- and (per the next step) immovable while overlapping a still-dynamic body,
	-- which triggers a depenetration launch independent of the constraint issue.
	local _, surfaceYaw, _ = surfacePart.CFrame:ToOrientation()
	local traySize = tray:GetExtentsSize()
	local snapHeight = surfacePart.Size.Y / 2 + traySize.Y / 2 + DragConfigs.TRAY_SURFACE_CLEARANCE
	local finalCFrame = CFrame.new(surfacePart.Position + Vector3.new(0, snapHeight, 0)) * CFrame.Angles(0, surfaceYaw, 0)

	tray:SetAttribute("DraggingPlayerId", nil)
	tray:PivotTo(finalCFrame)

	-- 4) Only now, resting in its final position with nothing to overlap, restore
	-- CanCollide/CanQuery/Anchored.
	for _, d in tray:GetDescendants() do
		if d:IsA('BasePart') then
			d.CanQuery = true
			d.Anchored = true
		end
	end

	getOrCreateObjectValue(surfacePart, SHARED_NAMES.ObjectValues.TRAY_OCCUPIED_VALUE_NAME).Value = tray
	getOrCreateObjectValue(tray, SHARED_NAMES.ObjectValues.TRAY_SURFACE_VALUE_NAME).Value = surfacePart

	local table = TablesService.GetTableByDeliverySurface(surfacePart)
	if table then
		OrdersService.DeliverOrder(player, tray, table)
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
    Net:Handle(RemoteConfig.Food.Cooking.PlaceTrayRequest.Name, ValidatePlaceTrayRequest)
    Net:Connect(RemoteConfig.Food.Cooking.EndDrag.Name, ValidateEndDragRequest)
end

function DragFoodService.Start(Services)
	OrdersService = Services.OrdersService
	TablesService = Services.TablesService
	AnimationService = Services.AnimationService
end

return DragFoodService