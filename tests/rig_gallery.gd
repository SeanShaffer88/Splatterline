extends Node3D
## Pose gallery: one rig per movement state, side by side, so the articulated
## rig and PoseController blends can be checked by eye. Runs the pose
## controllers for a moment, saves user://shots/rig_gallery.png and quits.
##   godot --path . res://tests/RigGallery.tscn
## Pass `-- --hold` to keep the window open, `-- --variant=c` for another model.

const STATES := [
	"IDLE", "SPRINT", "STRAFE_AIM", "BACKPEDAL_AIM",
	"CROUCH", "KNEEL_AIM", "LEAN_AIM", "RELOAD",
	"SLIDE", "DIVE", "HIT", "WALK_OFF",
]

var _rigs: Array[CharacterRig] = []
var _ctls: Array[PoseController] = []
var _inputs: Array[PoseController.PoseInput] = []
var _labels: Array[Label3D] = []
var _t: float = 0.0
var _shot_done: bool = false

func _ready() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color("#2A3140")
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.6, 0.62, 0.7)
	e.ambient_light_energy = 0.6
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, -35, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(30, 14)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color("#4F8A38")
	ground.material_override = gm
	add_child(ground)
	var cam := Camera3D.new()
	cam.fov = 34.0
	cam.position = Vector3(0, 4.6, 11.5)
	cam.rotation_degrees = Vector3(-17, 0, 0)
	add_child(cam)

	var variant := "a"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--variant="):
			variant = a.split("=")[1]
	var path := "res://assets/characters/character-%s.glb" % variant
	var scene: PackedScene = load(path) if ResourceLoader.exists(path) else null
	var cols := 6
	for i in STATES.size():
		var holder := Node3D.new()
		holder.position = Vector3((i % cols - (cols - 1) * 0.5) * 2.2, 0, (i / cols) * 3.2 - 2.6)
		# Three-quarter view so leg and arm bends read.
		holder.rotation.y = deg_to_rad(145.0)
		add_child(holder)
		var rig := CharacterRig.new()
		holder.add_child(rig)
		rig.build(scene, i % 4, Color.RED)
		_add_marker(rig)
		_rigs.append(rig)
		_ctls.append(PoseController.new())
		_inputs.append(_input_for(STATES[i]))
		var lbl := Label3D.new()
		lbl.text = STATES[i]
		lbl.font_size = 40
		lbl.pixel_size = 0.004
		lbl.outline_size = 10
		lbl.position = Vector3((i % cols - (cols - 1) * 0.5) * 2.2, 2.25, (i / cols) * 3.2 - 2.6 + 0.6)
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		add_child(lbl)
		_labels.append(lbl)

func _add_marker(rig: CharacterRig) -> void:
	var gun := Node3D.new()
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.1, 0.1, 0.12)
	var team := StandardMaterial3D.new()
	team.albedo_color = Color("#E6D819")
	for spec in [[Vector3(0.07, 0.12, 0.55), Vector3(0, 0.04, -0.12), dark], [Vector3(0.16, 0.16, 0.2), Vector3(0, 0.18, -0.02), team], [Vector3(0.08, 0.08, 0.2), Vector3(0, -0.02, 0.2), dark]]:
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = spec[0]
		mi.mesh = bm
		mi.position = spec[1]
		mi.material_override = spec[2]
		gun.add_child(mi)
	rig.add_child(gun)
	rig.attach_marker(gun)
	var pack := MeshInstance3D.new()
	var pb := BoxMesh.new()
	pb.size = Vector3(0.36, 0.3, 0.14)
	pack.mesh = pb
	pack.material_override = team
	rig.add_child(pack)
	rig.attach_pack(pack)

func _input_for(s: String) -> PoseController.PoseInput:
	var inp := PoseController.PoseInput.new()
	inp.run_speed = 7.0
	inp.aim_dir = Vector3(0, -0.05, -1)
	match s:
		"SPRINT":
			inp.velocity = Vector3(0, 0, -7.0)
		"STRAFE_AIM":
			inp.velocity = Vector3(4.0, 0, 0)
			inp.aiming = true
		"BACKPEDAL_AIM":
			inp.velocity = Vector3(0, 0, 3.5)
			inp.aiming = true
		"CROUCH":
			inp.stance = PoseController.Stance.CROUCH
		"KNEEL_AIM":
			inp.stance = PoseController.Stance.KNEEL_PEEK
			inp.aiming = true
		"LEAN_AIM":
			inp.lean = 1.0
			inp.aiming = true
		"RELOAD":
			inp.stance = PoseController.Stance.CROUCH
			inp.reload = 0.3
		"SLIDE":
			inp.velocity = Vector3(0, 0, -8.0)
			inp.stance = PoseController.Stance.CROUCH
			inp.slide = 0.6
		"DIVE":
			inp.velocity = Vector3(0, 0, -8.0)
			inp.stance = PoseController.Stance.CROUCH
			inp.slide = 0.6
			inp.dive = true
		"HIT":
			inp.eliminated = true
		"WALK_OFF":
			inp.eliminated = true
			inp.elim_time = 5.0
			inp.velocity = Vector3(0, 0, -2.4)
	return inp

func _process(delta: float) -> void:
	_t += delta
	for i in _rigs.size():
		var inp := _inputs[i]
		if STATES[i] == "HIT" and _t > 0.85 and _t - delta <= 0.85:
			_ctls[i].flinch(Vector3(0, 0, -1), 2.2)
		if STATES[i] == "KNEEL_AIM" and fmod(_t, 0.25) < delta:
			_ctls[i].kick()
		_rigs[i].apply(_ctls[i].update(minf(delta, 0.05), inp))
	if not _shot_done and _t > 1.0:
		_shot_done = true
		await RenderingServer.frame_post_draw
		DirAccess.make_dir_recursive_absolute("user://shots")
		var img := get_viewport().get_texture().get_image()
		img.save_png("user://shots/rig_gallery.png")
		print("[RigGallery] saved ", ProjectSettings.globalize_path("user://shots/rig_gallery.png"))
		for i in _ctls.size():
			print("  %-14s -> %s" % [STATES[i], _ctls[i].state])
		if not OS.get_cmdline_user_args().has("--hold"):
			get_tree().quit()
