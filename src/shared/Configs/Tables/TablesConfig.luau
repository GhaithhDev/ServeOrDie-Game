return {
	States = {
		Idle = "Idle",
		Occupied = "Occupied",
		WaitingOrderDelivery = "WaitingOrderDelivery",
		AwaitingAppointment = "AwaitingAppointment",
	},

	ORDER_DURATION_MIN = 30,
	ORDER_DURATION_MAX = 60,

	CUSTOMER_SPAWN_INTERVAL = 10, -- seconds between sweeps that seat a customer at every idle table
}
