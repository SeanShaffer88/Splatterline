extends Node3D
class_name FlagObjective
## Center Flag Push: a neutral flag at midfield and a hanging station at each
## start gate. Grab the flag, carry it to the enemy's station and hang it to
## win the point. A tagged carrier drops it where they fall; a dropped flag
## that nobody touches for RESET_TIME goes back to center.

enum State { HOME, CARRIED, DROPPED }

const PICKUP_RADIUS := 1.3
const HANG_RADIUS := 2.2
const RESET_TIME := 20.0
const CARRIER_SPEED_MULT := 0.9

var director: MatchDirector
var state: int = State.HOME
var carrier: SquadAgent = null
var home_pos: Vector3 = Vector3.ZERO
var flag_pos: Vector3 = Vector3.ZERO
## stations[t] is where team t hangs the flag (the other team's start gate).
var stations: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var dropped_at: float = 0.0

var _flag: Node3D
var _cloth_mat: StandardMaterial3D
var _ring: MeshInstance3D
var _wave_t: float = 0.0

const NEUTRAL := Color("#F2F2F2")

func setup(p_director: MatchDirector) -> void:
	director = p_director
	var a := director.arena
	home_pos = _clear_spot(Vector3.ZERO, a)
	for t in 2:
		var gates: Array = a.spawn_points[1 - t]
		var c := Vector3.ZERO
		for g: Vector3 in gates:
			c += g
		c /= maxf(1.0, float(gates.size()))
		c.y = 0.0
		stations[t] = _clear_spot(c, a)
	_build_visuals()
	reset()

func reset() -> void:
	state = State.HOME
	carrier = null
	flag_pos = home_pos
	_place_flag()

## Nudges a point off any bunker footprint so the flag is reachable.
func _clear_spot(p: Vector3, a: ArenaBuilder) -> Vector3:
	for step in 21:
		var off := float((step + 1) / 2) * (1.0 if step % 2 == 1 else -1.0)
		var q := p + Vector3(0, 0, off)
		var blocked := false
		for b: Dictionary in a.bunker_list:
			var half: Vector2 = b["half"]
			var c: Vector3 = b["pos"]
			var local := Vector2(q.x - c.x, q.z - c.z).rotated(deg_to_rad(float(b["rot"])))
			if absf(local.x) < half.x + 0.9 and absf(local.y) < half.y + 0.9:
				blocked = true
				break
		if not blocked:
			return q
	return p

func _build_visuals() -> void:
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color("#C9CCD2")
	pole_mat.metallic = 0.6
	pole_mat.roughness = 0.35
	_flag = Node3D.new()
	_flag.name = "Flag"
	add_child(_flag)
	var pole := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	pm.top_radius = 0.035
	pm.bottom_radius = 0.045
	pm.height = 2.3
	pole.mesh = pm
	pole.material_override = pole_mat
	pole.position.y = 1.15
	_flag.add_child(pole)
	var cloth := MeshInstance3D.new()
	var cm := BoxMesh.new()
	cm.size = Vector3(0.95, 0.6, 0.03)
	cloth.mesh = cm
	_cloth_mat = StandardMaterial3D.new()
	_cloth_mat.albedo_color = NEUTRAL
	_cloth_mat.emission_enabled = true
	_cloth_mat.emission = NEUTRAL
	_cloth_mat.emission_energy_multiplier = 0.25
	cloth.material_override = _cloth_mat
	cloth.position = Vector3(0.49, 1.98, 0)
	cloth.name = "Cloth"
	_flag.add_child(cloth)
	_ring = MeshInstance3D.new()
	var rm := TorusMesh.new()
	rm.inner_radius = PICKUP_RADIUS - 0.08
	rm.outer_radius = PICKUP_RADIUS
	_ring.mesh = rm
	var ring_mat := StandardMaterial3D.new()
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.albedo_color = Color(1, 1, 1, 0.55)
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ring.material_override = ring_mat
	_ring.position.y = 0.04
	add_child(_ring)

	for t in 2:
		# Station t is built at the other team's gate, painted in the defenders' colour.
		var defend_col := GameState.team_color(director.team_color_idx[1 - t])
		var st := Node3D.new()
		st.name = "Station%d" % t
		add_child(st)
		st.position = stations[t]
		var post := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(0.18, 2.4, 0.18)
		post.mesh = bm
		var post_mat := StandardMaterial3D.new()
		post_mat.albedo_color = defend_col.darkened(0.25)
		post.material_override = post_mat
		post.position.y = 1.2
		st.add_child(post)
		var arm := MeshInstance3D.new()
		var am := BoxMesh.new()
		am.size = Vector3(0.8, 0.1, 0.1)
		arm.mesh = am
		arm.material_override = post_mat
		arm.position = Vector3(0.35, 2.35, 0)
		st.add_child(arm)
		var pad := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = HANG_RADIUS
		cyl.bottom_radius = HANG_RADIUS
		cyl.height = 0.02
		pad.mesh = cyl
		var pad_mat := StandardMaterial3D.new()
		pad_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		pad_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		pad_mat.albedo_color = Color(defend_col, 0.22)
		pad.material_override = pad_mat
		pad.position.y = 0.03
		st.add_child(pad)

