return {
	Attributes = {
		FOOD_SURFACE_ATTRIBUTE = "FOOD_SURFACE",
		DRAGGABLE_ATTRIBUTE = "DRAGGABLE",
		FOOD_ITEM_ATTRIBUTE = "FOOD_ITEM",
		TRAY_ATTRIBUTE = "TRAY",
		CONTAINER_ATTRIBUTE = "CONTAINER",
		DELIVERY_SURFACE_ATTRIBUTE = "DELIVERY_SURFACE",
		FOOD_CONTAINER_ATTRIBUTE = "FOOD_CONTAINER_TYPE",
	},
	-- Instance attributes can't hold Instance references here, so tray<->surface
	-- occupancy is tracked via ObjectValue children instead (still replicates
	-- server->client automatically like a normal attribute would).
	ObjectValues = {
		TRAY_OCCUPIED_VALUE_NAME = "OccupiedByTray", -- child of a surface BasePart, .Value = the occupying tray
		TRAY_SURFACE_VALUE_NAME = "PlacedOnSurface", -- child of a tray Model, .Value = the surface it's placed on
	},
}
