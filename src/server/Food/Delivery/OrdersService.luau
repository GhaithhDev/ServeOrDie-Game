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
local Manager = nil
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

function OrdersService.DeliverOrder(player, tray, table)
    local order = table and activeOrders[table]
    if not order then
        Net:RemoteEvent(RemoteConfig.Food.Delivery.OrderRejected.Name):FireClient(player)
        return
    end

    local trayItems = countTrayItems(tray)
    if not itemsMatch(trayItems, order.items) then
        Net:RemoteEvent(RemoteConfig.Food.Delivery.OrderRejected.Name):FireClient(player)
        return
    end

    activeOrders[table] = nil
    Net:RemoteEvent(RemoteConfig.Food.Delivery.OrderCompleted.Name):FireAllClients(order.id, table, player.UserId)
    Manager.Add(player, "Coins", OrdersConfigs.COINS_PER_ORDER)
    if MatchStatsService then
        MatchStatsService.RecordCoinsEarned(player, OrdersConfigs.COINS_PER_ORDER)
        MatchStatsService.RecordOrderDelivered(player)
    end
    for _, child in ipairs(tray:GetChildren()) do
        if child:GetAttribute(SHARED_NAMES.Attributes.FOOD_ITEM_ATTRIBUTE) then
            child:Destroy()
        end
    end

    if TablesService then
        TablesService.OnOrderDelivered(table, player)
    end
end

function OrdersService.Start(Services)
	TablesService = Services.TablesService
	Manager = Services.Manager
	MatchStatsService = Services.MatchStatsService
end

return OrdersService
