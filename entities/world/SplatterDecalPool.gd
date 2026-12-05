extends Node3D
class_name SplatterDecalPool
## Ring buffer of paint splat decals. Splats persist for the whole match, so
## contested chokepoints visibly build up thick layers of paint.

## Kept under Forward+'s clustered-element cap (512 decals + lights per view by
## default): older ground paint lives on in the floor shader via the PaintMap.
@export var max_decals: int = 420
@export var splat_textures: Array[Texture2D] = []

var _pool: Array[Decal] = []
var _team: PackedInt32Array = PackedInt32Array() # paint owner per decal (-1 = solvent wash)
var _cursor: int = 0
var _wet_orm: Texture2D
var active_count: int = 0

func _ready() -> void:
	add_to_group("splatter_pool")
	if splat_textures.is_empty():
		splat_textures = SplatterDecalPool.generate_splat_textures(4, 128)
	# Fresh paint is wet and glossy: low roughness through the ORM channel
	# (the albedo alpha masks it to the splat shape).
	var orm := Image.create(4, 4, false, Image.FORMAT_RGB8)
	orm.fill(Color(1.0, 0.12, 0.0))
	_wet_orm = ImageTexture.create_from_image(orm)
	for i in range(max_decals):
		var d := Decal.new()
		d.size = Vector3(0.28, 0.3, 0.28)
		d.cull_mask = 1 # world render layer only; agents are on layer 2
		d.normal_fade = 0.35
		d.upper_fade = 0.15
		d.lower_fade = 0.15
		d.visible = false
		d.texture_orm = _wet_orm
		add_child(d)
		_pool.append(d)
	_team.resize(max_decals)
	_team.fill(-1)

func spawn_splat(world_pos: Vector3, normal: Vector3, team_color: Color, scale_mult: float = 1.0, team: int = -1) -> void:
	if _pool.is_empty():
		return
	_team[_cursor] = team
	var decal := _pool[_cursor]
	_cursor = (_cursor + 1) % _pool.size()
	active_count = mini(active_count + 1, _pool.size())

	var n := normal.normalized() if normal.length_squared() > 0.001 else Vector3.UP
	# Decals project along their local -Y, so build a basis whose Y is the surface normal.
	var ref := Vector3.FORWARD if absf(n.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT
	var x := ref.cross(n).normalized()
	var z := x.cross(n).normalized()
	var b := Basis(x, n, z).rotated(n, randf_range(0.0, TAU))
	decal.global_transform = Transform3D(b, world_pos)

	var base_size := randf_range(0.18, 0.34) * scale_mult
	decal.size = Vector3(base_size, 0.3, base_size * randf_range(0.8, 1.15))
	decal.modulate = team_color.lerp(team_color.lightened(0.15), randf())
	decal.albedo_mix = 1.0
	decal.texture_albedo = splat_textures[randi() % splat_textures.size()]
	decal.visible = true

## Solvent: dissolves the other team's splats in a radius and leaves a faint wet wash.
func strip_paint(world_pos: Vector3, radius: float, solvent_team: int) -> void:
	var r2 := radius * radius
	for i in _pool.size():
		var d := _pool[i]
		if d.visible and _team[i] >= 0 and _team[i] != solvent_team and d.global_position.distance_squared_to(world_pos) < r2:
			d.visible = false
	spawn_splat(world_pos, Vector3.UP, Color(0.82, 0.94, 1.0, 0.35), radius * 2.2, -1)

## Paintstorm foam: hides every team splat under it, no wash left behind.
func scrub(world_pos: Vector3, radius: float) -> void:
	var r2 := radius * radius
	for i in _pool.size():
		var d := _pool[i]
		if d.visible and _team[i] >= 0 and d.global_position.distance_squared_to(world_pos) < r2:
			d.visible = false

func clear_all() -> void:
	for d in _pool:
		d.visible = false
	_cursor = 0
	active_count = 0

## Procedural splat masks: an irregular blob, satellite droplets and a few streaks.
static func generate_splat_textures(count: int, res: int) -> Array[Texture2D]:
	var out: Array[Texture2D] = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 7741
	for v in count:
		var img := Image.create(res, res, false, Image.FORMAT_RGBA8)
		img.fill(Color(1, 1, 1, 0))
		var c := Vector2(res, res) * 0.5
		var radius := res * 0.27
		var harmonics: Array[Vector3] = [] # (freq, amp, phase)
		for h in 6:
			harmonics.append(Vector3(rng.randi_range(2, 9), rng.randf_range(0.03, 0.16), rng.randf_range(0.0, TAU)))
		var drops: Array[Vector3] = [] # (x, y, r)
		for k in rng.randi_range(6, 12):
			var a := rng.randf_range(0.0, TAU)
			var dist := rng.randf_range(radius * 1.15, res * 0.47)
			drops.append(Vector3(c.x + cos(a) * dist, c.y + sin(a) * dist, rng.randf_range(1.5, res * 0.045)))
		var streaks: Array[Vector3] = [] # (angle, length, width)
		for k in rng.randi_range(2, 5):
			streaks.append(Vector3(rng.randf_range(0.0, TAU), rng.randf_range(radius * 1.1, res * 0.48), rng.randf_range(1.5, 3.5)))
		for y in res:
			for x in res:
				var p := Vector2(x + 0.5, y + 0.5) - c
				var ang := atan2(p.y, p.x)
				var r_edge := radius
				for hm in harmonics:
					r_edge += radius * hm.y * sin(hm.x * ang + hm.z)
				var alpha := clampf((r_edge - p.length()) / 1.5, 0.0, 1.0)
				for d in drops:
					alpha = maxf(alpha, clampf((d.z - Vector2(x, y).distance_to(Vector2(d.x, d.y))) / 1.2, 0.0, 1.0))
				for s in streaks:
					var dir := Vector2(cos(s.x), sin(s.x))
					var along := p.dot(dir)
					if along > 0.0 and along < s.y:
						var perp := absf(p.cross(dir))
						var w := s.z * (1.0 - along / s.y)
						alpha = maxf(alpha, clampf((w - perp) / 1.0, 0.0, 1.0))
				if alpha > 0.0:
					var shade := 0.82 + 0.18 * clampf(1.0 - p.length() / (radius * 1.6), 0.0, 1.0)
					img.set_pixel(x, y, Color(shade, shade, shade, alpha))
		img.generate_mipmaps()
		out.append(ImageTexture.create_from_image(img))
	return out
