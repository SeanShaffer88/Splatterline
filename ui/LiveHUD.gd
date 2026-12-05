extends CanvasLayer
class_name LiveHUD
## Coach HUD: symmetrical roster bar, clock and score, playback controls,
## event feed, AI thought inspector, round review with replay scrubber,
## and the match summary.

var director: MatchDirector
var scrubber: ReplayScrubber

var _root: Control
var _rosters: Array[HBoxContainer] = []
var _portraits: Dictionary = {} # SquadAgent -> {panel, name, status}
var _score_label: Label
var _timer_label: Label
var _flag_label: Label
var _point_label: Label
var _wind_label: Label
var _speed_label: Label
var _speed_buttons: Dictionary = {}
var _feed: RichTextLabel
var _feed_panel: PanelContainer
var _inspector: PanelContainer
var _inspector_text: RichTextLabel
var _countdown_label: Label
var _round_panel: PanelContainer
var _round_title: Label
var _round_body: RichTextLabel
var _next_btn: Button
var _revise_btn: Button
var _match_panel: PanelContainer
var _match_body: RichTextLabel
var _follow_btn: CheckButton
var _cmd_btn: CheckButton
var _slowmo_btn: CheckButton
var _bottom_bar: PanelContainer
var _selected: SquadAgent = null
var _show_inspector: bool = true

func _ready() -> void:
	layer = 10
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UITheme.get_theme()
	add_child(_root)
	_show_inspector = bool(GameState.settings.get("show_inspector", true))
	_build_top_bar()
	_build_bottom_bar()
	_build_feed()
	_build_inspector()
	_build_countdown()
	_build_round_panel()
	_build_match_panel()
	EventBus.callout.connect(_on_callout)
	EventBus.camo_changed.connect(_on_camo_changed)
	director.phase_changed.connect(_on_phase)

# ------------------------------------------------------------------ build

func _build_top_bar() -> void:
	var bar := PanelContainer.new()
	bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
	bar.custom_minimum_size.y = 86
	_root.add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	bar.add_child(row)
	for t in 2:
		var h := HBoxContainer.new()
		h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		h.add_theme_constant_override("separation", 6)
		h.alignment = BoxContainer.ALIGNMENT_END if t == 0 else BoxContainer.ALIGNMENT_BEGIN
		_rosters.append(h)
	row.add_child(_rosters[0])
	var center := VBoxContainer.new()
	center.custom_minimum_size.x = 260
	center.alignment = BoxContainer.ALIGNMENT_CENTER
	center.add_theme_constant_override("separation", 0)
	row.add_child(center)
	_score_label = UITheme.label("0 – 0", "HeaderLabel")
	_score_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	center.add_child(_score_label)
	_timer_label = UITheme.label("05:00", "", 22)
	_timer_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_timer_label.tooltip_text = "Time left in this point. In Elimination, from 2:30 left the refs pull the side tapes in toward midfield; anyone outside for 4 s is out. When time runs out, the side with more players standing takes the point (in Flag Push, the side holding the flag wins a tie)."
	_timer_label.mouse_filter = Control.MOUSE_FILTER_PASS
	center.add_child(_timer_label)
	_point_label = UITheme.label("", "MutedLabel")
	_point_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	center.add_child(_point_label)
	_flag_label = UITheme.label("", "", 16)
	_flag_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_flag_label.visible = false
	center.add_child(_flag_label)
	row.add_child(_rosters[1])

