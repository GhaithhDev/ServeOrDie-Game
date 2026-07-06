--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService('RunService')
local Players = game:GetService('Players')
local UserInputService = game:GetService('UserInputService')

--//Configs
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)
local DragConfigs = require(ReplicatedStorage.Shared.Configs.Food.DragConfigs)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)
local OFFSET = DragConfigs.FOOD_FROM_CHARACTER_OFFSET

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local DragFoodController = {}

local ActionLockController = nil

--//Cache
local localPlayer = Players.LocalPlayer
local Mouse = localPlayer:GetMouse()
local character = localPlayer.Character or localPlayer.CharacterAdded:Wait()
local root = character:WaitForChild('HumanoidRootPart')

local draggedItem = nil
local isDragging = false
local isHoldingTray = false
local potentialDraggedItem = nil
local potentialContainer = nil
local containerHighlight = nil
local draggingOnTray = nil
local isRequestPending = false
local targetSurface = nil
local targetSurfaceHighlight = nil

-- Respawn safety net: a mid-drag death leaves isDragging stuck true today
-- (nothing else resets it), which would otherwise permanently hold the
-- Food action lock for the rest of the session.
localPlayer.CharacterAdded:Connect(function(newChar)
	character = newChar
	root = newChar:WaitForChild('HumanoidRootPart')
	isDragging = false
	isHoldingTray = false
	if ActionLockController then
		ActionLockController.Release("Food")
	end
end)

local function GetAttributeAncestor(object, attr)
	while object do
		if object:GetAttribute(attr) then return object end
		object = object.Parent
	end
end

local function isSurfaceOccupied(surface): boolean
	local value = surface:FindFirstChild(SHARED_NAMES.ObjectValues.TRAY_OCCUPIED_VALUE_NAME)
	return value ~= nil and value.Value ~= nil
end

local function clearHighlight(item, name)
	if not item then return end
	local h = item:FindFirstChild(name)
	if h then h:Destroy() end
end

local function clearContainerHighlight()
	if containerHighlight then
		containerHighlight:Destroy()
		containerHighlight = nil
	end
end

local function clearTargetSurfaceHighlight()
	if targetSurfaceHighlight then
		targetSurfaceHighlight:Destroy()
		targetSurfaceHighlight = nil
	end
end

local function DraggingOnTray()
	local size = draggedItem:GetExtentsSize()
	local highlight = draggedItem:FindFirstChild('TrayHighlight') or Instance.new('Highlight')
	highlight.Name = 'TrayHighlight'
	highlight.FillTransparency = 0.5
	highlight.Parent = draggedItem
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {character, draggedItem}
	local parts = workspace:GetPartBoundsInBox(draggedItem:GetPivot(), size, params)
	local overlap = false
	for _, p in parts do
		if GetAttributeAncestor(p, 'FOOD_ITEM') then overlap = true break end
	end
	highlight.FillColor = overlap and Color3.fromRGB(255,0,0) or Color3.fromRGB(0,255,0)
end

-- Camera-forward raycast is cast this far regardless of TRAY_SNAP_RANGE --
-- the range limit is enforced afterward against the character's position
-- (see isWithinTraySnapRange), not by truncating the ray itself, since the
-- camera can sit at a different distance from a surface than the character
-- does (e.g. a zoomed-out or offset camera).
local CAMERA_RAY_DISTANCE = 1000

local function isWithinTraySnapRange(hitPosition: Vector3): boolean
	return (hitPosition - root.Position).Magnitude <= DragConfigs.TRAY_SNAP_RANGE
end

-- Identifies which food surface to place a carried tray onto, highlighting it
-- and coloring by occupancy. Mouse first (same Mouse.TargetFilter/Target/Hit
-- idiom DragItem() already uses for regular food-item placement), so the
-- player can pick a specific surface instead of whatever's dead-center on
-- screen; FOOD_SURFACE_ATTRIBUTE is never present on the carried tray itself,
-- so accidentally pointing at our own tray naturally falls through to the
-- camera-forward fallback below. Both checks require the hit surface to be
-- within TRAY_SNAP_RANGE of the character, not the camera.
local function UpdateTrayTargeting()
	local camera = workspace.CurrentCamera

	Mouse.TargetFilter = character
	local hitSurface = GetAttributeAncestor(Mouse.Target, SHARED_NAMES.Attributes.FOOD_SURFACE_ATTRIBUTE)
	if hitSurface and not isWithinTraySnapRange(Mouse.Hit.Position) then
		hitSurface = nil
	end

	if not hitSurface then
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = {character, draggedItem}
		local result = workspace:Raycast(
			camera.CFrame.Position,
			camera.CFrame.LookVector * CAMERA_RAY_DISTANCE,
			params
		)
		if result and isWithinTraySnapRange(result.Position) then
			hitSurface = GetAttributeAncestor(result.Instance, SHARED_NAMES.Attributes.FOOD_SURFACE_ATTRIBUTE)
		else
			hitSurface = nil
		end
	end

	if targetSurface ~= hitSurface then
		clearTargetSurfaceHighlight()
		targetSurface = hitSurface
		if targetSurface then
			targetSurfaceHighlight = Instance.new('Highlight')
			targetSurfaceHighlight.Name = 'TargetSurfaceHighlight'
			targetSurfaceHighlight.FillTransparency = 0.5
			targetSurfaceHighlight.Parent = targetSurface
		end
	end

	if targetSurfaceHighlight then
		local occupied = isSurfaceOccupied(targetSurface)
		local color = occupied and Color3.fromRGB(255, 0, 0) or Color3.fromRGB(0, 255, 0)
		targetSurfaceHighlight.FillColor = color
		targetSurfaceHighlight.OutlineColor = color
	end
end

