extends Node3D
class_name MatchDirector
## Runs a best-of-5 match (Elimination or Center Flag Push): builds the arena, spawns both squads,
## drives the break, the 5:00 point clock, elimination checks, auto slow-mo,
## replay recording, and hands results to the tournament.

signal phase_changed(phase: int)
signal exit_requested

enum Phase { SETUP, COUNTDOWN, LIVE, ROUND_OVER, MATCH_OVER }

const ROUND_TIME := 300.0
const COUNTDOWN_TIME := 3.0
## Elimination squeeze: from SQUEEZE_START the refs pull both side tapes in
## toward midfield; anyone left outside for TAPE_GRACE seconds is out.
const SQUEEZE_START := 150.0
const SQUEEZE_END := 270.0
const ZONE_MIN_HALF := 6.0
const TAPE_GRACE := 4.0

var phase: int = Phase.SETUP
var arena: ArenaBuilder
var camera: TacticalCamera
var projectile_pool: ProjectilePool
var decal_pool: SplatterDecalPool
var paint_map: PaintMap = PaintMap.new() # whose paint covers each patch of the field (Chroma-Camo)
var sim_gear: Array = [{}, {}] # --gear0= / --gear1= overrides for headless sims
var hud: LiveHUD
var board: PreMatchTacticsBoard
var agents_root: Node3D

var teams: Array = [[], []] # Array[SquadAgent] per team
var blackboards: Array[SquadBlackboard] = []
var team_names: Array[String] = ["", ""]
var team_color_idx: Array[int] = [0, 1]
var team_indices: Array[int] = [0, 1] # tournament team index per side
var points: Array[int] = [0, 0]
var point_index: int = 0
var arena_width: float = 64.0
var arena_depth: float = 42.0
var arena_id: String = "hyperball_yard"
## "ELIM" (tag out the other side), "FLAG" (Center Flag Push), "CAPTURE" (Paint Capture)
## or "STORM" (Paintstorm). Tagging the whole other side out wins in every mode.
var game_mode: String = "ELIM"
const MODES: Array[String] = ["ELIM", "FLAG", "CAPTURE", "STORM"]
const MODE_LABELS := {"ELIM": "Elimination", "FLAG": "Center Flag Push", "CAPTURE": "Paint Capture", "STORM": "Paintstorm"}
var flag: FlagObjective = null
var capture: CaptureZones = null
var storm: FoamStorm = null
## Paint Capture and Paintstorm use re-entry: a tagged player walks to the dead
## box and comes back on at their start gate REENTRY_DELAY seconds later, so
## the zones and the foam decide points instead of the first wipe.
const REENTRY_DELAY := {"CAPTURE": 9.0, "STORM": 7.0}
## Paintstorm is a tag race: first team to STORM_TAGS tags wins the point.
const STORM_TAGS := 20
var tags: Array[int] = [0, 0]
var _reentry: Dictionary = {} # agent -> clock when they come back on
var quick_match: bool = false
var plan: Dictionary = {}
var user_speed: float = 1.0
var user_paused: bool = false
var last_point_notes: Array[String] = []
var last_point_winner: int = -1
var last_point_reason: String = ""

var _clock: float = 0.0
var _countdown: float = 0.0
var _slowmo_until_ms: int = 0
var _clutch: Dictionary = {} # agent -> true
var _last_elim_clock: float = 0.0
var _tape: Array[Node3D] = []

# Opposing coach (see CounterCoach).
var counter_enabled: bool = true
var coach_iq: float = 0.75
var coach_memory: Dictionary = {} # archetype -> tags your players of that type scored
var scouting_notes: Array[String] = []
var test_lineups: Array = [] # [Array[PlayerProfile], Array[PlayerProfile]] for headless sims
var _counter: Dictionary = {}
var _last_sig: String = ""
var _repeat: int = 0
var _outside: Dictionary = {} # agent -> seconds outside the tape
var _heatmap: Node3D = null
var _opp_rng := RandomNumberGenerator.new()
var _lineups_cache: Array = []
var _paint_tex: ImageTexture = null
var _paint_push: float = 0.0

# ------------------------------------------------------------------ setup

