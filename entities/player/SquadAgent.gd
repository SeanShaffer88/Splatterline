extends CharacterBody3D
class_name SquadAgent
## One autonomous paintball player: movement, stance (crouch/peek), perception,
## marker handling (hopper, pods, reload) and hit reactions. Decisions come
## from the child UtilityAI node.

signal eliminated(agent: SquadAgent, killer: Node, hit_pos: Vector3)
signal state_changed(agent: SquadAgent, new_state: String)

const STAND_H := 1.75
const CROUCH_H := 0.95
const PEEK_LOW_H := 1.5
const CRAWL_H := 1.2
const MOVE_MASK := 1 | 4 | 8
const LOS_MASK := 1 | 4 | 8 | 16
const SPRINT_STATES: Array[String] = ["ADVANCE", "FLANK", "RUSH", "BREAK", "FLAG"]

static var _model_cache: Dictionary = {}
## Name/bark label scale; the command-view camera shrinks labels to suit its long lens.
static var label_scale: float = 1.0

@export var agent_id: int = 0
@export var agent_name: String = "Viper"
@export var team_id: int = 0
@export var team_color: Color = Color.RED
@export var move_speed: float = 5.4
@export var sprint_multiplier: float = 1.42
@export var accuracy: float = 0.72
@export var composure: float = 0.75
@export var marker: MarkerResource

var profile: PlayerProfile
var nav_agent: NavigationAgent3D
var muzzle_marker: Marker3D
var ai: UtilityAI
var blackboard: SquadBlackboard = null
var director: Node = null # MatchDirector
var forward_sign: float = 1.0 # +1 when this team attacks toward +X

var is_eliminated: bool = false
var suppression: float = 0.0 # 0.0 to 1.0
var hopper_ammo: int = 200
var pods_remaining: int = 3
var smoke_left: int = 0
var is_reloading: bool = false
var reload_timer: float = 0.0
var fire_cooldown: float = 0.0
var current_cover: CoverNode = null
var current_ai_state: String = "IDLE"
var ai_reason: String = ""

# Stance / peeking
var crouched: bool = false
var _stance_h: float = STAND_H
var peek_side: String = ""
var peek_timer: float = 0.0
var _hold_point: Vector3 = Vector3.ZERO
var _has_hold: bool = false
var _nav_active: bool = false
var _move_state_time: float = 0.0

# Engagement
var aim_agent: SquadAgent = null
var burst_point: Vector3 = Vector3.ZERO
var burst_remaining: int = 0
var burst_delay: float = 0.0
var burst_jitter: float = 0.0
var tuck_cooldown: float = 0.0 # forced time tucked after each peek
var visible_enemies: Array[SquadAgent] = []
var _facing: Vector3 = Vector3.FORWARD

# Break / scripted opening
var break_waypoint: Variant = null
var break_active: bool = false
var kit_idx: int = -1 # team kit (ArtStyle.TEAM_KITS); -1 keeps the stock texture
var carrying_flag: bool = false # Center Flag Push
## Slide into cover: the last few metres of a sprint to a bunker are a
## feet-first slide. Faster and lower (smaller target) than running in, but
## loud: enemies nearby hear it and get a contact on the slider.
## Name tags: small, so they label players without covering the field.
const NAME_PX := 0.0004
var _slide_t: float = 0.0
var slides: int = 0
var _zone_bd: float = 0.0 # Paint Capture: backdrop from standing in a zone we own
var _foam: float = 0.0 # Paintstorm: how deep in foam we are (slows us, shorts out the suit)

# Pre-match gear beyond the marker (see Loadout).
var suit: String = "JERSEY"
var visor: String = "CLEAR"
var finish: String = "TEAM"
# Chroma-Camo state.
var camo_level: float = 0.0 # 0..1 against the enemy side, for HUD and visuals
var last_fire_clock: float = -99.0
var _flicker_until: float = -99.0
var _camo_on: bool = false
var _camo_display: float = 0.0
var _camo_timer: float = 0.0
var _backdrop_peak: float = 0.0
var _kit_meshes: Array[MeshInstance3D] = []
var _gear_mats: Array[StandardMaterial3D] = []
var _seen_last: Array[SquadAgent] = []

# Stats for progression and replay
var elims: int = 0
var distance_travelled: float = 0.0
var last_damager: SquadAgent = null
var eliminated_by_surrender: bool = false
var dead_box_pos: Vector3 = Vector3.ZERO
var match_clock: float = 0.0

# Visuals
var _shape: CollisionShape3D
var _capsule: CapsuleShape3D
## Lean hurtbox: when a player leans round a bunker edge, their head and
## shoulder clear the cover, so this hit-only body follows them out (projectile
## layer only; it never blocks movement). Paintball resolves it to its agent.
var _hurtbox: StaticBody3D
var _hurt_shape: CollisionShape3D
const LEAN_HURT_H := 0.75
var _pivot: Node3D
## Articulated body (see entities/player/rig): joints + IK, posed every frame
## from what the player is doing. Purely visual; hitbox and muzzle stay below.
var rig: CharacterRig
var pose_ctl: PoseController
var tuning: MovementTuning = MovementTuning.shared()
var _pose_in := PoseController.PoseInput.new()
var _slide_speed: float = 0.0
var _slide_floor: float = 0.0
var _diving: bool = false
var _elim_clock: float = 0.0
var _reload_total: float = 1.0
var _ring: MeshInstance3D
var _ring_mat: StandardMaterial3D
var _label: Label3D
var _bark_label: Label3D
var _bark_time: float = 0.0
var _gun: Node3D
var _selected: bool = false

# ---------------------------------------------------------------- creation

static func create(p_profile: PlayerProfile, p_team_id: int, p_color: Color, p_marker: MarkerResource, p_forward_sign: float, gear: Dictionary = {}) -> SquadAgent:
	var a := SquadAgent.new()
	a.profile = p_profile
	a.agent_name = p_profile.player_name
	a.team_id = p_team_id
	a.team_color = p_color
	a.marker = p_marker
	a.forward_sign = p_forward_sign
	a.name = "%s_T%d" % [p_profile.player_name, p_team_id]
	a.suit = Loadout.pick(gear, "suit")
	a.visor = Loadout.pick(gear, "visor")
	a.finish = Loadout.pick(gear, "finish")
	a._apply_profile()
	a._build_nodes()
	return a

