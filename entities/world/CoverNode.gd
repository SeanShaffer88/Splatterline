extends Marker3D
class_name CoverNode
## A semantic spot behind a bunker. Its forward (-Z) points INTO the bunker,
## i.e. toward the directions it protects against.

enum CoverHeight { LOW_CROUCH = 1, HIGH_STAND = 2 }

@export var cover_height: CoverHeight = CoverHeight.LOW_CROUCH
@export var peek_left: bool = true
@export var peek_right: bool = true
@export var peek_over: bool = true
@export var is_key_bunker: bool = false
@export var team_affinity: int = -1 # -1 = neutral, 0 = Team A, 1 = Team B
@export var bunker_id: String = ""
@export var sightline: String = ""
## How far to sidestep to peek: the bunker's half-width, so the body stays ~half covered.
@export var peek_lateral: float = 0.6

var occupant: Node = null
var protected_from_dirs: PackedVector3Array = []
var bunker: Node3D = null

func _ready() -> void:
	add_to_group("cover_nodes")
	_compute_protected_directions()

func forward() -> Vector3:
	var f := -global_transform.basis.z
	f.y = 0.0
	return f.normalized()

func is_available_for(agent: Node) -> bool:
	return occupant == null or occupant == agent or not is_instance_valid(occupant) \
		or (occupant is SquadAgent and (occupant as SquadAgent).is_eliminated)

func claim(agent: Node) -> bool:
	if not is_available_for(agent):
		return false
	occupant = agent
	return true

func release(agent: Node) -> void:
	if occupant == agent:
		occupant = null

## 1.0 when the threat is straight in front of the bunker, 0 when beside or behind.
func protection_against(threat_pos: Vector3) -> float:
	var to_threat := threat_pos - global_position
	to_threat.y = 0.0
	if to_threat.length_squared() < 0.01:
		return 0.0
	return clampf(forward().dot(to_threat.normalized()), 0.0, 1.0)

## Where an agent tucks in fully hidden.
func get_tuck_position() -> Vector3:
	return global_position

## Lateral offset to step out to when peeking a HIGH bunker; LOW bunkers peek over.
func get_peek_offset(side: String) -> Vector3:
	var right := global_transform.basis.x
	right.y = 0.0
	right = right.normalized()
	match side:
		"left":
			return -right * peek_lateral
		"right":
			return right * peek_lateral
		_:
			return Vector3.ZERO

## Best peek side toward a target ("over" for low cover).
func pick_peek_side(target: Vector3) -> String:
	if cover_height == CoverHeight.LOW_CROUCH and peek_over:
		return "over"
	var right := global_transform.basis.x
	var side_dot := right.dot(target - global_position)
	if side_dot >= 0.0 and peek_right:
		return "right"
	if peek_left:
		return "left"
	return "right" if peek_right else "over"

func _compute_protected_directions() -> void:
	protected_from_dirs.clear()
	var fwd := forward()
	var right := global_transform.basis.x
	protected_from_dirs.append(fwd)
	protected_from_dirs.append((fwd + right * 0.35).normalized())
	protected_from_dirs.append((fwd - right * 0.35).normalized())
