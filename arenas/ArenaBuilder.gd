extends Node3D
class_name ArenaBuilder
## Builds a playable arena from its layout in data/arenas.json: ground,
## boundary, bunker props, semantic cover nodes, start gates, dead boxes,
## lighting, and a runtime-baked navigation mesh.
##
## Authored key bunkers come from the JSON; extra filler cover is generated
## point-symmetric (p and -p) from a fixed per-arena seed so both teams get a
## fair, repeatable field.

signal built

var arena_id: String = ""
var data: Dictionary = {}
var style: String = "yard"
var width: float = 64.0
var depth: float = 42.0
var nav_region: NavigationRegion3D
var props_root: Node3D
var cover_root: Node3D
var spawn_points: Array = [[], []] # per team: Array[Vector3]
var role_hints: Array = [[], []]
var dead_boxes: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
var bunker_list: Array[Dictionary] = [] # {pos, size, kind, height, key, id} for the tactics board map

var _mats: Dictionary = {}
var _placed: Array[Dictionary] = [] # {pos: Vector3, r: float}
var _rng := RandomNumberGenerator.new()

func build(p_arena_id: String) -> void:
	arena_id = p_arena_id
	data = GameState.get_arena_data(arena_id)
	if data.is_empty():
		push_error("Unknown arena %s" % arena_id)
		return
	style = str(data.get("style", "yard"))
	width = float(data["dimensions_meters"]["width_x"])
	depth = float(data["dimensions_meters"]["depth_z"])
	_rng.seed = hash(arena_id)

	_build_environment()
	nav_region = NavigationRegion3D.new()
	nav_region.name = "Navigation"
	add_child(nav_region)
	props_root = nav_region # props must be children of the region to be baked
	cover_root = Node3D.new()
	cover_root.name = "CoverNodes"
	add_child(cover_root)

	_build_ground()
	_build_boundary()
	_read_spawns()
	_build_authored_cover()
	_build_filler_cover()
	_build_theme_dressing()
	_bake_navigation()
	built.emit()

# ----------------------------------------------------------- environment

func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	match style:
		"foundry":
			sky_mat.sky_top_color = Color("#2B2F36")
			sky_mat.sky_horizon_color = Color("#4A4E55")
			sky_mat.ground_bottom_color = Color("#1A1B1E")
			env.ambient_light_energy = 0.7
		"woods":
			sky_mat.sky_top_color = Color("#5F8DB5")
			sky_mat.sky_horizon_color = Color("#B9CFC4")
			env.fog_enabled = true
			env.fog_light_color = Color("#6F9A92")
			env.fog_density = 0.0007 # light: the command-view camera looks through ~110 m of it
			env.fog_sky_affect = 0.4
		_:
			sky_mat.sky_top_color = Color("#4D84C4")
			sky_mat.sky_horizon_color = Color("#C9D8E6")
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.ssao_enabled = true
	env.glow_enabled = true
	env.glow_intensity = 0.4
	# Screen-print punch: slightly saturated, slightly contrasty (see docs/ART_DIRECTION.md).
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.18
	env.adjustment_contrast = 1.06
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 260.0 # the command-view camera sits ~110 m out
	sun.rotation_degrees = Vector3(-52.0, -35.0, 0.0)
	sun.light_energy = 0.75 if style == "foundry" else 1.15
	sun.light_color = Color("#FFF2DD") if style != "foundry" else Color("#D8E2F0")
	add_child(sun)

	if style == "foundry":
		for i in 6:
			var lamp := OmniLight3D.new()
			lamp.position = Vector3(-20.0 + i * 8.0, 7.0, (i % 2) * 10.0 - 5.0)
			lamp.omni_range = 16.0
			lamp.light_energy = 1.4
			lamp.light_color = Color("#FFB46B")
			add_child(lamp)

## Prop materials go through the Splatterline field shader (ArtStyle); water and
## emissive glow stay standard materials.
func _mat(key: String, color: Color, rough: float = 0.85, metal: float = 0.0) -> Material:
	if key in ["water", "glow"]:
		return _std_mat(key, color, rough, metal)
	if not _mats.has(key):
		_mats[key] = ArtStyle.field_material(key, color, rough, metal, style)
	return _mats[key]

