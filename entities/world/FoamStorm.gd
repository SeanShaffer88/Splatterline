extends Node3D
class_name FoamStorm
## Paintstorm: every WAVE_EVERY seconds the field floods with expanding foam.
## Each wave targets where players have dug in (the bunkers they've held
## longest) plus a few random cover clusters, so camping stops working.
##
## Foam does three things:
##   * slows anyone wading through it (down to FOAM_SLOW),
##   * scrubs the paint under it, so Chroma-Camo backdrops vanish and suits short out,
##   * floods the bunkers inside it: they can't be used until the foam drains.
## A ring flashes WARN_TIME seconds before each pool rises, which is the cue
## to move: the AI reads the same warning and breaks cover, which is what
## turns a slow game into firefights in the open.

const FIRST_WAVE := 15.0
const WAVE_EVERY := 20.0
const WARN_TIME := 3.5
const GROW_TIME := 4.5
const HOLD_TIME := 13.0
const DRAIN_TIME := 4.0
const FOAM_SLOW := 0.5
const FOAM_SHADER := preload("res://assets/shaders/foam.gdshader")

class Pool:
	var center: Vector3
	var radius: float
	var born: float # clock when the warning started
	var node: Node3D
	var foam: MeshInstance3D
	var ring: MeshInstance3D
	var ring_mat: StandardMaterial3D
	var foam_mat: ShaderMaterial
	var wiped: float = 0.0

var director: MatchDirector
var pools: Array[Pool] = []
var wave: int = 0
var _next_wave: float = FIRST_WAVE
var _rng := RandomNumberGenerator.new()
var _wipe_timer: float = 0.0

func setup(p_director: MatchDirector) -> void:
	director = p_director
	_rng = SeedManager.make_rng("storm")

func clear() -> void:
	for p in pools:
		p.node.queue_free()
	pools.clear()
	wave = 0
	_next_wave = FIRST_WAVE

func _physics_process(delta: float) -> void:
	if director == null or not director.is_live():
		return
	var clock := director.get_clock()
	if clock >= _next_wave:
		_spawn_wave(clock)
		_next_wave = clock + WAVE_EVERY
	_wipe_timer -= delta
	var do_wipe := _wipe_timer <= 0.0
	if do_wipe:
		_wipe_timer = 0.5
	for i in range(pools.size() - 1, -1, -1):
		var p := pools[i]
		var age := clock - p.born
		if age > WARN_TIME + GROW_TIME + HOLD_TIME + DRAIN_TIME:
			p.node.queue_free()
			pools.remove_at(i)
			continue
		_update_visual(p, age)
		var r := _radius_now(p, age)
		if do_wipe and r > 0.5:
			# Foam scrubs paint (both colours) off everything it covers.
			director.paint_map.wipe(p.center, 0.35, r)
			if director.decal_pool and r > p.wiped + 0.8:
				director.decal_pool.scrub(p.center, r)
				p.wiped = r

func _radius_now(p: Pool, age: float) -> float:
	if age < WARN_TIME:
		return 0.0
	var a := age - WARN_TIME
	if a < GROW_TIME:
		return p.radius * ease(a / GROW_TIME, 0.4)
	a -= GROW_TIME
	if a < HOLD_TIME:
		return p.radius * (1.0 + sin(a * 1.7) * 0.03)
	a -= HOLD_TIME
	return p.radius * (1.0 - clampf(a / DRAIN_TIME, 0.0, 1.0))

func _update_visual(p: Pool, age: float) -> void:
	var r := _radius_now(p, age)
	p.foam.visible = r > 0.05
	p.foam.scale = Vector3(maxf(r, 0.01), maxf(r * 0.24, 0.01), maxf(r, 0.01))
	p.foam_mat.set_shader_parameter("age", age)
	var warn := age < WARN_TIME + GROW_TIME
	p.ring.visible = warn
	if warn:
		var pulse := 0.5 + 0.5 * sin(age * (6.0 + age * 2.0))
		p.ring_mat.albedo_color = Color(1.0, 1.0, 1.0, 0.35 + pulse * 0.55)

