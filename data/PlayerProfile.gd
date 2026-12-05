extends Resource
class_name PlayerProfile
## A rostered paintball player: core stats, archetype, progression and morale.

enum Archetype { FRONT_RUNNER, ANCHOR, SNAKE, ROOKIE, SUPPORT }

const ARCHETYPE_NAMES: Array[String] = ["Front Runner", "Back Center / Anchor", "Snake / Flanker", "Twitchy Rookie", "Support / Snap"]
const ARCHETYPE_TIPS: Array[String] = [
	"Fast off the break. Grabs forward bunkers first.",
	"Big hopper and steady nerves. Holds long cross-field lanes and calls out enemies.",
	"Stays low along the outer edge to get side angles on pinned players.",
	"Quick trigger finger, but gets rattled 40% faster under heavy fire.",
	"Lays down paint so teammates can move up.",
]
const PERKS: Array[String] = ["Quick Pod Swap", "Dead-Eye Snap", "Iron Nerves"]
const PERK_TIPS := {
	"Quick Pod Swap": "Reloads 30% faster.",
	"Dead-Eye Snap": "Snap shots group 20% tighter.",
	"Iron Nerves": "Builds suppression 30% slower.",
}

const FIRST_NAMES: Array[String] = ["Viper", "Rook", "Jinx", "Tank", "Nova", "Dash", "Ghost", "Blitz", "Echo", "Mako",
	"Riot", "Sable", "Fuse", "Wren", "Kilo", "Pike", "Torch", "Hex", "Rune", "Ace", "Bolt", "Cinder", "Dex", "Flint",
	"Grit", "Jett", "Lark", "Moss", "Onyx", "Quill", "Rivet", "Slate", "Tov", "Volt", "Zed", "Kestrel", "Brick", "Ivy",
	"Jax", "Coil", "Reap", "Sly", "Fang", "Drift", "Knox", "Vex", "Gale", "Shard", "Blink", "Mire"]

@export var player_name: String = "Viper"
@export var archetype: Archetype = Archetype.SUPPORT
@export var accuracy: float = 0.7
@export var snap_speed: float = 0.7
@export var sprint_agility: float = 0.7
@export var composure: float = 0.7
@export var field_awareness: float = 0.7
@export var level: int = 1
@export var xp: int = 0
@export var confidence: float = 1.0 # 0.75 .. 1.30
@export var fatigue: float = 0.0 # 0 .. 1
@export var perks: PackedStringArray = PackedStringArray()
@export var model_variant: String = "a"
@export var eliminations: int = 0
@export var points_played: int = 0

func archetype_name() -> String:
	return ARCHETYPE_NAMES[archetype]

func has_perk(perk: String) -> bool:
	return perks.has(perk)

func xp_to_next() -> int:
	return 300 * level

## Adds XP, returns the list of perks unlocked by any level-ups.
func add_xp(amount: int, rng: RandomNumberGenerator) -> PackedStringArray:
	var unlocked := PackedStringArray()
	xp += amount
	while xp >= xp_to_next():
		xp -= xp_to_next()
		level += 1
		var stat_keys := ["accuracy", "snap_speed", "sprint_agility", "composure", "field_awareness"]
		for i in 2:
			var key: String = stat_keys[rng.randi() % stat_keys.size()]
			set(key, clampf(float(get(key)) + 0.025, 0.3, 0.97))
		if level % 2 == 0:
			var options: Array[String] = []
			for p in PERKS:
				if not perks.has(p):
					options.append(p)
			if not options.is_empty():
				var pick := options[rng.randi() % options.size()]
				perks.append(pick)
				unlocked.append(pick)
	return unlocked

func overall() -> int:
	return int(round((accuracy + snap_speed + sprint_agility + composure + field_awareness) / 5.0 * 100.0))

func to_dict() -> Dictionary:
	return {
		"player_name": player_name, "archetype": int(archetype), "accuracy": accuracy, "snap_speed": snap_speed,
		"sprint_agility": sprint_agility, "composure": composure, "field_awareness": field_awareness,
		"level": level, "xp": xp, "confidence": confidence, "fatigue": fatigue, "perks": Array(perks),
		"model_variant": model_variant, "eliminations": eliminations, "points_played": points_played,
	}

static func from_dict(d: Dictionary) -> PlayerProfile:
	var p := PlayerProfile.new()
	p.player_name = str(d.get("player_name", "Player"))
	p.archetype = int(d.get("archetype", 4)) as Archetype
	for key in ["accuracy", "snap_speed", "sprint_agility", "composure", "field_awareness", "confidence", "fatigue"]:
		p.set(key, float(d.get(key, p.get(key))))
	p.level = int(d.get("level", 1))
	p.xp = int(d.get("xp", 0))
	p.eliminations = int(d.get("eliminations", 0))
	p.points_played = int(d.get("points_played", 0))
	p.model_variant = str(d.get("model_variant", "a"))
	var perk_arr: Array = d.get("perks", [])
	p.perks = PackedStringArray(perk_arr)
	return p

static func generate(rng: RandomNumberGenerator, p_archetype: Archetype, p_name: String, skill: float) -> PlayerProfile:
	var p := PlayerProfile.new()
	p.player_name = p_name
	p.archetype = p_archetype
	var base := func() -> float: return clampf(skill + rng.randf_range(-0.08, 0.08), 0.35, 0.92)
	p.accuracy = base.call()
	p.snap_speed = base.call()
	p.sprint_agility = base.call()
	p.composure = base.call()
	p.field_awareness = base.call()
	match p_archetype:
		Archetype.FRONT_RUNNER:
			p.sprint_agility = clampf(p.sprint_agility + 0.12, 0.35, 0.95)
		Archetype.ANCHOR:
			p.composure = clampf(p.composure + 0.12, 0.35, 0.95)
			p.field_awareness = clampf(p.field_awareness + 0.08, 0.35, 0.95)
		Archetype.SNAKE:
			p.sprint_agility = clampf(p.sprint_agility + 0.08, 0.35, 0.95)
			p.composure = clampf(p.composure + 0.04, 0.35, 0.95)
		Archetype.ROOKIE:
			p.snap_speed = clampf(p.snap_speed + 0.15, 0.35, 0.95)
			p.composure = clampf(p.composure - 0.12, 0.3, 0.95)
		Archetype.SUPPORT:
			p.accuracy = clampf(p.accuracy + 0.06, 0.35, 0.95)
	p.model_variant = "abcdefghijklmnopqr"[rng.randi() % 18]
	return p