func _build_bottom_bar() -> void:
	_bottom_bar = PanelContainer.new()
	_bottom_bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_bottom_bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_root.add_child(_bottom_bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_bottom_bar.add_child(row)
	var speeds := [["❚❚", 0.0, "Pause (Space)"], ["0.35x", 0.35, "Slow motion (3)"], ["1x", 1.0, "Normal speed (1)"], ["2x", 2.0, "Fast forward (2)"]]
	for s: Array in speeds:
		var b := UITheme.button(str(s[0]), str(s[2]))
		b.toggle_mode = true
		b.custom_minimum_size.x = 64
		var sc: float = s[1]
		b.pressed.connect(func() -> void: director.set_speed(sc))
		row.add_child(b)
		_speed_buttons[sc] = b
	_speed_label = UITheme.label("1.00x", "MutedLabel")
	_speed_label.custom_minimum_size.x = 80
	row.add_child(_speed_label)
	_slowmo_btn = CheckButton.new()
	_slowmo_btn.text = "Auto slow-mo"
	_slowmo_btn.tooltip_text = "Drop to 0.35x automatically when players trade at close range."
	_slowmo_btn.button_pressed = bool(GameState.settings.get("auto_slowmo", true))
	_slowmo_btn.toggled.connect(func(on: bool) -> void:
		GameState.settings["auto_slowmo"] = on
		GameState.save_settings())
	row.add_child(_slowmo_btn)
	_follow_btn = CheckButton.new()
	_follow_btn.text = "Follow (F)"
	_follow_btn.tooltip_text = "Lock the camera onto the selected player. Pan to break free."
	_follow_btn.toggled.connect(_set_follow)
	row.add_child(_follow_btn)
	_cmd_btn = CheckButton.new()
	_cmd_btn.text = "Command view (C)"
	_cmd_btn.tooltip_text = "Long-lens overhead view of the whole field that drifts after the action.\nPan or zoom to take over; it eases back after a few seconds."
	_cmd_btn.button_pressed = true
	_cmd_btn.toggled.connect(func(on: bool) -> void: director.camera.set_command_view(on))
	row.add_child(_cmd_btn)
	var insp := CheckButton.new()
	insp.text = "AI inspector (I)"
	insp.tooltip_text = "Show what the selected player is thinking and their top action scores."
	insp.button_pressed = _show_inspector
	insp.toggled.connect(func(on: bool) -> void:
		_show_inspector = on
		GameState.settings["show_inspector"] = on
		GameState.save_settings())
	row.add_child(insp)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_wind_label = UITheme.label("", "MutedLabel")
	_wind_label.tooltip_text = "Wind pushes paintballs in flight."
	_wind_label.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(_wind_label)
	var help := UITheme.label("WASD pan · Q/E rotate · wheel zoom · click a player", "MutedLabel")
	row.add_child(help)
	var quit := UITheme.button("Forfeit / Menu", "Leave this match and return to the main menu. An unfinished tournament match is not recorded.")
	quit.pressed.connect(func() -> void: director.request_exit())
	row.add_child(quit)

func _build_feed() -> void:
	var p := PanelContainer.new()
	p.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	p.position = Vector2(12, -260)
	p.custom_minimum_size = Vector2(430, 190)
	p.anchor_top = 1.0
	p.anchor_bottom = 1.0
	p.offset_top = -270
	p.offset_bottom = -64
	p.offset_left = 12
	p.offset_right = 442
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.self_modulate = Color(1, 1, 1, 0.85)
	_root.add_child(p)
	_feed_panel = p
	_feed = RichTextLabel.new()
	_feed.bbcode_enabled = true
	_feed.scroll_following = true
	_feed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(_feed)

func _build_inspector() -> void:
	_inspector = PanelContainer.new()
	_inspector.theme_type_variation = "AccentPanel"
	_inspector.anchor_left = 1.0
	_inspector.anchor_right = 1.0
	_inspector.offset_left = -380
	_inspector.offset_right = -12
	_inspector.offset_top = 100
	_inspector.offset_bottom = 400
	_inspector.visible = false
	_root.add_child(_inspector)
	_inspector_text = RichTextLabel.new()
	_inspector_text.bbcode_enabled = true
	_inspector_text.fit_content = true
	_inspector_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_inspector.add_child(_inspector_text)

func _build_countdown() -> void:
	_countdown_label = UITheme.label("", "HeaderLabel", 72)
	_countdown_label.set_anchors_preset(Control.PRESET_CENTER)
	_countdown_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_countdown_label.offset_left = -300
	_countdown_label.offset_right = 300
	_countdown_label.offset_top = -160
	_countdown_label.offset_bottom = -60
	_countdown_label.add_theme_color_override("font_outline_color", Color(0, 0, 0))
	_countdown_label.add_theme_constant_override("outline_size", 12)
	_countdown_label.visible = false
	_root.add_child(_countdown_label)

func _build_round_panel() -> void:
	_round_panel = PanelContainer.new()
	_round_panel.theme_type_variation = "AccentPanel"
	_round_panel.anchor_left = 0.5
	_round_panel.anchor_right = 0.5
	_round_panel.anchor_top = 1.0
	_round_panel.anchor_bottom = 1.0
	_round_panel.offset_left = -560
	_round_panel.offset_right = 560
	_round_panel.offset_top = -420
	_round_panel.offset_bottom = -70
	_round_panel.visible = false
	_root.add_child(_round_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_round_panel.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	_round_title = UITheme.label("", "HeaderLabel")
	_round_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_round_title)
	_revise_btn = UITheme.button("Adjust playbook", "Change break assignments, rules and gear before the next point.")
	_revise_btn.pressed.connect(func() -> void:
		_round_panel.visible = false
		director.revise_playbook())
	head.add_child(_revise_btn)
	_next_btn = UITheme.button("Next point ▶", "Reset the field and sound the break horn.")
	_next_btn.pressed.connect(func() -> void:
		_round_panel.visible = false
		director.next_point())
	head.add_child(_next_btn)
	_round_body = RichTextLabel.new()
	_round_body.bbcode_enabled = true
	_round_body.fit_content = true
	v.add_child(_round_body)
	scrubber = ReplayScrubber.new()
	v.add_child(scrubber)

func _build_match_panel() -> void:
	_match_panel = PanelContainer.new()
	_match_panel.theme_type_variation = "AccentPanel"
	_match_panel.set_anchors_preset(Control.PRESET_CENTER)
	_match_panel.offset_left = -360
	_match_panel.offset_right = 360
	_match_panel.offset_top = -230
	_match_panel.offset_bottom = 230
	_match_panel.visible = false
	_root.add_child(_match_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	_match_panel.add_child(v)
	_match_body = RichTextLabel.new()
	_match_body.bbcode_enabled = true
	_match_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_match_body)
	var b := UITheme.button("Continue", "Back to the main menu.")
	b.pressed.connect(func() -> void: director.request_exit())
	v.add_child(b)

# ---------------------------------------------------------------- updates

func on_point_setup() -> void:
	for r in _rosters:
		for c in r.get_children():
			c.queue_free()
	_portraits.clear()
	for t in 2:
		for a: SquadAgent in director.teams[t]:
			_add_portrait(t, a)
	_feed.text = ""
	_round_panel.visible = false
	_match_panel.visible = false
	select_agent(null)

func _add_portrait(t: int, a: SquadAgent) -> void:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(150, 66)
	var sb := StyleBoxFlat.new()
	sb.bg_color = a.team_color.darkened(0.62)
	sb.border_color = a.team_color
	sb.border_width_bottom = 3
	sb.set_corner_radius_all(3)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	p.add_theme_stylebox_override("panel", sb)
	p.tooltip_text = "%s — %s\nAccuracy %d · Snap %d · Speed %d · Composure %d · Awareness %d\n%s" % [
		a.agent_name, a.profile.archetype_name(), int(a.profile.accuracy * 100), int(a.profile.snap_speed * 100),
		int(a.profile.sprint_agility * 100), int(a.profile.composure * 100), int(a.profile.field_awareness * 100), a.marker.describe()]
	p.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			select_agent(a))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(v)
	var nm := UITheme.label(a.agent_name, "", 18)
	nm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(nm)
	# Strike-through shown when the player is out (the name itself never changes).
	var strike := ColorRect.new()
	strike.color = Color(1.0, 0.35, 0.35, 0.9)
	strike.offset_right = nm.get_theme_font("font").get_string_size(a.agent_name, HORIZONTAL_ALIGNMENT_LEFT, -1, 18).x + 2.0
	strike.anchor_top = 0.52
	strike.anchor_bottom = 0.52
	strike.offset_bottom = 2.0
	strike.visible = false
	strike.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nm.add_child(strike)
	var st := UITheme.label("", "MutedLabel", 14)
	st.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(st)
	_rosters[t].add_child(p)
	if t == 0:
		_rosters[t].move_child(p, 0)
	_portraits[a] = {"panel": p, "name": nm, "status": st, "strike": strike}

