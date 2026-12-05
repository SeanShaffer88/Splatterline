extends Node3D
class_name CharacterRig
## The articulated body of one player: a parent-child joint hierarchy, posed
## each frame from a PoseController.RigPose with analytic two-bone IK.
##
##   Pelvis
##   ├─ Spine (torso) ─ Neck ─ Head
##   │   ├─ Shoulder.L/R ─ UpperArm ─ Forearm (elbow) ─ Hand (wrist)
##   │   ├─ MarkerFrame   marker body, hopper, tank (hands are solved onto it)
##   │   └─ Pack          pod pack on the back
##   └─ Hip.L/R ─ Thigh ─ Shin (knee) ─ Foot (ankle)
##
## The Kenney character GLBs are rigid parts with no skeleton, so the rig keeps
## their head, torso, forearm (with hand) and shin (with shoe) meshes, reparents
## them onto the joints, and adds kit-coloured upper arms, thighs, hips, gloves
## and toes. Every elbow and knee is solved inside joint limits (MovementTuning:
## elbow_min_deg, knee_min_deg, limb_max_reach), so limbs never hyperextend or
## fold through themselves, and the bend always goes toward its pole.
##
## Rig space = the agent's local space: feet at the origin, -Z forward, +X right.

const LIMB_SHADER := preload("res://assets/shaders/limb.gdshader")

const UPPER_ARM := 0.28
const FOREARM := 0.3
const THIGH := 0.42
const SHIN := 0.42
const TORSO_H := 0.52
const HEAD_H := 0.33
const SPINE_UP := 0.05
const HIP_OFF := Vector3(0.11, -0.03, 0.0)
const SHOULDER_OFF := Vector3(0.2, 0.44, 0.02)
const SIDE := [-1.0, 1.0] # index 0 = left (-X), 1 = right (+X)

static var _limb_mats: Dictionary = {}

var tuning: MovementTuning
var pelvis: Node3D
var spine: Node3D
var neck: Node3D
var head: Node3D
var marker_frame: Node3D
var pack: Node3D
var shoulder: Array[Node3D] = []
var upper_arm: Array[Node3D] = []
var forearm: Array[Node3D] = []
var hand: Array[Node3D] = []
var hip: Array[Node3D] = []
var thigh: Array[Node3D] = []
var shin: Array[Node3D] = []
var foot: Array[Node3D] = []
## Every mesh of the body (for camo / finish instance uniforms).
var meshes: Array[MeshInstance3D] = []
## The subset using the Kenney kit shader (only when a team kit is applied).
var kit_meshes: Array[MeshInstance3D] = []

func _init(p_tuning: MovementTuning = null) -> void:
	name = "Rig"
	tuning = p_tuning if p_tuning else MovementTuning.shared()

# ------------------------------------------------------------------ build

func build(scene: PackedScene, kit_idx: int, team_color: Color) -> void:
	_make_joints()
	var parts := {}
	if scene:
		var inst := scene.instantiate() as Node3D
		if kit_idx >= 0:
			ArtStyle.apply_kit(inst, kit_idx)
		for part_name in ["torso", "head", "arm-left", "arm-right", "leg-left", "leg-right"]:
			var src := inst.find_child(part_name, true, false)
			var mi := src as MeshInstance3D
			if mi == null and src:
				var found := src.find_children("*", "MeshInstance3D", true, false)
				mi = found[0] as MeshInstance3D if not found.is_empty() else null
			if mi and mi.mesh:
				var mat: Material = mi.material_override if mi.material_override else mi.get_active_material(0)
				parts[part_name] = [mi.mesh, mat, mi.get_aabb()]
		inst.free()
	var kit := ArtStyle.kit(kit_idx) if kit_idx >= 0 else {
		"primary": team_color, "secondary": team_color.darkened(0.65), "accent": Color.WHITE}
	var primary: Color = kit["primary"]
	var secondary: Color = kit["secondary"]
	var dark := Color(0.09, 0.09, 0.1)
	var skin := Color("#E0B48C")
	var kenney := kit_idx >= 0
	# Torso and head (bottom-anchored), forearms and shins (top-anchored).
	_part_or_box(spine, parts.get("torso"), Vector3(0.46, TORSO_H, 0.35), false, primary, team_color, kenney)
	_part_or_box(head, parts.get("head"), Vector3(HEAD_H, HEAD_H, HEAD_H), false, skin, team_color, kenney)
	for i in 2:
		var arm_key := "arm-left" if i == 0 else "arm-right"
		var leg_key := "leg-left" if i == 0 else "leg-right"
		_part_or_box(forearm[i], parts.get(arm_key), Vector3(0.12, FOREARM, 0.12), true, primary, team_color, kenney)
		_part_or_box(shin[i], parts.get(leg_key), Vector3(0.168, SHIN, 0.168), true, secondary, team_color, kenney)
		_box(upper_arm[i], Vector3(0.115, UPPER_ARM, 0.115), Vector3(0, -UPPER_ARM * 0.5, 0), primary, team_color)
		_box(thigh[i], Vector3(0.165, THIGH, 0.165), Vector3(0, -THIGH * 0.5, 0), secondary, team_color)
		_box(hand[i], Vector3(0.095, 0.09, 0.105), Vector3.ZERO, dark, team_color) # glove
		_box(foot[i], Vector3(0.13, 0.07, 0.17), Vector3(0, 0.035, -0.07), dark, team_color) # toe cap
	_box(pelvis, Vector3(0.34, 0.17, 0.24), Vector3(0, -0.01, 0), secondary, team_color)

