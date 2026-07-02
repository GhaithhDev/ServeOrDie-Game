return {
	PICKUP_RADIUS = 12, -- studs; a coin starts homing once a player gets this close
	COLLECT_DISTANCE = 2, -- studs; considered collected once this close to its target
	FLIGHT_SPEED = 40, -- studs/sec while homing
	ARC_HEIGHT_MIN = 2, -- vertical bezier control-point offset range, for the flight arc
	ARC_HEIGHT_MAX = 8,

	COIN_VALUE = 1, -- Coins currency each physical coin pickup is worth (1:1 for now, tune freely)
	DROP_SCATTER_RADIUS = 2, -- studs; random horizontal spread so multiple dropped coins don't overlap
	COIN_SPIN_SPEED = 90, -- degrees/sec, idle decorative spin (see SpinController)

	ZOMBIE_KILL_REWARD = 5, -- total Coins value dropped per kill (split into pickups worth COIN_VALUE each)
}
