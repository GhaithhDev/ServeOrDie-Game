--[[
	SoundUtils

	PlayProximitySound creates a fresh, self-cleaning Part+Sound pair at a world
	position for every call (no caching/reuse) — so overlapping calls (e.g. two
	players triggering the same sound at once) layer as independent, overlapping
	playback instead of one shared instance retriggering and cutting the other off.
]]

local SoundUtils = {}

function SoundUtils.PlayProximitySound(position: Vector3, soundId: string?, options: {
	RollOffMinDistance: number?,
	RollOffMaxDistance: number?,
	Volume: number?,
}?)
	if not soundId or soundId == "" then
		return
	end
	options = options or {}

	local part = Instance.new("Part")
	part.Name = "ProximitySound"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Transparency = 1
	part.Size = Vector3.new(0.2, 0.2, 0.2)
	part.CFrame = CFrame.new(position)
	part.Parent = workspace

	local sound = Instance.new("Sound")
	sound.SoundId = soundId
	sound.RollOffMode = Enum.RollOffMode.InverseTapered
	sound.RollOffMinDistance = options.RollOffMinDistance or 10
	sound.RollOffMaxDistance = options.RollOffMaxDistance or 150
	sound.Volume = options.Volume or 0.5
	sound.Parent = part
	sound:Play()

	sound.Ended:Once(function()
		part:Destroy()
	end)
end

return SoundUtils
