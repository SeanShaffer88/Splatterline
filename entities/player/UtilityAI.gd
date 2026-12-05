extends Node
class_name UtilityAI
## Scores candidate tactical actions every 0.25 s (staggered per agent) and
## executes the winner. Pre-match playbook rules add weight to chosen actions.

const ACTIONS: Array[String] = ["HOLD_SNAP", "SUPPRESS", "ADVANCE", "FLANK", "RELOAD", "RUSH_SURRENDER", "PAINT_OUT", "PREP_PAINT"]
const ACTION_LABELS := {
	"HOLD_SNAP": "Holding & snap-shooting",
	"SUPPRESS": "Laying suppressive paint",
	"ADVANCE": "Advancing to cover",
	"FLANK": "Flanking",
	"RELOAD": "Reloading pod",
	"RUSH_SURRENDER": "Bunker rush",
	"FLAG_RUN": "Playing the flag",
	"PAINT_OUT": "Painting out a camo player",
	"PREP_PAINT": "Painting a camo backdrop",
	"ZONE_PLAY": "Playing the zones",
}
const CONDITIONS: Array[String] = ["ALWAYS", "ALLY_DOWN", "SUPPRESSED_HIGH", "LOW_AMMO", "ENEMY_CENTER", "OUTNUMBERED", "CLOCK_LOW_TRAILING", "WE_HAVE_FLAG", "THEY_HAVE_FLAG", "CAMO_SPOTTED", "ZONE_LOST", "FOAM_RISING"]
const CONDITION_LABELS := {
	"ALWAYS": "Always",
	"ALLY_DOWN": "A teammate is eliminated",
	"SUPPRESSED_HIGH": "I'm heavily suppressed",
	"LOW_AMMO": "My hopper is low",
	"ENEMY_CENTER": "Enemy spotted in center",
	"OUTNUMBERED": "We're outnumbered",
	"CLOCK_LOW_TRAILING": "Under 60s and not ahead",
	"WE_HAVE_FLAG": "We carry the flag (Flag Push)",
	"THEY_HAVE_FLAG": "They carry the flag (Flag Push)",
	"CAMO_SPOTTED": "An enemy vanished into their paint",
	"ZONE_LOST": "They own more zones (Paint Capture)",
	"FOAM_RISING": "Foam is rising near me (Paintstorm)",
}
const RULE_ACTION_LABELS := {
	"HOLD_SNAP": "Defensive hold",
	"SUPPRESS": "Crossfire / suppress",
	"ADVANCE": "Push up",
	"FLANK": "Flank",
	"RUSH_SURRENDER": "All-out rush",
	"RELOAD": "Reload early",
	"FLAG_RUN": "Play the flag",
	"PAINT_OUT": "Paint out camo",
	"PREP_PAINT": "Paint camo backdrops",
	"ZONE_PLAY": "Play the zones",
}

@export var eval_interval: float = 0.25

var agent: SquadAgent = null
var last_scores: Dictionary = {}
var playbook_rules: Array[Dictionary] = [] # {"condition": String, "boost_action": String, "weight": float}
var current_action: String = ""
var current_target_name: String = ""

var _timer: float = 0.0
var _last_look: float = 0.0
var _contacts: Array[SquadBlackboard.ContactReport] = []
var _flag_reason: String = ""
var _vanish: Dictionary = {}
var _prep_mate: SquadAgent = null
var zone_i: int = -1 # Paint Capture: the zone this player is working
var _foam_warned: bool = false

func _ready() -> void:
	agent = get_parent() as SquadAgent
	_timer = randf_range(0.0, eval_interval)

func _physics_process(delta: float) -> void:
	if agent == null or agent.is_eliminated or agent.director == null or delta <= 0.0:
		return
	if not agent.director.call("is_live"):
		return
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = eval_interval
	var enemies: Array[SquadAgent] = agent.director.call("enemies_of", agent.team_id)
	agent.scan(enemies)
	if agent.is_reloading:
		agent.ai_reason = "Reloading pod — tucked behind cover"
		return
	if agent.break_active:
		_break_tick()
		return
	_evaluate_and_act()

func _break_tick() -> void:
	var target := _best_visible_target()
	agent.ai_reason = "Off the break — sprinting to opening bunker"
	if target and agent.burst_remaining <= 0 and randf() < 0.12 + agent.profile.snap_speed * 0.2:
		agent.engage(target, _aim_point(target), 2)
	if agent.time_in_state() > 7.0:
		agent.break_active = false

# ------------------------------------------------------------ evaluation