func _process(_delta: float) -> void:
	if director == null:
		return
	_score_label.text = "%d – %d" % [director.points[0], director.points[1]]
	var tl := director.time_left()
	_timer_label.text = "%02d:%02d" % [int(tl) / 60, int(tl) % 60]
	_timer_label.modulate = Color("#FF6B6B") if tl < 60.0 and director.phase == MatchDirector.Phase.LIVE else Color.WHITE
	_point_label.text = "%s · %s vs %s · Point %d · First to %d" % [director.mode_label(), director.team_names[0], director.team_names[1], director.point_index + (0 if director.phase == MatchDirector.Phase.ROUND_OVER else 1), Tournament.POINTS_TO_WIN]
	_wind_label.text = "Wind: %s" % WindManager.describe()
	var obj := director.objective_status()
	_flag_label.visible = str(obj[0]) != ""
	if _flag_label.visible:
		_flag_label.text = str(obj[0])
		var ct := int(obj[1])
		_flag_label.modulate = GameState.team_color(director.team_color_idx[ct]) if ct >= 0 else Color.WHITE
	_speed_label.text = "PAUSED" if Engine.time_scale == 0.0 else "%.2fx" % Engine.time_scale
	for sc: float in _speed_buttons.keys():
		var on := (sc == 0.0 and director.user_paused) or (not director.user_paused and is_equal_approx(sc, director.user_speed))
		(_speed_buttons[sc] as Button).set_pressed_no_signal(on)

	if director.phase == MatchDirector.Phase.COUNTDOWN:
		_countdown_label.visible = true
		_countdown_label.text = "Break in %d" % int(ceil(director.countdown_left()))
	elif director.phase == MatchDirector.Phase.LIVE and director.get_clock() < 1.2:
		_countdown_label.visible = true
		_countdown_label.text = "GO GO GO!"
	else:
		_countdown_label.visible = false

	for a: SquadAgent in _portraits.keys():
		if not is_instance_valid(a):
			continue
		var d: Dictionary = _portraits[a]
		var st: Label = d["status"]
		var panel: PanelContainer = d["panel"]
		var strike: ColorRect = d["strike"]
		strike.visible = a.is_eliminated
		if a.is_eliminated:
			var back := director.reentry_left(a)
			st.text = ("Back in %ds" % int(ceil(back))) if back >= 0.0 else ("Tagged" if a.elims == 0 else "Tagged · %d tag%s" % [a.elims, "" if a.elims == 1 else "s"])
			panel.modulate = Color(0.55, 0.55, 0.58)
			(d["name"] as Label).add_theme_color_override("font_color", Color(0.62, 0.62, 0.66))
		else:
			(d["name"] as Label).remove_theme_color_override("font_color")
			var icon := ""
			if a.is_reloading:
				icon = "⟳ Reloading · "
			elif a.suppression > 0.55:
				icon = "⚠ Suppressed · "
			elif a.camo_level > 0.2:
				icon = "◐ Camo %d%% · " % int(a.camo_level * 100.0)
			st.text = "%s%d balls · %d pods" % [icon, a.hopper_ammo, a.pods_remaining]
			panel.modulate = Color(1.25, 1.25, 1.25) if a == _selected else Color.WHITE
	_feed_panel.visible = not (_round_panel.visible or _match_panel.visible)
	_cmd_btn.set_pressed_no_signal(director.camera.command_view)
	_update_inspector()