func _std_mat(key: String, color: Color, rough: float = 0.85, metal: float = 0.0) -> StandardMaterial3D:
	if not _mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = rough
		m.metallic = metal
		_mats[key] = m
	return _mats[key]

var ground_mat: ShaderMaterial # floor; MatchDirector feeds it the live PaintMap

func _ground_material() -> ShaderMaterial:
	return ArtStyle.ground_material(style)

# ------------------------------------------------------------- structure

func _build_ground() -> void:
	var ground := StaticBody3D.new()
	ground.name = "Ground"
	ground.collision_layer = GameState.LAYER_WORLD
	ground.collision_mask = 0
	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(width + 30.0, depth + 30.0)
	mi.mesh = plane
	ground_mat = _ground_material()
	mi.material_override = ground_mat
	ground.add_child(mi)
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width + 30.0, 1.0, depth + 30.0)
	cs.shape = box
	cs.position.y = -0.5
	ground.add_child(cs)
	props_root.add_child(ground)

	# Center line and start-station paint stripes (decorative).
	var line_mat := _mat("line", Color(0.92, 0.92, 0.9))
	_visual_box(Vector3(0.12, 0.02, depth), Vector3(0, 0.01, 0), line_mat)
	for side: float in [-1.0, 1.0]:
		_visual_box(Vector3(0.12, 0.02, depth), Vector3(side * (width * 0.5 - 6.0), 0.01, 0), line_mat)

func _build_boundary() -> void:
	var hx := width * 0.5
	var hz := depth * 0.5
	var wall_h := 3.0
	var tape_mat := _mat("tape", Color("#C81E32"), 0.6)
	var post_mat := _mat("post", Color("#2A2A2D"), 0.7)
	if style == "foundry":
		var concrete := _mat("wall", Color("#6B6C70"))
		# Tall perimeter walls: they sit on the Occluder layer so the camera fades them.
		for spec: Array in [[Vector3(width + 1.0, 7.0, 0.6), Vector3(0, 3.5, -hz - 0.3)], [Vector3(width + 1.0, 7.0, 0.6), Vector3(0, 3.5, hz + 0.3)],
				[Vector3(0.6, 7.0, depth), Vector3(-hx - 0.3, 3.5, 0)], [Vector3(0.6, 7.0, depth), Vector3(hx + 0.3, 3.5, 0)]]:
			_solid_box(spec[0], spec[1], concrete, GameState.LAYER_WORLD | GameState.LAYER_OCCLUDER)
	else:
		# Invisible netting walls plus visible posts and boundary tape.
		for spec: Array in [[Vector3(width, wall_h, 0.2), Vector3(0, wall_h * 0.5, -hz)], [Vector3(width, wall_h, 0.2), Vector3(0, wall_h * 0.5, hz)],
				[Vector3(0.2, wall_h, depth), Vector3(-hx, wall_h * 0.5, 0)], [Vector3(0.2, wall_h, depth), Vector3(hx, wall_h * 0.5, 0)]]:
			_invisible_wall(spec[0], spec[1])
		var step := 8.0
		var x := -hx
		while x <= hx + 0.01:
			_visual_box(Vector3(0.12, 2.6, 0.12), Vector3(x, 1.3, -hz), post_mat)
			_visual_box(Vector3(0.12, 2.6, 0.12), Vector3(x, 1.3, hz), post_mat)
			x += step
		var z := -hz
		while z <= hz + 0.01:
			_visual_box(Vector3(0.12, 2.6, 0.12), Vector3(-hx, 1.3, z), post_mat)
			_visual_box(Vector3(0.12, 2.6, 0.12), Vector3(hx, 1.3, z), post_mat)
			z += step
		_visual_box(Vector3(width, 0.08, 0.03), Vector3(0, 1.0, -hz), tape_mat)
		_visual_box(Vector3(width, 0.08, 0.03), Vector3(0, 1.0, hz), tape_mat)
		_visual_box(Vector3(0.03, 0.08, depth), Vector3(-hx, 1.0, 0), tape_mat)
		_visual_box(Vector3(0.03, 0.08, depth), Vector3(hx, 1.0, 0), tape_mat)
	# Dead boxes sit on the sideline just outside each team's half.
	dead_boxes[0] = Vector3(-width * 0.3, 0.0, -hz - 4.0)
	dead_boxes[1] = Vector3(width * 0.3, 0.0, -hz - 4.0)
	for i in 2:
		var pad := _visual_box(Vector3(6.0, 0.03, 3.0), dead_boxes[i] + Vector3(0, 0.015, 0), _mat("deadbox", Color("#2A2C31")))
		pad.name = "DeadBox%d" % i