func _apply_profile() -> void:
	var conf_t := clampf((profile.confidence - 0.75) / 0.55, 0.0, 1.0)
	accuracy = clampf(profile.accuracy * lerpf(0.92, 1.08, conf_t) - profile.fatigue * 0.08, 0.3, 0.97)
	composure = clampf(profile.composure * lerpf(0.9, 1.1, conf_t) + float(Loadout.get_entry("finish", finish)["composure"]), 0.25, 1.0)
	move_speed = 5.0 * (0.85 + profile.sprint_agility * 0.3) * marker.move_speed_mult * (1.0 - profile.fatigue * 0.15)
	move_speed *= float(Loadout.get_entry("suit", suit)["speed"])
	sprint_multiplier = 1.32 + profile.sprint_agility * 0.15

func _build_nodes() -> void:
	collision_layer = GameState.LAYER_AGENTS
	collision_mask = MOVE_MASK
	floor_snap_length = 0.3

	_capsule = CapsuleShape3D.new()
	_capsule.radius = 0.3
	_capsule.height = STAND_H
	_shape = CollisionShape3D.new()
	_shape.shape = _capsule
	_shape.position = Vector3.UP * STAND_H * 0.5
	add_child(_shape)

	_hurtbox = StaticBody3D.new()
	_hurtbox.name = "LeanHurtbox"
	_hurtbox.collision_layer = GameState.LAYER_AGENTS
	_hurtbox.collision_mask = 0
	_hurtbox.set_meta("agent", self)
	var hc := CapsuleShape3D.new()
	hc.radius = 0.2
	hc.height = LEAN_HURT_H
	_hurt_shape = CollisionShape3D.new()
	_hurt_shape.shape = hc
	_hurt_shape.disabled = true
	_hurtbox.add_child(_hurt_shape)
	add_child(_hurtbox)

	nav_agent = NavigationAgent3D.new()
	nav_agent.radius = 0.35
	nav_agent.height = STAND_H
	nav_agent.path_desired_distance = 0.6
	nav_agent.target_desired_distance = 0.3
	nav_agent.path_max_distance = 3.0
	add_child(nav_agent)

	_pivot = Node3D.new()
	_pivot.name = "Pivot"
	add_child(_pivot)

	muzzle_marker = Marker3D.new()
	muzzle_marker.name = "MuzzleMarker"
	muzzle_marker.position = Vector3(0.18, 1.32, -0.55)
	add_child(muzzle_marker)

	_ring = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.42
	torus.outer_radius = 0.52
	torus.rings = 24
	torus.ring_segments = 4
	_ring.mesh = torus
	_ring.scale = Vector3(1.0, 0.15, 1.0)
	_ring.position.y = 0.04
	_ring_mat = StandardMaterial3D.new()
	_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ring_mat.albedo_color = team_color
	_ring.material_override = _ring_mat
	_ring.layers = 2
	_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ring)

	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.fixed_size = true
	_label.pixel_size = NAME_PX
	_label.font_size = 22
	_label.outline_size = 8
	_label.modulate = Color.WHITE
	_label.outline_modulate = team_color.darkened(0.55)
	_label.position = Vector3.UP * 2.1
	_label.text = agent_name
	_label.layers = 2
	add_child(_label)

	_bark_label = Label3D.new()
	_bark_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_bark_label.no_depth_test = true
	_bark_label.fixed_size = true
	_bark_label.pixel_size = 0.0006
	_bark_label.font_size = 24
	_bark_label.outline_size = 10
	_bark_label.modulate = Color("#FFE36E")
	_bark_label.outline_modulate = Color(0, 0, 0, 0.9)
	_bark_label.position = Vector3.UP * 2.6
	_bark_label.visible = false
	_bark_label.layers = 2
	add_child(_bark_label)

	ai = UtilityAI.new()
	ai.name = "UtilityAI"
	add_child(ai)

func _ready() -> void:
	add_to_group("squad_agents")
	if marker == null:
		marker = MarkerResource.new()
	hopper_ammo = marker.hopper_capacity
	pods_remaining = marker.starting_pods
	smoke_left = marker.smoke_grenades
	_build_model()
	_facing = Vector3(forward_sign, 0, 0)
	look_at(global_position + _facing, Vector3.UP)
	_update_pose(0.0, Vector3.ZERO, true)

func _build_model() -> void:
	var path := "res://assets/characters/character-%s.glb" % profile.model_variant
	if not _model_cache.has(path):
		_model_cache[path] = load(path) if ResourceLoader.exists(path) else null
	var ps: PackedScene = _model_cache[path]
	rig = CharacterRig.new(tuning)
	_pivot.add_child(rig)
	rig.build(ps, kit_idx, team_color)
	pose_ctl = PoseController.new(tuning)
	var fin := Loadout.get_entry("finish", finish)
	for mi in rig.meshes:
		if mi.material_override is ShaderMaterial:
			_kit_meshes.append(mi)
			mi.set_instance_shader_parameter("finish_bright", float(fin["bright"]))
			mi.set_instance_shader_parameter("finish_dull", float(fin["dull"]))
	# Marker (body, hopper, tank) rides the rig's marker frame, which the hands
	# are solved onto; the pod pack rides the spine.
	_gun = Node3D.new()
	_gun.name = "Marker"
	var gun_mat := StandardMaterial3D.new()
	gun_mat.albedo_color = Color(0.1, 0.1, 0.12)
	gun_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
	var team_mat := StandardMaterial3D.new()
	team_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
	_gear_mats = [gun_mat, team_mat]
	team_mat.albedo_color = team_color
	team_mat.emission_enabled = true
	team_mat.emission = team_color
	team_mat.emission_energy_multiplier = 0.25
	_add_box(_gun, Vector3(0.07, 0.12, 0.55), Vector3(0, 0.04, -0.12), gun_mat) # body + barrel
	_add_box(_gun, Vector3(0.16, 0.16, 0.2), Vector3(0, 0.18, -0.02), team_mat) # hopper
	_add_box(_gun, Vector3(0.08, 0.08, 0.2), Vector3(0, -0.02, 0.2), gun_mat) # air tank / stock
	rig.add_child(_gun)
	rig.attach_marker(_gun)
	var pack := Node3D.new()
	_add_box(pack, Vector3(0.36, 0.3, 0.14), Vector3.ZERO, team_mat)
	rig.add_child(pack)
	rig.attach_pack(pack)

