extends Node3D
class_name TacticalCamera
## Elevated tactical camera: WASD / edge pan, Q/E 90° snap rotation, wheel
## zoom with pitch blending (38°–55°), follow mode, and fading of tall
## walls/roofs between the camera and the focus point. Runs on real time so
## it still moves while the match is paused or slowed.

@export var pan_speed: float = 22.0
@export var zoom_min: float = 4.5
@export var zoom_max: float = 46.0
@export var zoom_step: float = 2.0
@export var lerp_weight: float = 10.0
@export var pitch_close_deg: float = 38.0
@export var pitch_far_deg: float = 55.0
@export var edge_pan_margin: float = 6.0
@export var map_bounds_min: Vector2 = Vector2(-45.0, -45.0)
@export var map_bounds_max: Vector2 = Vector2(45.0, 45.0)

var spring_arm: SpringArm3D
var camera: Camera3D
var follow_target: Node3D = null
var input_enabled: bool = true

var _target_pos: Vector3 = Vector3.ZERO
var _target_zoom: float = 30.0
var _target_yaw: float = 0.0
var _faded_meshes: Dictionary = {} # instance_id -> MeshInstance3D
var _last_ticks: int = 0

## Command view: the spectator angle for watching a match. Diagonal 45° yaw,
## a steep oblique pitch and a long, narrow lens from far away, so the whole
## fight reads like a living tabletop. The shot drifts slowly after the
## action and re-frames to fit everyone still in play; any manual pan or
## zoom takes over for a few seconds, then the director eases back.
var command_view: bool = true
const COMMAND_FOV := 21.0
const COMMAND_PITCH := 50.0
const COMMAND_YAW := 45.0
const COMMAND_DIST_MIN := 70.0
const COMMAND_DIST_MAX := 165.0
var _manual_until_ms: int = 0
var _std_zoom_max: float = 46.0

func _init() -> void:
	spring_arm = SpringArm3D.new()
	spring_arm.collision_mask = 0 # never pull in against geometry; we fade it instead
	spring_arm.spring_length = _target_zoom
	add_child(spring_arm)
	camera = Camera3D.new()
	camera.fov = 42.0
	camera.far = 400.0
	spring_arm.add_child(camera)

func _ready() -> void:
	_target_pos = global_position
	_target_zoom = clampf(spring_arm.spring_length, zoom_min, zoom_max)
	_target_yaw = rotation.y
	_last_ticks = Time.get_ticks_usec()
	_std_zoom_max = zoom_max
	set_command_view(command_view)
	camera.make_current()

func set_command_view(on: bool) -> void:
	var was := camera.fov < 30.0
	command_view = on
	camera.fov = COMMAND_FOV if on else 42.0
	zoom_max = COMMAND_DIST_MAX if on else _std_zoom_max
	zoom_min = 30.0 if on else 4.5
	SquadAgent.label_scale = 0.65 if on else 1.0
	if was != on:
		_target_zoom *= 2.6 if on else 0.38
		_target_yaw += deg_to_rad(COMMAND_YAW if on else -COMMAND_YAW)
	_target_zoom = clampf(_target_zoom, zoom_min, zoom_max)
	_apply_pitch()

func configure_bounds(half_x: float, half_z: float) -> void:
	map_bounds_min = Vector2(-half_x, -half_z)
	map_bounds_max = Vector2(half_x, half_z)

func snap_to(pos: Vector3, zoom: float, yaw_deg: float) -> void:
	_target_pos = Vector3(pos.x, 0.0, pos.z)
	global_position = _target_pos
	if command_view:
		zoom *= 2.6
		yaw_deg += COMMAND_YAW
	_target_zoom = clampf(zoom, zoom_min, zoom_max)
	spring_arm.spring_length = _target_zoom
	_target_yaw = deg_to_rad(yaw_deg)
	rotation.y = _target_yaw
	_apply_pitch()