func _read_spawns() -> void:
	var gates: Dictionary = data["spawn_gates"]
	var keys := ["team_0_alpha", "team_1_bravo"]
	for t in 2:
		var arr: Array = []
		var hints: Array = []
		for g: Dictionary in gates[keys[t]]:
			var p: Array = g["pos"]
			arr.append(Vector3(float(p[0]), 0.0, float(p[1 + 1])))
			hints.append(str(g.get("role_hint", "")))
		spawn_points[t] = arr
		role_hints[t] = hints
		var gate_mat := _mat("gate%d" % t, Color("#3B3E45"))
		for sp: Vector3 in arr:
			_visual_box(Vector3(1.2, 0.04, 1.2), sp + Vector3(0, 0.02, 0), gate_mat)
			_reserve(sp, 3.0)
		# Start station: a small post the break horn sounds from.
		_visual_box(Vector3(0.3, 1.6, 0.3), Vector3(arr[0].x - signf(arr[0].x) * 1.5, 0.8, 0.0), _mat("station", Color("#C81E32")))

# ------------------------------------------------------------------ cover

func _build_authored_cover() -> void:
	for c: Dictionary in data["cover_nodes"]:
		var p: Array = c["pos"]
		var pos := Vector3(float(p[0]), 0.0, float(p[2]))
		var high := str(c.get("height", "LOW_CROUCH")) == "HIGH_STAND"
		var kind := _kind_for(high, true)
		_place_bunker(kind, pos, bool(c.get("key_bunker", false)), str(c.get("id", "")), str(c.get("sightline", "")))

func _kind_for(high: bool, key: bool) -> String:
	match style:
		"foundry":
			if high:
				return "furnace" if key and _rng.randf() < 0.25 else "pillar"
			return "slag_wall" if _rng.randf() < 0.6 else "crates_low"
		"woods":
			if high:
				return "boulder" if _rng.randf() < 0.5 else "pine"
			return "log" if _rng.randf() < 0.6 else "stump_rocks"
		_:
			if high:
				return ["plywood", "can", "tower"][_rng.randi() % 3] if key else ["plywood", "can"][_rng.randi() % 2]
			return ["tires", "pipe", "dorito"][_rng.randi() % 3]

func _build_filler_cover() -> void:
	var pairs := 11 if style != "woods" else 14
	var hx := width * 0.5 - 7.5
	var hz := depth * 0.5 - 2.5
	var attempts := 0
	var placed := 0
	while placed < pairs and attempts < 400:
		attempts += 1
		var pos := Vector3(_rng.randf_range(-hx, hx), 0.0, _rng.randf_range(-hz, hz))
		if absf(pos.x) < 2.5:
			continue # keep the center line itself readable; the mirror would collide
		var mirror := Vector3(-pos.x, 0.0, -pos.z)
		if not _is_free(pos, 3.6) or not _is_free(mirror, 3.6):
			continue
		var high := _rng.randf() < 0.45
		var kind := _kind_for(high, false)
		var rot := _rng.randi_range(0, 3) * 90.0
		_place_bunker(kind, pos, false, "F%d_A" % placed, "", rot)
		_place_bunker(kind, mirror, false, "F%d_B" % placed, "", rot + 180.0)
		placed += 1

func _is_free(pos: Vector3, r: float) -> bool:
	for p in _placed:
		if (p["pos"] as Vector3).distance_to(pos) < r + float(p["r"]):
			return false
	return true

func _reserve(pos: Vector3, r: float) -> void:
	_placed.append({"pos": pos, "r": r})