func _add_box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	mi.layers = 2
	parent.add_child(mi)

# ------------------------------------------------------------------ update

func _physics_process(delta: float) -> void:
	if delta <= 0.0:
		return
	if director and director.has_method("get_clock"):
		match_clock = director.get_clock()
	else:
		match_clock += delta
	if not is_on_floor():
		velocity.y -= 20.0 * delta
	else:
		velocity.y = -0.5

	_bark_time = maxf(-10.0, _bark_time - delta)
	_bark_label.visible = _bark_time > 0.0
	_label.pixel_size = NAME_PX * label_scale
	_bark_label.pixel_size = 0.0006 * label_scale

	if is_eliminated:
		_process_eliminated(delta)
		return

	_foam = director.call("foam_at", global_position) if director and director.has_method("foam_at") else 0.0
	_update_camo(delta)
	var supp_decay := 0.14 * composure * (1.6 if crouched else 1.0)
	suppression = maxf(0.0, suppression - supp_decay * delta)
	fire_cooldown = maxf(0.0, fire_cooldown - delta)
	_move_state_time += delta

	if is_reloading:
		reload_timer -= delta
		_set_crouched(true)
		var hz := Vector3(velocity.x, 0.0, velocity.z).move_toward(Vector3.ZERO, tuning.decel * delta)
		velocity.x = hz.x
		velocity.z = hz.z
		move_and_slide()
		_update_pose(delta, velocity)
		if reload_timer <= 0.0:
			_finish_reload()
		return

	var desired := Vector3.ZERO
	var running := false
	var shuffle := false
	if _nav_active and not nav_agent.is_navigation_finished():
		var next_pt := nav_agent.get_next_path_position()
		var dir := next_pt - global_position
		dir.y = 0.0
		if dir.length() > 0.05:
			var spd := move_speed * (sprint_multiplier if current_ai_state in SPRINT_STATES else 1.0)
			spd *= lerpf(1.0, 0.72, suppression)
			if carrying_flag:
				spd *= FlagObjective.CARRIER_SPEED_MULT
			if is_crawling():
				spd *= 0.85
			if _foam > 0.0:
				spd *= lerpf(1.0, FoamStorm.FOAM_SLOW, _foam)
			var to_goal := nav_agent.target_position - global_position
			to_goal.y = 0.0
			var gd := to_goal.length()
			if _slide_t <= 0.0 and current_cover and current_ai_state in SPRINT_STATES and gd < 3.2 and gd > 1.3 					and _foam < 0.3 and not carrying_flag and not is_crawling():
				_start_slide(spd)
			if _slide_t > 0.0:
				# Slide momentum: boosted entry, friction bleeds it to a floor.
				_slide_speed = maxf(_slide_floor, _slide_speed - tuning.slide_friction * delta)
				spd = _slide_speed
			desired = dir.normalized() * spd
			running = true
	else:
		if _nav_active:
			_on_arrived()
		if _has_hold:
			var target := _hold_point
			if peek_timer > 0.0 and current_cover and peek_side in ["left", "right"]:
				target += current_cover.get_peek_offset(peek_side)
			var d := target - global_position
			d.y = 0.0
			shuffle = true
			if d.length() > 0.08:
				desired = d.normalized() * minf(move_speed * 0.8, d.length() * 6.0)

	# Acceleration-based footwork: breakouts build to speed, stops brake.
	var horiz := Vector3(velocity.x, 0.0, velocity.z)
	if _slide_t > 0.0:
		horiz = desired
	else:
		var rate := tuning.peek_accel if shuffle else (tuning.accel if desired.length() > horiz.length() + 0.05 else tuning.decel)
		horiz = horiz.move_toward(desired, rate * delta)
	velocity.x = horiz.x
	velocity.z = horiz.z
	var before := global_position
	move_and_slide()
	distance_travelled += Vector2(global_position.x - before.x, global_position.z - before.z).length()

	# Stance: crouch tucked behind cover or holding in the open, stand to run or peek.
	if peek_timer > 0.0:
		peek_timer -= delta
		if peek_timer <= 0.0 and current_cover and not running:
			burst_remaining = 0
			tuck_cooldown = lerpf(1.9, 0.9, profile.snap_speed) * (1.0 + suppression * 1.5) * randf_range(0.8, 1.3)
	elif tuck_cooldown > 0.0:
		tuck_cooldown -= delta
	var peeking := peek_timer > 0.0
	_slide_t = maxf(0.0, _slide_t - delta)
	if _slide_t > 0.0:
		_set_stance(CROUCH_H)
	elif running and is_crawling():
		_set_stance(CRAWL_H)
	elif running:
		_set_crouched(false)
	elif peeking:
		var low := current_cover != null and current_cover.cover_height == CoverNode.CoverHeight.LOW_CROUCH and peek_side == "over"
		_set_stance(PEEK_LOW_H if low else STAND_H)
	else:
		_set_crouched(true)

	_process_burst(delta, running)
	_update_facing(delta, desired)
	_update_hurtbox()
	_update_pose(delta, velocity)

func _process_eliminated(delta: float) -> void:
	# Hit: stagger a beat, then walk off to the dead box, marker overhead.
	var to_box := dead_box_pos - global_position
	to_box.y = 0.0
	var v := Vector3.ZERO
	if to_box.length() > 0.4 and match_clock - _elim_clock > tuning.elim_stagger:
		v = to_box.normalized() * tuning.walkoff_speed
		global_position += v * delta
		_update_facing(delta, v)
	_update_pose(delta, v)

func _update_facing(delta: float, move_dir: Vector3) -> void:
	var want := _facing
	if burst_remaining > 0 or peek_timer > 0.0:
		var to := burst_point - global_position
		to.y = 0.0
		if to.length() > 0.1:
			want = to.normalized()
	elif not visible_enemies.is_empty() and is_instance_valid(visible_enemies[0]):
		var to2 := visible_enemies[0].global_position - global_position
		to2.y = 0.0
		if to2.length() > 0.1:
			want = to2.normalized()
	elif move_dir.length() > 0.2:
		want = Vector3(move_dir.x, 0, move_dir.z).normalized()
	elif current_cover:
		want = current_cover.forward()
	want.y = 0.0
	want = want.normalized() if want.length_squared() > 0.0001 else _facing
	_facing.y = 0.0
	_facing = _facing.normalized() if _facing.length_squared() > 0.0001 else want
	# slerp's rotation axis loses precision for almost-equal or opposite
	# vectors (Godot then complains it isn't normalized), so snap those.
	var fd := _facing.dot(want)
	var tr := tuning.turn_rate * (tuning.sprint_turn_mult if is_moving() and current_ai_state in SPRINT_STATES and burst_remaining <= 0 else 1.0)
	_facing = _facing.slerp(want, 1.0 - exp(-tr * delta)).normalized() if fd > -0.99 and fd < 0.9995 else want
	if _facing.length_squared() > 0.01:
		rotation.y = atan2(-_facing.x, -_facing.z)

