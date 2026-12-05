extends Node3D
class_name SmokeGrenade
## Thrown smoke: arcs to a point, then blooms into a cloud that blocks
## line of sight (SightBlockers layer) but not paintballs.

const LIFETIME := 11.0
const RADIUS := 3.2

var _age: float = 0.0
var _cloud: Array[MeshInstance3D] = []
var _body: StaticBody3D
var _mat: StandardMaterial3D

static func throw(parent: Node, from: Vector3, to: Vector3) -> SmokeGrenade:
	var g := SmokeGrenade.new()
	parent.add_child(g)
	g.global_position = from
	var can := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.05
	cyl.bottom_radius = 0.05
	cyl.height = 0.14
	can.mesh = cyl
	g.add_child(can)
	var tw := g.create_tween()
	var peak := (from + to) * 0.5 + Vector3.UP * 3.0
	tw.tween_method(func(t: float) -> void:
		var a := from.lerp(peak, t)
		var b := peak.lerp(to, t)
		g.global_position = a.lerp(b, t), 0.0, 1.0, 0.8)
	tw.tween_callback(func() -> void:
		can.queue_free()
		g._bloom())
	return g

func _bloom() -> void:
	Sfx.play_at("smoke", global_position, -2.0)
	_mat = StandardMaterial3D.new()
	_mat.albedo_color = Color(0.85, 0.86, 0.88, 0.0)
	_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	_mat.roughness = 1.0
	for i in 7:
		var mi := MeshInstance3D.new()
		var s := SphereMesh.new()
		var r := randf_range(1.2, 2.0)
		s.radius = r
		s.height = r * 1.6
		mi.mesh = s
		mi.material_override = _mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.position = Vector3(randf_range(-1.6, 1.6), randf_range(0.6, 1.6), randf_range(-1.6, 1.6))
		add_child(mi)
		_cloud.append(mi)
	_body = StaticBody3D.new()
	_body.collision_layer = GameState.LAYER_SIGHT
	_body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = RADIUS
	shape.shape = sph
	shape.position = Vector3.UP * 1.0
	_body.add_child(shape)
	add_child(_body)
	set_process(true)

func _ready() -> void:
	set_process(false)

func _process(delta: float) -> void:
	_age += delta
	var a := 0.0
	if _age < 1.0:
		a = _age
	elif _age < LIFETIME - 2.0:
		a = 1.0
	else:
		a = clampf((LIFETIME - _age) / 2.0, 0.0, 1.0)
	_mat.albedo_color.a = a * 0.6
	for mi in _cloud:
		mi.scale = Vector3.ONE * (0.6 + minf(1.0, _age) * 0.4 + _age * 0.02)
	if _age >= LIFETIME:
		queue_free()
