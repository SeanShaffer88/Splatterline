extends Node
## Ballistics calibration: fires volleys at a standing target from several
## ranges and reports hit / elimination rates per ball.
## Run: godot --headless --path . --fixed-fps 60 res://tests/BallisticsTest.tscn

class FakeDirector extends Node:
	var projectile_pool: ProjectilePool
	var arena_depth := 40.0
	func is_live() -> bool:
		return false
	func get_clock() -> float:
		return 0.0

var _hits := 0
var _elims := 0

func _ready() -> void:
	_run.call_deferred()

func _run() -> void:
	var world := Node3D.new()
	add_child(world)
	var ground := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = Vector3(200, 1, 200)
	cs.shape = bs
	cs.position.y = -0.5
	ground.add_child(cs)
	world.add_child(ground)
	var dir := FakeDirector.new()
	world.add_child(dir)
	var pool := ProjectilePool.new()
	world.add_child(pool)
	dir.projectile_pool = pool
	WindManager.configure(0.0)

	var rng := RandomNumberGenerator.new()
	rng.seed = 1
	var prof := PlayerProfile.generate(rng, PlayerProfile.Archetype.SUPPORT, "Shooter", 0.65)
	var shooter := SquadAgent.create(prof, 0, Color.RED, MarkerResource.build("RAMP", "SHORT", 0), 1.0)
	shooter.director = dir
	world.add_child(shooter)
	EventBus.agent_eliminated.connect(func(_v: Node, _k: Node, _p: Vector3, _s: bool) -> void: _elims += 1)
	EventBus.paint_bounced.connect(func(_t: Node, _s: Node, _p: Vector3) -> void: _hits += 1)

	for crouch in [false, true]:
		for dist in [10.0, 20.0, 30.0, 45.0]:
			_hits = 0
			_elims = 0
			var shots := 150
			for i in shots:
				var tprof := PlayerProfile.generate(rng, PlayerProfile.Archetype.SUPPORT, "T%d" % i, 0.6)
				var target := SquadAgent.create(tprof, 1, Color.BLUE, MarkerResource.new(), -1.0)
				world.add_child(target)
				target.global_position = Vector3(dist, 0, 0)
				target.set_physics_process(false)
				target.ai.set_physics_process(false)
				target._set_crouched(crouch)
				pool.agents = [target] as Array[SquadAgent]
				shooter.global_position = Vector3.ZERO
				shooter.fire_cooldown = 0.0
				shooter.hopper_ammo = 200
				shooter.try_fire_at(target.global_position + Vector3.UP * target.stance_height() * 0.72)
				for f in 50:
					await get_tree().physics_frame
					if pool.active_count() == 0:
						break
				target.queue_free()
				await get_tree().process_frame
			print("range %4.0fm %s: hit %.1f%%  eliminated %.1f%% per ball" % [dist, "crouched" if crouch else "standing",
				100.0 * float(_hits + _elims) / shots, 100.0 * float(_elims) / shots])
	get_tree().quit()