func _place_flag() -> void:
	if _flag == null:
		return
	var col := NEUTRAL
	if state == State.CARRIED and is_instance_valid(carrier):
		col = GameState.team_color(director.team_color_idx[carrier.team_id])
	_cloth_mat.albedo_color = col
	_cloth_mat.emission = col
	_ring.visible = state != State.CARRIED
	_flag.position = flag_pos
	_ring.position = Vector3(flag_pos.x, 0.04, flag_pos.z)

func _physics_process(delta: float) -> void:
	_wave_t += delta
	if _flag:
		var cloth := _flag.get_node("Cloth") as Node3D
		cloth.rotation.y = sin(_wave_t * 5.0) * 0.18
	if director == null or not director.is_live():
		return
	match state:
		State.CARRIED:
			if not is_instance_valid(carrier) or carrier.is_eliminated:
				_drop()
				return
			var back := carrier.global_transform.basis.z * 0.25
			flag_pos = carrier.global_position + back + Vector3.UP * 0.55
			_place_flag()
			var st := stations[carrier.team_id]
			if Vector2(carrier.global_position.x - st.x, carrier.global_position.z - st.z).length() < HANG_RADIUS:
				director.on_flag_hung(carrier)
		State.HOME, State.DROPPED:
			if state == State.DROPPED and director.get_clock() - dropped_at > RESET_TIME:
				flag_pos = home_pos
				state = State.HOME
				_place_flag()
				director.on_flag_event("The flag resets to center", -1, home_pos)
				return
			var best: SquadAgent = null
			var best_d := PICKUP_RADIUS
			for a: SquadAgent in director.all_agents():
				if a.is_eliminated:
					continue
				var d := Vector2(a.global_position.x - flag_pos.x, a.global_position.z - flag_pos.z).length()
				if d < best_d:
					best_d = d
					best = a
			if best:
				_pickup(best)

func _pickup(a: SquadAgent) -> void:
	carrier = a
	state = State.CARRIED
	a.carrying_flag = true
	a.bark("Got the flag!")
	_place_flag()
	director.on_flag_event("%s grabs the flag" % a.agent_name, a.team_id, a.global_position)

func _drop() -> void:
	var pos := flag_pos
	if is_instance_valid(carrier):
		carrier.carrying_flag = false
		pos = carrier.global_position
		director.on_flag_event("%s drops the flag" % carrier.agent_name, carrier.team_id, pos)
	carrier = null
	state = State.DROPPED
	dropped_at = director.get_clock()
	flag_pos = Vector3(pos.x, 0.0, pos.z)
	_place_flag()

# ----------------------------------------------------------------- queries

func carrier_team() -> int:
	return carrier.team_id if state == State.CARRIED and is_instance_valid(carrier) else -1

func is_free() -> bool:
	return state != State.CARRIED

func ground_pos() -> Vector3:
	return Vector3(flag_pos.x, 0.0, flag_pos.z)

func status_text() -> String:
	match state:
		State.CARRIED:
			return "⚑ %s has the flag" % carrier.agent_name if is_instance_valid(carrier) else "⚑ Flag carried"
		State.DROPPED:
			return "⚑ Flag down · resets in %ds" % int(ceil(maxf(0.0, RESET_TIME - (director.get_clock() - dropped_at))))
	return "⚑ Flag at center"

## Replay support: position, state and the carrying team's colour.
func snapshot() -> Dictionary:
	return {"p": flag_pos, "s": state, "c": carrier.team_id if is_instance_valid(carrier) else -1}

func apply_snapshot(s: Dictionary) -> void:
	flag_pos = s["p"]
	var col := NEUTRAL
	if int(s["c"]) >= 0 and int(s["s"]) == State.CARRIED:
		col = GameState.team_color(director.team_color_idx[int(s["c"])])
	_cloth_mat.albedo_color = col
	_cloth_mat.emission = col
	_ring.visible = int(s["s"]) != State.CARRIED
	_flag.position = flag_pos
	_ring.position = Vector3(flag_pos.x, 0.04, flag_pos.z)
