-- Explicit per-day table-count progression. The last entry repeats
-- indefinitely once the match outlasts this list, so it never runs out of
-- configured days. Placeholder numbers -- tune freely.
--
-- Customer spawn rate isn't a separate setting here: TablesService's own
-- sweep already seats a customer at every Idle table on its own interval, so
-- more tables directly means more customers can be seated at once.
return {
	Days = {
		{ tables = 2, duration = 60 },
		{ tables = 4, duration = 60 },
		{ tables = 6, duration = 60 },
		{ tables = 8, duration = 60 },
	},
}