func _make_joints() -> void:
	pelvis = _joint(self, "Pelvis")
	spine = _joint(pelvis, "Spine")
	neck = _joint(spine, "Neck")
	head = _joint(neck, "Head")
	head.position = Vector3(0, 0.02, 0)
	marker_frame = _joint(spine, "MarkerFrame")
	pack = _joint(spine, "Pack")
	pack.position = Vector3(0, 0.3, 0.24)
	for i in 2:
		var s := "L" if i == 0 else "R"
		var sh := _joint(spine, "Shoulder." + s)
		sh.position = Vector3(SIDE[i] * SHOULDER_OFF.x, SHOULDER_OFF.y, SHOULDER_OFF.z)
		shoulder.append(sh)
		var ua := _joint(sh, "UpperArm." + s)
		upper_arm.append(ua)
		var fa := _joint(ua, "Forearm." + s)
		fa.position = Vector3(0, -UPPER_ARM, 0)
		forearm.append(fa)
		var hd := _joint(fa, "Hand." + s)
		hd.position = Vector3(0, -FOREARM, 0)
		hand.append(hd)
		var hp := _joint(pelvis, "Hip." + s)
		hp.position = Vector3(SIDE[i] * HIP_OFF.x, HIP_OFF.y, HIP_OFF.z)
		hip.append(hp)
		var th := _joint(hp, "Thigh." + s)
		thigh.append(th)
		var sn := _joint(th, "Shin." + s)
		sn.position = Vector3(0, -THIGH, 0)
		shin.append(sn)
		var ft := _joint(sn, "Foot." + s)
		ft.position = Vector3(0, -SHIN, 0)
		foot.append(ft)

func _joint(parent: Node3D, joint_name: String) -> Node3D:
	var n := Node3D.new()
	n.name = joint_name
	parent.add_child(n)
	return n

## Places a Kenney part on a joint, scaled to `size` and anchored by its top
## (limbs hanging from the joint) or bottom (torso, head). The glTF faces +Z,
## the rig faces -Z, hence the half turn.
func _part_or_box(parent: Node3D, data: Variant, size: Vector3, anchor_top: bool, col: Color, rim: Color, is_kit: bool) -> void:
	if data == null:
		_box(parent, size, Vector3(0, -size.y * 0.5 if anchor_top else size.y * 0.5, 0), col, rim)
		return
	var arr: Array = data
	var bb: AABB = arr[2]
	var sc := Vector3(size.x / maxf(bb.size.x, 0.001), size.y / maxf(bb.size.y, 0.001), size.z / maxf(bb.size.z, 0.001))
	var b := Basis(Vector3.UP, PI) * Basis.from_scale(sc)
	var c := bb.get_center()
	var anchor := Vector3(c.x, bb.end.y if anchor_top else bb.position.y, c.z)
	var mi := MeshInstance3D.new()
	mi.mesh = arr[0]
	mi.material_override = arr[1]
	mi.transform = Transform3D(b, -(b * anchor))
	mi.layers = 2
	parent.add_child(mi)
	meshes.append(mi)
	if is_kit:
		kit_meshes.append(mi)

func _box(parent: Node3D, size: Vector3, pos: Vector3, col: Color, rim: Color) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = limb_material(col, rim)
	mi.position = pos
	mi.layers = 2
	parent.add_child(mi)
	meshes.append(mi)

static func limb_material(col: Color, rim: Color) -> ShaderMaterial:
	var key := col.to_html() + rim.to_html()
	if _limb_mats.has(key):
		return _limb_mats[key]
	var m := ShaderMaterial.new()
	m.shader = LIMB_SHADER
	m.set_shader_parameter("base_color", col)
	m.set_shader_parameter("rim_color", rim)
	_limb_mats[key] = m
	return m

