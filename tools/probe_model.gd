extends SceneTree
# Dev probe: prints size and animation list of an imported character model.
# Run: godot --headless --path . --script res://tools/probe_model.gd

func _init() -> void:
	var ps := load("res://assets/characters/character-a.glb") as PackedScene
	var inst := ps.instantiate()
	root.add_child(inst)
	_dump(inst, 0)
	var ap := inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if ap:
		print("ANIMS: ", ap.get_animation_list())
	var aabb := AABB()
	for mi in inst.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		aabb = aabb.merge(m.global_transform * m.get_aabb())
	print("AABB: ", aabb)
	quit()

func _dump(n: Node, depth: int) -> void:
	if depth > 4:
		return
	print("  ".repeat(depth), n.name, " <", n.get_class(), ">")
	for c in n.get_children():
		_dump(c, depth + 1)