func _evaluate_and_act() -> void:
	var zx: float = agent.director.call("zone_half_x")
	if absf(agent.global_position.x) > zx - 1.2:
		_regroup_inside(zx)
		return
	if agent.director.call("foam_danger", agent.global_position, 0.6):
		_escape_foam()
		return
	_foam_warned = false
	var clock := agent.match_clock
	_contacts.clear()
	if agent.blackboard:
		_contacts = agent.blackboard.get_recent_contacts(clock, 4.5)
	var nearest := _find_nearest_contact(_contacts)
	var dist_to_enemy := agent.global_position.distance_to(nearest.position) if nearest else 999.0
	var vis_target := _best_visible_target()
	_vanish = agent.blackboard.fresh_vanish(clock) if agent.blackboard else {}

	# Snap-shoot on the run without abandoning the move.
	if agent.is_moving() and vis_target and agent.burst_remaining <= 0 and randf() < 0.55:
		agent.engage(vis_target, _aim_point(vis_target), 2)

	var advance_node := _pick_cover_node(false, nearest)
	var flank_node: CoverNode = null
	if nearest:
		flank_node = _pick_cover_node(true, nearest)

	last_scores = {
		"RELOAD": _score_reload(vis_target),
		"RUSH_SURRENDER": _score_bunker_rush(nearest, dist_to_enemy),
		"HOLD_SNAP": _score_hold_snap(vis_target, nearest, dist_to_enemy),
		"SUPPRESS": _score_suppress(nearest, vis_target),
		"ADVANCE": _score_advance_cover(nearest, advance_node, vis_target),
		"FLANK": _score_flank(nearest, dist_to_enemy, flank_node),
		"PAINT_OUT": _score_paint_out(vis_target),
		"PREP_PAINT": _score_prep_paint(vis_target, dist_to_enemy),
	}
	if _flag():
		last_scores["FLAG_RUN"] = _score_flag()
	if _capture():
		last_scores["ZONE_PLAY"] = _score_zone(vis_target)
	_apply_archetype_bias()

	# Pre-match conditional playbook boosts.
	for rule in playbook_rules:
		if _check_condition(str(rule.get("condition", ""))):
			var act := str(rule.get("boost_action", ""))
			if last_scores.has(act) and float(last_scores[act]) > 0.0:
				last_scores[act] = clampf(float(last_scores[act]) + float(rule.get("weight", 0.25)), 0.0, 1.0)

	# Commitment: don't abandon a sprint to cover for a marginally better idea.
	if agent.is_moving() and current_action in ["ADVANCE", "FLANK", "RUSH_SURRENDER", "FLAG_RUN", "ZONE_PLAY"] and last_scores.has(current_action):
		last_scores[current_action] = clampf(float(last_scores[current_action]) + 0.25, 0.0, 1.0)

	var best_action := "HOLD_SNAP"
	var best_val := -1.0
	for k: String in last_scores.keys():
		if float(last_scores[k]) > best_val:
			best_val = float(last_scores[k])
			best_action = k

	_execute_action(best_action, nearest, dist_to_enemy, vis_target, advance_node, flank_node)
	current_action = best_action
	_update_reason(best_action)

func _apply_archetype_bias() -> void:
	var mult := {}
	match agent.profile.archetype:
		PlayerProfile.Archetype.FRONT_RUNNER:
			mult = {"ADVANCE": 1.2, "RUSH_SURRENDER": 1.2, "HOLD_SNAP": 0.95}
		PlayerProfile.Archetype.ANCHOR:
			mult = {"HOLD_SNAP": 1.2, "SUPPRESS": 1.15, "ADVANCE": 0.7, "FLANK": 0.6}
		PlayerProfile.Archetype.SNAKE:
			mult = {"FLANK": 1.35, "ADVANCE": 1.05, "SUPPRESS": 0.85}
		PlayerProfile.Archetype.ROOKIE:
			mult = {"HOLD_SNAP": 1.1, "SUPPRESS": 1.1, "RUSH_SURRENDER": 0.8}
		PlayerProfile.Archetype.SUPPORT:
			mult = {"SUPPRESS": 1.25, "HOLD_SNAP": 1.05, "PAINT_OUT": 1.2, "PREP_PAINT": 1.15}
	if last_scores.has("ZONE_PLAY"):
		match agent.profile.archetype:
			PlayerProfile.Archetype.SUPPORT, PlayerProfile.Archetype.ROOKIE:
				mult["ZONE_PLAY"] = 1.15
			PlayerProfile.Archetype.SNAKE:
				mult["ZONE_PLAY"] = 0.9
	for k: String in mult.keys():
		if not last_scores.has(k):
			continue
		last_scores[k] = clampf(float(last_scores[k]) * float(mult[k]), 0.0, 1.0)

## Rises as the clock runs down, and also when nobody has been tagged for a
## while, so long-range standoffs turn into pushes instead of a dead clock.
func _clock_pressure() -> float:
	var left: float = agent.director.call("time_left")
	var stall: float = agent.director.call("stall_pressure")
	return clampf(maxf(1.0 - left / 150.0, stall), 0.0, 1.0)

