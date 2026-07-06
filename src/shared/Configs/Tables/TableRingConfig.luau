-- Concentric rings (around the dome) that dynamically-spawned tables fill,
-- nearest ring first. slots grows per level along with its radius/circumference
-- (kept at roughly the same ~55-stud per-table arc spacing as level 1) so a
-- farther ring holds more tables than the inner one instead of a flat count
-- repeated forever. Placeholder numbers -- tune freely, add more levels if a
-- day config ever needs more tables than these hold.
return {
	Levels = {
		{ radius = 70, slots = 8 },
		{ radius = 100, slots = 12 },
		{ radius = 130, slots = 16 },
	},
}
