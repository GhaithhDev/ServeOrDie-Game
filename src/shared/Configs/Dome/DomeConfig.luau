return {
	MAX_HEALTH = 2000, -- placeholder, tune freely

	REPAIR_RANGE = 5, -- studs from the dome's surface within which repair is allowed
	REPAIR_LOOK_ANGLE = 35, -- degrees; half-angle cone tolerance for "looking at" the dome
	REPAIR_HEAL_AMOUNT = 10, -- HP per tick, per actively-repairing player (stacks)
	REPAIR_HEAL_INTERVAL = 1, -- seconds between heal ticks
	REPAIR_START_ANIMATION_DURATION = 1.0, -- placeholder; retune to StartBuilding's real clip length once uploaded

	-- Concentric rings (studs beyond the dome's surface) DomeService.GetFreeCFrameAroundDome
	-- searches, nearest ring first, when looking for an unoccupied approach spot.
	APPROACH_DOME_LEVELS = {2, 5, 8, 12, 16},
}