func _set_crouched(value: bool) -> void:
	_set_stance(CROUCH_H if value else STAND_H)

## Sets body height: crouched (1.05), kneel-peek over low cover (1.5) or standing.
## The hitbox shrinks with it, so cover genuinely protects.
func _set_stance(h: float) -> void:
	if is_equal_approx(_stance_h, h):
		return
	_stance_h = h
	crouched = h < STAND_H - 0.1
	_capsule.height = h
	_shape.position.y = h * 0.5
	muzzle_marker.position.y = h - 0.28 if h < STAND_H - 0.1 else h - 0.43

func stance_height() -> float:
	return _stance_h

## Sideways lean when peeking around tall cover: head and marker clear the
## edge while the torso stays mostly behind it.
func _lean_offset() -> Vector3:
	if peek_timer <= 0.0 or current_cover == null or not (peek_side in ["left", "right"]):
		return Vector3.ZERO
	var dir := current_cover.get_peek_offset(peek_side)
	return dir.normalized() * 0.28 if dir.length_squared() > 0.0 else Vector3.ZERO

## Moves the lean hurtbox out with the head and shoulder while leaning.
func _update_hurtbox() -> void:
	var off := _lean_offset()
	var on := off != Vector3.ZERO and not is_eliminated
	if _hurt_shape.disabled == on:
		_hurt_shape.set_deferred("disabled", not on)
	if on:
		_hurtbox.global_position = global_position + off + Vector3.UP * (stance_height() - LEAN_HURT_H * 0.5)
	elif _hurtbox.position != Vector3.ZERO:
		_hurtbox.position = Vector3.ZERO

## Where shooters aim at this player: centre mass, or the exposed head and
## shoulder while they lean out from cover.
func target_point() -> Vector3:
	var off := _lean_offset()
	if off != Vector3.ZERO:
		return global_position + off + Vector3.UP * (stance_height() - 0.3)
	return global_position + Vector3.UP * stance_height() * 0.72

## Physics bodies that count as this player for hits (body + lean hurtbox).
func hit_rids() -> Array[RID]:
	return [get_rid(), _hurtbox.get_rid()]

func eye_position() -> Vector3:
	return global_position + _lean_offset() + Vector3.UP * (stance_height() - 0.12)

func muzzle_position() -> Vector3:
	return muzzle_marker.global_position + _lean_offset()

## Feeds the pose controller what this player is doing and applies the pose.
func _update_pose(delta: float, vel: Vector3, snap: bool = false, replay_elim: int = -1, replay_crouch: bool = false) -> void:
	if rig == null:
		return
	var inp := _pose_in
	var inv := global_transform.basis.orthonormalized().inverse()
	inp.velocity = inv * Vector3(vel.x, 0.0, vel.z)
	inp.run_speed = move_speed * sprint_multiplier
	inp.root_yaw = rotation.y
	inp.eliminated = is_eliminated
	inp.elim_time = match_clock - _elim_clock
	inp.slide = _slide_t / maxf(tuning.slide_time, 0.01)
	inp.dive = _diving
	inp.reload = clampf(1.0 - reload_timer / maxf(_reload_total, 0.01), 0.0, 1.0) if is_reloading else -1.0
	if _slide_t > 0.0 or is_reloading or is_equal_approx(_stance_h, CROUCH_H):
		inp.stance = PoseController.Stance.CROUCH
	elif is_equal_approx(_stance_h, CRAWL_H):
		inp.stance = PoseController.Stance.CRAWL
	elif is_equal_approx(_stance_h, PEEK_LOW_H):
		inp.stance = PoseController.Stance.KNEEL_PEEK
	else:
		inp.stance = PoseController.Stance.STAND
	var lean := _lean_offset()
	inp.lean = clampf((inv * lean).x / 0.28, -1.0, 1.0) if lean != Vector3.ZERO else 0.0
	var aiming := burst_remaining > 0 or peek_timer > 0.0
	var tgt := burst_point
	if not aiming and not is_eliminated and not visible_enemies.is_empty() and is_instance_valid(visible_enemies[0]) \
			and not (is_moving() and current_ai_state in SPRINT_STATES):
		aiming = true
		tgt = visible_enemies[0].target_point()
	inp.aiming = aiming and not is_reloading
	inp.aim_dir = inv * (tgt - eye_position()) if aiming else Vector3.FORWARD
	if replay_elim >= 0: # replay scrubbing: pose from the snapshot, not live state
		inp.eliminated = replay_elim == 1
		inp.elim_time = 99.0
		inp.stance = PoseController.Stance.CROUCH if replay_crouch else PoseController.Stance.STAND
		inp.aiming = false
	rig.apply(pose_ctl.update(delta, inp, snap))

## Current blended pose name (IDLE, SPRINT, STRAFE, BACKPEDAL, SLIDE, DIVE,
## LEAN_AIM, KNEEL_AIM, RELOAD, HIT, WALK_OFF...).
func pose_state() -> String:
	return pose_ctl.state if pose_ctl else ""

# --------------------------------------------------------------- movement

func set_ai_state(new_state: String) -> void:
	if current_ai_state != new_state:
		current_ai_state = new_state
		_move_state_time = 0.0
		state_changed.emit(self, new_state)
		EventBus.agent_state_changed.emit(self, new_state)

func move_to_cover(node: CoverNode, state_label: String = "ADVANCE") -> bool:
	if node == null:
		return false
	if current_cover and current_cover != node:
		current_cover.release(self)
		current_cover = null
	if not node.claim(self):
		return false
	current_cover = node
	move_to_point(node.get_tuck_position(), state_label)
	return true

