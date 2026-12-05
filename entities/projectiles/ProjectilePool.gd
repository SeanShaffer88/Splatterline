extends Node3D
class_name ProjectilePool
## Pre-allocates paintballs at match start so firing never allocates.

@export var pool_size: int = 400

var agents: Array[SquadAgent] = []
var decal_pool: SplatterDecalPool = null
var paint_map: PaintMap = null
var _balls: Array[Paintball] = []
var _cursor: int = 0
var _materials: Dictionary = {} # Color -> Material

func _ready() -> void:
	add_to_group("paintball_pool")
	for i in pool_size:
		var b := Paintball.new()
		b.pool = self
		add_child(b)
		_balls.append(b)

func fire(start_pos: Vector3, dir: Vector3, speed: float, team_id: int, color: Color, shooter: SquadAgent, brittleness: float) -> void:
	# Prefer an idle ball; if every ball is in flight, recycle the oldest.
	var ball: Paintball = null
	for i in _balls.size():
		var b := _balls[(_cursor + i) % _balls.size()]
		if not b.active:
			ball = b
			_cursor = (_cursor + i + 1) % _balls.size()
			break
	if ball == null:
		ball = _balls[_cursor]
		_cursor = (_cursor + 1) % _balls.size()
	ball.activate(start_pos, dir, speed, team_id, color, shooter, brittleness, _material_for(color))

func clear_all() -> void:
	for b in _balls:
		if b.active:
			b._deactivate()

func active_count() -> int:
	var n := 0
	for b in _balls:
		if b.active:
			n += 1
	return n

func _material_for(color: Color) -> Material:
	if not _materials.has(color):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.emission_enabled = true
		m.emission = color
		m.emission_energy_multiplier = 0.6
		m.roughness = 0.3
		_materials[color] = m
	return _materials[color]
