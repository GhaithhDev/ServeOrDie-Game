--[[
	SoundConfig

	Asset IDs for every proximity-played sound (SoundUtils.PlayProximitySound
	spawns a fresh Sound elsewhere in the world, so it needs the raw ID, not a
	reference to the pre-placed SoundService.SFX instance). Locally-played
	sounds (e.g. coin collect, always audible to whoever triggered them
	regardless of world position) skip this file and Play() the SFX instance
	directly instead -- see CoinsController.
]]

return {
	RepairHammer = "rbxassetid://9125672726",

	GunShots = {
		Pistol = "rbxassetid://89214508659473",
		Shotgun = "rbxassetid://99831976291946",
	},

	Zombie = {
		Damage = "rbxassetid://130154834743427",
	},
}
