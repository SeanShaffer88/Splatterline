extends Control
class_name PreMatchTacticsBoard
## Pre-match planning: top-down blueprint of the arena for break
## assignments, up to 3 IF/THEN playbook rules per player, and gear tuning.

signal start_requested(plan: Dictionary)

const MAX_RULES := 3

var director: MatchDirector
var _players: Array[Dictionary] = [] # per slot: {waypoint, rules, fire_mode, barrel, smoke}
var _starters: Array[PlayerProfile] = []
var _selected_slot: int = 0
var _map: ArenaMap
var _list: VBoxContainer
var _arena_opt: OptionButton
var _header: Label
var _sub: Label
var _cards: Array[PanelContainer] = []
var _flag_runner: int = -1 # -1 = auto (fastest player)
var _runner_row: HBoxContainer
var _scout: RichTextLabel

func _init() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	theme = UITheme.get_theme()
	visible = false

func open() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_cards.clear()
	var n := director.team_size()
	var names: Array = director.plan.get("lineup", [])
	_starters = Tournament.profiles_by_name(0, names)
	if _starters.size() != n:
		_starters = Tournament.pick_starters(0, n)
	_flag_runner = int(director.plan.get("flag_runner", -1))
	_init_players()
	_build()
	visible = true
	_refresh_scouting()
	director.camera.input_enabled = false

func close() -> void:
	visible = false
	director.camera.input_enabled = true

func _init_players() -> void:
	var prev: Array = director.plan.get("players", [])
	var saved := Tournament.load_playbook()
	_players.clear()
	for i in _starters.size():
		var p := _starters[i]
		var d: Dictionary
		if i < prev.size() and str(director.plan.get("arena_id", "")) == director.arena_id:
			d = (prev[i] as Dictionary).duplicate(true)
		elif i < saved.size():
			d = (saved[i] as Dictionary).duplicate(true)
			d["waypoint"] = null
		else:
			d = {"waypoint": null, "rules": _default_rules(p), "fire_mode": "RAMP", "barrel": "LONG" if p.archetype == PlayerProfile.Archetype.ANCHOR else "SHORT",
				"smoke": 1 if p.archetype == PlayerProfile.Archetype.FRONT_RUNNER else 0}
			d.merge(CounterCoach.mode_gear(p.archetype, director.game_mode), true)
		_players.append(d)

func _default_rules(p: PlayerProfile) -> Array:
	match p.archetype:
		PlayerProfile.Archetype.FRONT_RUNNER:
			return [{"condition": "CLOCK_LOW_TRAILING", "boost_action": "RUSH_SURRENDER", "weight": 0.25}]
		PlayerProfile.Archetype.ANCHOR:
			return [{"condition": "ENEMY_CENTER", "boost_action": "SUPPRESS", "weight": 0.25},
				{"condition": "ALLY_DOWN", "boost_action": "HOLD_SNAP", "weight": 0.25}]
		PlayerProfile.Archetype.SNAKE:
			return [{"condition": "OUTNUMBERED", "boost_action": "HOLD_SNAP", "weight": 0.25}]
		PlayerProfile.Archetype.SUPPORT:
			return [{"condition": "ENEMY_CENTER", "boost_action": "SUPPRESS", "weight": 0.25}]
	return []

# ------------------------------------------------------------------ build

