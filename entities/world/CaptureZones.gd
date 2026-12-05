extends Node3D
class_name CaptureZones
## Paint Capture: three painted zones down the middle of the field. A zone
## belongs to whichever team's paint covers more of it, plus a smaller bonus
## for living players standing inside. Each owned zone adds to that team's
## capture meter every second; fill the meter to win the point. Tagging the
## whole other side out still wins.
##
## Because ownership IS paint, the zones are exactly where Chroma-Camo works
## best for the owners and worst for the attackers: defenders crouch in their
## own colour and vanish, attackers have to paint the zone over (or strip it
## with Solvent) before they can even see who is holding it.

const RADIUS := 5.0
const TARGET := 100.0
const TICK_PER_ZONE := 1.0 # meter per second per owned zone
const MAJORITY_BONUS := 0.5 # extra per second when holding 2+ zones
const OWN_MARGIN := 0.08
const PRESENCE := 0.05 # control per living player inside (paint does the real work)
const LOSE_BELOW := 0.04 # an owned zone only goes bare when the owner's paint is nearly gone

var director: MatchDirector
var centers: Array[Vector3] = []
var owner_team: Array[int] = [] # -1 neutral
var control: Array = [] # [c0, c1] per zone, 0..1
var meter: Array[float] = [0.0, 0.0]

var _discs: Array[MeshInstance3D] = []
var _disc_mats: Array[StandardMaterial3D] = []
var _rings: Array[StandardMaterial3D] = []
var _labels: Array[Label3D] = []
var _tick: float = 0.0
const LETTERS := ["A", "B", "C"]

func setup(p_director: MatchDirector) -> void:
	director = p_director
	var d := director.arena_depth
	centers = [Vector3(0, 0, -d * 0.3), Vector3.ZERO, Vector3(0, 0, d * 0.3)]
	owner_team = [-1, -1, -1]
	control = [[0.0, 0.0], [0.0, 0.0], [0.0, 0.0]]
	meter = [0.0, 0.0]
	_build_visuals()

func _build_visuals() -> void:
	for i in centers.size():
		var disc := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = RADIUS
		cyl.bottom_radius = RADIUS
		cyl.height = 0.02
		cyl.radial_segments = 48
		disc.mesh = cyl
		var dm := StandardMaterial3D.new()
		dm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		dm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		dm.albedo_color = Color(1, 1, 1, 0.08)
		disc.material_override = dm
		disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		disc.position = centers[i] + Vector3.UP * 0.035
		add_child(disc)
		_discs.append(disc)
		_disc_mats.append(dm)
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = RADIUS - 0.14
		tm.outer_radius = RADIUS
		tm.rings = 48
		ring.mesh = tm
		var rm := StandardMaterial3D.new()
		rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		rm.albedo_color = Color("#F2F2F2")
		ring.material_override = rm
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ring.position = centers[i] + Vector3.UP * 0.05
		add_child(ring)
		_rings.append(rm)
		var lbl := Label3D.new()
		lbl.text = LETTERS[i]
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.no_depth_test = true
		lbl.fixed_size = true
		lbl.pixel_size = 0.0006
		lbl.font_size = 28
		lbl.outline_size = 12
		lbl.outline_modulate = Color(0, 0, 0, 0.85)
		lbl.position = centers[i] + Vector3.UP * 0.6
		add_child(lbl)
		_labels.append(lbl)

func _physics_process(delta: float) -> void:
	if director == null or not director.is_live():
		return
	_tick -= delta
	if _tick > 0.0:
		return
	_tick = 0.5
	var pm := director.paint_map
	var owned := [0, 0]
	for i in centers.size():
		var c: Vector3 = centers[i]
		for t in 2:
			var paint := (pm.coverage_disc(c, t, RADIUS * 0.45) + pm.coverage_disc(c, t, RADIUS * 0.85)) * 0.5
			var bodies := 0
			for a: SquadAgent in director.teams[t]:
				if not a.is_eliminated and _in_zone(a.global_position, i):
					bodies += 1
			control[i][t] = clampf(paint + bodies * PRESENCE, 0.0, 1.0)
		var prev := owner_team[i]
		var c0: float = control[i][0]
		var c1: float = control[i][1]
		# Hysteresis: the other side has to out-paint the owner, and a zone only
		# goes bare when the owner's paint is nearly gone, so a runner passing
		# through doesn't flip it back and forth.
		var now := prev
		if prev < 0:
			if c0 > c1 + OWN_MARGIN and c0 > 0.1:
				now = 0
			elif c1 > c0 + OWN_MARGIN and c1 > 0.1:
				now = 1
		elif float(control[i][1 - prev]) > float(control[i][prev]) + OWN_MARGIN:
			now = 1 - prev
		elif float(control[i][prev]) < LOSE_BELOW:
			now = -1
		if now != prev:
			owner_team[i] = now
			if now >= 0:
				director.on_objective_event("%s paints zone %s" % [director.team_names[now], LETTERS[i]], now, c)
			else:
				director.on_objective_event("Zone %s is bare again" % LETTERS[i], -1, c)
		if now >= 0:
			owned[now] += 1
		_paint_zone(i)
	for t in 2:
		if owned[t] > 0:
			meter[t] += (TICK_PER_ZONE * owned[t] + (MAJORITY_BONUS if owned[t] >= 2 else 0.0)) * 0.5
	for t in 2:
		if meter[t] >= TARGET:
			meter[t] = TARGET
			director.on_capture_complete(t)
			return

func _paint_zone(i: int) -> void:
	var o := owner_team[i]
	var col := Color("#F2F2F2") if o < 0 else GameState.team_color(director.team_color_idx[o])
	_rings[i].albedo_color = col
	var strength := 0.08 if o < 0 else 0.1 + absf(float(control[i][0]) - float(control[i][1])) * 0.18
	_disc_mats[i].albedo_color = Color(col, strength)
	_labels[i].modulate = col

func _in_zone(p: Vector3, i: int) -> bool:
	return Vector2(p.x - centers[i].x, p.z - centers[i].z).length() <= RADIUS

# ----------------------------------------------------------------- queries

func zone_at(p: Vector3) -> int:
	for i in centers.size():
		if _in_zone(p, i):
			return i
	return -1

func zones_owned(team: int) -> int:
	var n := 0
	for o in owner_team:
		if o == team:
			n += 1
	return n

## Leader by meter (ties: -1). Used when the clock runs out.
func leader() -> int:
	if absf(meter[0] - meter[1]) < 1.0:
		return -1
	return 0 if meter[0] > meter[1] else 1

func status_text() -> String:
	var tags: Array[String] = []
	for i in centers.size():
		var o := owner_team[i]
		tags.append("%s:%s" % [LETTERS[i], "—" if o < 0 else director.team_names[o].left(3).to_upper()])
	return "◼ Paint Capture  %d%% – %d%%   %s" % [int(meter[0]), int(meter[1]), "  ".join(tags)]

func status_team() -> int:
	return leader()

func snapshot() -> Dictionary:
	return {"o": owner_team.duplicate(), "c": control.duplicate(true), "m": meter.duplicate()}

func apply_snapshot(s: Dictionary) -> void:
	owner_team.assign(s["o"] as Array)
	control = (s["c"] as Array).duplicate(true)
	for i in centers.size():
		_paint_zone(i)
