local Players = game:GetService('Players')
local ReplicatedStorage = game:GetService('ReplicatedStorage')
local TweenService = game:GetService('TweenService')

local player = Players.LocalPlayer

--//Packages
local Net = require(ReplicatedStorage.Shared.Packages.Net)

local screenGui = player:WaitForChild("PlayerGui"):WaitForChild("OrdersUI")
local ordersFrame = screenGui:WaitForChild("OrdersFrame")
local uiList = ordersFrame:FindFirstChild("UIListLayout")
local uiPad = ordersFrame:FindFirstChild("UIPadding")

local orderCards = {}

local function createCard(order)
	local card = Instance.new('Frame')
	card.Name = order.id
	card.Size = UDim2.new(0, 140, 0, 110)
	card.BackgroundColor3 = Color3.fromRGB(35, 35, 35)
	card.BorderSizePixel = 0
	card.Parent = ordersFrame

	local corner = Instance.new('UICorner')
	corner.CornerRadius = UDim.new(0, 10)
	corner.Parent = card

	local title = Instance.new('TextLabel')
	title.Size = UDim2.new(1, 0, 0, 22)
	title.Position = UDim2.new(0, 0, 0, 4)
	title.BackgroundTransparency = 1
	title.Text = 'ORDER'
	title.TextColor3 = Color3.fromRGB(255, 210, 50)
	title.TextScaled = true
	title.Font = Enum.Font.GothamBold
	title.Parent = card

	local itemLines = {}
	for food, count in pairs(order.items) do
		table.insert(itemLines, count .. 'x ' .. food)
	end

	local items = Instance.new('TextLabel')
	items.Size = UDim2.new(1, -10, 0, 55)
	items.Position = UDim2.new(0, 5, 0, 28)
	items.BackgroundTransparency = 1
	items.Text = table.concat(itemLines, '\n')
	items.TextColor3 = Color3.fromRGB(240, 240, 240)
	items.TextScaled = true
	items.Font = Enum.Font.Gotham
	items.TextXAlignment = Enum.TextXAlignment.Left
	items.TextYAlignment = Enum.TextYAlignment.Top
	items.Parent = card

	local timerBg = Instance.new('Frame')
	timerBg.Size = UDim2.new(1, -10, 0, 8)
	timerBg.Position = UDim2.new(0, 5, 1, -13)
	timerBg.BackgroundColor3 = Color3.fromRGB(70, 70, 70)
	timerBg.BorderSizePixel = 0
	timerBg.Parent = card
	Instance.new('UICorner', timerBg).CornerRadius = UDim.new(1, 0)

	local fill = Instance.new('Frame')
	fill.Size = UDim2.new(1, 0, 1, 0)
	fill.BackgroundColor3 = Color3.fromRGB(60, 210, 100)
	fill.BorderSizePixel = 0
	fill.Parent = timerBg
	Instance.new('UICorner', fill).CornerRadius = UDim.new(1, 0)

	TweenService:Create(fill, TweenInfo.new(order.duration, Enum.EasingStyle.Linear), {
		Size = UDim2.new(0, 0, 1, 0),
		BackgroundColor3 = Color3.fromRGB(210, 50, 50)
	}):Play()

	orderCards[order.id] = card
end

local function removeCard(orderId, flashColor)
	local card = orderCards[orderId]
	if not card then return end
	orderCards[orderId] = nil
	TweenService:Create(card, TweenInfo.new(0.15), { BackgroundColor3 = flashColor }):Play()
	task.delay(0.4, function() card:Destroy() end)
end


Net:Connect("OrderCreated", createCard)

Net:Connect("OrderCompleted", function(orderId)
	removeCard(orderId, Color3.fromRGB(50, 200, 80))
end)

Net:Connect("OrderExpired", function(orderId)
	removeCard(orderId, Color3.fromRGB(200, 50, 50))
end)

Net:Connect("OrderRejected", function()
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