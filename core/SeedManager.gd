extends Node
## Owns match seeding so arenas, rosters and AI rolls can be reproduced.

var match_seed: int = 0
var rng := RandomNumberGenerator.new()

func _ready() -> void:
	reseed()

func reseed(new_seed: int = -1) -> void:
	if new_seed < 0:
		new_seed = absi(int(Time.get_unix_time_from_system() * 1000.0) ^ (randi() << 8))
	match_seed = new_seed
	rng.seed = match_seed
	seed(match_seed)

## A deterministic generator derived from the match seed and a salt string.
func make_rng(salt: String, fixed: bool = false) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(salt) if fixed else hash(str(match_seed) + ":" + salt)
	return r
