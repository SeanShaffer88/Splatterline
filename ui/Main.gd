extends Node
## App shell: swaps between the main menu and a match.
## Command-line: `-- --autoplay[=arena_id]` starts a quick match with the
## default plan (used for smoke tests and attract mode). Add --mode=flag|capture|storm for
## Center Flag Push.

var _current: Node = null

func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	_maybe_screenshots(args)
	for a in args:
		if a.begins_with("--autoplay") or a.begins_with("--board"):
			var parts := a.split("=")
			var id := parts[1] if parts.size() > 1 else "hyperball_yard"
			var mode := "ELIM"
			for m in ["flag", "capture", "storm"]:
				if args.has("--mode=" + m):
					mode = m.to_upper()
			_start_match(true, id, a.begins_with("--autoplay"), mode)
			return
	goto_menu()

## --shot=<seconds> (repeatable) saves user://shots/shot_<seconds>.png during autoplay.
func _maybe_screenshots(args: PackedStringArray) -> void:
	for a in args:
		if a.begins_with("--shot="):
			var secs := float(a.split("=")[1])
			get_tree().create_timer(secs, true, false, true).timeout.connect(func() -> void:
				DirAccess.make_dir_recursive_absolute("user://shots")
				var img := get_viewport().get_texture().get_image()
				var path := "user://shots/shot_%03d.png" % int(secs)
				img.save_png(path)
				print("[Splatterline] Saved ", ProjectSettings.globalize_path(path)))

func goto_menu() -> void:
	Engine.time_scale = 1.0
	_swap(null)
	var menu := MainMenu.new()
	menu.play_tournament.connect(func() -> void:
		var opp := Tournament.current_opponent_idx()
		if opp >= 0:
			var arena: String = GameState.ARENA_IDS[(Tournament.season + (0 if Tournament.stage == "SEMI" else 2)) % GameState.ARENA_IDS.size()]
			# Semifinals are Elimination; the final is Center Flag Push (changeable on the board).
			_start_match(false, arena, false, "FLAG" if Tournament.stage == "FINAL" else "ELIM"))
	menu.play_quick.connect(func(id: String) -> void: _start_match(true, id, false))
	menu.quit_requested.connect(func() -> void: get_tree().quit())
	_swap(menu)

func _start_match(quick: bool, arena_id: String, autoplay: bool, mode: String = "ELIM") -> void:
	var opp := Tournament.current_opponent_idx()
	if quick or opp < 0:
		opp = 1 + randi() % 3
	if _arg_int("--oppteam=", 0) > 0:
		opp = clampi(_arg_int("--oppteam=", 1), 1, 3)
	var director := MatchDirector.new()
	director.name = "Match"
	_swap(director)
	director.setup(quick, opp, arena_id, mode)
	director.exit_requested.connect(goto_menu)
	if autoplay:
		Tournament.dry_run = true
		_configure_sim(director)
		director.board.call_deferred("_on_start")
		# Smoke-test mode: log eliminations, auto-advance points, quit after the match.
		EventBus.agent_eliminated.connect(func(v: Node, k: Node, _p: Vector3, s: bool) -> void:
			var va := v as SquadAgent
			var ka := k as SquadAgent
			print("  %.1fs  %s (T%d) %s %s  dist=%.1f  victim[%s cover=%s crouch=%s peek=%.2f prot=%.2f nodeD=%.2f hitY=%.2f %s]  shooter[%s moving=%s]" % [director.get_clock(), va.agent_name, va.team_id,
				"surrendered to" if s else "hit by", ka.agent_name if ka else "?", va.global_position.distance_to(ka.global_position) if ka else -1.0,
				va.get_meta("last_state", "?"), va.get_meta("had_cover", false), va.get_meta("was_crouched", false), float(va.get_meta("peek", 0.0)), float(va.get_meta("prot", -1.0)), float(va.get_meta("node_d", -1.0)), float(va.get_meta("hit_y", -1.0)), str(va.get_meta("kind", "")),
				ka.current_ai_state if ka else "?", ka.is_moving() if ka else false]))
		EventBus.camo_changed.connect(func(a: Node, on: bool, why: String) -> void:
			var sa := a as SquadAgent
			print("  %.1fs  CAMO %s (T%d) %s %s lvl=%.2f" % [director.get_clock(), sa.agent_name, sa.team_id, "ON" if on else "OFF", why, sa.camo_level]))
		EventBus.callout.connect(func(a: Node, text: String) -> void:
			if text.contains("paint") or text.contains("Foam") or text.contains("zone") or text.contains("Painting") or text.contains("Backdrop") or text.contains("Solvent"):
				print("  %.1fs  CALL %s (T%d): %s" % [director.get_clock(), (a as SquadAgent).agent_name, (a as SquadAgent).team_id, text]))
		if OS.get_cmdline_user_args().has("--closecam"):
			# Close tactical camera following your first player (for camo/kit screenshots).
			director.camera.set_command_view(false)
			EventBus.round_started.connect(func(_i: int) -> void:
				var t0: Array = director.teams[0]
				if not t0.is_empty():
					director.camera.follow_target = t0[0]
					director.camera.focus_on_point((t0[0] as Node3D).global_position, 7.0))
			EventBus.camo_changed.connect(func(a: Node, on: bool, _w: String) -> void:
				if on:
					director.camera.follow_target = a as Node3D
					director.camera.focus_on_point((a as Node3D).global_position, 6.0))
		var hold := OS.get_cmdline_user_args().has("--hold")
		var sim_points := _arg_int("--points=", 0)
		EventBus.round_ended.connect(func(_w: int, _r: String) -> void:
			var sl := 0
			for ag in director.all_agents():
				sl += ag.slides
			var pm: PaintMap = director.paint_map
			var tot := [0.0, 0.0]
			for t in 2:
				for v in pm.paint[t]:
					tot[t] += v
			print("  SLIDES %d  PAINT %.0f / %.0f" % [sl, tot[0], tot[1]])
			if sim_points > 0:
				if director.point_index >= sim_points:
					print("[Splatterline] SIM RESULT %d-%d over %d points" % [director.points[0], director.points[1], director.point_index])
					get_tree().quit()
				else:
					get_tree().create_timer(0.2).timeout.connect(func() -> void: director.call("_start_point"))
				return
			if hold:
				director.hud.scrubber.heatmap_toggle.button_pressed = true
				director.hud.scrubber.timeline_slider.value = director.hud.scrubber.timeline_slider.max_value * 0.6
				get_tree().create_timer(0.5).timeout.connect(func() -> void:
					get_viewport().get_texture().get_image().save_png("user://shots/round_over.png")
					print("[Splatterline] Saved round_over")
					get_tree().quit())
			else:
				get_tree().create_timer(1.0).timeout.connect(director.next_point))
		EventBus.match_ended.connect(func(w: int) -> void:
			print("[Splatterline] Match over, winner team %d" % w)
			get_tree().quit())