func _update_inspector() -> void:
	_inspector.visible = _show_inspector and _selected != null and is_instance_valid(_selected)
	if not _inspector.visible:
		return
	var a := _selected
	var ai := a.ai
	var ranked: Array = []
	for k: String in ai.last_scores.keys():
		ranked.append([k, float(ai.last_scores[k])])
	ranked.sort_custom(func(x: Array, y: Array) -> bool: return x[1] > y[1])
	var top := ""
	for i in mini(2, ranked.size()):
		var lbl: String = UtilityAI.ACTION_LABELS.get(ranked[i][0], ranked[i][0])
		top += "  %s  [color=#8B8F98]%.2f[/color]\n" % [lbl, ranked[i][1]]
	var rules := ""
	for r in ai.playbook_rules:
		rules += "  IF %s → %s\n" % [UtilityAI.CONDITION_LABELS.get(r.get("condition", ""), "?"), UtilityAI.RULE_ACTION_LABELS.get(r.get("boost_action", ""), "?")]
	_inspector_text.text = "[b][font_size=22]%s[/font_size][/b]  [color=#8B8F98]%s · Lv %d[/color]\n[color=#E53935]%s[/color]\n\nHopper %d · Pods %d · Smoke %d\nSuppression %d%% · Confidence %.2f · Fatigue %d%%\n[color=#9FF6FF]%s · Camo %d%%[/color]\n\n[b]Top choices[/b]\n%s%s" % [
		a.agent_name, a.profile.archetype_name(), a.profile.level,
		"Eliminated" if a.is_eliminated else (a.ai_reason if a.ai_reason != "" else a.current_ai_state),
		a.hopper_ammo, a.pods_remaining, a.smoke_left, int(a.suppression * 100.0), a.profile.confidence, int(a.profile.fatigue * 100.0),
		" · ".join([Loadout.get_entry("suit", a.suit)["label"], Loadout.get_entry("ammo", a.marker.ammo)["label"], Loadout.get_entry("tip", a.marker.tip)["label"], Loadout.get_entry("visor", a.visor)["label"]]),
		int(a.camo_level * 100.0), top, ("\n[b]Playbook[/b]\n" + rules) if rules != "" else ""]

