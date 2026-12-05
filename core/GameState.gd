extends Node
## Session-wide settings, input map, palette and the hand-off between the
## tactics board and the match scene.

const TEAM_COLORS: Array[Color] = [Color("#D92332"), Color("#1E88E5"), Color("#E6D819"), Color("#43A047")]
const TEAM_COLOR_NAMES: Array[String] = ["Crimson", "Cobalt", "Acid Yellow", "Neon Lime"]
const UI_BG := Color("#121316")
const UI_PANEL := Color("#1A1C21")
const UI_PANEL_HI := Color("#23262D")
const UI_ACCENT := Color("#C81E32")
const UI_TEXT := Color("#E8E8EA")
const UI_MUTED := Color("#8B8F98")

const SETTINGS_PATH := "user://settings.json"

## Physics layer bits.
const LAYER_WORLD := 1
const LAYER_AGENTS := 2
const LAYER_COVER := 4
const LAYER_OCCLUDER := 8
const LAYER_SIGHT := 16

const ARENA_IDS: Array[String] = ["hyperball_yard", "abandoned_foundry", "pine_creek_woods"]

var settings: Dictionary = {
	"window_mode": "windowed", # windowed | borderless | exclusive
	"vsync": true,
	"max_fps": 0,
	"auto_slowmo": true,
	"show_inspector": true,
	"master_volume": 0.8,
}

## Filled by the tactics board, read by the match.
## {
##   "arena_id": String, "quick_match": bool,
##   "players": [ {"waypoint": Vector3 | null, "rules": [{"condition","boost_action","weight"}],
##                 "fire_mode": "RAMP"|"SEMI", "barrel": "SHORT"|"LONG", "smoke": int} ]
## }
var pending_plan: Dictionary = {}

var _arena_cache: Dictionary = {}

func _ready() -> void:
	_setup_input()
	load_settings()
	apply_settings()

func _setup_input() -> void:
	var binds := {
		"cam_left": [KEY_A, KEY_LEFT],
		"cam_right": [KEY_D, KEY_RIGHT],
		"cam_up": [KEY_W, KEY_UP],
		"cam_down": [KEY_S, KEY_DOWN],
		"cam_rotate_left": [KEY_Q],
		"cam_rotate_right": [KEY_E],
		"toggle_pause": [KEY_SPACE],
		"speed_normal": [KEY_1],
		"speed_fast": [KEY_2],
		"speed_slow": [KEY_3],
		"follow_toggle": [KEY_F],
		"inspector_toggle": [KEY_I],
		"heatmap_toggle": [KEY_H],
	}
	for action: String in binds.keys():
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		for key: int in binds[action]:
			var ev := InputEventKey.new()
			ev.physical_keycode = key as Key
			InputMap.action_add_event(action, ev)

func team_color(idx: int) -> Color:
	return TEAM_COLORS[clampi(idx, 0, TEAM_COLORS.size() - 1)]

func load_settings() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if typeof(parsed) == TYPE_DICTIONARY:
		for k: String in (parsed as Dictionary).keys():
			settings[k] = parsed[k]

func save_settings() -> void:
	var f := FileAccess.open(SETTINGS_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(settings, "\t"))

func apply_settings() -> void:
	if DisplayServer.get_name() == "headless":
		return
	match str(settings.get("window_mode", "windowed")):
		"borderless":
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		"exclusive":
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
		_:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if bool(settings.get("vsync", true)) else DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = int(settings.get("max_fps", 0))
	var bus := AudioServer.get_bus_index("Master")
	AudioServer.set_bus_volume_db(bus, linear_to_db(maxf(0.0001, float(settings.get("master_volume", 0.8)))))

## Arena layouts live in data/arenas.json (the blueprint's layout spec).
func get_arena_data(arena_id: String) -> Dictionary:
	if _arena_cache.is_empty():
		var f := FileAccess.open("res://data/arenas.json", FileAccess.READ)
		if f:
			var parsed: Variant = JSON.parse_string(f.get_as_text())
			if typeof(parsed) == TYPE_DICTIONARY:
				for a: Dictionary in parsed["arenas"]:
					_arena_cache[a["id"]] = a
	return _arena_cache.get(arena_id, {})

func arena_display_name(arena_id: String) -> String:
	return str(get_arena_data(arena_id).get("name", arena_id))
