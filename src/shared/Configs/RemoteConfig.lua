return {
	Food = {
		Cooking = {
			ContainerRequest = { Name = "ContainerRequest", Type = "Function" },
			AddOnTray = { Name = "AddOnTray", Type = "Function" },
			StartDragRequest = { Name = "StartDragRequest", Type = "Function" },
			PlaceTrayRequest = { Name = "PlaceTrayRequest", Type = "Function" },
			EndDrag = { Name = "EndDrag", Type = "Event" },
		},
		Delivery = {
			OrderCreated = { Name = "OrderCreated", Type = "Event" },
			OrderCompleted = { Name = "OrderCompleted", Type = "Event" },
			OrderExpired = { Name = "OrderExpired", Type = "Event" },
			OrderRejected = { Name = "OrderRejected", Type = "Event" },
		},
	},

	Gun = {
		FireGun = { Name = "FireGun", Type = "Event" },
	},

	Animations = {
		PlayAnimation = { Name = "PlayAnimation", Type = "Event" },
		StopAnimation = { Name = "StopAnimation", Type = "Event" },
		ResumeAnimation = { Name = "ResumeAnimation", Type = "Event" },
	},

	Dome = {
		HealthChanged = { Name = "HealthChanged", Type = "Event" },
		RepairStarted = { Name = "RepairStarted", Type = "Event" },
		RepairStopped = { Name = "RepairStopped", Type = "Event" },
		RepairSoundMarker = { Name = "RepairSoundMarker", Type = "Event" },
	},

	Match = {
		MatchResult = { Name = "MatchResult", Type = "Event" },
		ShowAppointingUI = { Name = "ShowAppointingUI", Type = "Event" }, -- server -> one client, arg: show (boolean)
		AppointmentChoice = { Name = "AppointmentChoice", Type = "Event" }, -- client -> server, arg: choice string
	},

	Coins = {
		Collected = { Name = "Collected", Type = "Event" }, -- server -> one client, tells them to play the local (non-proximity) collect sound
	},
}