func _build() -> void:
	var bg := ColorRect.new()
	bg.color = Color(GameState.UI_BG, 0.82)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 18)
	add_child(margin)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	margin.add_child(row)

	var left := PanelContainer.new()
	left.theme_type_variation = "AccentPanel"
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(left)
	var lv := VBoxContainer.new()
	left.add_child(lv)
	_header = UITheme.label("", "HeaderLabel")
	lv.add_child(_header)
	_sub = UITheme.label("Pick a player on the right (or their gate on the map), then left-click the map to draw their opening sprint. Right-click clears it — they'll pick a bunker for their role.", "MutedLabel")
	_sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lv.add_child(_sub)
	_map = ArenaMap.new()
	_map.board = self
	_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lv.add_child(_map)
	var legend := UITheme.label("■ low bunker (crouch)   ■ tall bunker (stand)   ◆ key bunker   ● your gates   ● enemy gates", "MutedLabel")
	lv.add_child(legend)
	_scout = RichTextLabel.new()
	_scout.bbcode_enabled = true
	_scout.fit_content = true
	_scout.custom_minimum_size = Vector2(0, 128)
	_scout.scroll_active = false
	lv.add_child(_scout)

	var right := PanelContainer.new()
	right.custom_minimum_size.x = 660
	right.theme_type_variation = "AccentPanel"
	row.add_child(right)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 10)
	right.add_child(rv)
	var arena_row := HBoxContainer.new()
	rv.add_child(arena_row)
	arena_row.add_child(UITheme.label("Arena", "", 18))
	var names: Array = []
	for id in GameState.ARENA_IDS:
		names.append(GameState.arena_display_name(id))
	_arena_opt = UITheme.option(names, "Choose the field for this match. The layout of each field is fixed and fair for both sides.")
	_arena_opt.selected = GameState.ARENA_IDS.find(director.arena_id)
	_arena_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_arena_opt.item_selected.connect(_on_arena_changed)
	_arena_opt.disabled = director.point_index > 0
	arena_row.add_child(_arena_opt)
	var mode_opt := UITheme.option(["Elimination", "Center Flag Push", "Paint Capture", "Paintstorm"],
		"Elimination: tag out the whole other side.
Center Flag Push: grab the flag at midfield and hang it on their start station.
Paint Capture: three zones belong to whoever's paint covers them. Hold zones to fill your meter; Chroma-Suits vanish in their own team's zone.
Paintstorm: foam floods the field every 20 s; first team to 20 tags wins, scrubbing paint, shorting out suits and flooding bunkers. Fast rounds, no suits.
Elimination and Flag Push end when a side is tagged out; Capture and Paintstorm use re-entry (tagged players come back on at their gate).")
	mode_opt.selected = maxi(0, MatchDirector.MODES.find(director.game_mode))
	mode_opt.disabled = director.point_index > 0
	mode_opt.item_selected.connect(func(idx: int) -> void:
		director.game_mode = MatchDirector.MODES[idx]
		_runner_row.visible = director.game_mode == "FLAG"
		# Re-kit everyone for the mode (players can still change it per slot).
		for i in _players.size():
			_players[i].merge(CounterCoach.mode_gear(_starters[i].archetype, director.game_mode), true)
		_rebuild()
		_refresh_header()
		_map.queue_redraw())
	arena_row.add_child(mode_opt)
	_runner_row = HBoxContainer.new()
	rv.add_child(_runner_row)
	_runner_row.add_child(UITheme.label("Flag runner", "", 18))
	var runner_names: Array = ["Auto — fastest player"]
	for p in _starters:
		runner_names.append(p.player_name)
	var runner_opt := UITheme.option(runner_names, "Who sprints for the flag off the break. Everyone else takes their opening bunker.")
	runner_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	runner_opt.selected = clampi(_flag_runner + 1, 0, _starters.size())
	runner_opt.item_selected.connect(func(idx: int) -> void:
		_flag_runner = idx - 1
		_map.queue_redraw())
	_runner_row.add_child(runner_opt)
	_runner_row.visible = director.game_mode == "FLAG"

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	rv.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_list)
	for i in _starters.size():
		_list.add_child(_player_card(i))

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 8)
	rv.add_child(btns)
	var auto := UITheme.button("Clear sprints", "Remove all drawn opening sprints; players choose bunkers that suit their role.")
	auto.pressed.connect(func() -> void:
		for p in _players:
			p["waypoint"] = null
		_map.queue_redraw())
	btns.add_child(auto)
	var save := UITheme.button("Save playbook", "Save these rules and gear as your default playbook.")
	save.pressed.connect(func() -> void:
		Tournament.save_playbook(_players)
		save.text = "Saved ✓")
	btns.add_child(save)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btns.add_child(spacer)
	var menu := UITheme.button("Menu", "Back to the main menu.")
	menu.pressed.connect(func() -> void: director.request_exit())
	btns.add_child(menu)
	var go := UITheme.button("  SOUND THE BREAK  ", "Lock in the plan and start the point.")
	go.add_theme_font_size_override("font_size", 20)
	go.pressed.connect(_on_start)
	btns.add_child(go)
	_refresh_header()
	_select(0)

