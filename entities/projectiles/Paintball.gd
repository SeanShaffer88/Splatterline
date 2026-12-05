extends Node3D
class_name Paintball
## One pooled .68 cal paintball. Ballistic arc with gravity, drag and wind,
## swept raycasts between ticks so 85–91 m/s balls never tunnel.

const HIT_MASK := 1 | 2 | 4 | 8 # world, agents, cover, occluders (not sight blockers)
const NEAR_MISS_RADIUS := 1.4
const MIN_BREAK_SPEED := 18.0
const FULL_BREAK_SPEED := 60.0
## Quadratic drag constant k = ½·ρ·Cd·A / m for a 3.2 g, 17.3 mm ball (≈0.0207).
const DRAG_K := 0.0207

@export var gravity: float = 9.8
@export var drag: float = DRAG_K

var _knuckle: Vector3 = Vector3.ZERO # random seam/shell curve, like a real paintball

var velocity: Vector3 = Vector3.ZERO
var team_id: int = 0
var team_color: Color = Color.RED
var shooter: SquadAgent = null
var brittleness: float = 0.88
var active: bool = false
var age: float = 0.0
var max_age: float = 3.0
var bounced: bool = false
var pool: ProjectilePool = null
var ammo: String = "HV" # Loadout.AMMO id: decides how much paint the splat leaves
var paint_radius_mult: float = 1.0

var _suppressed_ids: Array[int] = []
var _exclude: Array[RID] = []
var mesh: MeshInstance3D

func _init() -> void:
	mesh = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.035
	sphere.height = 0.07
	sphere.radial_segments = 8
	sphere.rings = 4
	mesh.mesh = sphere
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh)
	visible = false
	set_physics_process(false)

func activate(start_pos: Vector3, dir: Vector3, speed: float, p_team_id: int, p_color: Color,
		p_shooter: SquadAgent, p_brittleness: float, material: Material) -> void:
	global_position = start_pos
	velocity = dir.normalized() * speed
	team_id = p_team_id
	team_color = p_color
	shooter = p_shooter
	brittleness = p_brittleness
	age = 0.0
	bounced = false
	active = true
	visible = true
	mesh.material_override = material
	_suppressed_ids.clear()
	_exclude.clear()
	var side := velocity.cross(Vector3.UP).normalized()
	_knuckle = side * randf_range(-4.5, 4.5) + Vector3.UP * randf_range(-2.0, 2.0)
	ammo = "HV"
	paint_radius_mult = 1.0
	if shooter:
		_exclude.append_array(shooter.hit_rids())
		if shooter.marker:
			ammo = shooter.marker.ammo
			paint_radius_mult = float(Loadout.get_entry("tip", shooter.marker.tip)["paint_radius"])
	set_physics_process(true)

func _physics_process(delta: float) -> void:
	if not active or delta <= 0.0:
		return
	age += delta
	if age >= max_age or global_position.y < -2.0:
		_deactivate()
		return

	var prev_pos := global_position
	velocity.y -= gravity * delta
	velocity -= velocity * velocity.length() * drag * delta
	velocity += _knuckle * delta
	var next_pos := prev_pos + (velocity + WindManager.current_wind) * delta

	var space_state := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(prev_pos, next_pos, HIT_MASK, _exclude)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var hit := space_state.intersect_ray(query)
	if not bounced and pool:
		_check_near_misses(prev_pos, next_pos)
	if not hit.is_empty():
		_handle_impact(hit["position"], hit["normal"], hit["collider"])
		return
	global_position = next_pos

func _check_near_misses(a: Vector3, b: Vector3) -> void:
	for agent in pool.agents:
		if agent.team_id == team_id or agent.is_eliminated:
			continue
		var id := agent.get_instance_id()
		if _suppressed_ids.has(id):
			continue
		var chest := agent.global_position + Vector3.UP * agent.stance_height() * 0.7
		var closest := Geometry3D.get_closest_point_to_segment(chest, a, b)
		if closest.distance_to(chest) < NEAR_MISS_RADIUS:
			_suppressed_ids.append(id)
			agent.apply_near_miss(shooter, a)

func _handle_impact(pos: Vector3, normal: Vector3, collider: Object) -> void:
	var decal_pool := pool.decal_pool if pool else null
	if collider is Node and (collider as Node).has_meta("agent"):
		collider = (collider as Node).get_meta("agent") # lean hurtbox
	if collider is SquadAgent:
		var target := collider as SquadAgent
		if target.team_id != team_id and not target.is_eliminated:
			var speed := velocity.length()
			# Slow, far-travelled balls are more likely to bounce than break.
			var energy := clampf((speed - MIN_BREAK_SPEED) / (FULL_BREAK_SPEED - MIN_BREAK_SPEED), 0.0, 1.0)
			var breaks := randf() <= brittleness * target.break_mult() * lerpf(0.3, 1.0, energy) and speed >= MIN_BREAK_SPEED
			if breaks:
				Sfx.play_at("splat", pos, 2.0)
				target.apply_hit_eliminated(shooter, pos, false)
				_deactivate()
				return
			# Ball bounced off the player harmlessly.
			Sfx.play_at("thwack", pos, 0.0)
			target.apply_bounce_react(pos, shooter)
			EventBus.paint_bounced.emit(target, shooter, pos)
		_exclude.append_array(target.hit_rids())
		bounced = true
		velocity = velocity.bounce(normal) * 0.25
		global_position = pos + normal * 0.05
		return

	# Hard cover, walls and ground always pop, and the paint goes on the PaintMap.
	var a := Loadout.get_entry("ammo", ammo)
	var radius := float(a["radius"]) * paint_radius_mult
	var pm: PaintMap = pool.paint_map if pool else null
	if pm:
		if float(a["strip"]) > 0.0:
			pm.strip(pos, team_id, float(a["strip"]), radius)
		else:
			pm.add(pos, team_id, float(a["paint"]), radius)
	if decal_pool:
		if float(a["strip"]) > 0.0:
			decal_pool.strip_paint(pos, radius, team_id)
		else:
			decal_pool.spawn_splat(pos, normal, team_color, float(a["splat"]) * sqrt(paint_radius_mult), team_id)
	if randf() < 0.18:
		Sfx.play_at("splat", pos, -8.0)
	_deactivate()

func _deactivate() -> void:
	active = false
	visible = false
	set_physics_process(false)