func _start_slide(run_speed: float) -> void:
	_slide_t = tuning.slide_time
	_slide_speed = run_speed * tuning.slide_boost
	_slide_floor = run_speed * tuning.slide_min_mult
	# Under fire (or a Snake's habit) the entry is a head-first dive instead.
	var snake := profile != null and profile.archetype == PlayerProfile.Archetype.SNAKE
	_diving = (suppression >= tuning.dive_min_suppression or snake) and randf() < tuning.dive_chance
	slides += 1
	Sfx.play_at("slide", global_position, -4.0, 0.1)
	# The slide is loud: anyone close enough hears where we went in.
	if director:
		var bbs: Array = director.get("blackboards")
		for e: SquadAgent in director.call("enemies_of", team_id):
			if not e.is_eliminated and e.global_position.distance_to(global_position) < 20.0 and bbs.size() > e.team_id:
				(bbs[e.team_id] as SquadBlackboard).report_contact(self, global_position, match_clock, e)
				break

func move_to_point(pos: Vector3, state_label: String) -> void:
	nav_agent.target_position = pos
	_nav_active = true
	_has_hold = false
	peek_timer = 0.0
	set_ai_state(state_label)

func is_moving() -> bool:
	return _nav_active and not nav_agent.is_navigation_finished()

func time_in_state() -> float:
	return _move_state_time

func _on_arrived() -> void:
	_nav_active = false
	_has_hold = true
	_hold_point = current_cover.get_tuck_position() if current_cover else global_position
	if break_active:
		break_active = false
	if current_ai_state in SPRINT_STATES:
		set_ai_state("HOLD_SNAP")

func stop_and_hold() -> void:
	_nav_active = false
	_has_hold = true
	_hold_point = global_position

# -------------------------------------------------------------- shooting

## Peek (if in cover) and fire a burst at an agent or a point.
func engage(target: SquadAgent, point: Vector3, rounds: int, jitter: float = 0.0) -> void:
	if is_reloading or is_eliminated:
		return
	var tucked := current_cover != null and not is_moving() and current_ai_state != "RUSH"
	if tucked and peek_timer <= 0.0:
		# Snap-shooting rhythm: stay down between peeks, longer when rattled.
		if tuck_cooldown > 0.0:
			return
		if suppression > 0.45 and randf() < suppression * 0.85:
			tuck_cooldown = 0.6
			return
	aim_agent = target
	burst_point = point
	burst_jitter = jitter
	if burst_remaining <= 0:
		burst_delay = lerpf(0.45, 0.1, profile.snap_speed if profile else 0.6) + float(Loadout.get_entry("tip", marker.tip)["snap"])
	burst_remaining = maxi(burst_remaining, rounds)
	peek_side = current_cover.pick_peek_side(point) if current_cover else "over"
	peek_timer = maxf(peek_timer, burst_delay + float(rounds) / maxf(1.0, marker.fire_rate_bps) + 0.12)

## A quick look over/around cover to gather intel.
func peek_look(toward: Vector3) -> void:
	if current_cover == null or tuck_cooldown > 0.0 or peek_timer > 0.0 or is_reloading:
		return
	peek_side = current_cover.pick_peek_side(toward)
	burst_point = toward
	peek_timer = 0.55

func cancel_burst() -> void:
	burst_remaining = 0

func _process_burst(delta: float, running: bool) -> void:
	if burst_remaining <= 0:
		return
	if burst_delay > 0.0:
		burst_delay -= delta
		return
	if aim_agent and is_instance_valid(aim_agent):
		if aim_agent.is_eliminated:
			burst_remaining = 0
			aim_agent = null
			return
		if visible_enemies.has(aim_agent):
			burst_point = aim_agent.target_point()
	if fire_cooldown > 0.0:
		return
	var p := burst_point
	if burst_jitter > 0.0:
		p += Vector3(randf_range(-burst_jitter, burst_jitter), randf_range(-0.3, 0.5), randf_range(-burst_jitter, burst_jitter))
	if try_fire_at(p, running):
		burst_remaining -= 1

func try_fire_at(target_world_pos: Vector3, on_the_run: bool = false) -> bool:
	if is_eliminated or is_reloading or fire_cooldown > 0.0:
		return false
	if hopper_ammo <= 0:
		if pods_remaining > 0:
			start_reload()
		return false
	var pool: ProjectilePool = null
	if director:
		pool = director.get("projectile_pool") as ProjectilePool
	if pool == null:
		return false

	hopper_ammo -= 1
	last_fire_clock = match_clock
	if not bool(Loadout.get_entry("tip", marker.tip)["shroud"]):
		_flicker_until = match_clock + 0.9 # an unshrouded shot flickers Chroma-Camo
	var rate := marker.fire_rate_bps
	if marker.fire_mode == "RAMP" and burst_remaining < 3:
		rate = minf(rate, 8.0) # ramping only kicks in on sustained strings
	fire_cooldown = 1.0 / maxf(1.0, rate) * randf_range(0.92, 1.08)

	var origin := muzzle_position()
	var aim_dir := SquadAgent.solve_aim(origin, target_world_pos, marker.muzzle_velocity_mps)
	if aim_dir == Vector3.ZERO:
		hopper_ammo += 1 # out of range: don't waste the ball
		burst_remaining = 0
		return false

	var spread := marker.spread_radians * (1.0 + (1.0 - accuracy) * 1.8 + suppression * 1.4)
	if on_the_run:
		spread *= 1.9
	if profile and profile.has_perk("Dead-Eye Snap"):
		spread *= 0.8
	spread *= _matchup_spread()
	var right_axis := aim_dir.cross(Vector3.UP)
	if right_axis.length_squared() < 0.001:
		right_axis = Vector3.RIGHT
	right_axis = right_axis.normalized()
	aim_dir = aim_dir.rotated(Vector3.UP, randf_range(-spread, spread))
	aim_dir = aim_dir.rotated(right_axis, randf_range(-spread * 0.6, spread * 0.6))

	var ball_col := Color("#D8F4FF") if marker.ammo == "SOLVENT" else team_color
	if pose_ctl:
		pose_ctl.kick()
	pool.fire(origin, aim_dir, marker.muzzle_velocity_mps * randf_range(0.97, 1.02), team_id, ball_col, self, marker.paint_brittleness)
	Sfx.play_at("pop", origin, -14.0 if bool(Loadout.get_entry("tip", marker.tip)["shroud"]) else -6.0, 0.1)
	if hopper_ammo <= 0 and pods_remaining > 0:
		start_reload()
	return true

