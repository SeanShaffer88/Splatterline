extends RefCounted
class_name PoseController
## Blends what a player is doing into one body pose for CharacterRig.
##
## Upper and lower body are separate layers:
##   * Lower body: the hips turn toward the direction of travel (or away from
##     it to backpedal, or part-way to side-step) and the feet run a gait cycle
##     driven by distance covered, so planted feet don't skate. Standing still,
##     the feet stay planted until the chest has turned pivot_step_deg away,
##     then they re-plant with a quick pivot step instead of spinning in place.
##   * Upper body: the spine twists back onto the aim (within
##     aim_yaw_limit_deg), so a player can run one way and track a target
##     another, and carries the marker in one of four holds: sprint carry
##     (one hand, free arm pumping), low ready, shouldered aim, or reload.
##
## Pose states are not switched but blended continuously (crouch, crawl,
## kneel-peek, lean, run, slide, dive, aim, reload, walk-off), so any
## combination is valid: sprinting while aiming, sliding into a lean, and so on.
## Recoil and hit flinches are damped springs on top.
##
## Every tunable lives in MovementTuning.

enum Stance { STAND, CROUCH, CRAWL, KNEEL_PEEK }
const SIDE := [-1.0, 1.0]

## What the player is doing this frame (agent-local space: -Z forward).
class PoseInput:
	var velocity := Vector3.ZERO
	var run_speed: float = 7.0 # full sprint speed, to normalise the gait
	var stance: int = Stance.STAND
	var lean: float = 0.0 # -1 left .. +1 right (peeking round a bunker edge)
	var aiming: bool = false
	var aim_dir := Vector3.FORWARD # toward the target
	var slide: float = 0.0 # 1 at slide start, counts to 0
	var dive: bool = false
	var reload: float = -1.0 # 0..1 progress, -1 when not reloading
	var eliminated: bool = false
	var elim_time: float = 0.0
	var root_yaw: float = 0.0 # agent world yaw (feet stay planted while it turns)

## Joint targets for CharacterRig, all in rig space.
class RigPose:
	var pelvis := Transform3D()
	var spine_basis := Basis()
	var neck_basis := Basis()
	var marker := Transform3D()
	var hands: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var hand_bases: Array[Basis] = [Basis(), Basis()]
	var elbow_poles: Array[Vector3] = [Vector3.BACK, Vector3.BACK]
	var feet: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var foot_bases: Array[Basis] = [Basis(), Basis()]
	var knee_poles: Array[Vector3] = [Vector3.FORWARD, Vector3.FORWARD]

var tuning: MovementTuning
var pose := RigPose.new()
## Readable name of the dominant blend, for the inspector and debugging.
var state: String = "IDLE"

# Blend weights 0..1
var _crouch: float = 0.0
var _crawl: float = 0.0
var _kneel: float = 0.0
var _aim: float = 0.0
var _lean: float = 0.0
var _run: float = 0.0
var _slide: float = 0.0
var _dive: float = 0.0
var _walkoff: float = 0.0
var _reload: float = 0.0
var _gait_w: float = 0.0
# Lower body
var _phase: float = 0.0
var _hip_yaw: float = 0.0 # hips relative to the chest/root heading
var _hip_world: float = 0.0
var _pivot_t: float = 0.0
var _travel := Vector3.FORWARD
var _slide_dir := Vector3.FORWARD
# Upper body
var _aim_pitch: float = 0.0
# Springs
var _recoil: float = 0.0
var _recoil_v: float = 0.0
var _flinch := Vector2.ZERO # x: pitch back, y: roll right (radians)
var _flinch_v := Vector2.ZERO

func _init(p_tuning: MovementTuning = null) -> void:
	tuning = p_tuning if p_tuning else MovementTuning.shared()

## One shot: kick the marker back and up.
func kick() -> void:
	_recoil_v += tuning.recoil_kick * sqrt(tuning.recoil_spring) * 1.8

## Hit or near miss. `from_local` points from us toward the source; the body
## snaps away from it (hit from the front → rocks back, from the right → left).
func flinch(from_local: Vector3, strength: float = 1.0) -> void:
	var f := Vector2(-from_local.z, -from_local.x)
	if f.length_squared() < 0.0001:
		f = Vector2(1, 0)
	_flinch_v += f.normalized() * deg_to_rad(tuning.flinch_deg) * sqrt(tuning.flinch_spring) * 1.8 * strength