func _score_reload(vis_target: SquadAgent) -> float:
	if agent.pods_remaining <= 0:
		return 0.0
	var ammo_ratio := float(agent.hopper_ammo) / float(maxi(1, agent.marker.hopper_capacity))
	if agent.hopper_ammo < 15:
		return 0.96 * (1.0 - agent.suppression * 0.4)
	if ammo_ratio <= 0.25 and vis_target == null and agent.suppression < 0.5:
		return 0.62
	return 0.04

func _score_bunker_rush(contact: SquadBlackboard.ContactReport, dist: float) -> float:
	if contact == null or dist > 6.5 or contact.enemy == null or not is_instance_valid(contact.enemy):
		return 0.0
	var enemy := contact.enemy as SquadAgent
	var vulnerable := enemy.is_reloading or enemy.suppression > 0.5 or _is_isolated(enemy)
	if not vulnerable and dist > 3.5:
		return 0.0
	var composure_factor := clampf(agent.composure + 0.2, 0.2, 1.0)
	var suppression_penalty := 1.0 - (agent.suppression * 0.75)
	var bonus := 0.2 if enemy.is_reloading else 0.0
	return clampf((1.0 - dist / 6.5) * 0.92 * composure_factor * suppression_penalty + bonus, 0.0, 1.0)

func _score_hold_snap(vis_target: SquadAgent, contact: SquadBlackboard.ContactReport, dist: float) -> float:
	if vis_target:
		var d := agent.global_position.distance_to(vis_target.global_position)
		var range_fit := 1.0 - clampf(absf(d - 18.0) / 35.0, 0.0, 0.7)
		var cover_bonus := 0.12 if agent.current_cover and not agent.is_moving() else 0.0
		return clampf(0.55 + range_fit * 0.3 + cover_bonus - agent.suppression * 0.3, 0.0, 1.0)
	if contact == null:
		return 0.28
	return clampf(0.42 - agent.suppression * 0.1 + (0.1 if dist < 25.0 else 0.0), 0.0, 1.0)

func _score_suppress(contact: SquadBlackboard.ContactReport, vis_target: SquadAgent) -> float:
	if contact == null:
		return 0.05
	var hopper_bonus := clampf(float(agent.hopper_ammo) / float(maxi(1, agent.marker.hopper_capacity)), 0.0, 1.0)
	var support_call := 0.18 if agent.blackboard and agent.blackboard.recent_moving_call(agent.match_clock, agent) else 0.0
	var base := 0.38 if vis_target == null else 0.3
	if agent.hopper_ammo < 30:
		base -= 0.2
	return clampf(base + hopper_bonus * 0.3 + support_call, 0.0, 1.0)

func _score_advance_cover(contact: SquadBlackboard.ContactReport, node: CoverNode, vis_target: SquadAgent) -> float:
	if node == null:
		return 0.0
	if agent.suppression > 0.65:
		return 0.08
	if contact == null:
		return 0.66
	var opening := 0.0
	if agent.blackboard and agent.blackboard.is_lane_covered(contact.position, agent.match_clock):
		opening += 0.22
	if contact.was_reloading or contact.was_suppressed:
		opening += 0.2
	if agent.blackboard and agent.blackboard.recent_moving_call(agent.match_clock, agent):
		opening += 0.08
	var exposed_penalty := 0.18 if vis_target and agent.current_cover == null else 0.0
	var f := _flag()
	if f and f.carrier_team() == agent.team_id:
		opening += 0.14 # escort the carrier up the field
	return clampf((1.0 - agent.suppression) * 0.38 + opening + _clock_pressure() * 0.3 - exposed_penalty, 0.0, 1.0)

func _score_flank(contact: SquadBlackboard.ContactReport, dist: float, node: CoverNode) -> float:
	if contact == null or node == null or dist < 9.0 or agent.suppression > 0.55:
		return 0.0
	var pinned := 0.2 if contact.was_suppressed or contact.was_reloading else 0.0
	# Someone just melted into their paint: swing wide so the backdrop stops lining up.
	var camo_angle := 0.22 if not _vanish.is_empty() and agent.profile.archetype in [PlayerProfile.Archetype.SNAKE, PlayerProfile.Archetype.FRONT_RUNNER] else 0.0
	return clampf(0.36 + agent.composure * 0.18 + pinned + camo_angle + _clock_pressure() * 0.15, 0.0, 1.0)

## Lay paint over the patch behind a camo player we just lost, overwriting
## their colour so they stand out again (Solvent strips it outright).
func _score_paint_out(vis_target: SquadAgent) -> float:
	if _vanish.is_empty() or agent.hopper_ammo < 20:
		return 0.0
	var pos: Vector3 = _vanish["pos"]
	var d := agent.global_position.distance_to(pos)
	if d > SquadAgent.MAX_ENGAGE_RANGE - 2.0:
		return 0.0
	var s := 0.7 # an enemy just vanished: overwrite their backdrop before they set up
	if agent.marker.ammo in ["SOLVENT", "VISCO"]:
		s += 0.2
	if agent.marker.tip == "SPREAD":
		s += 0.15
	if vis_target:
		s -= 0.3
	return clampf(s - agent.suppression * 0.4, 0.0, 1.0)

