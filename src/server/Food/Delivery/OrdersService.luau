--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

--//Configs
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)
local OrdersConfigs = require(ReplicatedStorage.Shared.Configs.Food.OrdersConfigs)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local OrdersService = {}
local activeOrders = {}
local orderCounter = 0

local function generateOrder()
	if #activeOrders >= OrdersConfigs.MAX_ORDERS then
		return
	end
	orderCounter += 1
	local items = {}
	for _, food in ipairs(OrdersConfigs.FOOD_TYPES) do
		local count = math.random(0, OrdersConfigs.MAX_PER_TYPE)
		if count > 0 then
			items[food] = count
		end
	end
	if next(items) == nil then
		items[OrdersConfigs.FOOD_TYPES[math.random(1, #OrdersConfigs.FOOD_TYPES)]] = 1
	end
	local order = {
		id = "order_" .. orderCounter,
		items = items,
		duration = OrdersConfigs.ORDER_DURATION,
		createdAt = tick(),
	}
	table.insert(activeOrders, order)
    Net:RemoteEvent("OrderCreated"):FireAllClients(order)
end

task.spawn(function()
	while true do
		task.wait(1)
		local now = tick()
		for i = #activeOrders, 1, -1 do
			local order = activeOrders[i]
			if now >= order.createdAt + order.duration then
				table.remove(activeOrders, i)
				Net:RemoteEvent("OrderExpired"):FireAllClients(order.id)
			end
		end
	end
end)

task.spawn(function()
	while true do
		generateOrder()
		task.wait()
	end
end)

local function countTrayItems(tray)
	local counts = {}
	for _, child in ipairs(tray:GetChildren()) do
		if child:GetAttribute(SHARED_NAMES.Attributes.FOOD_ITEM_ATTRIBUTE) then
			counts[child.Name] = (counts[child.Name] or 0) + 1
		end
	end
	return counts
end

local function itemsMatch(trayItems, orderItems)
	for food, count in pairs(orderItems) do
		if (trayItems[food] or 0) ~= count then
			return false
		end
	end
	for food, count in pairs(trayItems) do
		if (orderItems[food] or 0) ~= count then
			return false
		end
	end
	return true
end

function OrdersService.DeliverOrder(player, tray)
    local trayItems = countTrayItems(tray)
    if next(trayItems) == nil then
        Net:RemoteEvent("OrderRejected"):FireClient(player)
        return
    end

    for i, order in ipairs(activeOrders) do
        if itemsMatch(trayItems, order.items) then
            table.remove(activeOrders, i)
            Net:RemoteEvent("OrderCompleted"):FireAllClients(order.id, player.UserId)
            player.leaderstats.Points.Value += OrdersConfigs.POINTS_PER_ORDER
            for _, child in ipairs(tray:GetChildren()) do
                if child:GetAttribute(SHARED_NAMES.Attributes.FOOD_ITEM_ATTRIBUTE) then
                    child:Destroy()
                end
            end
            return
        end
    end

    Net:RemoteEvent("OrderRejected"):FireClient(player)
end

local function OnPlayerAdded(player)
	local leaderstats = Instance.new("Folder")
	leaderstats.Name = "leaderstats"
	leaderstats.Parent = player
	local points = Instance.new("IntValue")
	points.Name = "Points"
	points.Value = 0
	points.Parent = leaderstats
end
function OrdersService.Init()
	Players.PlayerAdded:Connect(OnPlayerAdded)
end

return OrdersService