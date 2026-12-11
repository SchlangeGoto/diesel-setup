hl.config({
	input = {
		kb_layout = "de",
	},
})
hl.monitor({
	output = "eDP-1",
	mode = "2880x1620@120",
	position = "0x470",
	scale = 1.67,
})
hl.on("hyprland.start", function()
	-- Keep clipboard content alive after source app closes
	hl.exec_cmd("wl-clip-persist --clipboard regular")

	-- Auto-mount removable media
	hl.exec_cmd("udiskie --tray")
end)
hl.window_rule({
	float = true,
	match = {
		class = "^(jetbrains-.*)$",
		title = "^(win.*)$",
	},
})
hl.window_rule({
	no_initial_focus = true,
	match = {
		class = "^(jetbrains-.*)$",
		title = "^(win.*)$",
	},
})
hl.window_rule({
	no_initial_focus = true,
	match = {
		class = "^(jetbrains-.*)$",
		title = "^$",
	},
})

-- Keep the second monitor in its own workspace group (11–20), so SUPER+N on it
-- never jumps to the laptop. This replaces pressing CTRL+SUPER+2 by hand.
-- Hyprland gives DP-1 workspace 2 on startup, which belongs to the first group.
local second_output     = "DP-1"
local second_output_ws  = 12 -- its workspace inside the second group

local function place_second_monitor()
	local monitor = hl.get_monitor(second_output)
	if not monitor then
		return
	end

	local ws = monitor.active_workspace
	if ws and type(ws.id) == "number" and ws.id > 0 and ws.id < 11 then
		monitor:set_workspace(tostring(second_output_ws))
	end
end

hl.on("monitor.added", function(monitor)
	if monitor.name == second_output then
		hl.timer(place_second_monitor, { timeout = 1000, type = "oneshot" })
	end
end)

hl.on("hyprland.start", function()
	hl.timer(place_second_monitor, { timeout = 1500, type = "oneshot" })
end)

-- Lid switch: turn only the internal panel off while the lid is closed.
-- With `keep-awake` active the machine keeps running behind a closed lid.
hl.bind("switch:on:Lid Switch", hl.dsp.dpms({ monitor = "eDP-1", action = "disable" }), { locked = true })
hl.bind("switch:off:Lid Switch", hl.dsp.dpms({ monitor = "eDP-1", action = "enable" }), { locked = true })