## High-Viscosity carriers splash team paint behind suited teammates (or
## themselves) during quiet moments, so their Chroma-Suits have a backdrop.
func _score_prep_paint(vis_target: SquadAgent, dist_to_enemy: float) -> float:
	_prep_mate = null
	if agent.marker.ammo != "VISCO" or vis_target or agent.is_moving() or agent.hopper_ammo < 40:
		return 0.0
	var pm := agent.paint_map()
	if pm == null:
		return 0.0
	var best_d := 16.0
	for a: SquadAgent in agent.director.call("allies_of", agent.team_id):
		if a.is_eliminated or a.is_moving() or float(Loadout.get_entry("suit", a.suit)["camo"]) <= 0.0:
			continue
		var d := agent.global_position.distance_to(a.global_position)
		if d > best_d:
			continue
		if pm.backdrop(a.global_position + Vector3(agent.forward_sign * 20.0, 0, 0), a.global_position, agent.team_id) >= 0.6:
			continue
		best_d = d
		_prep_mate = a
	if _prep_mate == null:
		return 0.0
	var s := 0.5 + (0.12 if agent.match_clock < 30.0 else 0.0) - (0.22 if dist_to_enemy < 18.0 else 0.0)
	return clampf(s - agent.suppression * 0.5, 0.0, 1.0)

func _is_isolated(enemy: SquadAgent) -> bool:
	for e: SquadAgent in agent.director.call("allies_of", enemy.team_id):
		if e != enemy and not e.is_eliminated and e.global_position.distance_to(enemy.global_position) < 8.0:
			return false
	return true

func _check_condition(cond: String) -> bool:
	match cond:
		"ALWAYS":
			return true
		"ALLY_DOWN":
			for sa: SquadAgent in agent.director.call("allies_of", agent.team_id):
				if sa.is_eliminated:
					return true
			return false
		"SUPPRESSED_HIGH":
			return agent.suppression >= 0.65
		"LOW_AMMO":
			return agent.hopper_ammo <= 35
		"ENEMY_CENTER":
			var w: float = agent.director.get("arena_width")
			var dpt: float = agent.director.get("arena_depth")
			for c in _contacts:
				if absf(c.position.x) < w * 0.2 and absf(c.position.z) < dpt * 0.2:
					return true
			return false
		"OUTNUMBERED":
			return int(agent.director.call("alive_count", agent.team_id)) < int(agent.director.call("alive_count", 1 - agent.team_id))
		"WE_HAVE_FLAG":
			return _flag() != null and _flag().carrier_team() == agent.team_id
		"THEY_HAVE_FLAG":
			return _flag() != null and _flag().carrier_team() == 1 - agent.team_id
		"CAMO_SPOTTED":
			return not _vanish.is_empty()
		"ZONE_LOST":
			var cz := _capture()
			return cz != null and cz.zones_owned(1 - agent.team_id) > cz.zones_owned(agent.team_id)
		"FOAM_RISING":
			return bool(agent.director.call("foam_danger", agent.global_position, 5.0))
		"CLOCK_LOW_TRAILING":
			var left: float = agent.director.call("time_left")
			return left < 60.0 and int(agent.director.call("alive_count", agent.team_id)) <= int(agent.director.call("alive_count", 1 - agent.team_id))
		_:
			return false

# --------------------------------------------------------------- actions

