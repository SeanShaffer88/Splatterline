extends RefCounted
class_name PaintMap
## How much of each team's paint covers every half-metre of the arena
## (ground and bunker faces flattened onto one top-down grid). Every splat
## writes here; Chroma-Camo and the AI read it.
##
## Paint over paint: a team's splat also wipes out part of the other team's
## colour underneath, which is how the AI "paints a camo player out".

const CELL := 0.5
const OVERWRITE := 0.7

var w: int = 0
var h: int = 0
var half_w: float = 0.0
var half_d: float = 0.0
var paint: Array[PackedFloat32Array] = [PackedFloat32Array(), PackedFloat32Array()]
## The same grid as an RG8 image (R = team 0, G = team 1) for the floor shader:
## ground paint is drawn from this, not from thousands of decals.
var rg: PackedByteArray = PackedByteArray()
var dirty: bool = false

func configure(width: float, depth: float) -> void:
	half_w = width * 0.5 + 4.0
	half_d = depth * 0.5 + 4.0
	w = int(ceil(half_w * 2.0 / CELL))
	h = int(ceil(half_d * 2.0 / CELL))
	for t in 2:
		paint[t] = PackedFloat32Array()
		paint[t].resize(w * h)
		paint[t].fill(0.0)
	rg = PackedByteArray()
	rg.resize(w * h * 2)
	rg.fill(0)
	dirty = true

func clear() -> void:
	for t in 2:
		paint[t].fill(0.0)
	rg.fill(0)
	dirty = true

func _sync(i: int) -> void:
	rg[i * 2] = int(paint[0][i] * 255.0)
	rg[i * 2 + 1] = int(paint[1][i] * 255.0)

func _idx(x: int, z: int) -> int:
	return z * w + x

func _cell(p: Vector3) -> Vector2i:
	return Vector2i(int(floor((p.x + half_w) / CELL)), int(floor((p.z + half_d) / CELL)))

## Lays `amount` of a team's paint in a soft disc, painting over the other colour.
func add(pos: Vector3, team: int, amount: float, radius: float) -> void:
	if w == 0 or team < 0 or team > 1:
		return
	_disc(pos, radius, func(i: int, f: float) -> void:
		paint[team][i] = minf(1.0, paint[team][i] + amount * f)
		paint[1 - team][i] = maxf(0.0, paint[1 - team][i] - amount * f * OVERWRITE)
		_sync(i))

## Solvent: dissolves the other team's paint, leaves none of its own.
func strip(pos: Vector3, team: int, amount: float, radius: float) -> void:
	if w == 0 or team < 0 or team > 1:
		return
	_disc(pos, radius, func(i: int, f: float) -> void:
		paint[1 - team][i] = maxf(0.0, paint[1 - team][i] - amount * f)
		_sync(i))

## Paintstorm foam: scrubs both colours.
func wipe(pos: Vector3, amount: float, radius: float) -> void:
	if w == 0:
		return
	_disc(pos, radius, func(i: int, f: float) -> void:
		for t in 2:
			paint[t][i] = maxf(0.0, paint[t][i] - amount * f)
		_sync(i))

func _disc(pos: Vector3, radius: float, fn: Callable) -> void:
	dirty = true
	var c := _cell(pos)
	var r := int(ceil(radius / CELL))
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var x := c.x + dx
			var z := c.y + dz
			if x < 0 or z < 0 or x >= w or z >= h:
				continue
			var d := Vector2(dx, dz).length() * CELL
			if d > radius + CELL * 0.5:
				continue
			fn.call(_idx(x, z), clampf(1.0 - d / (radius + CELL), 0.25, 1.0))

## Net coverage of one team's colour at a point, 0..1 (their paint minus what's on top of it).
func coverage_at(pos: Vector3, team: int) -> float:
	if w == 0:
		return 0.0
	var c := _cell(pos)
	if c.x < 0 or c.y < 0 or c.x >= w or c.y >= h:
		return 0.0
	var i := _idx(c.x, c.y)
	return clampf(paint[team][i] - paint[1 - team][i] * 0.6, 0.0, 1.0)

## Average coverage over a small disc (centre plus a ring of six samples).
func coverage_disc(pos: Vector3, team: int, radius: float) -> float:
	var sum := coverage_at(pos, team) * 2.0
	for k in 6:
		var a := TAU * float(k) / 6.0
		sum += coverage_at(pos + Vector3(cos(a), 0.0, sin(a)) * radius, team)
	return sum / 8.0

## The patch an observer sees behind `target`: a disc a metre past them along the line of sight.
func backdrop(viewer_pos: Vector3, target_pos: Vector3, team: int) -> float:
	var d := target_pos - viewer_pos
	d.y = 0.0
	var dir := d.normalized() if d.length_squared() > 0.01 else Vector3.ZERO
	return coverage_disc(target_pos + dir * 1.0, team, 1.1)