func push_feed(bbcode: String) -> void:
	var t := director.get_clock()
	_feed.append_text("[color=#8B8F98]%d:%02d[/color]  %s\n" % [int(t) / 60, int(t) % 60, bbcode])

func _on_camo_changed(agent: Node, active: bool, reason: String) -> void:
	var a := agent as SquadAgent
	if a == null or director == null or not director.is_live():
		return
	var col := GameState.team_color(director.team_color_idx[a.team_id]).to_html(false)
	if active:
		push_feed("[color=#%s]%s[/color] [color=#9FF6FF]melted into the paint ◐[/color]" % [col, a.agent_name])
	elif reason == "paint":
		push_feed("[color=#%s]%s[/color] [color=#FF8A5A]painted out of camo ✕[/color]" % [col, a.agent_name])
	if scrubber:
		scrubber.record_event("CAMO", "%s %s" % [a.agent_name, "went camo" if active else "lost camo (%s)" % reason], a.global_position, a.global_position, a.team_id)

func _on_callout(agent: Node, text: String) -> void:
	var a := agent as SquadAgent
	if a == null or director.phase != MatchDirector.Phase.LIVE:
		return
	if text.begins_with("Hit!") or text == "Surrendered!":
		return
	push_feed("[color=#%s]%s:[/color] [i]\"%s\"[/i]" % [a.team_color.to_html(false), a.agent_name, text])