func setup(p_quick: bool, opponent_idx: int, p_arena_id: String, p_mode: String = "ELIM") -> void:
	quick_match = p_quick
	game_mode = p_mode
	team_indices = [0, opponent_idx]
	# Better clubs scout better; the final is the sharpest read of all.
	coach_iq = 0.75 if p_quick else clampf(0.55 + 0.1 * opponent_idx + (0.1 if Tournament.stage == "FINAL" else 0.0), 0.0, 0.95)
	for t in 2:
		var td: Dictionary = Tournament.teams[team_indices[t]]
		team_names[t] = str(td["name"])
		team_color_idx[t] = int(td["color_idx"])
	SeedManager.reseed()
	_opp_rng = SeedManager.make_rng("opponent")
	for t in 2:
		var bb := SquadBlackboard.new()
		bb.team_id = t
		bb.name = "Blackboard%d" % t
		add_child(bb)
		blackboards.append(bb)

	camera = TacticalCamera.new()
	camera.name = "TacticalCamera"
	add_child(camera)

	agents_root = Node3D.new()
	agents_root.name = "Agents"
	add_child(agents_root)

	projectile_pool = ProjectilePool.new()
	projectile_pool.name = "Paintballs"
	add_child(projectile_pool)
	decal_pool = SplatterDecalPool.new()
	decal_pool.name = "Splatter"
	add_child(decal_pool)
	projectile_pool.decal_pool = decal_pool
	projectile_pool.paint_map = paint_map

	hud = LiveHUD.new()
	hud.director = self
	add_child(hud)

	board = PreMatchTacticsBoard.new()
	board.director = self
	board.start_requested.connect(_on_board_start)
	hud.add_child(board)

	EventBus.agent_eliminated.connect(_on_agent_eliminated)
	load_arena(p_arena_id)
	_enter_setup()

func _exit_tree() -> void:
	Engine.time_scale = 1.0
	if EventBus.agent_eliminated.is_connected(_on_agent_eliminated):
		EventBus.agent_eliminated.disconnect(_on_agent_eliminated)

func load_arena(id: String) -> void:
	arena_id = id
	if arena:
		arena.queue_free()
		remove_child(arena)
	decal_pool.clear_all()
	arena = ArenaBuilder.new()
	arena.name = "Arena"
	add_child(arena)
	move_child(arena, 0)
	arena.build(id)
	arena_width = arena.width
	arena_depth = arena.depth
	paint_map.configure(arena_width, arena_depth)
	_paint_tex = null
	WindManager.configure(float(arena.data.get("wind", 1.0)))
	camera.configure_bounds(arena_width * 0.5 + 4.0, arena_depth * 0.5 + 6.0)
	camera.snap_to(Vector3.ZERO, 44.0, 0.0)

func team_size() -> int:
	return mini((arena.spawn_points[0] as Array).size(), 5)

func _enter_setup() -> void:
	_set_phase(Phase.SETUP)
	Engine.time_scale = 1.0
	_clear_agents()
	board.open()

func _on_board_start(p_plan: Dictionary) -> void:
	plan = p_plan
	game_mode = str(plan.get("mode", game_mode))
	if str(plan.get("arena_id", arena_id)) != arena_id:
		load_arena(str(plan["arena_id"]))
	board.close()
	_start_point()

# ------------------------------------------------------------- point flow

func _start_point() -> void:
	_clear_agents()
	projectile_pool.clear_all()
	for bb in blackboards:
		bb.reset()
	_clutch.clear()
	_clock = 0.0
	_last_elim_clock = 0.0
	for n in _tape:
		n.queue_free()
	_tape.clear()
	_outside.clear()
	_reentry.clear()
	tags = [0, 0]
	if _heatmap:
		_heatmap.queue_free()
		_heatmap = null
	if flag:
		flag.queue_free()
		flag = null
	if game_mode == "FLAG":
		flag = FlagObjective.new()
		flag.name = "FlagObjective"
		add_child(flag)
		flag.setup(self)
	if capture:
		capture.queue_free()
		capture = null
	if storm:
		storm.queue_free()
		storm = null
	paint_map.clear()
	if game_mode == "CAPTURE":
		capture = CaptureZones.new()
		capture.name = "CaptureZones"
		add_child(capture)
		capture.setup(self)
	elif game_mode == "STORM":
		storm = FoamStorm.new()
		storm.name = "FoamStorm"
		add_child(storm)
		storm.setup(self)
	var n := team_size()
	var lineups: Array = [_our_lineup(n), []]
	lineups[1] = _their_lineup(lineups[0], n)
	_lineups_cache = lineups
	for t in 2:
		var roster: Array[PlayerProfile] = lineups[t]
		var spawns: Array = arena.spawn_points[t]
		var fs := 1.0 if t == 0 else -1.0
		var list: Array[SquadAgent] = []
		for i in roster.size():
			var prof: PlayerProfile = roster[i]
			var pl := _player_plan(t, i)
			var pods := 4 if prof.archetype == PlayerProfile.Archetype.ANCHOR else 3
			var m := MarkerResource.build(str(pl.get("fire_mode", "RAMP")), str(pl.get("barrel", "SHORT")), int(pl.get("smoke", 0)), pods,
				Loadout.pick(pl, "ammo"), Loadout.pick(pl, "tip"))
			var a := SquadAgent.create(prof, t, GameState.team_color(team_color_idx[t]), m, fs, pl)
			a.agent_id = t * 10 + i
			a.kit_idx = team_color_idx[t]
			a.director = self
			a.blackboard = blackboards[t]
			a.dead_box_pos = arena.dead_boxes[t] + Vector3(-2.0 + i * 1.0, 0, 0)
			agents_root.add_child(a)
			a.global_position = spawns[i]
			a.look_at(a.global_position + Vector3(fs, 0, 0), Vector3.UP)
			var rules: Array[Dictionary] = []
			for r: Dictionary in pl.get("rules", []):
				rules.append(r)
			a.ai.playbook_rules = rules
			var wp: Variant = pl.get("waypoint", null)
			a.break_waypoint = wp
			list.append(a)
		teams[t] = list
	projectile_pool.agents.clear()
	for t in 2:
		for a: SquadAgent in teams[t]:
			projectile_pool.agents.append(a)
	hud.on_point_setup()
	_countdown = COUNTDOWN_TIME
	_set_phase(Phase.COUNTDOWN)
	camera.snap_to(Vector3.ZERO, 40.0, 0.0)

