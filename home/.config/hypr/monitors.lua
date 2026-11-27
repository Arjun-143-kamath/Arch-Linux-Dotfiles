-- =========================================================
-- ARK — Monitor configuration
-- =========================================================

-- Laptop display: fixed at the top-left of the layout.
hl.monitor({
	output = "eDP-1",
	mode = "1920x1080@60",
	position = "0x0",
	scale = 1,
})

-- HDMI external monitor: automatically positioned
-- to the right of the existing monitor layout.
hl.monitor({
	output = "HDMI-A-1",
	mode = "preferred",
	position = "auto",
	scale = 1,
})

-- DisplayPort external monitor: automatically positioned.
hl.monitor({
	output = "DP-1",
	mode = "preferred",
	position = "auto",
	scale = 1,
})

-- Fallback for other monitors, including USB-C docks
-- and displays with a different output name.
hl.monitor({
	output = "",
	mode = "preferred",
	position = "auto",
	scale = 1,
})

-- =========================================================
-- Workspaces
-- =========================================================

hl.workspace_rule({
	workspace = "1",
	monitor = "eDP-1",
	default = true,
})

hl.workspace_rule({
	workspace = "2",
	monitor = "HDMI-A-1",
	default = true,
})
