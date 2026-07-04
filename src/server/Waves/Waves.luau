--//Services
local Services = game:GetService("ServerScriptService").Server
local ZombieService = require(Services.NPCs.Zombies.BaseZombieService)

--//Configs
local SPAWN_EVERY = 10

local Waves = {}
local spawning = false

function Waves.StartSpawning()
	if spawning then
		return
	end
	--spawning = true

	task.spawn(function()
		task.wait(5)
		if not spawning then
			return
		end
		ZombieService.AddZombie(CFrame.new(workspace.ZombieSpawner.Position + Vector3.new(0,2,0)))

		while task.wait(SPAWN_EVERY) and spawning do
			ZombieService.AddZombie(CFrame.new(workspace.ZombieSpawner.Position + Vector3.new(0,2,0)))
		end
	end)
end

function Waves.StopSpawning()
	spawning = false
end

return Waves