func _our_lineup(n: int) -> Array[PlayerProfile]:
	if not test_lineups.is_empty():
		return (test_lineups[0] as Array[PlayerProfile]).slice(0, n)
	var picked := Tournament.profiles_by_name(0, plan.get("lineup", []))
	return picked if picked.size() == n else Tournament.pick_starters(0, n)

## The opposing coach scouts our lineup and plan, then answers it.
func _their_lineup(ours: Array[PlayerProfile], n: int) -> Array[PlayerProfile]:
	_counter = {}
	scouting_notes.clear()
	if not test_lineups.is_empty() and not (test_lineups[1] as Array).is_empty():
		return (test_lineups[1] as Array[PlayerProfile]).slice(0, n)
	if not counter_enabled:
		return Tournament.pick_starters(team_indices[1], n)
	var our_plan: Array = plan.get("players", [])
	if not test_lineups.is_empty():
		our_plan = []
		for i in ours.size():
			var sg: Dictionary = (sim_gear[0] as Dictionary).duplicate()
			if sg.has("default"):
				sg.merge(CounterCoach.mode_gear(ours[i].archetype, game_mode))
			our_plan.append(sg)
	var report := CounterCoach.analyze(ours, our_plan, arena_width, arena_depth, 1.0)
	var sig := CounterCoach.describe_lineup(report)
	_repeat = _repeat + 1 if sig == _last_sig else 0
	_last_sig = sig
	var iq := clampf(coach_iq + 0.12 * _repeat, 0.0, 1.0)
	_counter = CounterCoach.build(report, Tournament.get_roster(team_indices[1]), n, iq, coach_memory, _opp_rng,
		game_mode, arena_width, arena_depth, -1.0)
	for s: String in _counter["notes"]:
		scouting_notes.append(s)
	if _repeat > 0:
		scouting_notes.append("Same lineup %d points running — their read sharpens (coach IQ %d%%)." % [_repeat + 1, int(iq * 100)])
	print("  COACH iq=%.2f vs [%s] -> %s" % [iq, sig, str((_counter["notes"] as Array)[1])])
	var out: Array[PlayerProfile] = []
	for p: PlayerProfile in _counter["lineup"]:
		out.append(p)
	return out

func _player_plan(team: int, slot: int) -> Dictionary:
	var p := _player_plan_raw(team, slot)
	var sg: Dictionary = sim_gear[team]
	if not sg.is_empty():
		p = p.duplicate()
		if sg.has("default") and _lineups_cache.size() > team and slot < (_lineups_cache[team] as Array).size():
			p.merge(CounterCoach.mode_gear((_lineups_cache[team][slot] as PlayerProfile).archetype, game_mode), true)
		for k in sg.keys():
			if k != "default":
				p[k] = sg[k]
	return p

