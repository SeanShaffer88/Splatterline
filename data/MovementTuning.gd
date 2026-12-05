extends Resource
class_name MovementTuning
## Every number that shapes how a player moves and how the body poses while
## doing it. One shared instance drives all players (gameplay stays fair); save
## a copy as res://data/movement_tuning.tres to tune without touching code.
##
## Units: metres, seconds, degrees. "Rate" values are exponential blend speeds
## (higher = snappier, ~3/rate seconds to settle).

const TRES_PATH := "res://data/movement_tuning.tres"
static var _shared: MovementTuning = null

static func shared() -> MovementTuning:
	if _shared == null:
		_shared = load(TRES_PATH) as MovementTuning if ResourceLoader.exists(TRES_PATH) else MovementTuning.new()
	return _shared

@export_group("Locomotion physics")
## Ground acceleration while speeding up (m/s²). A breakout from the gate takes
## about speed / accel seconds to hit full pace.
@export var accel: float = 26.0
## Braking (m/s²) when stopping or turning into a lower speed.
@export var decel: float = 34.0
## Short shuffles at a bunker (stepping out to snap-shoot, tucking back) are
## explosive: a peek only lasts about half a second, so they use this instead.
@export var peek_accel: float = 120.0
## How fast the upper body swings onto a new aim or heading.
@export var turn_rate: float = 10.0
## Turning is slower at full sprint (multiplier on turn_rate).
@export var sprint_turn_mult: float = 1.0

@export_group("Gait")
## Distance covered per full stride cycle (two steps) walking / sprinting.
@export var stride_walk: float = 1.05
@export var stride_sprint: float = 2.1
@export var step_height: float = 0.11
## Extra swing-foot lift at full sprint (knee drive).
@export var knee_drive: float = 0.12
## Forward torso lean at full sprint.
@export var sprint_lean_deg: float = 16.0
## Free-arm pump amplitude while sprinting (m of hand travel).
@export var arm_pump: float = 0.2
@export var bob: float = 0.035
## How far the hips may twist away from the aim before the legs switch to a
## backpedal (degrees). Between this and 180-this the player side-steps.
@export var hip_twist_deg: float = 70.0
## Standing still, the feet re-plant with a pivot step when the upper body
## has turned this far away from them.
@export var pivot_step_deg: float = 45.0
@export var pivot_step_time: float = 0.24
## Upper-body twist limit relative to the hips (chest stays on target).
@export var aim_yaw_limit_deg: float = 75.0

@export_group("Stance")
@export var stand_hip: float = 0.84
@export var crouch_hip: float = 0.4
@export var crawl_hip: float = 0.6
@export var kneel_peek_hip: float = 0.6
## Torso hunch while tucked behind cover.
@export var crouch_lean_deg: float = 46.0
## Side lean when peeking around a bunker edge (spine roll + hip shift).
@export var lean_roll_deg: float = 14.0
@export var lean_shift: float = 0.1
@export var stance_rate: float = 11.0

@export_group("Slide and dive")
## Slide entry speed as a multiple of the run speed, then friction bleeds it off.
@export var slide_boost: float = 1.4
@export var slide_friction: float = 8.5
@export var slide_min_mult: float = 0.85
@export var slide_time: float = 0.5
## Time to come up out of a slide/dive into a shooting crouch.
@export var slide_recover: float = 0.35
## Chance to dive instead of slide when entering cover under fire.
@export var dive_chance: float = 0.55
@export var dive_min_suppression: float = 0.3

@export_group("Aim and recoil")
## Ready (low) to shouldered (aimed) blend speed.
@export var aim_rate: float = 14.0
## Per-shot marker kick back along the barrel (m) and muzzle climb (deg).
@export var recoil_kick: float = 0.05
@export var recoil_climb_deg: float = 7.0
@export var recoil_spring: float = 260.0
@export var recoil_damp: float = 24.0

@export_group("Hits")
@export var flinch_deg: float = 14.0
@export var flinch_spring: float = 150.0
@export var flinch_damp: float = 13.0
## Eliminated: stagger in place this long, then walk off with the marker up.
@export var elim_stagger: float = 0.55
@export var walkoff_speed: float = 2.4

@export_group("Joint limits")
## Smallest inside angle an elbow / knee may fold to, and how straight it may
## get (fraction of full reach), so limbs never hyperextend or fold through.
@export var elbow_min_deg: float = 28.0
@export var knee_min_deg: float = 22.0
@export var limb_max_reach: float = 0.985
@export var spine_pitch_min_deg: float = -35.0
@export var spine_pitch_max_deg: float = 85.0
@export var spine_roll_max_deg: float = 25.0
@export var neck_yaw_max_deg: float = 60.0
@export var neck_pitch_max_deg: float = 55.0
