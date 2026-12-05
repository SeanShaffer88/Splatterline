extends Node
## Slowly drifting arena wind applied to every paintball in flight.

var current_wind: Vector3 = Vector3.ZERO
var max_strength: float = 1.4
var enabled: bool = true

var _target: Vector3 = Vector3.ZERO
var _timer: float = 0.0

func configure(strength: float) -> void:
	max_strength = strength
	enabled = strength > 0.01
	current_wind = Vector3.ZERO
	_target = Vector3.ZERO
	_timer = 0.0

func _physics_process(delta: float) -> void:
	if not enabled:
		current_wind = Vector3.ZERO
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = randf_range(4.0, 9.0)
		var a := randf() * TAU
		_target = Vector3(cos(a), 0.0, sin(a)) * randf_range(0.0, max_strength)
	current_wind = current_wind.lerp(_target, 1.0 - exp(-0.6 * delta))

func describe() -> String:
	var s := current_wind.length()
	if s < 0.25:
		return "Calm"
	var compass := ["E", "SE", "S", "SW", "W", "NW", "N", "NE"]
	var idx := int(round(fposmod(atan2(current_wind.z, current_wind.x), TAU) / (TAU / 8.0))) % 8
	return "%s %.1f m/s" % [compass[idx], s]