func _player_plan_raw(team: int, slot: int) -> Dictionary:
	if not test_lineups.is_empty() and (team == 0 or _counter.is_empty()):
		return {} # sims: neutral gear and no rules, so only the lineups differ
	if team == 1 and not _counter.is_empty():
		var cp: Array = _counter["players"]
		if slot < cp.size():
			return cp[slot]
	if team == 0:
		var players: Array = plan.get("players", [])
		if slot < players.size():
			return players[slot]
		return {}
	# Opponent playbook: sensible defaults with a little seeded variety.
	var r: Array[Dictionary] = []
	var opts := [
		{"condition": "ALLY_DOWN", "boost_action": "HOLD_SNAP", "weight": 0.15},
		{"condition": "CLOCK_LOW_TRAILING", "boost_action": "RUSH_SURRENDER", "weight": 0.3},
		{"condition": "ENEMY_CENTER", "boost_action": "SUPPRESS", "weight": 0.2},
		{"condition": "OUTNUMBERED", "boost_action": "HOLD_SNAP", "weight": 0.2},
		{"condition": "ALWAYS", "boost_action": "FLANK", "weight": 0.1},
	]
	r.append(opts[_opp_rng.randi() % opts.size()])
	if game_mode == "FLAG":
		r.append({"condition": "THEY_HAVE_FLAG", "boost_action": "FLAG_RUN", "weight": 0.2})
	elif game_mode == "CAPTURE":
		r.append({"condition": "ZONE_LOST", "boost_action": "ZONE_PLAY", "weight": 0.2})
	elif game_mode == "STORM":
		r.append({"condition": "FOAM_RISING", "boost_action": "ADVANCE", "weight": 0.2})
	var out := {"rules": r, "fire_mode": "RAMP" if _opp_rng.randf() < 0.75 else "SEMI",
		"barrel": "LONG" if _opp_rng.randf() < 0.4 else "SHORT", "smoke": 1 if _opp_rng.randf() < 0.3 else 0}
	var lineup: Array = _lineups_cache[team] if _lineups_cache.size() > team else []
	out.merge(CounterCoach.mode_gear((lineup[slot] as PlayerProfile).archetype if slot < lineup.size() else PlayerProfile.Archetype.SUPPORT, game_mode, _opp_rng))
	return out

func _begin_break() -> void:
	_set_phase(Phase.LIVE)
	Sfx.play_ui("horn", -2.0)
	EventBus.round_started.emit(point_index)
	hud.scrubber.start_recording(self)
	_apply_speed()
	for t in 2:
		var claimed: Array[CoverNode] = []
		var runner := _flag_runner(t)
		for a: SquadAgent in teams[t]:
			var node: CoverNode = null
			if a == runner:
				# Break to the closest bunker on our half of the flag, then read the field.
				node = _flag_staging_node(a, claimed)
				if node and a.move_to_cover(node, "BREAK"):
					a.break_active = true
					claimed.append(node)
					continue
			if a.break_waypoint is Vector3:
				node = _nearest_cover(a.break_waypoint as Vector3, 5.0, a)
				if node == null:
					a.move_to_point(a.break_waypoint as Vector3, "BREAK")
					a.break_active = true
					continue
			else:
				node = _auto_break_node(a, claimed)
			if node and a.move_to_cover(node, "BREAK"):
				a.break_active = true
				claimed.append(node)

func _nearest_cover(pos: Vector3, radius: float, agent: SquadAgent) -> CoverNode:
	var best: CoverNode = null
	var best_d := radius
	for n in get_tree().get_nodes_in_group("cover_nodes"):
		var cn := n as CoverNode
		if not cn.is_available_for(agent):
			continue
		var d := cn.global_position.distance_to(pos)
		if d < best_d:
			best_d = d
			best = cn
	return best

## Who sprints for the flag off the break: the coach's pick for our side,
## otherwise the fastest player (front-runners first).
func _flag_runner(t: int) -> SquadAgent:
	if flag == null or (teams[t] as Array).is_empty():
		return null
	if t == 0 and plan.has("flag_runner"):
		var slot := int(plan["flag_runner"])
		if slot >= 0 and slot < (teams[0] as Array).size():
			return teams[0][slot]
	var best: SquadAgent = null
	var best_s := -INF
	for a: SquadAgent in teams[t]:
		var s := a.move_speed + (1.0 if a.profile.archetype == PlayerProfile.Archetype.FRONT_RUNNER else 0.0)
		if s > best_s:
			best_s = s
			best = a
	return best

func _flag_staging_node(a: SquadAgent, claimed: Array[CoverNode]) -> CoverNode:
	var best: CoverNode = null
	var best_d := INF
	var fp := flag.ground_pos()
	for n in get_tree().get_nodes_in_group("cover_nodes"):
		var cn := n as CoverNode
		if claimed.has(cn) or not cn.is_available_for(a):
			continue
		var p := cn.global_position
		if (p.x - fp.x) * a.forward_sign > 0.5: # stay on our side of the flag
			continue
		var d := p.distance_to(fp) - cn.protection_against(Vector3(a.forward_sign * arena_width * 0.5, 0, p.z)) * 3.0
		if d < best_d:
			best_d = d
			best = cn
	return best