func select_agent(agent: SquadAgent) -> void:
	if _selected and is_instance_valid(_selected):
		_selected.set_selected(false)
	_selected = agent
	if agent:
		agent.set_selected(true)
		director.camera.focus_on_point(agent.global_position, 12.0)
		if _follow_btn.button_pressed:
			director.camera.follow_target = agent
	EventBus.agent_selected.emit(agent)

func _set_follow(on: bool) -> void:
	director.camera.follow_target = _selected if on else null

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_pause"):
		director.toggle_pause()
	elif event.is_action_pressed("speed_normal"):
		director.set_speed(1.0)
	elif event.is_action_pressed("speed_fast"):
		director.set_speed(2.0)
	elif event.is_action_pressed("speed_slow"):
		director.set_speed(0.35)
	elif event.is_action_pressed("follow_toggle"):
		_follow_btn.button_pressed = not _follow_btn.button_pressed
	elif event.is_action_pressed("inspector_toggle"):
		_show_inspector = not _show_inspector
	elif event.is_action_pressed("heatmap_toggle") and _round_panel.visible:
		scrubber.heatmap_toggle.button_pressed = not scrubber.heatmap_toggle.button_pressed
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and director.phase != MatchDirector.Phase.SETUP:
			var picked := director.camera.pick_agent(mb.position)
			select_agent(picked)

func _on_phase(p: int) -> void:
	var in_play := p == MatchDirector.Phase.COUNTDOWN or p == MatchDirector.Phase.LIVE
	_bottom_bar.visible = p != MatchDirector.Phase.SETUP
	for b: Button in _speed_buttons.values():
		b.disabled = not in_play
	if p == MatchDirector.Phase.SETUP:
		_round_panel.visible = false
		_match_panel.visible = false

func show_round_over() -> void:
	var w := director.last_point_winner
	if w < 0:
		_round_title.text = "No point — replay"
	else:
		_round_title.text = "Point to %s" % director.team_names[w]
	var lines := "[color=#8B8F98]%s[/color]   Score [b]%d – %d[/b]\n" % [director.last_point_reason, director.points[0], director.points[1]]
	var best: SquadAgent = null
	for a: SquadAgent in director.all_agents():
		if best == null or a.elims > best.elims:
			best = a
	if best and best.elims > 0:
		lines += "Top gun: [b]%s[/b] (%d eliminations)\n" % [best.agent_name, best.elims]
	for n in director.last_point_notes:
		lines += "[color=#FFE36E]★ %s[/color]\n" % n
	_round_body.text = lines
	_next_btn.text = "Finish match ▶" if director.is_match_decided() else "Next point ▶"
	_revise_btn.visible = not director.is_match_decided()
	_round_panel.visible = true

func show_match_over(won: bool) -> void:
	_round_panel.visible = false
	var txt := "[center][font_size=40][b]%s[/b][/font_size]\n[font_size=24]%s %d – %d %s[/font_size][/center]\n\n" % [
		"VICTORY" if won else "DEFEAT", director.team_names[0], director.points[0], director.points[1], director.team_names[1]]
	if not director.quick_match:
		txt += "Tournament: [b]%s[/b]\n\n" % Tournament.stage_label()
	txt += "[b]Your squad[/b]\n"
	for p in Tournament.get_roster(0):
		txt += "  %s — Lv %d (%d/%d XP) · Confidence %.2f · Fatigue %d%%%s\n" % [
			p.player_name, p.level, p.xp, p.xp_to_next(), p.confidence, int(p.fatigue * 100.0),
			(" · " + ", ".join(p.perks)) if not p.perks.is_empty() else ""]
	if not Tournament.last_unlocks.is_empty():
		txt += "\n[color=#FFE36E]" + "\n".join(Tournament.last_unlocks) + "[/color]"
		Tournament.last_unlocks.clear()
	_match_body.text = txt
	_match_panel.visible = true
