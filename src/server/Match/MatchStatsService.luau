--[[
	MatchStatsService

	Tracks per-player stats for the current match only (Coins earned, zombies
	killed, orders delivered). Read by MatchService when building the final
	MatchResult payload.
]]

--//Services
local Players = game:GetService("Players")

local MatchStatsService = {}
local stats = {} -- [Player] = { CoinsEarned, ZombiesKilled, OrdersDelivered }

local function OnPlayerAdded(player: Player)
	stats[player] = {
		CoinsEarned = 0,
		ZombiesKilled = 0,
		OrdersDelivered = 0,
	}
end

function MatchStatsService.RecordCoinsEarned(player: Player, amount: number)
	local entry = stats[player]
	if entry then
		entry.CoinsEarned += amount
	end
end

function MatchStatsService.RecordZombieKill(player: Player)
	local entry = stats[player]
	if entry then
		entry.ZombiesKilled += 1
	end
end

function MatchStatsService.RecordOrderDelivered(player: Player)
	local entry = stats[player]
	if entry then
		entry.OrdersDelivered += 1
	end
end

function MatchStatsService.GetAllStats(): { [Player]: { CoinsEarned: number, ZombiesKilled: number, OrdersDelivered: number } }
	return stats
end

function MatchStatsService.GetTotals(): { CoinsEarned: number, ZombiesKilled: number, OrdersDelivered: number }
	local totals = { CoinsEarned = 0, ZombiesKilled = 0, OrdersDelivered = 0 }
	for _, entry in stats do
		totals.CoinsEarned += entry.CoinsEarned
		totals.ZombiesKilled += entry.ZombiesKilled
		totals.OrdersDelivered += entry.OrdersDelivered
	end
	return totals
end

function MatchStatsService.Init()
	for _, player in Players:GetPlayers() do
		OnPlayerAdded(player)
	end
	Players.PlayerAdded:Connect(OnPlayerAdded)
end

return MatchStatsService