## Builds a bunker prop plus the cover nodes around it.
func _place_bunker(kind: String, pos: Vector3, key: bool, id: String, sightline: String, rot_deg: float = 0.0) -> void:
	var body := StaticBody3D.new()
	body.name = "Bunker_%s" % id
	body.position = pos
	body.rotation_degrees.y = rot_deg
	body.collision_mask = 0
	var cover_layer := GameState.LAYER_COVER
	var high := true
	var footprint := Vector2(1.2, 1.2) # local x, z half-extents used for node placement
	var node_sides: Array[Vector3] = [Vector3.RIGHT, Vector3.LEFT, Vector3.FORWARD, Vector3.BACK]
	match kind:
		"tires":
			high = false
			for k in 2:
				var off := Vector3(0, 0, -0.55 + k * 1.1)
				for level in 3:
					var tire := MeshInstance3D.new()
					var tm := TorusMesh.new()
					tm.inner_radius = 0.22
					tm.outer_radius = 0.52
					tire.mesh = tm
					tire.scale = Vector3(1, 1.4, 1)
					tire.position = off + Vector3(0, 0.18 + level * 0.33, 0)
					tire.material_override = _mat("tire", Color("#1C1C1E"), 0.9)
					body.add_child(tire)
			_add_shape(body, Vector3(1.1, 1.05, 2.2), Vector3(0, 0.525, 0))
			footprint = Vector2(0.55, 1.1)
		"pipe":
			high = false
			var pipe := MeshInstance3D.new()
			var cm := CylinderMesh.new()
			cm.top_radius = 0.55
			cm.bottom_radius = 0.55
			cm.height = 3.0
			cm.radial_segments = 20
			pipe.mesh = cm
			pipe.rotation_degrees.x = 90.0
			pipe.position.y = 0.55
			pipe.material_override = _mat("pipe", Color("#8F969C"), 0.45, 0.6)
			body.add_child(pipe)
			_add_shape(body, Vector3(1.1, 1.1, 3.0), Vector3(0, 0.55, 0))
			footprint = Vector2(0.6, 1.5)
		"dorito":
			high = false
			var pm := PrismMesh.new()
			pm.size = Vector3(1.6, 1.15, 1.6)
			_mesh(body, pm, Vector3(0, 0.575, 0), _mat("dorito", Color("#2B2D33"), 0.6))
			_mesh(body, _box_mesh(Vector3(1.62, 0.12, 0.3)), Vector3(0, 0.5, 0), _mat("stripe", Color("#C81E32"), 0.6))
			_add_shape(body, Vector3(1.4, 1.1, 1.6), Vector3(0, 0.55, 0))
			footprint = Vector2(0.75, 0.8)
		"plywood":
			_mesh(body, _box_mesh(Vector3(0.18, 2.2, 2.6)), Vector3(0, 1.1, 0), _mat("ply", Color("#B8925A"), 0.9))
			_mesh(body, _box_mesh(Vector3(0.2, 0.25, 2.62)), Vector3(0, 1.6, 0), _mat("stripe", Color("#C81E32"), 0.6))
			_add_shape(body, Vector3(0.2, 2.2, 2.6), Vector3(0, 1.1, 0))
			footprint = Vector2(0.1, 1.3)
			node_sides = [Vector3.RIGHT, Vector3.LEFT]
		"can":
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.75
			cyl.bottom_radius = 0.75
			cyl.height = 2.0
			_mesh(body, cyl, Vector3(0, 1.0, 0), _mat("can", Color("#2E3138"), 0.5))
			var band := CylinderMesh.new()
			band.top_radius = 0.77
			band.bottom_radius = 0.77
			band.height = 0.2
			_mesh(body, band, Vector3(0, 1.5, 0), _mat("stripe", Color("#C81E32"), 0.6))
			_add_cyl_shape(body, 0.75, 2.0, Vector3(0, 1.0, 0))
			footprint = Vector2(0.75, 0.75)
		"tower":
			_mesh(body, _box_mesh(Vector3(1.6, 2.6, 1.6)), Vector3(0, 1.3, 0), _mat("tower", Color("#30333A"), 0.5))
			_mesh(body, _box_mesh(Vector3(1.62, 0.25, 1.62)), Vector3(0, 2.0, 0), _mat("stripe", Color("#C81E32"), 0.6))
			_add_shape(body, Vector3(1.6, 2.6, 1.6), Vector3(0, 1.3, 0))
			cover_layer |= GameState.LAYER_OCCLUDER
			footprint = Vector2(0.8, 0.8)
		"pillar":
			_mesh(body, _box_mesh(Vector3(1.3, 4.2, 1.3)), Vector3(0, 2.1, 0), _mat("concrete", Color("#77787C")))
			_add_shape(body, Vector3(1.3, 4.2, 1.3), Vector3(0, 2.1, 0))
			cover_layer |= GameState.LAYER_OCCLUDER
			footprint = Vector2(0.65, 0.65)
		"furnace":
			_mesh(body, _box_mesh(Vector3(3.2, 3.2, 3.2)), Vector3(0, 1.6, 0), _mat("furnace", Color("#4A3B33"), 0.7, 0.3))
			var chim := CylinderMesh.new()
			chim.top_radius = 0.7
			chim.bottom_radius = 0.9
			chim.height = 6.0
			_mesh(body, chim, Vector3(0, 6.2, 0), _mat("furnace", Color("#4A3B33"), 0.7, 0.3))
			_mesh(body, _box_mesh(Vector3(1.2, 0.8, 0.05)), Vector3(0, 1.0, 1.62), _mat("glow", Color("#FF7A1A")))
			(_mats["glow"] as StandardMaterial3D).emission_enabled = true
			(_mats["glow"] as StandardMaterial3D).emission = Color("#FF6A00")
			(_mats["glow"] as StandardMaterial3D).emission_energy_multiplier = 3.0
			_add_shape(body, Vector3(3.2, 3.2, 3.2), Vector3(0, 1.6, 0))
			cover_layer |= GameState.LAYER_OCCLUDER
			footprint = Vector2(1.6, 1.6)
		"slag_wall":
			high = false
			_mesh(body, _box_mesh(Vector3(0.6, 1.1, 3.2)), Vector3(0, 0.55, 0), _mat("slag", Color("#5B5550")))
			_add_shape(body, Vector3(0.6, 1.1, 3.2), Vector3(0, 0.55, 0))
			footprint = Vector2(0.3, 1.6)
			node_sides = [Vector3.RIGHT, Vector3.LEFT]
		"crates_low":
			high = false
			_mesh(body, _box_mesh(Vector3(1.1, 1.1, 1.1)), Vector3(0, 0.55, -0.6), _mat("crate", Color("#8A6A3F")))
			_mesh(body, _box_mesh(Vector3(1.1, 1.1, 1.1)), Vector3(0, 0.55, 0.6), _mat("crate", Color("#8A6A3F")))
			_add_shape(body, Vector3(1.1, 1.1, 2.3), Vector3(0, 0.55, 0))
			footprint = Vector2(0.55, 1.15)
		"log":
			high = false
			var lg := CylinderMesh.new()
			lg.top_radius = 0.45
			lg.bottom_radius = 0.5
			lg.height = 4.0
			var lmi := _mesh(body, lg, Vector3(0, 0.45, 0), _mat("bark", Color("#5A3E2A")))
			lmi.rotation_degrees.x = 90.0
			_add_shape(body, Vector3(0.95, 0.95, 4.0), Vector3(0, 0.47, 0))
			footprint = Vector2(0.5, 2.0)
		"stump_rocks":
			high = false
			var sm := SphereMesh.new()
			sm.radius = 0.8
			sm.height = 1.3
			var rmi := _mesh(body, sm, Vector3(0, 0.45, 0), _mat("rock", Color("#6F726B")))
			rmi.scale = Vector3(1.4, 1.0, 1.1)
			_add_shape(body, Vector3(2.0, 1.05, 1.6), Vector3(0, 0.52, 0))
			footprint = Vector2(1.0, 0.8)
		"boulder":
			var bm := SphereMesh.new()
			bm.radius = 1.3
			bm.height = 2.4
			var bmi := _mesh(body, bm, Vector3(0, 1.0, 0), _mat("rock", Color("#6F726B")))
			bmi.scale = Vector3(1.2, 1.0, 1.05)
			_add_shape(body, Vector3(2.6, 2.2, 2.3), Vector3(0, 1.1, 0))
			footprint = Vector2(1.3, 1.15)
		"pine":
			var trunk := CylinderMesh.new()
			trunk.top_radius = 0.32
			trunk.bottom_radius = 0.42
			trunk.height = 3.0
			_mesh(body, trunk, Vector3(0, 1.5, 0), _mat("bark", Color("#5A3E2A")))
			_add_cyl_shape(body, 0.42, 3.0, Vector3(0, 1.5, 0))
			footprint = Vector2(0.42, 0.42)
			# Foliage is a separate occluder-only body so the camera can fade it.
			var crown := StaticBody3D.new()
			crown.collision_layer = GameState.LAYER_OCCLUDER
			crown.collision_mask = 0
			for k in 3:
				var cone := CylinderMesh.new()
				cone.top_radius = 0.0
				cone.bottom_radius = 1.9 - k * 0.45
				cone.height = 2.4
				_mesh(crown, cone, Vector3(0, 3.3 + k * 1.4, 0), _mat("pine", Color("#2F5A34"), 0.95))
			var ccs := CollisionShape3D.new()
			var ccyl := CylinderShape3D.new()
			ccyl.radius = 1.6
			ccyl.height = 4.0
			ccs.shape = ccyl
			ccs.position.y = 4.6
			crown.add_child(ccs)
			body.add_child(crown)
	body.collision_layer = cover_layer
	props_root.add_child(body)
	_reserve(pos, maxf(footprint.x, footprint.y) + 0.8)
	bunker_list.append({"pos": pos, "kind": kind, "high": high, "key": key, "id": id, "rot": rot_deg,
		"half": footprint, "sightline": sightline})

	# Cover nodes on each usable side; forward points back into the bunker.
	for side in node_sides:
		var half := footprint.x if absf(side.x) > 0.5 else footprint.y
		var perp := footprint.y if absf(side.x) > 0.5 else footprint.x
		var local := side * (half + 0.75)
		var world := body.transform * local
		if absf(world.x) > width * 0.5 - 1.0 or absf(world.z) > depth * 0.5 - 1.0:
			continue
		var cn := CoverNode.new()
		cn.cover_height = CoverNode.CoverHeight.HIGH_STAND if high else CoverNode.CoverHeight.LOW_CROUCH
		cn.is_key_bunker = key
		cn.bunker_id = id
		cn.sightline = sightline
		cn.bunker = body
		cover_root.add_child(cn)
		cn.global_position = world
		cn.look_at(Vector3(pos.x, 0.0, pos.z), Vector3.UP)
		cn.peek_over = not high
		cn.peek_lateral = maxf(0.2, perp - 0.1)

