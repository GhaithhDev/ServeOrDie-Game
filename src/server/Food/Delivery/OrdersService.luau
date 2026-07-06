--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local SHARED_NAMES = require(ReplicatedStorage.Shared.Configs.Food.SHARED_NAMES)
local OrdersConfigs = require(ReplicatedStorage.Shared.Configs.Food.OrdersConfigs)
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local OrdersService = {}
local activeOrders = {} -- [Model] = order, one active order per table
local orderCounter = 0

local TablesService = nil
local MatchStatsService = nil

local function generateItems()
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
	return items
end

function OrdersService.CreateOrder(table, duration: number): (string, { [string]: number })
	orderCounter += 1
	local order = {
		id = "order_" .. orderCounter,
		table = table,
		items = generateItems(),
		duration = duration,
		createdAt = tick(),
	}
	activeOrders[table] = order
	Net:RemoteEvent(RemoteConfig.Food.Delivery.OrderCreated.Name):FireAllClients(order)
	return order.id, order.items
end

task.spawn(function()
	while true do
		task.wait(1)
		local now = tick()
		for table, order in activeOrders do
			if now >= order.createdAt + order.duration then
				activeOrders[table] = nil
				Net:RemoteEvent(RemoteConfig.Food.Delivery.OrderExpired.Name):FireAllClients(order.id)
				if TablesService then
					TablesService.OnOrderExpired(table)
				end
			end
		end
	end
end)

function OrdersService.CountTrayItems(tray): { [string]: number }
	local counts = {}
	for _, child in ipairs(tray:GetChildren()) do
		if child:GetAttribute(SHARED_NAMES.Attributes.FOOD_ITEM_ATTRIBUTE) then
			counts[child.Name] = (counts[child.Name] or 0) + 1
		end
	end
	return counts
end

function OrdersService.ItemsMatch(trayItems, orderItems): boolean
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

-- Used by WaiterService's kitchen scan: which (if any) active order this
-- tray's current contents fully satisfy. Returns the table Model + order.
function OrdersService.FindMatchingOrder(trayItems)
	for table, order in activeOrders do
		if OrdersService.ItemsMatch(trayItems, order.items) then
			return table, order
		end
	end
	return nil, nil
end

function OrdersService.ClearTrayFoodItems(tray)
	for _, child in ipairs(tray:GetChildren()) do
		if child:GetAttribute(SHARED_NAMES.Attributes.FOOD_ITEM_ATTRIBUTE) then
			child:Destroy()
		end
	end
end

-- Coin/tip granting now happens in AppointmentService once the delivering
-- player answers the appointing UI (bigger "no appoint" tip vs. recruiting
-- the customer as a waiter) -- this just records the delivery fact and
-- empties the tray, then hands off to TablesService to trigger that choice.
function OrdersService.DeliverOrder(player, tray, table): boolean
    local order = table and activeOrders[table]
    if not order then
        Net:RemoteEvent(RemoteConfig.Food.Delivery.OrderRejected.Name):FireClient(player)
        return false
    end

    local trayItems = OrdersService.CountTrayItems(tray)
    if not OrdersService.ItemsMatch(trayItems, order.items) then
        Net:RemoteEvent(RemoteConfig.Food.Delivery.OrderRejected.Name):FireClient(player)
        return false
    end

    activeOrders[table] = nil
    Net:RemoteEvent(RemoteConfig.Food.Delivery.OrderCompleted.Name):FireAllClients(order.id, table, player.UserId)
    if MatchStatsService then
        MatchStatsService.RecordOrderDelivered(player)
    end
    OrdersService.ClearTrayFoodItems(tray)

    if TablesService then
        TablesService.OnOrderDelivered(table, player)
    end
    return true
end

function OrdersService.Start(Services)
	TablesService = Services.TablesService
	MatchStatsService = Services.MatchStatsService
end

return OrdersService
