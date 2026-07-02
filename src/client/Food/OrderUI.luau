local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local TweenService = game:GetService('TweenService')

local player = Players.LocalPlayer

--//Configs
local RemoteConfig = require(ReplicatedStorage.Shared.Configs.RemoteConfig)

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local playerGui = player:WaitForChild("PlayerGui")
local screenGui = playerGui:WaitForChild("OrdersUI")
local orderTemplate = ReplicatedStorage:WaitForChild("Shared")
:WaitForChild("Assets"):WaitForChild("BillboardGuis"):WaitForChild("OrderTemplate")

local orderBillboards = {}

local function createBillboard(order)
	local billboard = orderTemplate:Clone()
	billboard.Name = order.id
	billboard.Adornee = order.table.Functional.DeliverOrderArea

	local card = billboard:WaitForChild("Order")

	local itemLines = {}
	for food, count in pairs(order.items) do
		table.insert(itemLines, count .. 'x ' .. food)
	end

	local items = Instance.new('TextLabel')
	items.Name = 'Items'
	items.AnchorPoint = Vector2.new(0.5, 0)
	items.Size = UDim2.new(0.9, 0, 0.55, 0)
	items.Position = UDim2.new(0.5, 0, 0.28, 0)
	items.BackgroundTransparency = 1
	items.Text = table.concat(itemLines, '\n')
	items.TextColor3 = Color3.fromRGB(240, 240, 240)
	items.TextScaled = true
	items.Font = Enum.Font.Gotham
	items.TextXAlignment = Enum.TextXAlignment.Center
	items.TextYAlignment = Enum.TextYAlignment.Top
	items.Parent = card

	local timerBg = Instance.new('Frame')
	timerBg.Name = 'TimerBg'
	timerBg.AnchorPoint = Vector2.new(0.5, 0)
	timerBg.Size = UDim2.new(0.9, 0, 0.08, 0)
	timerBg.Position = UDim2.new(0.5, 0, 0.88, 0)
	timerBg.BackgroundColor3 = Color3.fromRGB(70, 70, 70)
	timerBg.BorderSizePixel = 0
	timerBg.Parent = card
	Instance.new('UICorner', timerBg).CornerRadius = UDim.new(1, 0)

	local fill = Instance.new('Frame')
	fill.Name = 'Fill'
	fill.Size = UDim2.new(1, 0, 1, 0)
	fill.BackgroundColor3 = Color3.fromRGB(60, 210, 100)
	fill.BorderSizePixel = 0
	fill.Parent = timerBg
	Instance.new('UICorner', fill).CornerRadius = UDim.new(1, 0)

	TweenService:Create(fill, TweenInfo.new(order.duration, Enum.EasingStyle.Linear), {
		Size = UDim2.new(0, 0, 1, 0),
		BackgroundColor3 = Color3.fromRGB(210, 50, 50)
	}):Play()

	billboard.Parent = playerGui:WaitForChild("BillboardGuis")
	billboard.Enabled = true
	orderBillboards[order.id] = billboard
end

local function removeBillboard(orderId, flashColor)
	local billboard = orderBillboards[orderId]
	if not billboard then return end
	orderBillboards[orderId] = nil
	local card = billboard:FindFirstChild("Order")
	if card then
		TweenService:Create(card, TweenInfo.new(0.15), { BackgroundColor3 = flashColor }):Play()
	end
	task.delay(0.4, function() billboard:Destroy() end)
end


Net:Connect(RemoteConfig.Food.Delivery.OrderCreated.Name, createBillboard)

Net:Connect(RemoteConfig.Food.Delivery.OrderCompleted.Name, function(orderId)
	removeBillboard(orderId, Color3.fromRGB(50, 200, 80))
end)

Net:Connect(RemoteConfig.Food.Delivery.OrderExpired.Name, function(orderId)
	removeBillboard(orderId, Color3.fromRGB(200, 50, 50))
end)

Net:Connect(RemoteConfig.Food.Delivery.OrderRejected.Name, function()
	local notif = Instance.new('TextLabel')
	notif.Size = UDim2.new(0, 220, 0, 44)
	notif.AnchorPoint = Vector2.new(0.5, 0.5)
	notif.Position = UDim2.new(0.5, 0, 0.8, 0)
	notif.BackgroundColor3 = Color3.fromRGB(180, 40, 40)
	notif.TextColor3 = Color3.fromRGB(255, 255, 255)
	notif.Text = 'Wrong order!'
	notif.TextScaled = true
	notif.Font = Enum.Font.GothamBold
	notif.BorderSizePixel = 0
	notif.Parent = screenGui
	Instance.new('UICorner', notif).CornerRadius = UDim.new(0, 8)
	task.delay(1.5, function()
		TweenService:Create(notif, TweenInfo.new(0.5), {
			TextTransparency = 1, BackgroundTransparency = 1
		}):Play()
		task.delay(0.5, function() notif:Destroy() end)
	end)
end)

return {}