func _theme_brush(pos: Vector3) -> void:
	# Dense brush: blocks sight (SightBlockers) but not paintballs or movement.
	var brush := StaticBody3D.new()
	brush.collision_layer = GameState.LAYER_SIGHT
	brush.collision_mask = 0
	brush.position = pos
	for k in 4:
		var sm := SphereMesh.new()
		sm.radius = _rng.randf_range(0.6, 0.9)
		sm.height = sm.radius * 1.6
		_mesh(brush, sm, Vector3(_rng.randf_range(-0.8, 0.8), 0.6, _rng.randf_range(-0.8, 0.8)), _mat("brush", Color("#3E6B2E"), 1.0))
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(2.2, 1.4, 2.2)
	cs.shape = bs
	cs.position.y = 0.7
	brush.add_child(cs)
	add_child(brush) # not under the nav region: agents can walk through brush

func _build_theme_dressing() -> void:
	match style:
		"woods":
			# Creek running down the middle with the bridge deck over it.
			var water := MeshInstance3D.new()
			var pm := PlaneMesh.new()
			pm.size = Vector2(3.2, depth)
			water.mesh = pm
			water.position = Vector3(0, 0.02, 0)
			var wm := _std_mat("water", Color(0.25, 0.42, 0.5, 0.85), 0.1)
			wm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			water.material_override = wm
			add_child(water)
			_visual_box(Vector3(3.6, 0.15, 3.0), Vector3(0, 0.1, 0), _mat("bridge", Color("#7A5A3A")))
			for i in 9:
				var p := Vector3(_rng.randf_range(-width * 0.42, width * 0.42), 0, _rng.randf_range(-depth * 0.45, depth * 0.45))
				if _is_free(p, 2.5):
					_theme_brush(p)
					_theme_brush(Vector3(-p.x, 0, -p.z))
					_reserve(p, 1.5)
					_reserve(Vector3(-p.x, 0, -p.z), 1.5)
		"foundry":
			# Catwalk overhead: occluder only, well above paint height.
			var cat_mat := _mat("catwalk", Color("#45484E"), 0.5, 0.6)
			for spec: Array in [[Vector3(26.0, 0.25, 2.2), Vector3(4.0, 4.6, 12.0)], [Vector3(2.2, 0.25, 18.0), Vector3(-6.0, 4.6, 2.0)]]:
				var cw := StaticBody3D.new()
				cw.collision_layer = GameState.LAYER_OCCLUDER
				cw.collision_mask = 0
				cw.position = spec[1]
				_mesh(cw, _box_mesh(spec[0]), Vector3.ZERO, cat_mat)
				_add_shape(cw, spec[0], Vector3.ZERO)
				add_child(cw)
			# Roof trusses across the hall.
			var truss_mat := _mat("truss", Color("#2F3136"), 0.6, 0.5)
			for i in 5:
				var tb := StaticBody3D.new()
				tb.collision_layer = GameState.LAYER_OCCLUDER
				tb.collision_mask = 0
				tb.position = Vector3(-width * 0.4 + i * width * 0.2, 7.2, 0)
				_mesh(tb, _box_mesh(Vector3(0.5, 0.6, depth)), Vector3.ZERO, truss_mat)
				_add_shape(tb, Vector3(0.5, 0.6, depth), Vector3.ZERO)
				add_child(tb)