func _execute_action(action: String, contact: SquadBlackboard.ContactReport, dist: float, vis_target: SquadAgent,
		advance_node: CoverNode, flank_node: CoverNode) -> void:
	current_target_name = ""
	match action:
		"RELOAD":
			agent.start_reload()
		"RUSH_SURRENDER":
			var enemy := contact.enemy as SquadAgent
			current_target_name = enemy.agent_name
			# Swing around the barricade rather than running straight into the lane.
			var side := (agent.global_position - enemy.global_position).cross(Vector3.UP).normalized()
			agent.move_to_point(enemy.global_position + side * 1.1, "RUSH")
			if agent.current_cover:
				agent.current_cover.release(agent)
				agent.current_cover = null
			if current_action != "RUSH_SURRENDER":
				agent.bark("Bunkering %s!" % enemy.agent_name)
			if dist <= 2.6 and not enemy.is_eliminated:
				# Point-blank surrender call: clean elimination, no overshooting.
				agent.bark("Surrender!")
				enemy.apply_hit_eliminated(agent, enemy.global_position + Vector3.UP, true)
				agent.stop_and_hold()
				agent.set_ai_state("HOLD_SNAP")
			elif vis_target == enemy:
				agent.engage(enemy, _aim_point(enemy), 3)
		"ADVANCE":
			if advance_node and advance_node != agent.current_cover:
				if agent.move_to_cover(advance_node, "ADVANCE"):
					if agent.blackboard:
						agent.blackboard.call_moving(agent, agent.match_clock)
					if randf() < 0.45:
						agent.bark("Moving!")
					if contact and agent.smoke_left > 0 and randf() < 0.5:
						agent.throw_smoke_at(advance_node.global_position.lerp(contact.position, 0.45))
		"FLANK":
			if flank_node and flank_node != agent.current_cover:
				if agent.move_to_cover(flank_node, "FLANK") and randf() < 0.5:
					agent.bark("Going wide!")
				if contact and contact.enemy:
					current_target_name = (contact.enemy as SquadAgent).agent_name
		"SUPPRESS":
			if not agent.is_moving():
				agent.set_ai_state("SUPPRESS")
			if contact:
				var tgt: SquadAgent = vis_target if vis_target else null
				var aim := contact.position + Vector3.UP * 0.9
				if tgt:
					aim = _aim_point(tgt)
				if agent.burst_remaining <= 0:
					agent.engage(tgt, aim, randi_range(7, 13), 1.1 if tgt == null else 0.4)
				if agent.blackboard:
					agent.blackboard.add_suppression_lane(agent, agent.global_position, contact.position, agent.match_clock + 2.0)
				if contact.enemy:
					current_target_name = (contact.enemy as SquadAgent).agent_name
		"FLAG_RUN":
			_play_flag()
		"ZONE_PLAY":
			_play_zone(vis_target)
		"PAINT_OUT":
			if not agent.is_moving():
				agent.set_ai_state("SUPPRESS")
			var lost: Vector3 = _vanish["pos"]
			var enemy := _vanish["enemy"] as SquadAgent
			current_target_name = enemy.agent_name
			var away := lost - agent.global_position
			away.y = 0.0
			# Their backdrop is the patch just past them on our line of sight.
			var backdrop := lost + away.normalized() * 1.0 + Vector3.UP * 0.4
			if agent.burst_remaining <= 0:
				var spot := backdrop if randf() < 0.7 else lost + Vector3.UP * 0.9
				agent.engage(null, spot, randi_range(7, 11), 0.9)
			if current_action != "PAINT_OUT":
				agent.bark("Solvent on %s!" % enemy.agent_name if agent.marker.ammo == "SOLVENT" else "Painting %s out!" % enemy.agent_name)
			if agent.blackboard:
				agent.blackboard.add_suppression_lane(agent, agent.global_position, lost, agent.match_clock + 2.0)
		"PREP_PAINT":
			if _prep_mate and is_instance_valid(_prep_mate):
				agent.set_ai_state("SUPPRESS")
				current_target_name = _prep_mate.agent_name
				var back := _prep_mate.global_position + Vector3(-agent.forward_sign * 1.1, 0.05, randf_range(-0.6, 0.6))
				if agent.burst_remaining <= 0:
					agent.engage(null, back, 5, 0.35)
				if current_action != "PREP_PAINT":
					agent.bark("Backdrop for you, %s!" % _prep_mate.agent_name if _prep_mate != agent else "Painting my backdrop!")
		"HOLD_SNAP":
			if not agent.is_moving():
				agent.set_ai_state("HOLD_SNAP")
			if vis_target:
				current_target_name = vis_target.agent_name
				if agent.burst_remaining <= 0:
					agent.engage(vis_target, _aim_point(vis_target), 3)
			elif agent.current_cover and agent.match_clock - _last_look > randf_range(1.2, 2.4):
				# Pop up for a look so tucked players still gather intel.
				_last_look = agent.match_clock
				var look_at_pos: Vector3 = contact.position if contact else agent.director.call("enemy_base", agent.team_id)
				agent.peek_look(look_at_pos)
			elif agent.current_cover == null and not agent.is_moving():
				agent.stop_and_hold()

func _update_reason(action: String) -> void:
	var label: String = ACTION_LABELS.get(action, action)
	if action in ["FLAG_RUN", "ZONE_PLAY"] and _flag_reason != "":
		label = _flag_reason
	var side := ""
	if action == "FLANK" and agent.current_cover:
		side = " right" if agent.current_cover.global_position.z * agent.forward_sign > agent.global_position.z * agent.forward_sign else " left"
	var tgt := (" → %s" % current_target_name) if current_target_name != "" else ""
	agent.ai_reason = "%s%s%s — Suppression %d%%" % [label, side, tgt, int(agent.suppression * 100.0)]

# --------------------------------------------------------------- helpers

func _aim_point(target: SquadAgent) -> Vector3:
	return target.global_position + Vector3.UP * target.stance_height() * 0.72