func _arg_int(prefix: String, fallback: int) -> int:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return int(a.substr(prefix.length()))
	return fallback

func _arg_str(prefix: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with(prefix):
			return a.substr(prefix.length())
	return ""

## Headless balance sims:
##   --lineup=RRAAS  your starters by archetype code (R runner, A anchor, S snake, P support, K rookie)
##   --opp=PPPPP     fix the opponent's lineup instead of letting their coach pick
##   --nocounter     opponent fields its default starters
##   --points=N      play exactly N points, then print SIM RESULT and quit
##   --gear0=suit:WEAVE,ammo:VISCO,tip:SHROUD   gear for every player on a side (--gear1 for theirs)
## Sim players share one stat roll per slot, so only archetypes differ.
func _configure_sim(director: MatchDirector) -> void:
	director.counter_enabled = not OS.get_cmdline_user_args().has("--nocounter")
	for t in 2:
		var g := {}
		for kv in _arg_str("--gear%d=" % t).split(",", false):
			var parts := kv.split(":")
			if parts.size() == 2:
				g[parts[0]] = parts[1]
			elif kv == "default":
				g["default"] = "1" # each archetype's standard camo kit (CounterCoach.default_gear)
		director.sim_gear[t] = g
	var ours := _arg_str("--lineup=")
	if ours == "":
		return
	director.test_lineups = [_sim_lineup(ours, 0), _sim_lineup(_arg_str("--opp="), 1)]

func _sim_lineup(codes: String, team: int) -> Array[PlayerProfile]:
	var out: Array[PlayerProfile] = []
	var map := {"R": PlayerProfile.Archetype.FRONT_RUNNER, "A": PlayerProfile.Archetype.ANCHOR, "S": PlayerProfile.Archetype.SNAKE,
		"P": PlayerProfile.Archetype.SUPPORT, "K": PlayerProfile.Archetype.ROOKIE}
	for i in codes.length():
		var code := codes[i].to_upper()
		if not map.has(code):
			continue
		var rng := RandomNumberGenerator.new()
		rng.seed = 1000 + i
		var p := PlayerProfile.generate(rng, map[code], PlayerProfile.FIRST_NAMES[(i + team * 12) % PlayerProfile.FIRST_NAMES.size()], 0.62)
		out.append(p)
	return out

func _swap(next: Node) -> void:
	if _current:
		_current.queue_free()
		_current = null
	if next:
		add_child(next)
		_current = next
