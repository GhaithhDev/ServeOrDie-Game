--[[
	WarmupService

	Destroying a complex mesh-heavy NPC rig (WrapDeformer-based) pays a real,
	deferred Roblox engine cost (~300-650ms, landing 0.4-1.5s later) — confirmed
	via live profiling, unrelated to death/ragdoll/game logic; a plain Part shows
	none of it.

	That "warm" state is TRANSIENT, not permanent: a follow-up destroy just ~2s
	later still paid a partial residual cost. A real player's first kill could
	happen anywhere from seconds to minutes after server boot, so a one-time
	warmup at boot can't reliably protect it — the state decays before it's used.

	Instead, this keeps the relevant engine caches continuously warm for the
	server's whole lifetime: every KEEP_WARM_INTERVAL seconds, spawn+destroy a
	disposable, invisible clone of each complex rig far below the map.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local WarmupService = {}

local WARMUP_POSITION = Vector3.new(0, -1000, 0) -- far below the map, never visible
local KEEP_WARM_INTERVAL = 2 -- seconds; conservative relative to the observed decay

local function getWarmupTemplates(): { Instance }
	local templates = {}
	local assets = ReplicatedStorage.Shared:FindFirstChild("Assets")
	if not assets then
		return templates
	end

	local npcs = assets:FindFirstChild("NPCs")
	if npcs then
		local zombie = npcs:FindFirstChild("Zombie")
		if zombie then
			table.insert(templates, zombie)
		end

		local customers = npcs:FindFirstChild("Customers")
		if customers then
			for _, template in customers:GetChildren() do
				table.insert(templates, template)
			end
		end
	end

	local coins = assets:FindFirstChild("Coins")
	if coins then
		local coin = coins:FindFirstChild("Coin")
		if coin then
			table.insert(templates, coin)
		end
	end

	return templates
end

local function warmupModel(template: Instance)
	if not template:IsA("Model") then
		return
	end
	local clone = template:Clone()
	clone:PivotTo(CFrame.new(WARMUP_POSITION))
	clone.Parent = workspace
	clone:Destroy()
end

function WarmupService.Start()
	task.spawn(function()
		while true do
			for _, template in getWarmupTemplates() do
				warmupModel(template)
			end
			task.wait(KEEP_WARM_INTERVAL)
		end
	end)
end

return WarmupService