const MAX_ENGAGE_RANGE := 48.0

## Archetype edges that make lineups counter each other (see CounterCoach):
## Anchors lock lanes on sprinters, Snakes punish static or out-angled
## players, Rookies have quick hands against movers.
func _matchup_spread() -> float:
	if profile == null or aim_agent == null or not is_instance_valid(aim_agent):
		return 1.0
	var t := aim_agent
	var m := 1.0
	# The counter cycle itself: tighter on your prey, looser on your predator.
	if t.profile:
		if int(CounterCoach.COUNTER_OF[t.profile.archetype]) == profile.archetype:
			m *= 0.75
		elif int(CounterCoach.COUNTER_OF[profile.archetype]) == t.profile.archetype:
			m *= 1.3
	# Target-side evasion: Runners at full sprint and Snakes crawling a flank are
	# hard to track, except for their own counters (Anchors and Supports).
	if t.profile and t.is_moving():
		if t.profile.archetype == PlayerProfile.Archetype.FRONT_RUNNER and t.current_ai_state in SPRINT_STATES and profile.archetype != PlayerProfile.Archetype.ANCHOR:
			m *= 1.6
		elif t.is_crawling() and profile.archetype != PlayerProfile.Archetype.SUPPORT:
			m *= 1.35
	match profile.archetype:
		PlayerProfile.Archetype.ANCHOR:
			if not is_moving() and t.is_moving() and t.current_ai_state in SPRINT_STATES and not t.is_crawling():
				return m * 0.68
			if not t.is_moving():
				return m * 1.15 # watching lanes, not snapping bunkers
		PlayerProfile.Archetype.SUPPORT:
			# Volume over precision, except on a crawling Snake caught in the paint.
			return m * (0.8 if t.is_crawling() else 1.2)
		PlayerProfile.Archetype.SNAKE:
			if t.current_cover and not t.is_moving() and t.current_cover.protection_against(global_position) < 0.5:
				return m * 0.75
			if not t.is_moving() and t.time_in_state() > 4.0:
				return m * 0.82
		PlayerProfile.Archetype.ROOKIE:
			if t.is_moving():
				return m * 0.88
	return m

## Snakes crawl their flanks: low, a bit slower, and hard to spot.
func is_crawling() -> bool:
	return profile != null and profile.archetype == PlayerProfile.Archetype.SNAKE and is_moving() and current_ai_state in ["FLANK", "ADVANCE"]

## Elevation needed to land a ball on `target` under gravity + quadratic drag.
## Returns Vector3.ZERO when the target is out of reach.
static func solve_aim(origin: Vector3, target: Vector3, speed: float) -> Vector3:
	var flat := Vector2(target.x - origin.x, target.z - origin.z)
	var horiz := flat.length()
	if horiz > MAX_ENGAGE_RANGE:
		return Vector3.ZERO
	if horiz < 0.5:
		return (target - origin).normalized()
	var aim_point := target
	var step := 1.0 / 90.0
	for iter in 3:
		var dir := (aim_point - origin).normalized()
		var p := origin
		var v := dir * speed
		var reached := false
		var t := 0.0
		while t < 2.5:
			v.y -= 9.8 * step
			v -= v * v.length() * Paintball.DRAG_K * step
			var np := p + v * step
			var d0 := Vector2(p.x - origin.x, p.z - origin.z).length()
			var d1 := Vector2(np.x - origin.x, np.z - origin.z).length()
			if d1 >= horiz:
				var f := (horiz - d0) / maxf(0.0001, d1 - d0)
				var y_at := lerpf(p.y, np.y, f)
				aim_point.y += target.y - y_at
				reached = true
				break
			p = np
			t += step
		if not reached:
			return Vector3.ZERO
	return (aim_point - origin).normalized()

func throw_smoke_at(pos: Vector3) -> bool:
	if smoke_left <= 0 or is_eliminated:
		return false
	smoke_left -= 1
	SmokeGrenade.throw(get_parent(), global_position + Vector3.UP * 1.5, pos)
	bark("Smoke out!")
	EventBus.smoke_deployed.emit(self, pos)
	return true

func start_reload() -> void:
	if is_reloading or pods_remaining <= 0 or is_eliminated:
		return
	is_reloading = true
	burst_remaining = 0
	peek_timer = 0.0
	var dur := marker.reload_duration_sec
	if profile and profile.has_perk("Quick Pod Swap"):
		dur *= 0.7
	reload_timer = dur
	_reload_total = dur
	set_ai_state("RELOADING")
	Sfx.play_at("reload", global_position, -4.0)
	EventBus.agent_reloading.emit(self)
	if randf() < 0.5:
		bark("Reloading!")

func _finish_reload() -> void:
	is_reloading = false
	pods_remaining -= 1
	hopper_ammo = mini(marker.hopper_capacity, hopper_ammo + marker.pod_capacity)
	set_ai_state("HOLD_SNAP")

# ------------------------------------------------------------ chroma-camo

func paint_map() -> PaintMap:
	return director.get("paint_map") as PaintMap if director else null

## Suit armour: multiplier on the chance a ball breaks on this player.
func break_mult() -> float:
	return float(Loadout.get_entry("suit", suit)["break"])

## Kit finish: how far away this player can be picked out (1 = normal).
func spot_mult() -> float:
	return float(Loadout.get_entry("finish", finish)["spot"])

## Camo the suit can give right now, before checking the backdrop: full when
## still, reduced while moving, nearly gone for a moment after an unshrouded shot.
func _camo_base() -> float:
	var s := Loadout.get_entry("suit", suit)
	var mx := float(s["camo"])
	if mx <= 0.0 or is_eliminated or carrying_flag:
		return 0.0
	mx = clampf(mx + float(Loadout.get_entry("finish", finish)["camo"]), 0.0, 0.98)
	var still := 1.0
	if is_crawling():
		still = float(s["crawl_camo"])
	elif is_moving():
		still = float(s["sprint_camo"]) if current_ai_state in SPRINT_STATES else float(s["move_camo"])
	if match_clock < _flicker_until:
		still *= 0.15
	return mx * still * (1.0 - _foam)