## Opening bunker by archetype: runners go deep, snakes hug the tape,
## anchors stay home, everyone else takes the middle third.
func _auto_break_node(a: SquadAgent, claimed: Array[CoverNode]) -> CoverNode:
	var fs := a.forward_sign
	var best: CoverNode = null
	var best_s := -INF
	var start_progress := a.global_position.x * fs
	for n in get_tree().get_nodes_in_group("cover_nodes"):
		var cn := n as CoverNode
		if claimed.has(cn) or not cn.is_available_for(a):
			continue
		var p := cn.global_position
		var progress := p.x * fs - start_progress
		var d := a.global_position.distance_to(p)
		if progress < 2.0 or d > 26.0:
			continue
		var prot := cn.protection_against(Vector3(fs * arena_width * 0.5, 0, p.z))
		var s := prot * 0.8 - absf(p.z - a.global_position.z) * 0.06
		if cn.is_key_bunker:
			s += 0.25
		match a.profile.archetype:
			PlayerProfile.Archetype.FRONT_RUNNER:
				s += progress * 0.09
			PlayerProfile.Archetype.SNAKE:
				s += absf(p.z) / (arena_depth * 0.5) * 1.2 + progress * 0.03
			PlayerProfile.Archetype.ANCHOR:
				s -= progress * 0.06
			_:
				s += 0.4 - absf(progress - 11.0) * 0.05
		if s > best_s:
			best_s = s
			best = cn
	return best

func _physics_process(delta: float) -> void:
	match phase:
		Phase.COUNTDOWN:
			_countdown -= delta
			if _countdown <= 0.0:
				_begin_break()
		Phase.LIVE:
			_clock += delta
			_push_paint(delta)
			_update_tape(delta)
			_update_reentry()
			if _clock >= ROUND_TIME:
				var a0 := alive_count(0)
				var a1 := alive_count(1)
				if flag and flag.carrier_team() >= 0 and a0 == a1:
					_end_point(flag.carrier_team(), "Time! %s held the flag" % team_names[flag.carrier_team()])
				elif storm and tags[0] != tags[1]:
					_end_point(0 if tags[0] > tags[1] else 1, "Time! %s won the tag race %d–%d" % [team_names[0 if tags[0] > tags[1] else 1], maxi(tags[0], tags[1]), mini(tags[0], tags[1])])
				elif capture and capture.leader() >= 0:
					_end_point(capture.leader(), "Time! %s painted more of the field" % team_names[capture.leader()])
				elif a0 == a1:
					_end_point(-1, "Time! Even numbers — point replayed")
				else:
					_end_point(0 if a0 > a1 else 1, "Time! More players standing")
			_check_auto_slowmo()

## Uploads the PaintMap to the floor shader (5 Hz, only when it changed).
## Ground paint is drawn from this grid; decals are kept for fresh splats and
## bunker faces, well under the Forward+ clustered-element limit.
func _push_paint(delta: float) -> void:
	_paint_push -= delta
	if _paint_push > 0.0 or arena == null or arena.ground_mat == null:
		return
	_paint_push = 0.2
	if _paint_tex != null and not paint_map.dirty:
		return
	paint_map.dirty = false
	var img := Image.create_from_data(paint_map.w, paint_map.h, false, Image.FORMAT_RG8, paint_map.rg)
	if _paint_tex == null:
		_paint_tex = ImageTexture.create_from_image(img)
		var m := arena.ground_mat
		m.set_shader_parameter("live_paint", _paint_tex)
		m.set_shader_parameter("paint_rect", Vector4(-paint_map.half_w, -paint_map.half_d, paint_map.half_w * 2.0, paint_map.half_d * 2.0))
		m.set_shader_parameter("team0", GameState.team_color(team_color_idx[0]))
		m.set_shader_parameter("team1", GameState.team_color(team_color_idx[1]))
		m.set_shader_parameter("live_amount", 1.0)
	else:
		_paint_tex.update(img)

func _update_reentry() -> void:
	if _reentry.is_empty():
		return
	for a: SquadAgent in _reentry.keys():
		if not is_instance_valid(a):
			_reentry.erase(a)
			continue
		if _clock < float(_reentry[a]):
			continue
		_reentry.erase(a)
		var gates: Array = arena.spawn_points[a.team_id]
		var slot := (teams[a.team_id] as Array).find(a)
		a.reenter(gates[clampi(slot, 0, gates.size() - 1)])
		hud.push_feed("[color=#%s]%s[/color] is back in" % [GameState.team_color(team_color_idx[a.team_id]).to_html(false), a.agent_name])

func reentry_left(a: SquadAgent) -> float:
	return maxf(0.0, float(_reentry[a]) - _clock) if _reentry.has(a) else -1.0

func _check_auto_slowmo() -> void:
	if not bool(GameState.settings.get("auto_slowmo", true)) or user_paused:
		return
	var now := Time.get_ticks_msec()
	var hot := false
	for a: SquadAgent in teams[0]:
		if a.is_eliminated:
			continue
		for b: SquadAgent in teams[1]:
			if b.is_eliminated:
				continue
			if a.global_position.distance_to(b.global_position) < 6.0 and (a.current_ai_state == "RUSH" or b.current_ai_state == "RUSH"):
				hot = true
				break
		if hot:
			break
	if hot:
		_slowmo_until_ms = now + 2500
	var want := 0.35 if now < _slowmo_until_ms else user_speed
	if not is_equal_approx(Engine.time_scale, want):
		Engine.time_scale = want

