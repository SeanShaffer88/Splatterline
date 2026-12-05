extends Control
class_name MainMenu
## Title screen: season status, roster manager and settings.

signal play_tournament
signal play_quick(arena_id: String)
signal quit_requested

var _roster_box: VBoxContainer
var _season_label: RichTextLabel
var _settings_panel: PanelContainer
var _continue_btn: Button

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UITheme.get_theme()
	var bg := ColorRect.new()
	bg.color = GameState.UI_BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var stripe := ColorRect.new()
	stripe.color = GameState.UI_ACCENT
	stripe.set_anchors_preset(Control.PRESET_TOP_WIDE)
	stripe.custom_minimum_size.y = 4
	add_child(stripe)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 36)
	add_child(margin)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	margin.add_child(row)

	var left := VBoxContainer.new()
	left.custom_minimum_size.x = 440
	left.add_theme_constant_override("separation", 12)
	row.add_child(left)
	var title := UITheme.label("SPLATTERLINE", "HeaderLabel", 64)
	title.add_theme_color_override("font_color", Color.WHITE)
	left.add_child(title)
	left.add_child(UITheme.label("Tactical paintball auto-battler", "MutedLabel", 20))
	var gap := Control.new()
	gap.custom_minimum_size.y = 24
	left.add_child(gap)
	_continue_btn = UITheme.button("Play next tournament match", "Plan your break and play the next best-of-5 match in your bracket.")
	_continue_btn.add_theme_font_size_override("font_size", 22)
	_continue_btn.pressed.connect(func() -> void: play_tournament.emit())
	left.add_child(_continue_btn)
	var new_season := UITheme.button("Start next season (keep roster)", "Draw a new bracket. Your players keep their levels and perks; rivals get a little tougher.")
	new_season.pressed.connect(func() -> void:
		Tournament.new_season(true)
		_refresh())
	left.add_child(new_season)
	var fresh := UITheme.button("New career (fresh roster)", "Start over with a brand-new squad at season 1.")
	fresh.pressed.connect(func() -> void:
		Tournament.new_season(false)
		_refresh())
	left.add_child(fresh)
	var quick_row := HBoxContainer.new()
	left.add_child(quick_row)
	var names: Array = []
	for id in GameState.ARENA_IDS:
		names.append(GameState.arena_display_name(id))
	var arena_opt := UITheme.option(names, "Field for a quick match.")
	arena_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	quick_row.add_child(arena_opt)
	var quick := UITheme.button("Quick match", "A one-off best-of-5 that doesn't affect your bracket (players still gain XP).")
	quick.pressed.connect(func() -> void: play_quick.emit(GameState.ARENA_IDS[arena_opt.selected]))
	quick_row.add_child(quick)
	var settings := UITheme.button("Settings", "Display, frame rate and audio.")
	settings.pressed.connect(func() -> void: _settings_panel.visible = not _settings_panel.visible)
	left.add_child(settings)
	var quit := UITheme.button("Quit", "Close the game.")
	quit.pressed.connect(func() -> void: quit_requested.emit())
	left.add_child(quit)
	_season_label = RichTextLabel.new()
	_season_label.bbcode_enabled = true
	_season_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(_season_label)
	left.add_child(UITheme.label("Character models: Kenney (CC0) · Font: Atkinson Hyperlegible Next (OFL)", "MutedLabel", 12))

	var right := PanelContainer.new()
	right.theme_type_variation = "AccentPanel"
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(right)
	var rv := VBoxContainer.new()
	rv.add_theme_constant_override("separation", 8)
	right.add_child(rv)
	rv.add_child(UITheme.label("Roster", "HeaderLabel"))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rv.add_child(scroll)
	_roster_box = VBoxContainer.new()
	_roster_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_roster_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_roster_box)

	_build_settings()
	Tournament.state_changed.connect(_refresh)
	_refresh()

func _refresh() -> void:
	if not is_inside_tree():
		return
	var opp := Tournament.current_opponent_idx()
	_continue_btn.disabled = opp < 0
	_continue_btn.text = ("Play %s vs %s" % [Tournament.stage_label(), Tournament.teams[opp]["name"]]) if opp >= 0 else "Season over — start the next one"
	var txt := "[b]Season %d[/b] — %s\n" % [Tournament.season, Tournament.stage_label()]
	txt += "[color=#8B8F98]Bracket: %s vs %s · %s vs %s[/color]\n\n" % [
		Tournament.teams[0]["name"], Tournament.teams[1]["name"], Tournament.teams[2]["name"], Tournament.teams[3]["name"]]
	for h in Tournament.history:
		txt += "• %s\n" % h
	_season_label.text = txt
	for c in _roster_box.get_children():
		c.queue_free()
	for p in Tournament.get_roster(0):
		_roster_box.add_child(_roster_row(p))