func _best_visible_target() -> SquadAgent:
	var best: SquadAgent = null
	var best_score := -INF
	for e in agent.visible_enemies:
		if not is_instance_valid(e) or e.is_eliminated:
			continue
		var d := agent.global_position.distance_to(e.global_position)
		if d > SquadAgent.MAX_ENGAGE_RANGE - 2.0:
			continue # seen but out of reach: a contact to push on, not a shot to hold for
		var s := -d * 0.05
		if e.carrying_flag:
			s += 1.5
		if e.is_reloading:
			s += 0.6
		if e.is_moving():
			s += 0.4
		if not e.crouched:
			s += 0.3
		if s > best_score:
			best_score = s
			best = e
	return best

func _find_nearest_contact(contacts: Array[SquadBlackboard.ContactReport]) -> SquadBlackboard.ContactReport:
	var best: SquadBlackboard.ContactReport = null
	var best_d := INF
	for c in contacts:
		var d := agent.global_position.distance_squared_to(c.position)
		if d < best_d:
			best_d = d
			best = c
	return best

func _pick_cover_node(prefer_flank: bool, contact: SquadBlackboard.ContactReport) -> CoverNode:
	var fs := agent.forward_sign
	var threat: Vector3 = contact.position if contact else agent.director.call("enemy_base", agent.team_id)
	var my_progress := agent.global_position.x * fs
	var allies: Array[SquadAgent] = agent.director.call("allies_of", agent.team_id)
	var flank_ref := Vector3.ZERO
	if prefer_flank and contact:
		var enemy := contact.enemy as SquadAgent
		if enemy and is_instance_valid(enemy) and enemy.current_cover:
			flank_ref = enemy.current_cover.forward()
		else:
			flank_ref = Vector3(-fs, 0, 0) # an uncovered enemy still faces our side
	var best_node: CoverNode = null
	var best_score := -INF
	var zone_x: float = agent.director.call("zone_half_x")
	for n in agent.get_tree().get_nodes_in_group("cover_nodes"):
		var cn := n as CoverNode
		if cn == null or cn == agent.current_cover or not cn.is_available_for(agent):
			continue
		var p := cn.global_position
		if absf(p.x) > zone_x - 2.0:
			continue # outside (or about to be outside) the closing tape
		if agent.director.call("foam_danger", p, 0.5):
			continue # flooded, or about to be
		var d := agent.global_position.distance_to(p)
		if d > 22.0 or d < 1.5:
			continue
		var progress := p.x * fs - my_progress
		if not prefer_flank and progress < 1.5:
			continue
		var score := progress * 0.1 - d * 0.045
		score += cn.protection_against(threat) * 0.9
		if cn.is_key_bunker:
			score += 0.3
		if cn.cover_height == CoverNode.CoverHeight.HIGH_STAND:
			score += 0.08
		var too_hot := false
		for c in _contacts:
			var cd := c.position.distance_to(p)
			if cd < 4.5:
				too_hot = true
			score -= (1.0 - cn.protection_against(c.position)) * 0.3
		if too_hot:
			continue
		for ally in allies:
			if ally != agent and not ally.is_eliminated and ally.current_cover and ally.current_cover.global_position.distance_to(p) < 3.0:
				score -= 0.45
		if prefer_flank:
			var to_node := p - contact.position
			to_node.y = 0.0
			var td := to_node.length()
			if td < 5.0 or td > 28.0:
				continue
			var ang := rad_to_deg(acos(clampf(flank_ref.dot(to_node / td), -1.0, 1.0)))
			if ang < 65.0:
				continue
			score += 0.5 + (ang - 65.0) / 115.0 * 0.5
		if score > best_score:
			best_score = score
			best_node = cn
	return best_node

# ----------------------------------------------------------- flag push

func _flag() -> FlagObjective:
	var f: Variant = agent.director.get("flag")
	if f == null or not is_instance_valid(f):
		return null
	return f as FlagObjective

## How many living teammates are closer to a point than this agent.
func _distance_rank(pos: Vector3) -> int:
	var my_d := agent.global_position.distance_squared_to(pos)
	var rank := 0
	for a: SquadAgent in agent.director.call("allies_of", agent.team_id):
		if a != agent and not a.is_eliminated and a.global_position.distance_squared_to(pos) < my_d:
			rank += 1
	return rank