func _on_agent_eliminated(victim: Node, killer: Node, hit_pos: Vector3, via_surrender: bool) -> void:
	if phase != Phase.LIVE:
		return
	var v := victim as SquadAgent
	var k := killer as SquadAgent
	_last_elim_clock = _clock
	if k and k.team_id == 0 and k.profile:
		coach_memory[k.profile.archetype] = int(coach_memory.get(k.profile.archetype, 0)) + 1
	if k and alive_count(k.team_id) < alive_count(v.team_id) + 1:
		_clutch[k] = true
	var how := "surrendered to" if via_surrender else ("tagged by" if k else "was caught outside the tape")
	var kname := k.agent_name if k else ""
	hud.scrubber.record_event("ELIM", "%s %s %s" % [v.agent_name, how, kname], hit_pos, k.global_position if k else hit_pos, v.team_id)
	hud.push_feed("[color=#%s]%s[/color] %s [color=#%s]%s[/color]" % [
		GameState.team_color(team_color_idx[v.team_id]).to_html(false), v.agent_name, how,
		GameState.team_color(team_color_idx[k.team_id] if k else 0).to_html(false), kname])
	tags[1 - v.team_id] += 1
	if REENTRY_DELAY.has(game_mode):
		_reentry[v] = _clock + float(REENTRY_DELAY[game_mode])
	if storm and tags[1 - v.team_id] >= STORM_TAGS:
		call_deferred("_end_point", 1 - v.team_id, "%s won the tag race %d–%d" % [team_names[1 - v.team_id], tags[1 - v.team_id], tags[v.team_id]])
		return
	if REENTRY_DELAY.has(game_mode):
		return # everyone comes back on; the zones / tag race decide the point
	for t in 2:
		if alive_count(t) == 0:
			call_deferred("_end_point", 1 - t, "%s wiped out" % team_names[t])
			return

# ------------------------------------------------------------ flag push

func on_flag_event(text: String, team: int, pos: Vector3) -> void:
	if phase != Phase.LIVE:
		return
	hud.scrubber.record_event("FLAG", text, pos, pos, team)
	print("  %.1fs  FLAG: %s" % [_clock, text])
	var col := Color("#F2F2F2") if team < 0 else GameState.team_color(team_color_idx[team])
	hud.push_feed("[color=#%s]⚑ %s[/color]" % [col.to_html(false), text])
	Sfx.play_ui("whistle" if team < 0 else "click", -8.0)

func on_flag_hung(a: SquadAgent) -> void:
	if phase != Phase.LIVE:
		return
	a.elims += 1 # counts toward XP like a tag
	_clutch[a] = true
	on_flag_event("%s hangs the flag!" % a.agent_name, a.team_id, a.global_position)
	call_deferred("_end_point", a.team_id, "%s hung the flag" % a.agent_name)

func mode_label() -> String:
	return str(MODE_LABELS.get(game_mode, "Elimination"))

## Zone changes and foam waves: feed, replay marker, log.
func on_objective_event(text: String, team: int, pos: Vector3) -> void:
	if phase != Phase.LIVE:
		return
	var kind := "ZONE" if capture else "FOAM"
	hud.scrubber.record_event(kind, text, pos, pos, team)
	print("  %.1fs  %s: %s" % [_clock, kind, text])
	var col := (Color("#F2F2F2") if kind == "FOAM" else Color("#C8C8C8")) if team < 0 else GameState.team_color(team_color_idx[team])
	hud.push_feed("[color=#%s]%s %s[/color]" % [col.to_html(false), "☁" if kind == "FOAM" else "◼", text])
	Sfx.play_ui("whistle" if kind == "FOAM" else "click", -6.0 if kind == "FOAM" else -10.0)

func on_capture_complete(team: int) -> void:
	if phase != Phase.LIVE:
		return
	call_deferred("_end_point", team, "%s painted the field (%d of 3 zones)" % [team_names[team], capture.zones_owned(team)])

## One line for the HUD under the clock, plus which team it favours (-1 none).
func objective_status() -> Array:
	if flag and is_instance_valid(flag):
		return [flag.status_text(), flag.carrier_team()]
	if capture and is_instance_valid(capture):
		return [capture.status_text(), capture.status_team()]
	if storm and is_instance_valid(storm):
		return ["%s   Tags %d – %d (first to %d)" % [storm.status_text(), tags[0], tags[1], STORM_TAGS], -1 if tags[0] == tags[1] else (0 if tags[0] > tags[1] else 1)]
	return ["", -1]

