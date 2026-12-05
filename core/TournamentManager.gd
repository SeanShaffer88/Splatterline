extends Node
## Tournament season: a 4-team single-elimination bracket of best-of-5
## elimination matches. Owns roster progression (XP, perks, confidence,
## fatigue) and persists everything as JSON in user://saves/.

const SAVE_DIR := "user://saves"
const SAVE_PATH := "user://saves/tournament_state.json"
const PLAYBOOK_PATH := "user://saves/playbook.json"
const POINTS_TO_WIN := 3
const ROSTER_SIZE := 8
## Bench depth beyond one of each archetype. Each club's extras give it an
## identity (and gaps) that the other coach can read and exploit.
const TEAM_EXTRAS := [
	[PlayerProfile.Archetype.ANCHOR, PlayerProfile.Archetype.SNAKE, PlayerProfile.Archetype.SUPPORT], # you: balanced
	[PlayerProfile.Archetype.ANCHOR, PlayerProfile.Archetype.ANCHOR, PlayerProfile.Archetype.SUPPORT], # Ravens: lane team
	[PlayerProfile.Archetype.FRONT_RUNNER, PlayerProfile.Archetype.FRONT_RUNNER, PlayerProfile.Archetype.SNAKE], # Hornets: aggro
	[PlayerProfile.Archetype.SNAKE, PlayerProfile.Archetype.SUPPORT, PlayerProfile.Archetype.ROOKIE], # Lancers: angles
]

signal state_changed

var season: int = 1
var teams: Array[Dictionary] = [] # [{name, color_idx, skill, roster: Array[PlayerProfile]}], index 0 = you
var stage: String = "SEMI" # SEMI | FINAL | CHAMPION | ELIMINATED
var semi_pairs: Array = [[0, 1], [2, 3]]
var semi_winners: Array[int] = [-1, -1]
var history: Array[String] = []
var last_unlocks: Array[String] = []
## When true (smoke tests / attract mode) results are not applied or saved.
var dry_run: bool = false

var _rng := RandomNumberGenerator.new()

func _ready() -> void:
	_rng.randomize()
	if not load_state():
		new_season(false)

# ------------------------------------------------------------ season setup

func new_season(keep_roster: bool) -> void:
	var old_roster: Array[PlayerProfile] = []
	if keep_roster and not teams.is_empty():
		old_roster = get_roster(0)
		season += 1
	else:
		season = 1
	teams.clear()
	var used_names: Array[String] = []
	var you := _make_team("Crimson Vipers", 0, 0.62, used_names)
	if not old_roster.is_empty():
		for p in old_roster:
			p.fatigue = 0.0
			p.confidence = lerpf(p.confidence, 1.0, 0.5)
		you["roster"] = old_roster
	teams.append(you)
	var opp_skill := 0.55 + 0.04 * (season - 1)
	teams.append(_make_team("Cobalt Ravens", 1, opp_skill, used_names))
	teams.append(_make_team("Acid Hornets", 2, opp_skill + 0.05, used_names))
	teams.append(_make_team("Lime Lancers", 3, opp_skill + 0.09, used_names))
	stage = "SEMI"
	semi_pairs = [[0, 1], [2, 3]]
	semi_winners = [-1, -1]
	history.clear()
	history.append("Season %d bracket drawn." % season)
	save_state()
	state_changed.emit()

func _make_team(team_name: String, color_idx: int, skill: float, used_names: Array[String]) -> Dictionary:
	var roster: Array[PlayerProfile] = []
	var archetypes: Array = [PlayerProfile.Archetype.FRONT_RUNNER, PlayerProfile.Archetype.SNAKE,
		PlayerProfile.Archetype.ANCHOR, PlayerProfile.Archetype.SUPPORT, PlayerProfile.Archetype.ROOKIE]
	archetypes.append_array(TEAM_EXTRAS[color_idx % TEAM_EXTRAS.size()])
	for arch in archetypes:
		var nm := _unique_name(used_names)
		roster.append(PlayerProfile.generate(_rng, arch, nm, skill))
	return {"name": team_name, "color_idx": color_idx, "skill": skill, "roster": roster}