## Advances the blends one step and returns the pose. `snap` jumps straight to
## the target pose (replay scrubbing), skipping springs and smoothing.
func update(delta: float, inp: PoseInput, snap: bool = false) -> RigPose:
	var t := tuning
	if snap:
		delta = 0.0
		_recoil = 0.0
		_recoil_v = 0.0
		_flinch = Vector2.ZERO
		_flinch_v = Vector2.ZERO
	var k := 1.0 if snap else 1.0 - exp(-t.stance_rate * delta)
	var hv := Vector3(inp.velocity.x, 0.0, inp.velocity.z)
	var spd := hv.length()
	var moving := spd > 0.25
	if moving:
		_travel = hv / spd
	_run = lerpf(_run, clampf(spd / maxf(inp.run_speed, 0.1), 0.0, 1.2), 1.0 if snap else 1.0 - exp(-8.0 * delta))
	_gait_w = lerpf(_gait_w, clampf(spd / 0.7, 0.0, 1.0), 1.0 if snap else 1.0 - exp(-12.0 * delta))

	# ---- blend targets
	var walkoff := inp.eliminated
	_crouch = lerpf(_crouch, 1.0 if inp.stance == Stance.CROUCH and not walkoff else 0.0, k)
	_crawl = lerpf(_crawl, 1.0 if inp.stance == Stance.CRAWL and not walkoff else 0.0, k)
	_kneel = lerpf(_kneel, 1.0 if inp.stance == Stance.KNEEL_PEEK and not walkoff else 0.0, k)
	_lean = lerpf(_lean, 0.0 if walkoff else clampf(inp.lean, -1.0, 1.0), k)
	_aim = lerpf(_aim, 1.0 if inp.aiming and not walkoff else 0.0, 1.0 if snap else 1.0 - exp(-t.aim_rate * delta))
	_reload = lerpf(_reload, 1.0 if inp.reload >= 0.0 and not walkoff else 0.0, k)
	var sliding := inp.slide > 0.0 and not walkoff
	if sliding and _slide + _dive < 0.05:
		_slide_dir = _travel
	var in_rate := 1.0 / 0.08
	var out_rate := 1.0 / maxf(t.slide_recover, 0.01)
	_slide = _approach(_slide, 1.0 if sliding and not inp.dive else 0.0, delta * (in_rate if sliding else out_rate), snap)
	_dive = _approach(_dive, 1.0 if sliding and inp.dive else 0.0, delta * (in_rate if sliding else out_rate * 0.7), snap)
	_walkoff = _approach(_walkoff, 1.0 if walkoff else 0.0, delta / 0.45, snap)
	var low := maxf(_slide, _dive)

	# ---- springs (semi-implicit Euler)
	_recoil_v += (-t.recoil_spring * _recoil - t.recoil_damp * _recoil_v) * delta
	_recoil += _recoil_v * delta
	_flinch_v += (-t.flinch_spring * _flinch - t.flinch_damp * _flinch_v) * delta
	_flinch += _flinch_v * delta

	# ---- aim pitch (the root already yaws onto the target)
	var ad := inp.aim_dir.normalized() if inp.aim_dir.length_squared() > 0.0001 else Vector3.FORWARD
	var want_pitch := asin(clampf(ad.y, -1.0, 1.0)) if inp.aiming else 0.0
	_aim_pitch = lerpf(_aim_pitch, clampf(want_pitch, -0.7, 0.7), 1.0 if snap else 1.0 - exp(-10.0 * delta))

	# ---- lower body: hip yaw and gait
	var tw := deg_to_rad(t.hip_twist_deg)
	if moving and low < 0.5:
		var ang := atan2(-_travel.x, -_travel.z)
		var hip_target: float
		if absf(ang) <= tw:
			hip_target = ang # running at or near the aim
		elif absf(ang) >= PI - tw:
			hip_target = wrapf(ang - signf(ang) * PI, -PI, PI) # backpedal, chest stays on target
		else:
			hip_target = clampf(ang, -tw, tw) # side-step
		_hip_yaw = lerp_angle(_hip_yaw, hip_target, 1.0 if snap else 1.0 - exp(-10.0 * delta))
		_pivot_t = 0.0
	else:
		# Feet planted: as the chest turns, the hips stay where they were...
		var planted := wrapf(_hip_world - inp.root_yaw, -PI, PI)
		if _pivot_t <= 0.0 and absf(planted) > deg_to_rad(t.pivot_step_deg) and low < 0.5:
			_pivot_t = t.pivot_step_time # ...until it's too far: pivot step
		if _pivot_t > 0.0:
			_pivot_t -= delta
			_hip_yaw = lerp_angle(planted, 0.0, 1.0 - exp(-16.0 * delta))
			_phase += delta / maxf(t.pivot_step_time, 0.05) * PI
		else:
			_hip_yaw = planted
	if snap:
		_hip_yaw = 0.0
	var lim := deg_to_rad(t.aim_yaw_limit_deg)
	_hip_yaw = clampf(_hip_yaw, -lim, lim)
	_hip_world = wrapf(inp.root_yaw + _hip_yaw, -PI, PI)

	var hunch := maxf(_crouch, _crawl)
	var stride := lerpf(t.stride_walk, t.stride_sprint, clampf(_run, 0.0, 1.0)) * lerpf(1.0, 0.55, hunch)
	if moving and low < 0.5:
		_phase += spd * delta / maxf(stride, 0.1) * TAU
	_phase = fposmod(_phase, TAU * 64.0)
	var q := stride * 0.25
	var stepping := _pivot_t > 0.0
	var lift_h := t.step_height + t.knee_drive * clampf(_run, 0.0, 1.0)
	var hip_b := Basis(Vector3.UP, _hip_yaw)
	var fwd_hips := hip_b * Vector3.FORWARD
	var swing := [0.0, 0.0] # -1..1 fore/aft, for the arm pump
	var feet: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var toe: Array[float] = [0.0, 0.0]
	for i in 2:
		var u := fposmod(_phase + (0.0 if i == 1 else PI), TAU) / TAU
		var along: float
		var lift: float
		if u < 0.5:
			var s := u * 2.0
			along = lerpf(-q, q, smoothstep(0.0, 1.0, s))
			lift = sin(s * PI) * (lift_h if not stepping else t.step_height * 0.7)
		else:
			along = lerpf(q, -q, (u - 0.5) * 2.0)
			lift = 0.0
		swing[i] = along / maxf(q, 0.001)
		var base := hip_b * Vector3(SIDE[i] * 0.12, 0.0, 0.0)
		var w := _gait_w if not stepping else 1.0
		var gait_pos := base + _travel * along * _gait_w + Vector3(0.0, 0.015 + lift * w, 0.0)
		toe[i] = -lift * 2.5 * w
		# Kneel (tucked or kneel-peek): right foot forward, left knee down.
		var kneel_w := maxf(maxf(_crouch, _kneel), 0.0) * (1.0 - _gait_w)
		var kneel_pos := hip_b * (Vector3(0.13, 0.015, -0.3) if i == 1 else Vector3(-0.13, 0.06, 0.3 + _kneel * 0.08))
		var p := gait_pos.lerp(kneel_pos, kneel_w)
		toe[i] = lerpf(toe[i], 0.0 if i == 1 else -1.0, kneel_w)
		# Slide: lead leg out along the slide, trailing leg folded under.
		var sd := _slide_dir
		var slide_pos := base + (sd * 0.72 + Vector3(0, 0.05, 0) if i == 1 else sd * 0.1 + Vector3(-0.1, 0.04, 0))
		p = p.lerp(slide_pos, _slide)
		toe[i] = lerpf(toe[i], 0.5 if i == 1 else -0.3, _slide)
		# Dive: body flat along the dive, legs trailing behind.
		var dive_pos := base - sd * 0.82 + Vector3(0, 0.08, 0)
		p = p.lerp(dive_pos, _dive)
		toe[i] = lerpf(toe[i], -1.3, _dive)
		feet[i] = p

	# ---- pelvis
	var h := t.stand_hip - 0.04 * clampf(_run, 0.0, 1.0)
	h = lerpf(h, t.crawl_hip, _crawl)
	h = lerpf(h, t.kneel_peek_hip, _kneel)
	h = lerpf(h, t.crouch_hip, _crouch * (1.0 - _gait_w * 0.6))
	h -= t.bob * _gait_w * (0.5 - 0.5 * cos(_phase * 2.0)) * clampf(_run + 0.3, 0.0, 1.0)
	h = lerpf(h, 0.3, _slide)
	h = lerpf(h, 0.26, _dive)
	h = lerpf(h, t.stand_hip, _walkoff)
	var pelvis_fwd := deg_to_rad(6.0) * clampf(_run, 0.0, 1.0) - deg_to_rad(28.0) * _slide + deg_to_rad(72.0) * _dive
	var shift := Vector3(_lean * t.lean_shift, 0.0, 0.0) - _slide_dir * 0.12 * _slide
	pose.pelvis = Transform3D(hip_b * Basis(Vector3.RIGHT, -pelvis_fwd), Vector3(0.0, h, 0.0) + shift)

	# ---- spine: lean, twist back onto the aim, side lean, flinch
	var fwd := deg_to_rad(t.sprint_lean_deg) * clampf(_run, 0.0, 1.0) * (1.0 - _aim * 0.6)
	fwd += deg_to_rad(t.crouch_lean_deg) * _crouch * (1.0 - _aim * 0.6)
	fwd += deg_to_rad(28.0) * _crawl + deg_to_rad(4.0) * _kneel
	fwd = lerpf(fwd, deg_to_rad(-12.0), _slide)
	fwd = lerpf(fwd, deg_to_rad(8.0), _dive)
	fwd = lerpf(fwd, deg_to_rad(-4.0), _walkoff)
	fwd -= _flinch.x + _recoil * 1.6
	fwd = clampf(fwd, deg_to_rad(t.spine_pitch_min_deg), deg_to_rad(t.spine_pitch_max_deg))
	var twist := clampf(-_hip_yaw, -lim, lim)
	var roll := clampf(_lean * deg_to_rad(t.lean_roll_deg) + _flinch.y, -deg_to_rad(t.spine_roll_max_deg), deg_to_rad(t.spine_roll_max_deg))
	pose.spine_basis = Basis(Vector3.UP, twist) * Basis(Vector3.RIGHT, -fwd) * Basis(Vector3.BACK, -roll)
	var total_fwd := pelvis_fwd + fwd

	# ---- neck/head: keep the eyes level on the target
	var look_up := total_fwd * lerpf(0.55, 0.9, maxf(_aim, _dive)) + _aim_pitch * _aim
	var neck_yaw := clampf(-_hip_yaw - twist, -deg_to_rad(t.neck_yaw_max_deg), deg_to_rad(t.neck_yaw_max_deg))
	var nl := deg_to_rad(t.neck_pitch_max_deg)
	pose.neck_basis = Basis(Vector3.UP, neck_yaw) * Basis(Vector3.RIGHT, clampf(look_up, -nl, nl)) * Basis(Vector3.BACK, -roll * 0.5)

	# ---- marker holds (rig space)
	var xs := CharacterRig.chest_xf(pose.pelvis, pose.spine_basis)
	var cb := xs.basis.orthonormalized()
	var chest_fwd := cb * Vector3.FORWARD
	var aim_dir := (Basis(Vector3.RIGHT, _aim_pitch) * Vector3.FORWARD).normalized()
	# Ready: low and across the body, muzzle down.
	var m_pos := xs * Vector3(0.1, 0.2, -0.26)
	var m_dir := (cb * Vector3(-0.15, -0.55, -1.0)).normalized()
	# Sprint carry: one hand at the hip, pumping with the stride.
	var carry_w := clampf(_run * 1.3 - 0.2, 0.0, 1.0) * (1.0 - _aim) * (1.0 - hunch) * (1.0 - low)
	var carry_pos := xs * Vector3(0.22, 0.12, -0.14) + chest_fwd * float(swing[0]) * t.arm_pump * 0.35
	m_pos = m_pos.lerp(carry_pos, carry_w)
	m_dir = m_dir.lerp((cb * Vector3(0.05, -1.0, -0.75)).normalized(), carry_w).normalized()
	# Shouldered: stock in the shoulder, eye down the barrel.
	var aim_pos := xs * Vector3(0.08, 0.34, -0.12) + aim_dir * 0.1
	m_pos = m_pos.lerp(aim_pos, _aim)
	m_dir = m_dir.lerp(aim_dir, _aim).normalized()
	# Reload: tipped up so the pod can be dumped into the hopper.
	m_pos = m_pos.lerp(xs * Vector3(0.04, 0.16, -0.28), _reload)
	m_dir = m_dir.lerp((cb * Vector3(-0.45, 0.45, -0.8)).normalized(), _reload).normalized()
	# Walk-off: held overhead with both hands (the "I'm out" signal).
	m_pos = m_pos.lerp(Vector3(0.1, 1.98, -0.04), _walkoff)
	m_dir = m_dir.lerp(Vector3(-1.0, 0.12, 0.0).normalized(), _walkoff).normalized()
	# Recoil: back along the barrel, muzzle climbs.
	var r_axis := m_dir.cross(Vector3.UP)
	r_axis = r_axis.normalized() if r_axis.length_squared() > 0.0001 else Vector3.RIGHT
	var climb := _recoil / maxf(t.recoil_kick, 0.001) * deg_to_rad(t.recoil_climb_deg)
	m_pos -= m_dir * _recoil
	m_dir = m_dir.rotated(r_axis, climb).normalized()
	var up_hint := Vector3.UP if absf(m_dir.y) < 0.95 else chest_fwd
	pose.marker = Transform3D(Basis.looking_at(m_dir, up_hint), m_pos)
	var mb := pose.marker.basis

	# ---- hands and elbows
	pose.hands[1] = pose.marker * Vector3(0.0, -0.08, 0.06) # trigger hand
	pose.hand_bases[1] = mb
	var lh := pose.marker * Vector3(0.0, -0.06, -0.2) # front grip
	var lhb := mb
	var sh_l := xs * Vector3(-CharacterRig.SHOULDER_OFF.x, CharacterRig.SHOULDER_OFF.y, CharacterRig.SHOULDER_OFF.z)
	var pump := sh_l + cb * Vector3(-0.02, -0.3, 0.0) + chest_fwd * (0.08 + float(swing[1]) * t.arm_pump) + Vector3.UP * maxf(0.0, float(swing[1])) * t.arm_pump * 0.5
	lh = lh.lerp(pump, carry_w)
	lhb = lhb.slerp(cb, carry_w)
	var reload_hand := (xs * Vector3(-0.08, 0.22, 0.2)).lerp(pose.marker * Vector3(0, 0.16, 0.05), 0.5 + 0.5 * sin(maxf(inp.reload, 0.0) * TAU * 2.0))
	lh = lh.lerp(reload_hand, _reload)
	pose.hands[0] = lh
	pose.hand_bases[0] = lhb.orthonormalized()
	for i in 2:
		var out := float(SIDE[i])
		var pole := cb * Vector3(out * 0.75, -0.55, 0.45)
		pole = pole.lerp(cb * Vector3(out * 1.0, -0.15, 0.25), _aim * (1.0 if i == 1 else 0.4))
		pole = pole.lerp(Vector3(out * 1.0, 0.2, 0.3), _walkoff)
		pose.elbow_poles[i] = pole.normalized()

	# ---- feet and knees
	for i in 2:
		pose.feet[i] = feet[i]
		var kp := (fwd_hips + Vector3(float(SIDE[i]) * 0.15, -0.1, 0.0))
		if i == 0:
			kp = kp.lerp(fwd_hips + Vector3(0, -0.7, 0), maxf(_crouch, _kneel) * (1.0 - _gait_w))
			kp = kp.lerp(Vector3(-1.0, -0.6, 0.0) + _slide_dir * 0.2, _slide)
		kp = kp.lerp(Vector3(0, -1.0, 0) - _slide_dir * 0.3, _dive)
		pose.knee_poles[i] = kp.normalized()
		var foot_yaw := _hip_yaw if i == 1 or _slide < 0.5 else atan2(-_slide_dir.x, -_slide_dir.z)
		pose.foot_bases[i] = Basis(Vector3.UP, foot_yaw) * Basis(Vector3.RIGHT, toe[i])

	state = _state_name(inp, moving)
	return pose

func _approach(v: float, target: float, step: float, snap: bool) -> float:
	return target if snap else move_toward(v, target, step)

func _state_name(inp: PoseInput, moving: bool) -> String:
	if inp.eliminated:
		return "WALK_OFF" if inp.elim_time > tuning.elim_stagger else "HIT"
	if _dive > 0.5:
		return "DIVE"
	if _slide > 0.5:
		return "SLIDE"
	if inp.reload >= 0.0:
		return "RELOAD"
	if moving:
		var a := absf(atan2(-_travel.x, -_travel.z))
		var gait := "BACKPEDAL" if a > PI - deg_to_rad(tuning.hip_twist_deg) else ("STRAFE" if a > deg_to_rad(tuning.hip_twist_deg) else ("SPRINT" if _run > 0.75 else "RUN"))
		if _crawl > 0.5:
			gait = "CRAWL"
		return gait + ("_AIM" if _aim > 0.5 else "")
	if _pivot_t > 0.0:
		return "PIVOT"
	if inp.aiming:
		return "LEAN_AIM" if absf(_lean) > 0.3 else ("KNEEL_AIM" if _kneel > 0.5 else "AIM")
	return "CROUCH" if _crouch > 0.5 else "IDLE"
