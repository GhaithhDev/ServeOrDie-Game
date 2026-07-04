return {
	THINK_INTERVAL = 0.5,  -- scan-for-a-matching-tray cadence, while idle at the dome
	LOCOMOTE_STEP = 0.1,   -- movement/arrival-check cadence
	ARRIVE_EPSILON = 6,    -- treated as "arrived" at the current destination (tray pickup / delivery / dome)
	HOME_JITTER_RADIUS = 5, -- keeps multiple waiters from stacking exactly at dome center
	DELIVERY_APPROACH_OFFSET = 2
}
