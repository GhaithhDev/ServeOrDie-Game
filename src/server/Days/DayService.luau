--[[
	DayService

	Drives day-based progression: every day's configured duration, advances
	to the next day and grows the table count to match (TablesService never
	removes tables, only adds -- days only ever grow the table count).
	Mirrors the old Waves.luau's start/stop shape, just for days instead of a
	zombie-spawn timer -- zombies now only ever come from expired orders
	(TablesService.releaseCustomer -> BaseZombieService.AddZombie), not a
	standalone timer.
]]

--//Services
local ReplicatedStorage = game:GetService("ReplicatedStorage")

--//Configs
local DaysConfig = require(ReplicatedStorage.Shared.Configs.Days.DaysConfig)

local DayService = {}

local TablesService = nil
local progressing = false
local currentDayIndex = 1

local DEBUG = true

local function log(msg: string)
	if DEBUG then
		print("[DayService] " .. msg)
	end
end

-- Clamps to the last configured day once the match outlasts DaysConfig.Days,
-- so progression never runs out of settings to use.
local function getDay(index: number)
	local days = DaysConfig.Days
	return days[math.min(index, #days)]
end

-- Waits out a day's duration in 1-second steps (instead of one big task.wait)
-- so DEBUG can log a live countdown to the next day; bails immediately if
-- progression is stopped mid-wait.
local function waitWithCountdown(duration: number, nextDayIndex: number)
	local remaining = duration
	while remaining > 0 and progressing do
		local step = math.min(1, remaining)
		task.wait(step)
		remaining -= step
		if progressing and remaining > 0 then
			log(("%d seconds to Day%d"):format(math.ceil(remaining), nextDayIndex))
		end
	end
end

function DayService.StartProgression()
	if progressing then
		return
	end
	progressing = true
	currentDayIndex = 1

	task.spawn(function()
		log(("Day%d is starting"):format(currentDayIndex))
		TablesService.EnsureTableCount(getDay(currentDayIndex).tables)

		while progressing do
			waitWithCountdown(getDay(currentDayIndex).duration, currentDayIndex + 1)
			if not progressing then
				return
			end
			currentDayIndex += 1
			log(("Day%d is starting"):format(currentDayIndex))
			TablesService.EnsureTableCount(getDay(currentDayIndex).tables)
		end
	end)
end

function DayService.StopProgression()
	if progressing then
		log("Day progression stopped")
	end
	progressing = false
end

function DayService.Start(Services)
	TablesService = Services.TablesService
end

return DayService