func _unhandled_input(event: InputEvent) -> void:
	if not input_enabled:
		return
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_target_zoom = clampf(_target_zoom - zoom_step * (1.0 + _target_zoom / 20.0), zoom_min, zoom_max)
			_manual_until_ms = Time.get_ticks_msec() + 6000
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_target_zoom = clampf(_target_zoom + zoom_step * (1.0 + _target_zoom / 20.0), zoom_min, zoom_max)
			_manual_until_ms = Time.get_ticks_msec() + 6000
	elif event is InputEventKey and event.pressed and not event.is_echo() and (event as InputEventKey).keycode == KEY_C:
		set_command_view(not command_view)
	elif event.is_action_pressed("cam_rotate_left"):
		_target_yaw += deg_to_rad(90.0)
	elif event.is_action_pressed("cam_rotate_right"):
		_target_yaw -= deg_to_rad(90.0)

func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	var delta := clampf(float(now - _last_ticks) / 1000000.0, 0.0, 0.1)
	_last_ticks = now

	var input_dir := Vector2.ZERO
	if input_enabled:
		input_dir = Input.get_vector("cam_left", "cam_right", "cam_up", "cam_down")
		input_dir += _edge_pan_vector()
	if input_dir != Vector2.ZERO:
		follow_target = null
		_manual_until_ms = Time.get_ticks_msec() + 6000
		var forward := -global_transform.basis.z
		forward.y = 0.0
		forward = forward.normalized()
		var right := global_transform.basis.x
		right.y = 0.0
		right = right.normalized()
		var speed := pan_speed * (0.5 + _target_zoom / zoom_max)
		_target_pos += (right * input_dir.x - forward * input_dir.y) * speed * delta
	elif follow_target and is_instance_valid(follow_target):
		_target_pos = Vector3(follow_target.global_position.x, 0.0, follow_target.global_position.z)
	elif command_view and Time.get_ticks_msec() > _manual_until_ms:
		_direct_shot()

	_target_pos.x = clampf(_target_pos.x, map_bounds_min.x, map_bounds_max.x)
	_target_pos.z = clampf(_target_pos.z, map_bounds_min.y, map_bounds_max.y)

	var t := 1.0 - exp(-lerp_weight * delta)
	# The broadcast drift is slow and floaty; manual control stays snappy.
	var tp := t if not command_view or Time.get_ticks_msec() <= _manual_until_ms or follow_target else 1.0 - exp(-1.4 * delta)
	global_position = global_position.lerp(_target_pos, tp)
	rotation.y = lerp_angle(rotation.y, _target_yaw, t)
	spring_arm.spring_length = lerpf(spring_arm.spring_length, _target_zoom, tp)
	_apply_pitch()
	_update_roof_occlusion()

func _apply_pitch() -> void:
	if command_view:
		spring_arm.rotation_degrees.x = -COMMAND_PITCH
		return
	var z := inverse_lerp(zoom_min, zoom_max, spring_arm.spring_length)
	spring_arm.rotation_degrees.x = -lerpf(pitch_close_deg, pitch_far_deg, clampf(z, 0.0, 1.0))

func _edge_pan_vector() -> Vector2:
	var vp := get_viewport()
	if vp == null or not DisplayServer.window_is_focused():
		return Vector2.ZERO
	var m := vp.get_mouse_position()
	var size := vp.get_visible_rect().size
	if m.x < 0 or m.y < 0 or m.x > size.x or m.y > size.y:
		return Vector2.ZERO
	var v := Vector2.ZERO
	if m.x <= edge_pan_margin:
		v.x = -1.0
	elif m.x >= size.x - edge_pan_margin:
		v.x = 1.0
	if m.y <= edge_pan_margin:
		v.y = -1.0
	elif m.y >= size.y - edge_pan_margin:
		v.y = 1.0
	return v

func focus_on_point(world_pos: Vector3, zoom_distance: float = 9.0) -> void:
	_target_pos = Vector3(world_pos.x, 0.0, world_pos.z)
	_target_zoom = clampf(zoom_distance * (2.6 if command_view else 1.0), zoom_min, zoom_max)
	_manual_until_ms = Time.get_ticks_msec() + 5000