func _roster_row(p: PlayerProfile) -> PanelContainer:
	var pc := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = GameState.UI_PANEL_HI
	sb.set_corner_radius_all(3)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	pc.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	pc.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var nm := UITheme.label(p.player_name, "", 22)
	head.add_child(nm)
	var arch := UITheme.label("   %s" % p.archetype_name(), "MutedLabel")
	arch.tooltip_text = PlayerProfile.ARCHETYPE_TIPS[p.archetype]
	arch.mouse_filter = Control.MOUSE_FILTER_PASS
	arch.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(arch)
	head.add_child(UITheme.label("Lv %d · OVR %d" % [p.level, p.overall()], "", 18))
	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 10)
	v.add_child(stats)
	for pair: Array in [["Accuracy", p.accuracy], ["Snap", p.snap_speed], ["Speed", p.sprint_agility], ["Composure", p.composure], ["Awareness", p.field_awareness]]:
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_child(UITheme.label("%s %d" % [pair[0], int(float(pair[1]) * 100)], "MutedLabel", 13))
		var bar := ProgressBar.new()
		bar.max_value = 1.0
		bar.value = float(pair[1])
		bar.show_percentage = false
		bar.custom_minimum_size.y = 6
		var fill := StyleBoxFlat.new()
		fill.bg_color = GameState.UI_ACCENT
		bar.add_theme_stylebox_override("fill", fill)
		var back := StyleBoxFlat.new()
		back.bg_color = Color("#30333A")
		bar.add_theme_stylebox_override("background", back)
		col.add_child(bar)
		stats.add_child(col)
	var perks := ", ".join(p.perks) if not p.perks.is_empty() else "none yet (unlock at Lv 2, 4, 6)"
	var line := UITheme.label("XP %d/%d · Confidence %.2f · Fatigue %d%% · Eliminations %d · Perks: %s" % [
		p.xp, p.xp_to_next(), p.confidence, int(p.fatigue * 100), p.eliminations, perks], "MutedLabel", 14)
	line.tooltip_text = "Confidence rises with wins and clutch plays (boosts accuracy and composure). Fatigue builds with every point played and slows sprints."
	line.mouse_filter = Control.MOUSE_FILTER_PASS
	v.add_child(line)
	return pc

func _build_settings() -> void:
	_settings_panel = PanelContainer.new()
	_settings_panel.theme_type_variation = "AccentPanel"
	_settings_panel.set_anchors_preset(Control.PRESET_CENTER)
	_settings_panel.offset_left = -260
	_settings_panel.offset_right = 260
	_settings_panel.offset_top = -200
	_settings_panel.offset_bottom = 200
	_settings_panel.visible = false
	add_child(_settings_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	_settings_panel.add_child(v)
	v.add_child(UITheme.label("Settings", "HeaderLabel"))
	var modes := ["windowed", "borderless", "exclusive"]
	var mode := UITheme.option(["Windowed", "Borderless fullscreen", "Exclusive fullscreen"], "How the game window is shown.")
	mode.selected = maxi(0, modes.find(str(GameState.settings.get("window_mode", "windowed"))))
	mode.item_selected.connect(func(i: int) -> void: _apply_setting("window_mode", modes[i]))
	v.add_child(mode)
	var vs := CheckButton.new()
	vs.text = "V-Sync"
	vs.button_pressed = bool(GameState.settings.get("vsync", true))
	vs.toggled.connect(func(on: bool) -> void: _apply_setting("vsync", on))
	v.add_child(vs)
	var fps_vals := [0, 60, 120, 144, 240]
	var fps := UITheme.option(["Unlocked frame rate", "60 FPS cap", "120 FPS cap", "144 FPS cap", "240 FPS cap"], "Frame rate limit (applies when V-Sync is off).")
	fps.selected = maxi(0, fps_vals.find(int(GameState.settings.get("max_fps", 0))))
	fps.item_selected.connect(func(i: int) -> void: _apply_setting("max_fps", fps_vals[i]))
	v.add_child(fps)
	v.add_child(UITheme.label("Master volume", "MutedLabel"))
	var vol := HSlider.new()
	vol.max_value = 1.0
	vol.step = 0.05
	vol.value = float(GameState.settings.get("master_volume", 0.8))
	vol.value_changed.connect(func(x: float) -> void: _apply_setting("master_volume", x))
	v.add_child(vol)
	var close := UITheme.button("Close")
	close.pressed.connect(func() -> void: _settings_panel.visible = false)
	v.add_child(close)

func _apply_setting(key: String, value: Variant) -> bool:
	GameState.settings[key] = value
	GameState.save_settings()
	GameState.apply_settings()
	return true