## Carrier: run it home. Free flag: the closest teammate goes for it unless the
## spot is swarming. Enemy carrier: the two closest teammates chase them down.
func _score_flag() -> float:
	var f := _flag()
	if f == null:
		return 0.0
	if f.carrier == agent:
		return 0.97
	var ct := f.carrier_team()
	if ct == agent.team_id:
		return 0.0
	if ct >= 0:
		var rank := _distance_rank(f.carrier.global_position)
		if rank > 1:
			return 0.0
		return clampf(0.8 - agent.suppression * 0.3 - rank * 0.15, 0.0, 1.0)
	if _distance_rank(f.ground_pos()) > 0:
		return 0.0
	# A free flag is worth a run once the field is thinned out, the clock is
	# short, or it's lying right there; not into a live firing lane.
	var hot := 0.0
	for c in _contacts:
		if c.position.distance_to(f.ground_pos()) < 9.0:
			hot += 0.1
	var mine: int = agent.director.call("alive_count", agent.team_id)
	var theirs: int = agent.director.call("alive_count", 1 - agent.team_id)
	var d := agent.global_position.distance_to(f.ground_pos())
	var s := 0.42 + float(mine - theirs) * 0.12 + _clock_pressure() * 0.45
	s += 0.2 if d < 6.0 else -d * 0.006
	if theirs <= 1:
		s += 0.2
	s -= 0.25 if not agent.visible_enemies.is_empty() else 0.0
	return clampf(s - hot - agent.suppression * 0.5, 0.0, 1.0)

func _play_flag() -> void:
	var f := _flag()
	if f == null:
		return
	var target: Vector3
	if f.carrier == agent:
		target = f.stations[agent.team_id]
		_flag_reason = "Running the flag to their station"
	elif f.carrier_team() >= 0:
		target = f.carrier.global_position
		current_target_name = f.carrier.agent_name
		_flag_reason = "Chasing the flag carrier"
		if current_action != "FLAG_RUN":
			agent.bark("Stop the flag!")
	else:
		target = f.ground_pos()
		_flag_reason = "Going for the flag"
	if agent.current_cover:
		agent.current_cover.release(agent)
		agent.current_cover = null
	if not agent.is_moving() or agent.nav_agent.target_position.distance_to(target) > 1.5:
		agent.move_to_point(target, "FLAG")
		if agent.blackboard:
			agent.blackboard.call_moving(agent, agent.match_clock)
# ---------------------------------------------------------- paint capture

func _capture() -> CaptureZones:
	var c: Variant = agent.director.get("capture")
	if c == null or not is_instance_valid(c):
		return null
	return c as CaptureZones

## Which zone to work and how much it matters. Zones the other side owns (or
## nobody does) pull hardest; teammates already on a zone push others elsewhere.
## Standing in a zone we already own comfortably scores low on purpose, so the
## player settles into HOLD_SNAP there and lets the Chroma-Suit do the work.
func _score_zone(vis_target: SquadAgent) -> float:
	var cz := _capture()
	var me := agent.team_id
	var best := -INF
	var best_i := -1
	for i in cz.centers.size():
		var mine: float = cz.control[i][me]
		var theirs: float = cz.control[i][1 - me]
		var need := clampf(theirs - mine + 0.2, -0.3, 0.7)
		var d := agent.global_position.distance_to(cz.centers[i])
		var crowd := 0
		for a: SquadAgent in agent.director.call("allies_of", me):
			if a != agent and not a.is_eliminated and a.ai and a.ai.zone_i == i:
				crowd += 1
		var s := 0.32 + need * 0.7 - d * 0.008 - crowd * 0.22 + (0.08 if i == zone_i else 0.0)
		if s > best:
			best = s
			best_i = i
	zone_i = best_i
	if best_i < 0:
		return 0.0
	var inside := cz.zone_at(agent.global_position) == best_i
	var margin: float = float(cz.control[best_i][me]) - float(cz.control[best_i][1 - me])
	if inside and cz.owner_team[best_i] == me and margin > 0.3:
		return 0.2
	var deficit := clampf((cz.meter[1 - me] - cz.meter[me]) / 120.0, 0.0, 0.3)
	var s := best + deficit + (0.1 if agent.marker.ammo == "VISCO" else 0.0)
	if vis_target:
		s -= 0.35 # a live fight comes first
	if agent.match_clock < 12.0:
		s -= 0.2 # settle into the break bunkers before pushing zones
	if agent.hopper_ammo < 25:
		s -= 0.3
	return clampf(s - agent.suppression * 0.4, 0.0, 1.0)