## Puts gear (marker body/hopper/tank, pod pack) on the rig's carry points.
func attach_marker(node: Node3D) -> void:
	if node.get_parent():
		node.get_parent().remove_child(node)
	marker_frame.add_child(node)
	node.transform = Transform3D.IDENTITY

func attach_pack(node: Node3D) -> void:
	if node.get_parent():
		node.get_parent().remove_child(node)
	pack.add_child(node)
	node.transform = Transform3D.IDENTITY

# ------------------------------------------------------------------ pose

## Chest frame in rig space for a pelvis transform and spine rotation (shared
## with PoseController so it can place the marker before the arms are solved).
static func chest_xf(pelvis_xf: Transform3D, spine_basis: Basis) -> Transform3D:
	return pelvis_xf * Transform3D(spine_basis, Vector3(0, SPINE_UP, 0))

func apply(p: PoseController.RigPose) -> void:
	var t := tuning
	pelvis.transform = p.pelvis
	spine.transform = Transform3D(p.spine_basis, Vector3(0, SPINE_UP, 0))
	var xs := p.pelvis * spine.transform
	neck.transform = Transform3D(p.neck_basis, Vector3(0, TORSO_H, 0))
	marker_frame.transform = xs.affine_inverse() * p.marker
	var elbow_min := deg_to_rad(t.elbow_min_deg)
	var knee_min := deg_to_rad(t.knee_min_deg)
	for i in 2:
		# Arm: shoulder → elbow → wrist, elbow bending toward its pole.
		var xsh := xs * shoulder[i].transform
		var arm := solve_two_bone(xsh.origin, p.hands[i], UPPER_ARM, FOREARM, p.elbow_poles[i], elbow_min, t.limb_max_reach)
		var xua := Transform3D(bone_basis(arm[0] - xsh.origin, p.elbow_poles[i]), xsh.origin)
		upper_arm[i].transform = xsh.affine_inverse() * xua
		var xfa := Transform3D(bone_basis(arm[1] - arm[0], p.elbow_poles[i]), arm[0])
		forearm[i].transform = xua.affine_inverse() * xfa
		hand[i].transform = xfa.affine_inverse() * Transform3D(p.hand_bases[i], arm[1])
		# Leg: hip → knee → ankle, knee bending toward its pole.
		var xh := p.pelvis * hip[i].transform
		var leg := solve_two_bone(xh.origin, p.feet[i], THIGH, SHIN, p.knee_poles[i], knee_min, t.limb_max_reach)
		var xth := Transform3D(bone_basis(leg[0] - xh.origin, -p.knee_poles[i]), xh.origin)
		thigh[i].transform = xh.affine_inverse() * xth
		var xsn := Transform3D(bone_basis(leg[1] - leg[0], -p.knee_poles[i]), leg[0])
		shin[i].transform = xth.affine_inverse() * xsn
		foot[i].transform = xsn.affine_inverse() * Transform3D(p.foot_bases[i], leg[1])

## Analytic two-bone IK. Returns [mid joint, end] for a chain of lengths a, b
## from `root` toward `target`, bending toward the `pole` direction. Reach is
## clamped between the most-folded allowed angle and limb_max_reach of full
## extension: that is the joint-limit guarantee.
static func solve_two_bone(root: Vector3, target: Vector3, a: float, b: float, pole: Vector3, min_inner: float, max_reach: float) -> PackedVector3Array:
	var to := target - root
	var d := to.length()
	var dir := to / d if d > 0.0001 else Vector3.DOWN
	var d_min := sqrt(maxf(a * a + b * b - 2.0 * a * b * cos(min_inner), 0.0001))
	d = clampf(d, d_min, (a + b) * max_reach)
	var cos_a := clampf((a * a + d * d - b * b) / (2.0 * a * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var bend := pole - dir * pole.dot(dir)
	if bend.length_squared() < 0.000001:
		bend = dir.cross(Vector3.RIGHT if absf(dir.x) < 0.9 else Vector3.FORWARD)
	bend = bend.normalized()
	var mid := root + (dir * cos_a + bend * sin_a) * a
	return PackedVector3Array([mid, root + dir * d])

## Basis for a bone that hangs along its local -Y toward `dir`, with its local
## +Z turned toward `z_hint` (the side the joint folds to).
static func bone_basis(dir: Vector3, z_hint: Vector3) -> Basis:
	var y := -dir.normalized() if dir.length_squared() > 0.000001 else Vector3.UP
	var x := y.cross(z_hint)
	if x.length_squared() < 0.000001:
		x = y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT)
	x = x.normalized()
	return Basis(x, y, x.cross(y))