func _refresh_header() -> void:
	var opp := director.team_names[1]
	var stage := director.mode_label() + " · "
	stage += "Quick match" if director.quick_match else "%s — Season %d" % [Tournament.stage_label(), Tournament.season]
	_header.text = "%s vs %s" % [director.team_names[0], opp]
	if director.point_index > 0:
		stage += " · Score %d–%d" % [director.points[0], director.points[1]]
	_sub.text = stage + "\nPick a player on the right (or their gate on the map), then left-click the map to draw their opening sprint. Right-click clears it — they'll pick a bunker for their role."

func _player_card(i: int) -> PanelContainer:
	var p := _starters[i]
	var d := _players[i]
	var card := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = GameState.UI_PANEL_HI
	sb.set_corner_radius_all(3)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	sb.border_color = GameState.UI_ACCENT
	card.add_theme_stylebox_override("panel", sb)
	card.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed:
			_select(i))
	_cards.append(card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	card.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	head.add_child(UITheme.label("%d " % (i + 1), "", 20))
	head.add_child(_lineup_picker(i))
	var arch := UITheme.label("  %s · Lv %d · OVR %d" % [p.archetype_name(), p.level, p.overall()], "MutedLabel")
	arch.tooltip_text = PlayerProfile.ARCHETYPE_TIPS[p.archetype]
	arch.mouse_filter = Control.MOUSE_FILTER_PASS
	arch.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(arch)
	var hint: String = (director.arena.role_hints[0] as Array)[i] if i < (director.arena.role_hints[0] as Array).size() else ""
	head.add_child(UITheme.label("Gate: %s" % hint, "MutedLabel"))
	if p.fatigue > 0.3 or p.confidence > 1.1 or p.confidence < 0.9 or not p.perks.is_empty():
		var morale := "Confidence %.2f · Fatigue %d%%" % [p.confidence, int(p.fatigue * 100)]
		if not p.perks.is_empty():
			morale += " · " + ", ".join(p.perks)
		v.add_child(UITheme.label(morale, "MutedLabel"))

	var gear := HBoxContainer.new()
	gear.add_theme_constant_override("separation", 6)
	v.add_child(gear)
	var fm := UITheme.option(["Ramping 10.5 BPS", "Semi-auto 6.5 BPS"], "Ramping fires faster on long strings; semi-auto groups a little tighter.")
	fm.selected = 1 if d.get("fire_mode", "RAMP") == "SEMI" else 0
	fm.item_selected.connect(func(idx: int) -> void: d["fire_mode"] = "SEMI" if idx == 1 else "RAMP")
	gear.add_child(fm)
	var br := UITheme.option(["Short barrel", "Long barrel"], "Long barrels group tighter and shoot a touch harder, but slow you down 5%.")
	br.selected = 1 if d.get("barrel", "SHORT") == "LONG" else 0
	br.item_selected.connect(func(idx: int) -> void: d["barrel"] = "LONG" if idx == 1 else "SHORT")
	gear.add_child(br)
	var sm := UITheme.option(["No smoke", "1 smoke", "2 smoke"], "Smoke blocks sight lines for about 10 seconds. Thrown when pushing up.")
	sm.selected = clampi(int(d.get("smoke", 0)), 0, 2)
	sm.item_selected.connect(func(idx: int) -> void: d["smoke"] = idx)
	gear.add_child(sm)

	# Chroma-Camo loadout: suit, paint, marker tip, visor and kit finish.
	var kit := HBoxContainer.new()
	kit.add_theme_constant_override("separation", 6)
	v.add_child(kit)
	var read := UITheme.label(Loadout.summary(d), "MutedLabel")
	read.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for kind: String in Loadout.KEYS:
		var ids := Loadout.ids(kind)
		var opt := UITheme.option(Loadout.labels(kind), Loadout.tooltip(kind))
		opt.selected = maxi(0, ids.find(Loadout.pick(d, kind)))
		opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		opt.item_selected.connect(func(idx: int) -> void:
			d[kind] = ids[idx]
			read.text = Loadout.summary(d)
			_refresh_scouting())
		kit.add_child(opt)
	v.add_child(read)

	var cond_items: Array = ["— no rule —"]
	for c in UtilityAI.CONDITIONS:
		cond_items.append("IF " + str(UtilityAI.CONDITION_LABELS[c]))
	var act_keys: Array = UtilityAI.RULE_ACTION_LABELS.keys()
	var act_items: Array = []
	for k in act_keys:
		act_items.append("→ " + str(UtilityAI.RULE_ACTION_LABELS[k]))
	var rules: Array = d.get("rules", [])
	for r_i in MAX_RULES:
		var rrow := HBoxContainer.new()
		rrow.add_theme_constant_override("separation", 6)
		v.add_child(rrow)
		var co := UITheme.option(cond_items, "When this is true, the player leans toward the action on the right.")
		co.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var ac := UITheme.option(act_items, "What the player leans toward when the condition is true.")
		ac.custom_minimum_size.x = 220
		if r_i < rules.size():
			var rd: Dictionary = rules[r_i]
			co.selected = UtilityAI.CONDITIONS.find(str(rd.get("condition", ""))) + 1
			ac.selected = maxi(0, act_keys.find(str(rd.get("boost_action", ""))))
		else:
			co.selected = 0
			ac.disabled = true
		var update := func() -> void:
			ac.disabled = co.selected == 0
			_write_rules(i)
			_refresh_scouting()
		co.item_selected.connect(func(_x: int) -> void: update.call())
		ac.item_selected.connect(func(_x: int) -> void: update.call())
		rrow.add_child(co)
		rrow.add_child(ac)
		rrow.set_meta("co", co)
		rrow.set_meta("ac", ac)
		rrow.add_to_group("rule_row_%d" % i)
	return card

## Swap a bench player into this slot (or trade places with another starter).
## Gear and rules stay with the slot, so a swap keeps the plan you drew.
func _lineup_picker(i: int) -> OptionButton:
	var roster := Tournament.get_roster(0)
	var items: Array = []
	for p in roster:
		var tag := "" if _starters.has(p) else "  (bench)"
		items.append("%s — %s · OVR %d%s%s" % [p.player_name, p.archetype_name(), p.overall(),
			"  · tired" if p.fatigue > 0.35 else "", tag])
	var opt := UITheme.option(items, "Choose who plays this slot. Benched players recover fatigue. The other coach reads your lineup and counters it.")
	opt.selected = roster.find(_starters[i])
	opt.item_selected.connect(func(idx: int) -> void:
		var incoming: PlayerProfile = roster[idx]
		var other := _starters.find(incoming)
		if other >= 0:
			_starters[other] = _starters[i]
		_starters[i] = incoming
		_rebuild())
	return opt

func _rebuild() -> void:
	for i in _players.size():
		_write_rules(i)
	for ch in get_children():
		remove_child(ch) # leave the tree now so old rule rows drop out of their groups
		ch.queue_free()
	_cards.clear()
	_build()
	_refresh_scouting()

## Scouting report: their bench, how your lineup reads, how exposed it is to
## their best counter, and what their coach is likely to send out.
func _refresh_scouting() -> void:
	if _scout == null or director.arena == null:
		return
	var opp := director.team_indices[1]
	var roster := Tournament.get_roster(opp)
	var bench := {}
	for p in roster:
		bench[p.archetype] = int(bench.get(p.archetype, 0)) + 1
	var bench_parts: Array[String] = []
	for k in PlayerProfile.Archetype.values():
		if int(bench.get(k, 0)) > 0:
			bench_parts.append("%d %s" % [int(bench[k]), CounterCoach.SHORT_NAMES[k]])
	var report := CounterCoach.analyze(_starters, _players, director.arena.width, director.arena.depth, 1.0)
	var exposure := CounterCoach.exposure(report, roster)
	var bars := int(round(exposure * 5.0))
	var exp_col := "#6BE38B" if exposure < 0.34 else ("#FFB020" if exposure < 0.67 else "#FF5A6A")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var preview := CounterCoach.build(report, roster, _starters.size(), director.coach_iq, director.coach_memory, rng,
		director.game_mode, director.arena.width, director.arena.depth, -1.0)
	var acc := GameState.UI_ACCENT.to_html(false)
	var lines: Array[String] = []
	lines.append("[b][color=#%s]SCOUTING[/color][/b]  %s bench: %s · coach read %d%%" % [acc, director.team_names[1], ", ".join(bench_parts), int(director.coach_iq * 100)])
	lines.append("Your lineup reads as [b]%s[/b] (%s).  Counter exposure [color=%s]%s%s[/color]" % [
		CounterCoach.style_label(report["style"]), CounterCoach.describe_lineup(report), exp_col, "■".repeat(bars), "□".repeat(5 - bars)])
	var notes: Array = preview["notes"]
	lines.append("Likely answer: %s %s" % [str(notes[1]).trim_prefix("Their answer: "), str(notes[2])])
	if director.point_index > 0 and director.scouting_notes.size() > 2:
		var last := PackedStringArray()
		for s in director.scouting_notes.slice(2):
			last.append(s)
		lines.append("[color=#8B8F98]Last point: %s[/color]" % " ".join(last))
	_scout.text = "\n".join(lines)

func lineup_names() -> Array:
	var out: Array = []
	for p in _starters:
		out.append(p.player_name)
	return out

func _write_rules(i: int) -> void:
	var act_keys: Array = UtilityAI.RULE_ACTION_LABELS.keys()
	var out: Array = []
	for rrow in get_tree().get_nodes_in_group("rule_row_%d" % i):
		var co: OptionButton = rrow.get_meta("co")
		var ac: OptionButton = rrow.get_meta("ac")
		if co.selected > 0:
			out.append({"condition": UtilityAI.CONDITIONS[co.selected - 1], "boost_action": act_keys[ac.selected], "weight": 0.25})
	_players[i]["rules"] = out

func _select(i: int) -> void:
	_selected_slot = clampi(i, 0, _players.size() - 1)
	for k in _cards.size():
		var sb := _cards[k].get_theme_stylebox("panel") as StyleBoxFlat
		sb.border_width_left = 4 if k == _selected_slot else 0
	if _map:
		_map.queue_redraw()

func _on_arena_changed(idx: int) -> void:
	director.load_arena(GameState.ARENA_IDS[idx])
	director.plan = {}
	open()

func set_waypoint(slot: int, world: Variant) -> void:
	if slot >= 0 and slot < _players.size():
		_players[slot]["waypoint"] = world
		_map.queue_redraw()
		_refresh_scouting()

func _on_start() -> void:
	for i in _players.size():
		_write_rules(i)
	var plan := {"arena_id": director.arena_id, "players": _players.duplicate(true), "mode": director.game_mode, "lineup": lineup_names()}
	if director.game_mode == "FLAG" and _flag_runner >= 0:
		plan["flag_runner"] = _flag_runner
	start_requested.emit(plan)

# -------------------------------------------------------- blueprint map

class ArenaMap extends Control:
	var board: PreMatchTacticsBoard

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		clip_contents = true

	func _xf() -> Array:
		var a := board.director.arena
		var w := a.width + 6.0
		var h := a.depth + 6.0
		var s := minf(size.x / w, size.y / h)
		var off := (size - Vector2(w, h) * s) * 0.5 + Vector2(3.0, 3.0) * s
		return [s, off, a]

	func to_map(p: Vector3) -> Vector2:
		var x := _xf()
		var a: ArenaBuilder = x[2]
		return x[1] + Vector2(p.x + a.width * 0.5, p.z + a.depth * 0.5) * float(x[0])

	func to_world(m: Vector2) -> Vector3:
		var x := _xf()
		var a: ArenaBuilder = x[2]
		var v := (m - (x[1] as Vector2)) / float(x[0])
		return Vector3(clampf(v.x - a.width * 0.5, -a.width * 0.5 + 1.0, a.width * 0.5 - 1.0), 0.0, clampf(v.y - a.depth * 0.5, -a.depth * 0.5 + 1.0, a.depth * 0.5 - 1.0))

	func _gui_input(event: InputEvent) -> void:
		if not (event is InputEventMouseButton) or not (event as InputEventMouseButton).pressed:
			return
		var mb := event as InputEventMouseButton
		var a := board.director.arena
		# Clicking a gate selects that player.
		var gates: Array = a.spawn_points[0]
		for i in mini(gates.size(), board._players.size()):
			if to_map(gates[i]).distance_to(mb.position) < 14.0:
				board._select(i)
				return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			board.set_waypoint(board._selected_slot, to_world(mb.position))
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			board.set_waypoint(board._selected_slot, null)

	func _draw() -> void:
		var x := _xf()
		var s: float = x[0]
		var a: ArenaBuilder = x[2]
		var tl := to_map(Vector3(-a.width * 0.5, 0, -a.depth * 0.5))
		var br := to_map(Vector3(a.width * 0.5, 0, a.depth * 0.5))
		var field := Rect2(tl, br - tl)
		draw_rect(field, Color("#16233A"))
		# Blueprint grid every 4 m.
		var gx := -a.width * 0.5
		while gx <= a.width * 0.5:
			draw_line(to_map(Vector3(gx, 0, -a.depth * 0.5)), to_map(Vector3(gx, 0, a.depth * 0.5)), Color(0.4, 0.6, 1.0, 0.08), 1.0)
			gx += 4.0
		var gz := -a.depth * 0.5
		while gz <= a.depth * 0.5:
			draw_line(to_map(Vector3(-a.width * 0.5, 0, gz)), to_map(Vector3(a.width * 0.5, 0, gz)), Color(0.4, 0.6, 1.0, 0.08), 1.0)
			gz += 4.0
		draw_rect(field, Color(0.55, 0.75, 1.0, 0.7), false, 2.0)
		draw_line(to_map(Vector3(0, 0, -a.depth * 0.5)), to_map(Vector3(0, 0, a.depth * 0.5)), Color(1, 1, 1, 0.3), 1.0)
		for b: Dictionary in a.bunker_list:
			var half: Vector2 = b["half"]
			var col := Color("#D9DEE8") if bool(b["high"]) else Color("#7F8DA3")
			var rot := deg_to_rad(float(b["rot"]))
			var c: Vector3 = b["pos"]
			var pts := PackedVector2Array()
			for corner: Vector2 in [Vector2(-half.x, -half.y), Vector2(half.x, -half.y), Vector2(half.x, half.y), Vector2(-half.x, half.y)]:
				var r := corner.rotated(-rot)
				pts.append(to_map(c + Vector3(r.x, 0, r.y)))
			draw_colored_polygon(pts, col)
			if bool(b["key"]):
				var m := to_map(c)
				var k := 5.0
				draw_polyline(PackedVector2Array([m + Vector2(0, -k - half.y * s), m + Vector2(k, -half.y * s), m + Vector2(0, k - half.y * s), m + Vector2(-k, -half.y * s), m + Vector2(0, -k - half.y * s)]), GameState.UI_ACCENT, 2.0)
		var font := get_theme_default_font()
		for t in 2:
			var col := GameState.team_color(board.director.team_color_idx[t])
			var gates: Array = a.spawn_points[t]
			for i in gates.size():
				var m := to_map(gates[i])
				draw_circle(m, 9.0, col)
				if t == 0:
					draw_string(font, m + Vector2(-4, 5), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
		if board.director.game_mode == "FLAG":
			_draw_flag_layout(a, font)
		elif board.director.game_mode == "CAPTURE":
			for zi in 3:
				var zm := to_map(Vector3(0, 0, a.depth * 0.3 * float(zi - 1)))
				var zr := CaptureZones.RADIUS * float(_xf()[0])
				draw_arc(zm, zr, 0, TAU, 40, Color(1, 1, 1, 0.75), 2.0)
				draw_string(font, zm + Vector2(-5, 5), CaptureZones.LETTERS[zi], HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
		elif board.director.game_mode == "STORM":
			draw_string(font, to_map(Vector3(0, 0, -a.depth * 0.5)) + Vector2(-80, 16), "FOAM WAVES EVERY 20 s · FIRST TO 20 TAGS", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.85, 0.95, 1.0))
		var yc := GameState.team_color(board.director.team_color_idx[0])
		for i in board._players.size():
			var wp: Variant = board._players[i].get("waypoint", null)
			var g := to_map((a.spawn_points[0] as Array)[i])
			if i == board._selected_slot:
				draw_arc(g, 14.0, 0, TAU, 24, Color.WHITE, 2.0)
			if wp is Vector3:
				var w := to_map(wp as Vector3)
				_dashed(g, w, Color(yc, 0.95 if i == board._selected_slot else 0.6))
				draw_circle(w, 6.0, yc)
				draw_string(font, w + Vector2(8, -6), str(i + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)

	func _draw_flag_layout(a: ArenaBuilder, font: Font) -> void:
		var c := to_map(Vector3.ZERO)
		draw_line(c + Vector2(-3, 10), c + Vector2(-3, -14), Color.WHITE, 2.0)
		draw_colored_polygon(PackedVector2Array([c + Vector2(-2, -14), c + Vector2(12, -9), c + Vector2(-2, -4)]), Color.WHITE)
		draw_string(font, c + Vector2(14, 4), "FLAG", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)
		for t in 2:
			var gates: Array = a.spawn_points[t]
			var sum := Vector3.ZERO
			for g: Vector3 in gates:
				sum += g
			var m := to_map(sum / maxf(1.0, float(gates.size())))
			var col := GameState.team_color(board.director.team_color_idx[t])
			draw_rect(Rect2(m - Vector2(7, 7), Vector2(14, 14)), col, false, 2.0)
			draw_string(font, m + Vector2(-26, -12), "HANG HERE" if t == 1 else "DEFEND", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col)
		var slot := board._flag_runner
		if slot >= 0 and slot < (a.spawn_points[0] as Array).size():
			_dashed(to_map((a.spawn_points[0] as Array)[slot]), c, Color(1, 1, 1, 0.8))

	func _dashed(a: Vector2, b: Vector2, col: Color) -> void:
		var d := a.distance_to(b)
		var dir := (b - a) / maxf(d, 0.01)
		var t := 0.0
		while t < d:
			draw_line(a + dir * t, a + dir * minf(t + 8.0, d), col, 3.0)
			t += 14.0