func _play_zone(vis_target: SquadAgent) -> void:
	var cz := _capture()
	if cz == null or zone_i < 0:
		return
	var c: Vector3 = cz.centers[zone_i]
	var letter: String = CaptureZones.LETTERS[zone_i]
	if cz.zone_at(agent.global_position) != zone_i:
		_flag_reason = "Taking zone %s" % letter
		var best: CoverNode = null
		var best_s := -INF
		var threat: Vector3 = agent.director.call("enemy_base", agent.team_id)
		for n in agent.get_tree().get_nodes_in_group("cover_nodes"):
			var cn := n as CoverNode
			if cn == null or not cn.is_available_for(agent):
				continue
			var p := cn.global_position
			var dz := Vector2(p.x - c.x, p.z - c.z).length()
			if dz > CaptureZones.RADIUS + 1.0:
				continue
			var s := cn.protection_against(threat) - dz * 0.05
			if s > best_s:
				best_s = s
				best = cn
		if best and best != agent.current_cover:
			if agent.move_to_cover(best, "ADVANCE") and current_action != "ZONE_PLAY":
				agent.bark("On zone %s!" % letter)
		elif best == null and (not agent.is_moving() or agent.nav_agent.target_position.distance_to(c) > 3.0):
			agent.move_to_point(c + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)), "ADVANCE")
		if vis_target and agent.burst_remaining <= 0:
			agent.engage(vis_target, _aim_point(vis_target), 2)
		return
	# In the zone: fight anyone in sight, otherwise paint the barest patch.
	if not agent.is_moving():
		agent.set_ai_state("SUPPRESS")
	if vis_target:
		current_target_name = vis_target.agent_name
		_flag_reason = "Defending zone %s" % letter
		if agent.burst_remaining <= 0:
			agent.engage(vis_target, _aim_point(vis_target), 3)
		return
	_flag_reason = "Painting zone %s" % letter
	if agent.burst_remaining > 0:
		return
	var pm := agent.paint_map()
	var spot := c
	var low := INF
	for k in 6:
		var ang := randf() * TAU
		var q := c + Vector3(cos(ang), 0.0, sin(ang)) * randf_range(0.5, CaptureZones.RADIUS - 0.6)
		var cov := pm.coverage_at(q, agent.team_id) if pm else 0.0
		if cov < low:
			low = cov
			spot = q
	agent.engage(null, spot + Vector3.UP * 0.05, randi_range(5, 8), 0.45)

# -------------------------------------------------------------- paintstorm

## Foam is rising under us: leave the bunker for the nearest dry one, shooting
## on the way. This is what breaks camping and starts the open firefights.
func _escape_foam() -> void:
	current_action = "ADVANCE"
	agent.ai_reason = "Foam rising — breaking cover"
	if not _foam_warned:
		_foam_warned = true
		if randf() < 0.6:
			agent.bark("Foam! Move!")
	var vis := _best_visible_target()
	if vis and agent.burst_remaining <= 0 and randf() < 0.6:
		agent.engage(vis, _aim_point(vis), 2)
	if agent.is_moving() and not agent.director.call("foam_danger", agent.nav_agent.target_position, 0.5):
		return
	var best: CoverNode = null
	var best_s := -INF
	var zone_x: float = agent.director.call("zone_half_x")
	for n in agent.get_tree().get_nodes_in_group("cover_nodes"):
		var cn := n as CoverNode
		if cn == null or not cn.is_available_for(agent):
			continue
		var p := cn.global_position
		if absf(p.x) > zone_x - 2.0 or agent.director.call("foam_danger", p, 0.8):
			continue
		var d := agent.global_position.distance_to(p)
		if d > 30.0:
			continue
		var s := -d * 0.08 + (p.x * agent.forward_sign - agent.global_position.x * agent.forward_sign) * 0.03
		if s > best_s:
			best_s = s
			best = cn
	if agent.current_cover and best != agent.current_cover:
		agent.current_cover.release(agent)
		agent.current_cover = null
	if best:
		agent.move_to_cover(best, "ADVANCE")
		return
	for k in 8:
		var ang := TAU * float(k) / 8.0
		var q := agent.global_position + Vector3(cos(ang), 0.0, sin(ang)) * 8.0
		if not agent.director.call("foam_danger", q, 0.5):
			agent.move_to_point(q, "ADVANCE")
			return

# ------------------------------------------------------------ closing tape

## The tape is closing on us: sprint to the nearest free bunker well inside it.
func _regroup_inside(zx: float) -> void:
	var best: CoverNode = null
	var best_d := INF
	for n in agent.get_tree().get_nodes_in_group("cover_nodes"):
		var cn := n as CoverNode
		if cn == null or not cn.is_available_for(agent) or absf(cn.global_position.x) > zx - 3.0:
			continue
		var d := agent.global_position.distance_to(cn.global_position)
		if d < best_d:
			best_d = d
			best = cn
	current_action = "ADVANCE"
	agent.ai_reason = "Tape closing — moving inside"
	if best:
		if best != agent.current_cover:
			agent.move_to_cover(best, "ADVANCE")
		elif not agent.is_moving():
			agent.move_to_point(best.get_tuck_position(), "ADVANCE")
		return
	var target := Vector3(signf(agent.global_position.x) * maxf(0.0, zx - 3.0), 0.0, agent.global_position.z)
	if not agent.is_moving() or agent.nav_agent.target_position.distance_to(target) > 1.5:
		if agent.current_cover:
			agent.current_cover.release(agent)
			agent.current_cover = null
		agent.move_to_point(target, "ADVANCE")