func _unique_name(used: Array[String]) -> String:
	for i in 50:
		var n := PlayerProfile.FIRST_NAMES[_rng.randi() % PlayerProfile.FIRST_NAMES.size()]
		if not used.has(n):
			used.append(n)
			return n
	return "Player%d" % _rng.randi_range(10, 99)

# ------------------------------------------------------------------ queries

func get_roster(team_idx: int) -> Array[PlayerProfile]:
	var out: Array[PlayerProfile] = []
	if team_idx < 0 or team_idx >= teams.size():
		return out
	for p: PlayerProfile in teams[team_idx]["roster"]:
		out.append(p)
	return out

## Index of the team you face next, or -1 when the season is over.
func current_opponent_idx() -> int:
	match stage:
		"SEMI":
			return int(semi_pairs[0][1])
		"FINAL":
			return semi_winners[1]
	return -1

func is_season_over() -> bool:
	return stage == "CHAMPION" or stage == "ELIMINATED"

func stage_label() -> String:
	match stage:
		"SEMI":
			return "Semifinal"
		"FINAL":
			return "Grand Final"
		"CHAMPION":
			return "Champions!"
		"ELIMINATED":
			return "Knocked out"
	return stage

## Picks starters: the least-fatigued players, up to the number of start gates.
func pick_starters(team_idx: int, count: int) -> Array[PlayerProfile]:
	var roster := get_roster(team_idx)
	roster.sort_custom(func(a: PlayerProfile, b: PlayerProfile) -> bool: return a.fatigue < b.fatigue)
	var starters: Array[PlayerProfile] = []
	# Keep roster order stable for the chosen players so gate slots match archetypes.
	var chosen := roster.slice(0, mini(count, roster.size()))
	for p in get_roster(team_idx):
		if chosen.has(p):
			starters.append(p)
	return starters

# -------------------------------------------------------------- progression

## stats: agent_name -> {"elims": int, "survived": bool, "clutch": bool, "distance": float}
func record_point(team_idx: int, won: bool, stats: Dictionary) -> Array[String]:
	var notes: Array[String] = []
	if dry_run:
		return notes
	for p in get_roster(team_idx):
		if not stats.has(p.player_name):
			p.fatigue = maxf(0.0, p.fatigue - 0.06) # benched players recover
			continue
		var s: Dictionary = stats[p.player_name]
		var elims := int(s.get("elims", 0))
		p.points_played += 1
		p.eliminations += elims
		var gained := (150 if won else 65) + elims * 40 + (30 if bool(s.get("survived", false)) else 0)
		var unlocked := p.add_xp(gained, _rng)
		for perk in unlocked:
			notes.append("%s unlocked %s" % [p.player_name, perk])
		if bool(s.get("clutch", false)):
			p.confidence = clampf(p.confidence + 0.18, 0.75, 1.30)
			notes.append("%s is on fire after a clutch play" % p.player_name)
		elif won:
			p.confidence = clampf(p.confidence + 0.05, 0.75, 1.30)
		else:
			p.confidence = clampf(p.confidence - 0.06, 0.75, 1.30)
		p.fatigue = clampf(p.fatigue + 0.05 + float(s.get("distance", 0.0)) / 1500.0, 0.0, 1.0)
	if team_idx == 0:
		last_unlocks.append_array(notes)
	save_state()
	return notes

## Advances the bracket after a full match involving team 0.
func record_match(player_won: bool, opponent_idx: int, score_text: String) -> void:
	var opp_name: String = teams[opponent_idx]["name"] if opponent_idx >= 0 else "Opponent"
	history.append("%s vs %s — %s %s" % [stage_label(), opp_name, "WON" if player_won else "LOST", score_text])
	recover_after_match()
	match stage:
		"SEMI":
			semi_winners[0] = 0 if player_won else opponent_idx
			semi_winners[1] = _simulate_match(int(semi_pairs[1][0]), int(semi_pairs[1][1]))
			history.append("Other semifinal: %s advance." % teams[semi_winners[1]]["name"])
			stage = "FINAL" if player_won else "ELIMINATED"
		"FINAL":
			stage = "CHAMPION" if player_won else "ELIMINATED"
	save_state()
	state_changed.emit()

