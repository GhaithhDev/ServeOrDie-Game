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
local ActionLockService = nil

local hookedPlayers = {} -- [Player] = true, guards against double-hooking Died per player

-- A mid-drag death fires none of the DraggingPlayerId-clearing paths below
-- (those all require a live client to send a follow-up request) -- without
-- this, the ActionLock's "Food" hold would survive death and permanently
-- block Gun/Dome for the rest of that player's session.
local function ensureHooked(player: Player)
	if hookedPlayers[player] then
		return
	end
	hookedPlayers[player] = true

	local function hookCharacter(character: Model)
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			humanoid.Died:Connect(function()
				ActionLockService.Release(player, "Food")
			end)
		end
	end

	player.CharacterAdded:Connect(hookCharacter)
	if player.Character then
		hookCharacter(player.Character)
	end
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
DragFoodService.GetOccupyingTray = GetOccupyingTray

-- Clears both directions of the tray<->surface occupancy link for whatever
-- surface the tray currently sits on, looked up from the tray itself -- so
-- callers never need to separately track/pass which surface a tray came
-- from. Shared by player pickup (ValidateStartDragRequest), delivery
-- (ValidatePlaceTrayRequest's kitchen-return), and WaiterService's
-- resetTrayToKitchen.
local function ClearSurfaceOccupancy(tray: Model)
	local surfaceValue = tray:FindFirstChild(SHARED_NAMES.ObjectValues.TRAY_SURFACE_VALUE_NAME)
	local surface = surfaceValue and (surfaceValue :: ObjectValue).Value
	if surface then
		local occupiedValue = (surface :: Instance):FindFirstChild(SHARED_NAMES.ObjectValues.TRAY_OCCUPIED_VALUE_NAME)
		if occupiedValue then
			(occupiedValue :: ObjectValue).Value = nil
		end
	end
	if surfaceValue then
		(surfaceValue :: ObjectValue).Value = nil
	end
end
DragFoodService.ClearSurfaceOccupancy = ClearSurfaceOccupancy

-- The only FOOD_SURFACE part clearly meant as a staging/home spot by name --
-- there's no tray template anywhere in the game, so "sending a tray back to
-- the kitchen" is always repositioning the one existing tray here, never a
-- real spawn. Shared by WaiterService (returning an emptied tray) and
-- ValidatePlaceTrayRequest (after a successful delivery).
local function GetReadyOrderHolder(): BasePart?
	local kitchen = workspace:FindFirstChild("Kitchen")
	local holder = kitchen and kitchen:FindFirstChild("ReadyOrderHolder")
	return holder :: BasePart?
end
DragFoodService.GetReadyOrderHolder = GetReadyOrderHolder

-- Trays (and whatever gets placed on one) can end up carried by a waiter
-- walking through the dome shield, same as a player -- put them in the same
-- collision group so they never collide with it, matching CollisionsGroups'
-- treatment of player characters.
local function SetDomePassthroughCollision(item: Instance)
	if item:IsA("BasePart") then
		item.CollisionGroup = "Players"
	end
	for _, d in item:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = "Players"
		end
	end
end
DragFoodService.SetDomePassthroughCollision = SetDomePassthroughCollision

local function weldToPrimary(primaryPart: BasePart, part: BasePart)
	local weld = part:FindFirstChildWhichIsA("WeldConstraint") or Instance.new("WeldConstraint")
	weld.Part0 = primaryPart
	weld.Part1 = part
	weld.Parent = part
end

-- Attaches a tray to character's carrying arm: non-collidable/unanchored/massless,
-- a RigidConstraint from the character's "Right Arm"/"RightGripAttachment" to the
-- tray's PrimaryPart, plus the carry animation. Shared by player pickup
-- (ValidateStartDragRequest) and WaiterService (same R6 rig, same carry mechanic,
-- no separate implementation).
--
-- Welds form a strict two-level tree -- tray.PrimaryPart <- each food item's own
-- PrimaryPart <- that item's other parts -- never straight from every part to
-- the tray. A multi-part food item (e.g. a Union-built model like Burger) has
-- no internal joints of its own (confirmed via GetJoints() -- its pieces were
-- only ever staying put because they were Anchored); welding every one of
-- those pieces directly to the tray in parallel, with no relation to each
-- other, momentarily leaves some of them with no connection at all mid-weld
-- and lets the physics solver fling or drop them. Routing each item's pieces
-- through its own PrimaryPart first keeps exactly one path to the tray with
-- no redundant/conflicting loops, while still covering every single part.
function DragFoodService.AttachTrayToArm(tray: Model, character: Model)
	local primaryPart = tray.PrimaryPart :: BasePart
	local rightArm = character:FindFirstChild("Right Arm") :: BasePart?
	local gripAttachment = rightArm and rightArm:FindFirstChild("RightGripAttachment")

	-- Checked before any mutation (same "validate fully first" discipline as
	-- ValidatePlaceTrayRequest) so a rig missing these -- e.g. a future
	-- non-R6 customer template used by WaiterService, not just players --
	-- fails loudly instead of leaving the tray half-transformed.
	if not (rightArm and gripAttachment) then
		warn("DragFoodService.AttachTrayToArm: no Right Arm/RightGripAttachment on", character:GetFullName())
		return
	end

	for _, d in tray:GetDescendants() do
		if d:IsA('BasePart') then
			d.CanCollide = false
			d.CanQuery = false
			d.Anchored = false
			d.Massless = true
		end
	end

	for _, child in tray:GetChildren() do
		if child:IsA('BasePart') then
			if child ~= primaryPart then
				weldToPrimary(primaryPart, child)
			end
		elseif child:IsA('Model') then
			local itemPrimary = child.PrimaryPart or child:FindFirstChildWhichIsA('BasePart', true)
			if itemPrimary then
				weldToPrimary(primaryPart, itemPrimary)
				for _, itemPart in child:GetDescendants() do
					if itemPart:IsA('BasePart') and itemPart ~= itemPrimary then
						weldToPrimary(itemPrimary, itemPart)
					end
				end
			end
		end
	end

	local rigidConstraint = primaryPart:FindFirstChildWhichIsA("RigidConstraint") or Instance.new("RigidConstraint")
	rigidConstraint.Attachment0 = gripAttachment :: Attachment
	rigidConstraint.Attachment1 = primaryPart:FindFirstChildWhichIsA("Attachment")
	rigidConstraint.Parent = rightArm
	AnimationService.Play(character, "CarryTray", true, Enum.AnimationPriority.Action)
end

-- Detaches a tray from a character's arm: destroys the RigidConstraint (found by
-- Attachment1 match), stops the carry animation, destroys internal welds, resets
-- Massless. Deliberately does NOT touch CanCollide/Anchored -- that's owned by
-- whatever positions the tray next (see SnapTrayOntoSurface), per the physics-
-- ordering fix: re-enabling collision before the tray is repositioned, while it
-- still overlaps the character, triggers a depenetration launch.
function DragFoodService.DetachTrayFromArm(tray: Model, character: Model?)
	local primaryPart = tray.PrimaryPart :: BasePart
	local trayAttachment = primaryPart:FindFirstChildWhichIsA("Attachment")
	local rightArm = character and character:FindFirstChild("Right Arm")
	if rightArm and trayAttachment then
		for _, inst in rightArm:GetChildren() do
			if inst:IsA("RigidConstraint") and inst.Attachment1 == trayAttachment then
				inst:Destroy()
				break
			end
		end
	end
	if character then
		AnimationService.Stop(character, "CarryTray", 0.2)
	end

	for _, d in tray:GetDescendants() do
		if d:IsA('BasePart') then
			d.Massless = false
			local weld = d:FindFirstChildWhichIsA("WeldConstraint")
			if weld then
				weld:Destroy()
			end
		end
	end