## Paintstorm: 0..1 foam depth at a point (0 in every other mode).
func foam_at(pos: Vector3) -> float:
	return storm.foam_at(pos) if storm and is_instance_valid(storm) else 0.0

## Paint Capture: a zone your team owns is saturated in your colour, so it
## counts as a solid Chroma-Camo backdrop for your suited players inside it.
const ZONE_BACKDROP := 0.6
func zone_backdrop(pos: Vector3, team: int) -> float:
	if capture == null or not is_instance_valid(capture):
		return 0.0
	var z := capture.zone_at(pos)
	return ZONE_BACKDROP if z >= 0 and capture.owner_team[z] == team else 0.0

func foam_danger(pos: Vector3, margin: float = 1.0) -> bool:
	return storm.danger_at(pos, margin) if storm and is_instance_valid(storm) else false

func _end_point(winner: int, reason: String) -> void:
	if phase != Phase.LIVE:
		return
	_set_phase(Phase.ROUND_OVER)
	Engine.time_scale = 1.0
	Sfx.play_ui("whistle", -2.0)
	hud.scrubber.stop_recording()
	last_point_winner = winner
	last_point_reason = reason
	last_point_notes.clear()
	if winner >= 0:
		points[winner] += 1
	for t in 2:
		var stats := {}
		for a: SquadAgent in teams[t]:
			stats[a.agent_name] = {"elims": a.elims, "survived": not a.is_eliminated,
				"clutch": _clutch.has(a) and winner == t, "distance": a.distance_travelled}
			a.set_physics_process(false)
			a.ai.set_physics_process(false)
		if winner >= 0:
			var notes := Tournament.record_point(team_indices[t], winner == t, stats)
			if t == 0:
				last_point_notes = notes
	point_index += 1
	print("[Splatterline] Point %d over at %.1fs: %s (score %d-%d)" % [point_index, _clock, reason, points[0], points[1]])
	EventBus.round_ended.emit(winner, reason)
	hud.show_round_over()

func is_match_decided() -> bool:
	return points[0] >= Tournament.POINTS_TO_WIN or points[1] >= Tournament.POINTS_TO_WIN

func next_point() -> void:
	if is_match_decided():
		_end_match()
	else:
		_start_point()

func revise_playbook() -> void:
	_enter_setup()

func _end_match() -> void:
	_set_phase(Phase.MATCH_OVER)
	var won := points[0] > points[1]
	if quick_match:
		Tournament.recover_after_match()
	elif not Tournament.dry_run:
		Tournament.record_match(won, team_indices[1], "%d–%d" % [points[0], points[1]])
	EventBus.match_ended.emit(0 if won else 1)
	hud.show_match_over(won)

func request_exit() -> void:
	Engine.time_scale = 1.0
	exit_requested.emit()

# ---------------------------------------------------------------- speeds

func set_speed(scale: float) -> void:
	user_paused = scale <= 0.0
	if not user_paused:
		user_speed = scale
	_apply_speed()

func toggle_pause() -> void:
	set_speed(user_speed if user_paused else 0.0)

func _apply_speed() -> void:
	if phase == Phase.ROUND_OVER or phase == Phase.MATCH_OVER or phase == Phase.SETUP:
		Engine.time_scale = 1.0
		return
	Engine.time_scale = 0.0 if user_paused else user_speed

# ------------------------------------------------------------- heatmap

func set_heatmap_visible(show: bool) -> void:
	if _heatmap:
		_heatmap.queue_free()
		_heatmap = null
	if not show:
		return
	_heatmap = Node3D.new()
	_heatmap.name = "Heatmap"
	add_child(_heatmap)
	var im := ImmediateMesh.new()
	var lines := MeshInstance3D.new()
	lines.mesh = im
	var lm := StandardMaterial3D.new()
	lm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lm.vertex_color_use_as_albedo = true
	lm.no_depth_test = true
	lines.material_override = lm
	var any_line := false
	for e: Dictionary in hud.scrubber.events:
		if str(e["type"]) != "ELIM":
			continue
		var pos: Vector3 = e["pos"]
		var disc := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 1.6
		cyl.bottom_radius = 1.6
		cyl.height = 0.03
		disc.mesh = cyl
		var dm := StandardMaterial3D.new()
		dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		dm.albedo_color = Color(1.0, 0.25, 0.1, 0.35)
		disc.material_override = dm
		disc.position = Vector3(pos.x, 0.06, pos.z)
		_heatmap.add_child(disc)
		var inner := disc.duplicate() as MeshInstance3D
		inner.scale = Vector3(0.45, 1.5, 0.45)
		var im2 := dm.duplicate() as StandardMaterial3D
		im2.albedo_color = Color(1.0, 0.85, 0.2, 0.6)
		inner.material_override = im2
		_heatmap.add_child(inner)
		if not any_line:
			im.surface_begin(Mesh.PRIMITIVE_LINES)
			any_line = true
		var from: Vector3 = e["from"]
		im.surface_set_color(Color(1, 1, 1, 0.9))
		im.surface_add_vertex(from + Vector3.UP * 1.3)
		im.surface_set_color(Color(1.0, 0.3, 0.2, 0.9))
		im.surface_add_vertex(pos)
	if any_line:
		im.surface_end()
		_heatmap.add_child(lines)