func _spawn_wave(clock: float) -> void:
	wave += 1
	var count := mini(2 + wave, 5)
	var picks: Array[Vector3] = []
	# Campers first: bunkers held longest by anyone still alive.
	var campers: Array = []
	for a in director.all_agents():
		if a.is_eliminated or a.current_cover == null:
			continue
		campers.append([a.time_in_state(), a.current_cover.global_position])
	campers.sort_custom(func(x: Array, y: Array) -> bool: return float(x[0]) > float(y[0]))
	for c: Array in campers:
		if picks.size() >= count - 1:
			break
		_try_add(picks, c[1] as Vector3)
	var covers := director.get_tree().get_nodes_in_group("cover_nodes")
	var tries := 0
	while picks.size() < count and tries < 40 and not covers.is_empty():
		tries += 1
		_try_add(picks, (covers[_rng.randi() % covers.size()] as Node3D).global_position)
	for c in picks:
		_make_pool(Vector3(c.x, 0.0, c.z), _rng.randf_range(4.2, 6.2) + wave * 0.25, clock)
	director.on_objective_event("Foam wave %d — %d pools rising" % [wave, picks.size()], -1, Vector3.ZERO)

func _try_add(picks: Array[Vector3], c: Vector3) -> void:
	for q in picks:
		if q.distance_to(c) < 9.0:
			return
	picks.append(c)

func _make_pool(c: Vector3, r: float, clock: float) -> void:
	var p := Pool.new()
	p.center = c
	p.radius = r
	p.born = clock
	p.node = Node3D.new()
	p.node.position = c
	add_child(p.node)
	p.foam = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 2.0
	sm.radial_segments = 32
	sm.rings = 12
	p.foam.mesh = sm
	p.foam_mat = ShaderMaterial.new()
	p.foam_mat.shader = FOAM_SHADER
	p.foam_mat.set_shader_parameter("seed", _rng.randf() * 100.0)
	p.foam.material_override = p.foam_mat
	p.foam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.foam.visible = false
	p.node.add_child(p.foam)
	p.ring = MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = r - 0.18
	tm.outer_radius = r
	tm.rings = 48
	p.ring.mesh = tm
	p.ring_mat = StandardMaterial3D.new()
	p.ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	p.ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	p.ring_mat.albedo_color = Color(1, 1, 1, 0.6)
	p.ring_mat.no_depth_test = true
	p.ring.material_override = p.ring_mat
	p.ring.position.y = 0.06
	p.node.add_child(p.ring)
	pools.append(p)

# ----------------------------------------------------------------- queries

## 0..1 how deep in foam a point is right now (1 = middle of a full pool).
func foam_at(pos: Vector3) -> float:
	var clock := director.get_clock()
	var best := 0.0
	for p in pools:
		var r := _radius_now(p, clock - p.born)
		if r <= 0.0:
			continue
		var d := Vector2(pos.x - p.center.x, pos.z - p.center.z).length()
		if d < r:
			best = maxf(best, clampf((r - d) / 1.2, 0.0, 1.0))
	return best

## Foam now or about to rise (warning ring, or growing toward full size):
## the AI treats both as "get out".
func danger_at(pos: Vector3, margin: float = 1.0) -> bool:
	var clock := director.get_clock()
	for p in pools:
		var age := clock - p.born
		if age > WARN_TIME + GROW_TIME + HOLD_TIME + DRAIN_TIME * 0.5:
			continue
		if Vector2(pos.x - p.center.x, pos.z - p.center.z).length() < p.radius + margin:
			return true
	return false

func next_wave_in() -> float:
	return maxf(0.0, _next_wave - director.get_clock())

## Extra urge to push, growing with every wave.
func pressure() -> float:
	return clampf(wave * 0.12, 0.0, 0.45)

func status_text() -> String:
	var live := 0
	for p in pools:
		if director.get_clock() - p.born >= WARN_TIME:
			live += 1
	if live > 0:
		return "☁ Paintstorm · wave %d · %d foam pool%s · next in %ds" % [wave, live, "" if live == 1 else "s", int(next_wave_in())]
	return "☁ Paintstorm · next foam wave in %ds" % int(next_wave_in())

func status_team() -> int:
	return -1

func snapshot() -> Dictionary:
	var arr: Array = []
	var clock := director.get_clock()
	for p in pools:
		arr.append([p.center, p.radius, clock - p.born])
	return {"p": arr}

func apply_snapshot(s: Dictionary) -> void:
	# Replay: show recorded pools at their recorded age (reuses nodes by index).
	var arr: Array = s["p"]
	for i in pools.size():
		pools[i].node.visible = false
	for i in mini(arr.size(), pools.size()):
		var p := pools[i]
		p.node.visible = true
		p.node.position = arr[i][0]
		_update_visual(p, float(arr[i][2]))