end

-- Moves an already-detached tray onto a food surface and restores its resting
-- physics state, then records the occupancy cross-links both ways. Must only be
-- called once the tray is no longer arm-attached (see DetachTrayFromArm) --
-- moving it into its final position while still overlapping a dynamic body is
-- what caused the original depenetration-launch bug.
function DragFoodService.SnapTrayOntoSurface(tray: Model, surfacePart: BasePart)
	local _, surfaceYaw, _ = surfacePart.CFrame:ToOrientation()
	local snapHeight = surfacePart.Size.Y / 2
	local finalCFrame = CFrame.new(surfacePart.Position + Vector3.new(0, snapHeight, 0)) * CFrame.Angles(0, surfaceYaw, 0)

	tray:PivotTo(finalCFrame)

	for _, d in tray:GetDescendants() do
		if d:IsA('BasePart') then
			d.CanQuery = true
			d.Anchored = true
		end
	end

	getOrCreateObjectValue(surfacePart, SHARED_NAMES.ObjectValues.TRAY_OCCUPIED_VALUE_NAME).Value = tray
	getOrCreateObjectValue(tray, SHARED_NAMES.ObjectValues.TRAY_SURFACE_VALUE_NAME).Value = surfacePart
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
	if tray and tray:GetAttribute(SHARED_NAMES.Attributes.WAITER_CLAIM_ATTRIBUTE) then
		warn("request rejected; tray is claimed by a waiter")
		return
	end

	ensureHooked(player)
	if not ActionLockService.TryAcquire(player, "Food") then
		warn("request rejected; player is busy with another action")
		return
	end

	if tray then
		item.Parent = tray.Parent
	end

	if item:GetAttribute(SHARED_NAMES.Attributes.TRAY_ATTRIBUTE) then
		ClearSurfaceOccupancy(item)
		DragFoodService.AttachTrayToArm(item, char)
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
	ActionLockService.Release(player, "Food")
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
		ActionLockService.Release(player, "Food")
		return
	end
	if GetOccupyingTray(surfacePart) then
		warn("food surface already has a tray")
		tray:SetAttribute("DraggingPlayerId", nil)
		ActionLockService.Release(player, "Food")
		return
	end

	-- 1-2) Detach from the player's arm (destroy RigidConstraint, stop CarryTray,
	-- destroy internal welds, reset Massless) while it's still non-collidable.
	DragFoodService.DetachTrayFromArm(tray, player.Character)

	-- 3-4) Move to its resting spot and restore CanQuery/Anchored, still while
	-- non-collidable at the start of this step — see SnapTrayOntoSurface.
	tray:SetAttribute("DraggingPlayerId", nil)
	ActionLockService.Release(player, "Food")
	DragFoodService.SnapTrayOntoSurface(tray, surfacePart)

	local table = TablesService.GetTableByDeliverySurface(surfacePart)
	if table then
		local delivered = OrdersService.DeliverOrder(player, tray, table)
		if delivered then
			-- Successful delivery: the tray doesn't stay on the table -- send
			-- it straight back to its kitchen staging spot (same handoff
			-- WaiterService's resetTrayToKitchen uses) instead of sitting
			-- there until someone manually drags it away.
			ClearSurfaceOccupancy(tray)
			local kitchenHolder = GetReadyOrderHolder()
			if kitchenHolder then
				DragFoodService.SnapTrayOntoSurface(tray, kitchenHolder)
			end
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
		ActionLockService.Release(player, "Food")
		return
	end

	item.Parent = tray
	item:PivotTo(itemCFrame)
	item:SetAttribute("DraggingPlayerId", nil)
	ActionLockService.Release(player, "Food")
	SetDomePassthroughCollision(item)

	-- If the tray itself is currently held (AttachTrayToArm already ran and
	-- won't run again until it's picked up fresh), this item missed that
	-- pass -- match its CanQuery state so it isn't independently query-able
	-- while the rest of the tray it's now part of is in-hand.
	if tray:GetAttribute("DraggingPlayerId") then
		for _, d in item:GetDescendants() do
			if d:IsA("BasePart") then
				d.CanQuery = false
			end
		end
	end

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
	ActionLockService = Services.ActionLockService

	local tray = workspace:FindFirstChild("Tray")
	if tray then
		SetDomePassthroughCollision(tray)
	end
end

return DragFoodService