local function DragItem()
	if not draggedItem then return end
	Mouse.TargetFilter = character
	local surfaceObject = GetAttributeAncestor(Mouse.Target, 'FOOD_SURFACE')
		or GetAttributeAncestor(Mouse.Target, 'TRAY')
	if surfaceObject then
		local mousePos = Mouse.Hit.Position
		local position = Vector3.new(mousePos.X, mousePos.Y, mousePos.Z)
		draggedItem:PivotTo(CFrame.new(position) * draggedItem:GetPivot().Rotation)
		draggingOnTray = GetAttributeAncestor(Mouse.Target, 'TRAY')
		if draggingOnTray then
			DraggingOnTray()
		else
			clearHighlight(draggedItem, 'TrayHighlight')
		end
	else
		draggingOnTray = nil
		clearHighlight(draggedItem, 'TrayHighlight')
		local direction = (Mouse.Hit.Position - root.Position).Unit
		draggedItem:PivotTo(CFrame.new(root.Position + direction * OFFSET) * draggedItem:GetPivot().Rotation)
	end
end

local function LookForItem()
	local target = Mouse.Target
	local newDraggable = target and GetAttributeAncestor(target, 'DRAGGABLE') or nil
	local newContainer = (not newDraggable) and target and GetAttributeAncestor(target, 'FOOD_CONTAINER_TYPE') or nil

	if potentialDraggedItem ~= newDraggable then
		clearHighlight(potentialDraggedItem, 'Highlight')
		potentialDraggedItem = newDraggable
		if newDraggable then
			local h = Instance.new('Highlight')
			h.FillTransparency = 1
			h.OutlineColor = Color3.new(1,1,1)
			h.Parent = newDraggable
		end
	end

	if potentialContainer ~= newContainer then
		-- Fix #1: destroy by direct reference, no FindFirstChild search
		clearContainerHighlight()
		potentialContainer = newContainer
		if newContainer then
			containerHighlight = Instance.new('Highlight')
			containerHighlight.Name = 'ContainerHighlight'
			containerHighlight.FillTransparency = 0.7
			containerHighlight.FillColor = Color3.fromRGB(255, 200, 0)
			containerHighlight.OutlineColor = Color3.fromRGB(255, 200, 0)
			containerHighlight.Parent = newContainer:FindFirstAncestorOfClass('Model') or newContainer
		end
	end
end

local function StartDrag(item)
	clearHighlight(item, 'Highlight')
	clearContainerHighlight()
	draggedItem = item
	potentialDraggedItem = nil
	potentialContainer = nil
	if item:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) then
		isHoldingTray = true
	else
		isHoldingTray = false
	end

	for _, d in draggedItem:GetDescendants() do
		if d:IsA('BasePart') then
			if not isHoldingTray then
				d.CanCollide = false
				d.CanQuery = false
				d.Anchored = true
			end
			
		end
	end
	isDragging = true
end

local function EndDrag()
	for _, d in draggedItem:GetDescendants() do
		if d:IsA('BasePart') then
			d.CanCollide = true
			d.CanQuery = true
		end
	end
	clearHighlight(draggedItem, 'TrayHighlight')
	clearTargetSurfaceHighlight()
	targetSurface = nil
	draggedItem = nil
	isDragging = false
	isHoldingTray = false
	draggingOnTray = nil
	ActionLockController.Release("Food")
end

local function OnMousePressed()
	if isRequestPending then return end
	if potentialDraggedItem and not isDragging then
		if not ActionLockController.TryAcquire("Food") then return end
		local itemToRequest = potentialDraggedItem
		isRequestPending = true
		local success = Net:Invoke(RemoteConfig.Food.Cooking.StartDragRequest.Name, itemToRequest)
		isRequestPending = false
		if not success then
			ActionLockController.Release("Food")
			return
		end
		StartDrag(itemToRequest)
	elseif potentialContainer and not isDragging then
		if not ActionLockController.TryAcquire("Food") then return end
		local crate = potentialContainer
		clearContainerHighlight()
		potentialContainer = nil
		isRequestPending = true
		local food = Net:Invoke(RemoteConfig.Food.Cooking.ContainerRequest.Name, crate)
		isRequestPending = false
		if not food then
			ActionLockController.Release("Food")
			return
		end
		StartDrag(food)
	elseif isDragging and draggedItem then
		if isHoldingTray then
			if not targetSurface or isSurfaceOccupied(targetSurface) then
				return -- no valid/free target, no-op
			end
			local tray = draggedItem
			local surface = targetSurface
			EndDrag()
			isRequestPending = true
			local ok = Net:Invoke(RemoteConfig.Food.Cooking.PlaceTrayRequest.Name, tray, surface)
			isRequestPending = false
			if not ok then warn('PlaceTrayRequest rejected') end
			return
		end

		local cframe = draggedItem:GetPivot()
		local item = draggedItem
		local tray = draggingOnTray
		if tray then
			EndDrag()
			isRequestPending = true
			local ok = Net:Invoke(RemoteConfig.Food.Cooking.AddOnTray.Name, item, item:GetPivot(), tray)
			isRequestPending = false
			if not ok then warn('AddOnTray rejected') end
			return
		end
		EndDrag()
		Net:RemoteEvent(RemoteConfig.Food.Cooking.EndDrag.Name):FireServer(item, cframe)
	end
end

local function Update(dt)
	if isHoldingTray then UpdateTrayTargeting() return end
	if isDragging then DragItem() return end
	LookForItem()
end

RunService.RenderStepped:Connect(Update)
UserInputService.InputBegan:Connect(function(input, gpe)
	if gpe then return end
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		OnMousePressed()
	end
end)

function DragFoodController.Start(Controllers)
	ActionLockController = Controllers.ActionLockController
end

return DragFoodController