## How hidden this player is from one particular viewer: depends on the paint
## that viewer sees behind them, so flanking changes the answer.
func camo_against(viewer: SquadAgent, pm: PaintMap) -> float:
	var base := _camo_base()
	if base <= 0.0 or pm == null:
		return 0.0
	var vis := Loadout.get_entry("visor", viewer.visor)
	if bool(vis["motion"]) and (is_moving() or match_clock - last_fire_clock < 1.5):
		return 0.0
	var bd := maxf(pm.backdrop(viewer.global_position, global_position, team_id), _zone_bd)
	return clampf(base * bd * float(vis["camo_mult"]), 0.0, 0.98)

## Camo as seen from the enemy's side of the field; drives the shimmer, the
## hum when it engages and the crackle when enemy paint breaks it.
func _update_camo(delta: float) -> void:
	_camo_timer -= delta
	if _camo_timer <= 0.0:
		_camo_timer = 0.1
		var pm := paint_map()
		var base := _camo_base()
		var backdrop := 0.0
		if pm and float(Loadout.get_entry("suit", suit)["camo"]) > 0.0:
			backdrop = pm.backdrop(global_position + Vector3(forward_sign * 20.0, 0, 0), global_position, team_id)
			_zone_bd = director.call("zone_backdrop", global_position, team_id) if director and director.has_method("zone_backdrop") else 0.0
			backdrop = maxf(backdrop, _zone_bd)
		camo_level = base * backdrop
		if _camo_on:
			_backdrop_peak = maxf(_backdrop_peak, backdrop)
		if not _camo_on and camo_level >= 0.4:
			_camo_on = true
			_backdrop_peak = backdrop
			Sfx.play_at("camo_hum", global_position + Vector3.UP, -8.0, 0.05)
			EventBus.camo_changed.emit(self, true, "")
		elif _camo_on and camo_level < 0.22:
			_camo_on = false
			# Their paint (or solvent) eating our backdrop beats any other explanation.
			var reason := "paint" if _backdrop_peak - backdrop > 0.22 else ("flicker" if match_clock < _flicker_until else ("moving" if is_moving() else "paint"))
			if is_eliminated:
				reason = ""
			elif reason == "paint":
				Sfx.play_at("camo_crack", global_position + Vector3.UP, -2.0, 0.05)
				bark("My paint's blown!")
			else:
				Sfx.play_at("camo_flicker", global_position + Vector3.UP, -10.0, 0.1)
			EventBus.camo_changed.emit(self, false, reason)
	_camo_display = lerpf(_camo_display, camo_level, 1.0 - exp(-8.0 * delta))
	_apply_camo_visual()

func _apply_camo_visual() -> void:
	var v := _camo_display
	for km in _kit_meshes:
		km.set_instance_shader_parameter("camo", v)
	for m in _gear_mats:
		m.albedo_color.a = 1.0 - v * 0.85
	if not is_eliminated:
		var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() * 0.008)
		_ring_mat.albedo_color = (team_color.lightened(0.45) if _selected else team_color).lerp(Color("#9FF6FF"), v * pulse * 0.8)
		_label.modulate.a = 1.0 - v * 0.55

func camo_active() -> bool:
	return _camo_on

# ------------------------------------------------------------- perception

func scan(enemies: Array[SquadAgent]) -> void:
	visible_enemies.clear()
	var space := get_world_3d().direct_space_state
	var eye := eye_position()
	var vis := Loadout.get_entry("visor", visor)
	var fov_cos := cos(deg_to_rad(95.0 + profile.field_awareness * 45.0 + float(vis["fov"])))
	var max_range := 62.0 * float(vis["range"])
	var pm := paint_map()
	for e in enemies:
		if e.is_eliminated:
			continue
		var to := e.global_position - global_position
		to.y = 0.0
		var dist := to.length()
		if dist > max_range:
			continue
		if dist > 7.0 and _facing.dot(to / maxf(dist, 0.01)) < fov_cos:
			continue
		var h := e.stance_height()
		var points := [e.global_position + Vector3.UP * (h - 0.15), e.global_position + Vector3.UP * h * 0.6]
		var seen := false
		for pt: Vector3 in points:
			var q := PhysicsRayQueryParameters3D.create(eye, pt, LOS_MASK)
			if space.intersect_ray(q).is_empty():
				seen = true
				break
		if seen and dist > 4.0:
			# Chroma-Camo: a suited player against their own paint is only
			# spotted inside a shrinking range. Nose to nose, nobody hides.
			var camo := e.camo_against(self, pm)
			var spot_range := lerpf(max_range, 4.0, camo) * e.spot_mult()
			if dist > spot_range:
				seen = false
				if _seen_last.has(e) and blackboard:
					blackboard.report_vanish(e, e.global_position, match_clock, self)
		if seen:
			visible_enemies.append(e)
			if blackboard and blackboard.report_contact(e, e.global_position, match_clock, self):
				_callout_new_contact(e)

	_seen_last = visible_enemies.duplicate()

func _callout_new_contact(e: SquadAgent) -> void:
	if _bark_time > -1.5 or randf() > 0.7:
		return
	var depth: float = director.get("arena_depth") if director else 40.0
	var lateral := e.global_position.z * forward_sign
	var zone := "Center"
	if lateral > depth * 0.22:
		zone = "Right tape"
	elif lateral < -depth * 0.22:
		zone = "Left tape"
	var n := 1
	if blackboard:
		n = blackboard.count_contacts_near(e.global_position, 4.0, match_clock)
	var counts := ["One", "Two", "Three", "Four", "Five"]
	var verb := "pushing" if e.is_moving() else "holding"
	bark("%s! %s %s!" % [zone, counts[clampi(n - 1, 0, 4)], verb])

func bark(text: String) -> void:
	# Don't repeat the same call while it's still fresh.
	if text == _bark_label.text and _bark_time > -3.0:
		return
	_bark_label.text = text
	_bark_label.visible = true
	_bark_time = 1.8
	Sfx.play_at("bark", global_position + Vector3.UP * 1.8, -10.0, 0.2)
	EventBus.callout.emit(self, text)

# ----------------------------------------------------------- hit reactions

func _suppression_mult() -> float:
	var m := 1.25 - composure
	if profile:
		if profile.archetype == PlayerProfile.Archetype.ROOKIE:
			m *= 1.4
		if profile.has_perk("Iron Nerves"):
			m *= 0.7
	return m