## Frames everyone still in play, leaning toward where the paint is flying.
func _direct_shot() -> void:
	var pts: Array[Vector3] = []
	var hot := Vector3.ZERO
	var hot_n := 0.0
	for n in get_tree().get_nodes_in_group("squad_agents"):
		var a := n as SquadAgent
		if a == null or a.is_eliminated:
			continue
		pts.append(a.global_position)
		if a.burst_remaining > 0 or a.suppression > 0.3 or a.camo_level > 0.3:
			hot += a.global_position
			hot_n += 1.0
	if pts.is_empty():
		return
	var lo := pts[0]
	var hi := pts[0]
	for p in pts:
		lo = Vector3(minf(lo.x, p.x), 0, minf(lo.z, p.z))
		hi = Vector3(maxf(hi.x, p.x), 0, maxf(hi.z, p.z))
	var centre := (lo + hi) * 0.5
	if hot_n > 0.0:
		centre = centre.lerp(hot / hot_n, 0.35)
	_target_pos = Vector3(centre.x, 0.0, centre.z)
	var radius := maxf(10.0, (hi - lo).length() * 0.5 + 6.0)
	_target_zoom = clampf(radius / tan(deg_to_rad(COMMAND_FOV * 0.5)) * 0.9, COMMAND_DIST_MIN, COMMAND_DIST_MAX)

## Fades every tall occluder (layer 4) between the camera and the focus point,
## using a per-mesh duplicated material so shared base materials are untouched.
func _update_roof_occlusion() -> void:
	var world := get_world_3d()
	if world == null:
		return
	var space_state := world.direct_space_state
	var from := camera.global_position
	var to := global_position + Vector3.UP * 1.2
	var active_occluders := {}
	var exclude: Array[RID] = []
	for i in 6:
		var query := PhysicsRayQueryParameters3D.create(from, to, GameState.LAYER_OCCLUDER, exclude)
		var hit := space_state.intersect_ray(query)
		if hit.is_empty():
			break
		var collider: Object = hit["collider"]
		exclude.append(hit["rid"])
		if collider is Node:
			for mesh in _find_mesh_instances(collider as Node):
				var id := mesh.get_instance_id()
				active_occluders[id] = mesh
				if not _faded_meshes.has(id):
					var mat := mesh.get_active_material(0)
					var original := mesh.material_override
					if mat is ShaderMaterial:
						var sdup := (mat as ShaderMaterial).duplicate() as ShaderMaterial
						sdup.set_shader_parameter("fade", 0.3) # dithered, no sorting issues
						mesh.material_override = sdup
						_faded_meshes[id] = [mesh, original]
					elif mat is BaseMaterial3D:
						var dup := (mat as BaseMaterial3D).duplicate() as BaseMaterial3D
						dup.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
						dup.albedo_color.a = 0.28
						mesh.material_override = dup
						_faded_meshes[id] = [mesh, original]
	for id in _faded_meshes.keys():
		if not active_occluders.has(id):
			var entry: Array = _faded_meshes[id]
			var m: MeshInstance3D = entry[0]
			if is_instance_valid(m):
				m.material_override = entry[1] # restore the mesh's own material, not null
			_faded_meshes.erase(id)

func _find_mesh_instances(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if node is MeshInstance3D:
		out.append(node as MeshInstance3D)
	for child in node.get_children():
		if child is MeshInstance3D:
			out.append(child as MeshInstance3D)
	return out

## Picks the squad agent under the mouse cursor, if any.
func pick_agent(screen_pos: Vector2) -> SquadAgent:
	var from := camera.project_ray_origin(screen_pos)
	var dir := camera.project_ray_normal(screen_pos)
	var best: SquadAgent = null
	var best_d := 1.2
	for n in get_tree().get_nodes_in_group("squad_agents"):
		var a := n as SquadAgent
		var center := a.global_position + Vector3.UP * 0.9
		var to_c := center - from
		var along := to_c.dot(dir)
		if along <= 0.0:
			continue
		var perp := (to_c - dir * along).length()
		if perp < best_d:
			best_d = perp
			best = a
	return best
