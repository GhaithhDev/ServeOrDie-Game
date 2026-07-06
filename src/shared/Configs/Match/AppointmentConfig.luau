return {
	Choices = {
		Waiter = "Waiter",
		NoAppoint = "NoAppoint",
		Chef = "Chef",
		Engineer = "Engineer",
		Hunter = "Hunter",
	},

	-- Only these are wired up server-side; the other 2 are future work. The
	-- client dims/disables any button whose choice isn't listed here, driven
	-- by this config instead of hardcoded button names.
	Enabled = {
		Waiter = true,
		NoAppoint = true,
		Engineer = true,
	},
}