## Rest between matches: fatigue mostly wears off.
func recover_after_match() -> void:
	if dry_run:
		return
	for t in teams.size():
		for p in get_roster(t):
			p.fatigue *= 0.35
	save_state()

func _simulate_match(a: int, b: int) -> int:
	var sa := _team_strength(a)
	var sb := _team_strength(b)
	return a if _rng.randf() < sa / (sa + sb) else b

func _team_strength(idx: int) -> float:
	var total := 0.0
	for p in get_roster(idx):
		total += float(p.overall()) * p.confidence
	return maxf(1.0, total)

# ---------------------------------------------------------------- save/load

func save_state() -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var team_dicts: Array = []
	for t in teams:
		var roster_dicts: Array = []
		for p: PlayerProfile in t["roster"]:
			roster_dicts.append(p.to_dict())
		team_dicts.append({"name": t["name"], "color_idx": t["color_idx"], "skill": t["skill"], "roster": roster_dicts})
	var payload := {
		"version": 2,
		"season": season,
		"stage": stage,
		"semi_pairs": semi_pairs,
		"semi_winners": semi_winners,
		"teams": team_dicts,
		"history": history,
	}
	var file := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(payload, "\t"))

func load_state() -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return false
	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if not file:
		return false
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	var d: Dictionary = parsed
	season = int(d.get("season", 1))
	stage = str(d.get("stage", "SEMI"))
	semi_pairs = d.get("semi_pairs", [[0, 1], [2, 3]])
	semi_winners.clear()
	for w in d.get("semi_winners", [-1, -1]):
		semi_winners.append(int(w))
	history.clear()
	for h in d.get("history", []):
		history.append(str(h))
	teams.clear()
	for td: Dictionary in d.get("teams", []):
		var roster: Array[PlayerProfile] = []
		for pd: Dictionary in td.get("roster", []):
			roster.append(PlayerProfile.from_dict(pd))
		_top_up_roster(roster, teams.size(), float(td.get("skill", 0.6)))
		teams.append({"name": str(td.get("name", "Team")), "color_idx": int(td.get("color_idx", 0)),
			"skill": float(td.get("skill", 0.6)), "roster": roster})
	return teams.size() == 4

## Older saves had 5-man rosters: add the club's bench players.
func _top_up_roster(roster: Array[PlayerProfile], team_idx: int, skill: float) -> void:
	if roster.size() >= ROSTER_SIZE:
		return
	var used: Array[String] = []
	for t in teams:
		for p: PlayerProfile in t["roster"]:
			used.append(p.player_name)
	for p in roster:
		used.append(p.player_name)
	var extras: Array = TEAM_EXTRAS[team_idx % TEAM_EXTRAS.size()]
	var i := 0
	while roster.size() < ROSTER_SIZE:
		roster.append(PlayerProfile.generate(_rng, extras[i % extras.size()], _unique_name(used), skill))
		i += 1

## Looks up roster players by name (the tactics board stores lineups by name).
func profiles_by_name(team_idx: int, names: Array) -> Array[PlayerProfile]:
	var out: Array[PlayerProfile] = []
	var roster := get_roster(team_idx)
	for n in names:
		for p in roster:
			if p.player_name == str(n) and not out.has(p):
				out.append(p)
	return out

## Custom playbook persistence (tactics board presets).
func save_playbook(players: Array) -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var clean: Array = []
	for pl: Dictionary in players:
		clean.append({"rules": pl.get("rules", []), "fire_mode": pl.get("fire_mode", "RAMP"),
			"barrel": pl.get("barrel", "SHORT"), "smoke": pl.get("smoke", 0),
			"suit": Loadout.pick(pl, "suit"), "ammo": Loadout.pick(pl, "ammo"), "tip": Loadout.pick(pl, "tip"),
			"visor": Loadout.pick(pl, "visor"), "finish": Loadout.pick(pl, "finish")})
	var f := FileAccess.open(PLAYBOOK_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify(clean, "\t"))

func load_playbook() -> Array:
	if not FileAccess.file_exists(PLAYBOOK_PATH):
		return []
	var f := FileAccess.open(PLAYBOOK_PATH, FileAccess.READ)
	if f == null:
		return []
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if typeof(parsed) == TYPE_ARRAY else []