# --------------------------------------------------------------- queries

func get_clock() -> float:
	return _clock

func is_live() -> bool:
	return phase == Phase.LIVE

## Half-width of the playable strip (x axis); shrinks during the squeeze.
func zone_half_x() -> float:
	if game_mode != "ELIM":
		return arena_width * 0.5 + 10.0
	var t := clampf((_clock - SQUEEZE_START) / (SQUEEZE_END - SQUEEZE_START), 0.0, 1.0)
	return lerpf(arena_width * 0.5, ZONE_MIN_HALF, t)

func _update_tape(delta: float) -> void:
	if game_mode != "ELIM" or _clock < SQUEEZE_START:
		return
	if _tape.is_empty():
		_build_tape()
		hud.push_feed("[color=#FF6B6B]The refs are pulling the tape in — get to the middle![/color]")
		hud.scrubber.record_event("TAPE", "The tape starts closing", Vector3.ZERO, Vector3.ZERO, -1)
		Sfx.play_ui("whistle", -4.0)
	var zx := zone_half_x()
	_tape[0].position.x = -zx
	_tape[1].position.x = zx
	for a in all_agents():
		if a.is_eliminated:
			continue
		if absf(a.global_position.x) > zx + 0.4:
			_outside[a] = float(_outside.get(a, 0.0)) + delta
			if float(_outside[a]) > TAPE_GRACE:
				a.apply_hit_eliminated(null, a.global_position + Vector3.UP, false)
		else:
			_outside.erase(a)

func _build_tape() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(GameState.UI_ACCENT, 0.35)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var line_mat := StandardMaterial3D.new()
	line_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	line_mat.albedo_color = Color("#FF5A6A")
	for i in 2:
		var root := Node3D.new()
		root.name = "Tape%d" % i
		add_child(root)
		var wall := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.04, 1.1, arena_depth)
		wall.mesh = bm
		wall.material_override = mat
		wall.position.y = 0.55
		root.add_child(wall)
		var top := MeshInstance3D.new()
		var tm := BoxMesh.new()
		tm.size = Vector3(0.08, 0.08, arena_depth)
		top.mesh = tm
		top.material_override = line_mat
		top.position.y = 1.12
		root.add_child(top)
		_tape.append(root)

## 0 → 1 over 25–70 s without a tag. Feeds the AI's urge to push.
func stall_pressure() -> float:
	var s := clampf((_clock - _last_elim_clock - 25.0) / 45.0, 0.0, 1.0)
	if storm:
		s = clampf(s + storm.pressure(), 0.0, 1.0)
	return s

func time_left() -> float:
	return maxf(0.0, ROUND_TIME - _clock)

func countdown_left() -> float:
	return _countdown

func enemies_of(team: int) -> Array[SquadAgent]:
	var out: Array[SquadAgent] = []
	for a: SquadAgent in teams[1 - team]:
		out.append(a)
	return out

func allies_of(team: int) -> Array[SquadAgent]:
	var out: Array[SquadAgent] = []
	for a: SquadAgent in teams[team]:
		out.append(a)
	return out

func alive_count(team: int) -> int:
	var n := 0
	for a: SquadAgent in teams[team]:
		if not a.is_eliminated:
			n += 1
	return n

func enemy_base(team: int) -> Vector3:
	var spawns: Array = arena.spawn_points[1 - team]
	return spawns[0] if not spawns.is_empty() else Vector3.ZERO

func all_agents() -> Array[SquadAgent]:
	var out: Array[SquadAgent] = []
	for t in 2:
		for a: SquadAgent in teams[t]:
			out.append(a)
	return out

func _clear_agents() -> void:
	for t in 2:
		for a: SquadAgent in teams[t]:
			if a.current_cover:
				a.current_cover.release(a)
			a.queue_free()
		teams[t] = []
	for n in get_tree().get_nodes_in_group("cover_nodes"):
		(n as CoverNode).occupant = null
	if projectile_pool:
		projectile_pool.agents.clear()

func _set_phase(p: int) -> void:
	phase = p
	phase_changed.emit(p)
