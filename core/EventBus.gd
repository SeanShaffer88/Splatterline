extends Node
## Global signal hub. Systems emit here so the HUD, replay recorder, audio
## and tournament code never need direct references to each other.

signal agent_eliminated(victim: Node, killer: Node, hit_pos: Vector3, via_surrender: bool)
signal paint_bounced(target: Node, shooter: Node, pos: Vector3)
signal agent_reloading(agent: Node)
signal callout(agent: Node, text: String)
signal agent_state_changed(agent: Node, state: String)
signal smoke_deployed(agent: Node, pos: Vector3)
signal round_started(point_index: int)
signal round_ended(winner_team: int, reason: String)
signal match_ended(winner_team: int)
signal agent_selected(agent: Node)
## Chroma-Camo turned on/off for an agent; reason is "", "paint", "moving" or "flicker".
signal camo_changed(agent: Node, active: bool, reason: String)

