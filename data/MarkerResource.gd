extends Resource
class_name MarkerResource
## Marker (paintball gun) + hopper/pod loadout.

@export var marker_name: String = "Tactical Pro X"
@export var fire_mode: String = "RAMP" # RAMP (10.5 bps ramping) | SEMI
@export var barrel: String = "SHORT" # SHORT | LONG
@export var muzzle_velocity_mps: float = 88.0 # ~288 FPS
@export var fire_rate_bps: float = 10.5
@export var spread_radians: float = 0.028
@export var hopper_capacity: int = 200
@export var starting_pods: int = 3
@export var pod_capacity: int = 140
@export var reload_duration_sec: float = 2.4
@export var paint_brittleness: float = 0.88 # Chance to pop vs bounce on player hit
@export var smoke_grenades: int = 0
@export var move_speed_mult: float = 1.0
@export var ammo: String = "HV" # Loadout.AMMO
@export var tip: String = "NONE" # Loadout.TIPS

## Builds a marker from tactics-board gear picks.
static func build(p_fire_mode: String, p_barrel: String, p_smoke: int, pods: int = 3, p_ammo: String = "HV", p_tip: String = "NONE") -> MarkerResource:
	var m := MarkerResource.new()
	m.fire_mode = p_fire_mode
	m.barrel = p_barrel
	m.smoke_grenades = clampi(p_smoke, 0, 2)
	m.starting_pods = clampi(pods, 2, 4)
	if p_fire_mode == "SEMI":
		m.marker_name = "Semi-Auto Trainer"
		m.fire_rate_bps = 6.5
		m.spread_radians = 0.03
	else:
		m.marker_name = "Ramping Pro X"
		m.fire_rate_bps = 10.5
		m.spread_radians = 0.034
	if p_barrel == "LONG":
		m.spread_radians *= 0.78
		m.muzzle_velocity_mps = 90.0
		m.move_speed_mult = 0.95
	else:
		m.muzzle_velocity_mps = 86.0
	m.ammo = p_ammo if Loadout.AMMO.has(p_ammo) else "HV"
	m.tip = p_tip if Loadout.TIPS.has(p_tip) else "NONE"
	var a := Loadout.get_entry("ammo", m.ammo)
	var t := Loadout.get_entry("tip", m.tip)
	m.muzzle_velocity_mps += float(a["velocity"]) + float(t["velocity"])
	m.spread_radians *= float(a["spread"]) * float(t["spread"])
	m.paint_brittleness = float(a["brittle"])
	return m

func describe() -> String:
	return "%s · %s barrel · %.1f BPS · %d pods · %s" % [marker_name, barrel.capitalize(), fire_rate_bps, starting_pods, Loadout.get_entry("ammo", ammo)["label"]]