func apply_near_miss(shooter: SquadAgent, from: Vector3) -> void:
	var m := 0.6 if crouched else 1.0
	if shooter and is_instance_valid(shooter) and shooter.profile and shooter.profile.archetype == PlayerProfile.Archetype.SUPPORT:
		m *= 1.7 # Paint Wall
	if profile and profile.archetype == PlayerProfile.Archetype.FRONT_RUNNER and is_moving() and current_ai_state in SPRINT_STATES:
		m *= 0.35 # Momentum
	suppression = clampf(suppression + 0.07 * _suppression_mult() * m, 0.0, 1.0)
	var reveal := 0.1 if shooter and is_instance_valid(shooter) and shooter.marker and bool(Loadout.get_entry("tip", shooter.marker.tip)["shroud"]) else 0.35
	if shooter and is_instance_valid(shooter) and blackboard and randf() < reveal:
		blackboard.report_contact(shooter, shooter.global_position + Vector3(randf_range(-2, 2), 0, randf_range(-2, 2)), match_clock, self)
	if pose_ctl:
		pose_ctl.flinch(to_local(from), 0.35 * m)

func apply_bounce_react(_hit_pos: Vector3, shooter: SquadAgent = null) -> void:
	if pose_ctl:
		pose_ctl.flinch(to_local(shooter.global_position if shooter and is_instance_valid(shooter) else _hit_pos), 0.8)
	suppression = clampf(suppression + 0.12 * _suppression_mult(), 0.0, 1.0)
	if shooter and is_instance_valid(shooter) and blackboard:
		blackboard.report_contact(shooter, shooter.global_position, match_clock, self)
	bark("Bounce!")

func apply_hit_eliminated(killer: Node, hit_pos: Vector3, via_surrender: bool = false) -> void:
	if is_eliminated:
		return
	set_meta("last_state", current_ai_state + ("/moving" if is_moving() else ""))
	set_meta("had_cover", current_cover != null and not is_moving())
	set_meta("was_crouched", crouched)
	set_meta("peek", peek_timer)
	if current_cover and killer is Node3D:
		set_meta("prot", current_cover.protection_against((killer as Node3D).global_position))
		set_meta("node_d", global_position.distance_to(current_cover.global_position))
		set_meta("hit_y", hit_pos.y - global_position.y)
		set_meta("kind", current_cover.bunker.name if current_cover.bunker else "?")
	is_eliminated = true
	eliminated_by_surrender = via_surrender
	camo_level = 0.0
	_camo_display = 0.0
	_camo_on = false
	_apply_camo_visual()
	is_reloading = false
	burst_remaining = 0
	peek_timer = 0.0
	_nav_active = false
	if current_cover:
		current_cover.release(self)
		current_cover = null
	collision_layer = 0
	collision_mask = 0
	_hurt_shape.set_deferred("disabled", true)
	_set_crouched(false)
	_slide_t = 0.0
	_elim_clock = match_clock
	if pose_ctl:
		pose_ctl.flinch(to_local((killer as Node3D).global_position if killer is Node3D else hit_pos), 2.2)
	if killer is SquadAgent:
		(killer as SquadAgent).elims += 1
	set_ai_state("ELIMINATED")
	_set_out_label(true)
	_ring_mat.albedo_color = Color(0.35, 0.35, 0.38)
	# The rig staggers, then raises the marker overhead (the universal "I'm
	# out" signal on a paintball field) and walks off.
	bark("Surrendered!" if via_surrender else "Hit! I'm out!")
	if blackboard:
		blackboard.note_teammate_down(match_clock)
	eliminated.emit(self, killer, hit_pos)
	EventBus.agent_eliminated.emit(self, killer, hit_pos, via_surrender)

## Re-entry (Paint Capture / Paintstorm): back on the field at our start gate,
## with a fresh hopper and pods, after the dead-box wait.
func reenter(pos: Vector3) -> void:
	if not is_eliminated:
		return
	is_eliminated = false
	collision_layer = GameState.LAYER_AGENTS
	collision_mask = MOVE_MASK
	global_position = pos
	velocity = Vector3.ZERO
	hopper_ammo = marker.hopper_capacity
	pods_remaining = marker.starting_pods
	suppression = 0.0
	burst_remaining = 0
	is_reloading = false
	_nav_active = false
	_has_hold = false
	_set_out_label(false)
	_ring_mat.albedo_color = team_color.lightened(0.45) if _selected else team_color
	set_ai_state("HOLD_SNAP")
	if ai:
		ai.zone_i = -1
		ai.current_action = ""
	bark("Back in!")

## Out players keep their name, just greyed and dimmed (no "OUT" tag).
func _set_out_label(out: bool) -> void:
	_label.text = agent_name
	_label.modulate = Color(0.55, 0.55, 0.6, 0.7) if out else Color.WHITE
	_label.outline_modulate = Color(0.12, 0.12, 0.14, 0.7) if out else team_color.darkened(0.55)

# --------------------------------------------------------------- selection

func set_selected(value: bool) -> void:
	_selected = value
	_ring.scale = Vector3(1.35, 0.2, 1.35) if value else Vector3(1.0, 0.15, 1.0)
	_ring_mat.albedo_color = (team_color.lightened(0.45) if value else team_color) if not is_eliminated else Color(0.35, 0.35, 0.38)

## Plain-language status for the HUD and AI inspector.
func status_icon() -> String:
	if is_eliminated:
		return "X"
	if is_reloading:
		return "R"
	if suppression > 0.55:
		return "S"
	return ""

## Snapshot used by the replay recorder.
func snapshot() -> Dictionary:
	return {
		"pos": global_position, "rot_y": rotation.y, "state": current_ai_state,
		"ammo": hopper_ammo, "elim": is_eliminated, "crouch": crouched, "camo": camo_level,
	}

## Applies a replay snapshot (used only while scrubbing after the round).
func apply_snapshot(s: Dictionary) -> void:
	global_position = s["pos"]
	rotation.y = float(s["rot_y"])
	current_ai_state = str(s["state"])
	hopper_ammo = int(s["ammo"])
	var was_elim := bool(s["elim"])
	_set_out_label(was_elim)
	_camo_display = float(s.get("camo", 0.0))
	_apply_camo_visual()
	_update_pose(0.0, Vector3.ZERO, true, 1 if was_elim else 0, bool(s["crouch"]))