func _bake_navigation() -> void:
	var nm := NavigationMesh.new()
	nm.agent_radius = 0.35
	nm.agent_height = 1.75
	nm.agent_max_climb = 0.25
	nm.cell_size = 0.25
	nm.cell_height = 0.25
	nm.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nm.geometry_collision_mask = GameState.LAYER_WORLD | GameState.LAYER_COVER
	nm.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_ROOT_NODE_CHILDREN
	nm.filter_baking_aabb = AABB(Vector3(-width * 0.5, -1.0, -depth * 0.5), Vector3(width, 4.0, depth))
	nav_region.navigation_mesh = nm
	nav_region.bake_navigation_mesh(false)

# ----------------------------------------------------------- mesh helpers

func _box_mesh(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b

func _mesh(parent: Node3D, mesh: Mesh, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.material_override = mat
	parent.add_child(mi)
	return mi

func _add_shape(body: CollisionObject3D, size: Vector3, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = size
	cs.shape = bs
	cs.position = pos
	body.add_child(cs)

func _add_cyl_shape(body: CollisionObject3D, radius: float, height: float, pos: Vector3) -> void:
	var cs := CollisionShape3D.new()
	var c := CylinderShape3D.new()
	c.radius = radius
	c.height = height
	cs.shape = c
	cs.position = pos
	body.add_child(cs)

func _visual_box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _box_mesh(size)
	mi.position = pos
	mi.material_override = mat
	add_child(mi)
	return mi

func _solid_box(size: Vector3, pos: Vector3, mat: Material, layer: int) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	body.position = pos
	_mesh(body, _box_mesh(size), Vector3.ZERO, mat)
	_add_shape(body, size, Vector3.ZERO)
	props_root.add_child(body)

func _invisible_wall(size: Vector3, pos: Vector3) -> void:
	var body := StaticBody3D.new()
	body.collision_layer = GameState.LAYER_WORLD
	body.collision_mask = 0
	body.position = pos
	_add_shape(body, size, Vector3.ZERO)
	props_root.add_child(body)
