extends Node
class_name SquadBlackboard
## Shared per-team memory: spotted enemies, suppression lanes and teammate
## elimination alerts. Agents read it every utility tick.

class ContactReport:
	var enemy_id: int
	var enemy: Node
	var position: Vector3
	var timestamp: float
	var reporter: Node
	var was_reloading: bool = false
	var was_suppressed: bool = false

var team_id: int = 0
var contacts: Dictionary = {} # enemy_id -> ContactReport
var active_suppression_lanes: Array[Dictionary] = [] # {from: Vector3, to: Vector3, until: float, agent: Node}
var teammate_down_times: Array[float] = []
var moving_calls: Array[Dictionary] = [] # {agent, time}
## Enemies seen melting into their own paint: {enemy, pos, time, viewer_pos}.
var vanish_marks: Array[Dictionary] = []

func report_contact(enemy: Node, pos: Vector3, time_sec: float, reporter: Node) -> bool:
	var id := enemy.get_instance_id()
	var is_new := not contacts.has(id) or time_sec - (contacts[id] as ContactReport).timestamp > 4.0
	var rep := ContactReport.new()
	rep.enemy_id = id
	rep.enemy = enemy
	rep.position = pos
	rep.timestamp = time_sec
	rep.reporter = reporter
	if enemy is SquadAgent:
		var sa := enemy as SquadAgent
		rep.was_reloading = sa.is_reloading
		rep.was_suppressed = sa.suppression > 0.55
	contacts[id] = rep
	return is_new

func forget(enemy: Node) -> void:
	contacts.erase(enemy.get_instance_id())

func get_recent_contacts(current_time: float, max_age: float = 4.5) -> Array[ContactReport]:
	var result: Array[ContactReport] = []
	var stale_keys: Array = []
	for key in contacts.keys():
		var c: ContactReport = contacts[key]
		var dead := c.enemy == null or not is_instance_valid(c.enemy) or (c.enemy is SquadAgent and (c.enemy as SquadAgent).is_eliminated)
		if not dead and current_time - c.timestamp <= max_age:
			result.append(c)
		elif dead or current_time - c.timestamp > max_age * 2.0:
			stale_keys.append(key)
	for k in stale_keys:
		contacts.erase(k)
	return result

func count_contacts_near(pos: Vector3, radius: float, current_time: float) -> int:
	var n := 0
	for c in get_recent_contacts(current_time):
		if c.position.distance_to(pos) <= radius:
			n += 1
	return n

func add_suppression_lane(agent: Node, from: Vector3, to: Vector3, until: float) -> void:
	for lane in active_suppression_lanes:
		if lane["agent"] == agent:
			lane["from"] = from
			lane["to"] = to
			lane["until"] = until
			return
	active_suppression_lanes.append({"agent": agent, "from": from, "to": to, "until": until})

## True when a teammate is currently painting the area around `pos`.
func is_lane_covered(pos: Vector3, current_time: float) -> bool:
	for lane in active_suppression_lanes:
		if float(lane["until"]) >= current_time and (lane["to"] as Vector3).distance_to(pos) < 5.0:
			return true
	return false

## A teammate watched `enemy` disappear into matching paint at `pos`.
func report_vanish(enemy: Node, pos: Vector3, time_sec: float, viewer: Node) -> void:
	for m in vanish_marks:
		if m["enemy"] == enemy:
			m["pos"] = pos
			m["time"] = time_sec
			m["viewer_pos"] = (viewer as Node3D).global_position
			return
	vanish_marks.append({"enemy": enemy, "pos": pos, "time": time_sec, "viewer_pos": (viewer as Node3D).global_position})
	report_contact(enemy, pos, time_sec, viewer)
	if viewer is SquadAgent:
		(viewer as SquadAgent).bark("Lost one in the paint!")

## Freshest camo vanish still worth answering, or {}.
func fresh_vanish(current_time: float, max_age: float = 7.0) -> Dictionary:
	var best := {}
	var keep: Array[Dictionary] = []
	for m in vanish_marks:
		var e: Variant = m["enemy"]
		if e == null or not is_instance_valid(e) or (e as SquadAgent).is_eliminated or current_time - float(m["time"]) > max_age:
			continue
		keep.append(m)
		if best.is_empty() or float(m["time"]) > float(best["time"]):
			best = m
	vanish_marks = keep
	return best

func call_moving(agent: Node, current_time: float) -> void:
	moving_calls.append({"agent": agent, "time": current_time})

func recent_moving_call(current_time: float, exclude: Node) -> bool:
	for c in moving_calls:
		if c["agent"] != exclude and current_time - float(c["time"]) < 2.0:
			return true
	return false

func note_teammate_down(current_time: float) -> void:
	teammate_down_times.append(current_time)

func reset() -> void:
	contacts.clear()
	active_suppression_lanes.clear()
	teammate_down_times.clear()
	moving_calls.clear()
	vanish_marks.clear()
