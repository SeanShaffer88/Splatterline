extends RefCounted
class_name CounterCoach
## The opposing coach. Before every point it scouts your lineup and your plan
## (archetypes, stats, gear, IF/THEN rules, drawn sprints), works out what
## that lineup is built to do and where it is soft, then picks starters from
## its own bench, gear, rules and break lines to punish it.
##
## Archetypes form a counter cycle backed by real in-sim traits (SquadAgent):
##   Front Runner ▶ Support  (Momentum: sprinting shrugs off suppression)
##   Support ▶ Snake         (Paint Wall: heavy suppression shuts flanks down)
##   Snake ▶ Anchor          (Side Angle: tight shots on static or out-angled players)
##   Anchor ▶ Front Runner   (Lane Lock: tight shots on sprinting players)
##   Rookies: fast hands vs movers, but crack under paint (Support preys on them).
## So any lineup stacked on one archetype has a hard counter, and the coach
## only fails to find it if its own bench lacks the right players.

const A := PlayerProfile.Archetype
## counter_of[x] = the archetype that beats x.
const COUNTER_OF := {
	PlayerProfile.Archetype.FRONT_RUNNER: PlayerProfile.Archetype.ANCHOR,
	PlayerProfile.Archetype.ANCHOR: PlayerProfile.Archetype.SNAKE,
	PlayerProfile.Archetype.SNAKE: PlayerProfile.Archetype.SUPPORT,
	PlayerProfile.Archetype.SUPPORT: PlayerProfile.Archetype.FRONT_RUNNER,
	PlayerProfile.Archetype.ROOKIE: PlayerProfile.Archetype.SUPPORT,
}
const SHORT_NAMES := ["Runner", "Anchor", "Snake", "Rookie", "Support"]

# ----------------------------------------------------------------- analysis

## Reads a lineup and its plan. `fs` is the side's attack direction (+1/-1).
static func analyze(lineup: Array[PlayerProfile], plan_players: Array, arena_w: float, arena_d: float, fs: float) -> Dictionary:
	var counts := {}
	for k in A.values():
		counts[k] = 0
	var stats := {"accuracy": 0.0, "snap_speed": 0.0, "sprint_agility": 0.0, "composure": 0.0, "field_awareness": 0.0}
	for p in lineup:
		counts[p.archetype] = int(counts[p.archetype]) + 1
		for k: String in stats.keys():
			stats[k] = float(stats[k]) + float(p.get(k))
	var n := maxf(1.0, float(lineup.size()))
	for k: String in stats.keys():
		stats[k] = float(stats[k]) / n

	var rule_tally := {}
	var long_barrels := 0
	var smoke := 0
	var deep := 0
	var wide_z := 0.0
	var wide := 0
	var suits := {"WEAVE": 0, "REACTIVE": 0}
	var visco := 0
	var shrouds := 0
	var visors := 0
	for pl: Dictionary in plan_players:
		var s := Loadout.pick(pl, "suit")
		if suits.has(s):
			suits[s] = int(suits[s]) + 1
		visco += int(Loadout.pick(pl, "ammo") == "VISCO")
		shrouds += int(Loadout.pick(pl, "tip") == "SHROUD")
		visors += int(Loadout.pick(pl, "visor") != "CLEAR")
		if str(pl.get("barrel", "SHORT")) == "LONG":
			long_barrels += 1
		smoke += int(pl.get("smoke", 0))
		for r: Dictionary in pl.get("rules", []):
			var act := str(r.get("boost_action", ""))
			rule_tally[act] = int(rule_tally.get(act, 0)) + 1
		var wp: Variant = pl.get("waypoint", null)
		if wp is Vector3:
			var w := wp as Vector3
			if w.x * fs > -arena_w * 0.12: # sprinting to midfield or past it
				deep += 1
			if absf(w.z) > arena_d * 0.28:
				wide += 1
				wide_z += signf(w.z)

	# Tendencies, roughly "how many players' worth" of each threat.
	var t := {
		"aggression": float(counts[A.FRONT_RUNNER]) + int(rule_tally.get("RUSH_SURRENDER", 0)) * 0.5
			+ int(rule_tally.get("ADVANCE", 0)) * 0.4 + deep * 0.5 + (float(stats["sprint_agility"]) - 0.62) * 4.0,
		"flank": float(counts[A.SNAKE]) + int(rule_tally.get("FLANK", 0)) * 0.5 + wide * 0.5,
		"lane": float(counts[A.ANCHOR]) + long_barrels * 0.3 + int(rule_tally.get("HOLD_SNAP", 0)) * 0.3
			+ (float(stats["accuracy"]) - 0.62) * 4.0,
		"suppress": float(counts[A.SUPPORT]) + int(rule_tally.get("SUPPRESS", 0)) * 0.5,
		"fragility": float(counts[A.ROOKIE]) + (0.62 - float(stats["composure"])) * 5.0,
		# Chroma-Camo: suits are the threat, Hi-Vis paint and shrouds make them work.
		"stealth": float(suits["WEAVE"]) + float(suits["REACTIVE"]) * 0.5
			+ (minf(float(visco), 2.0) * 0.3 + float(shrouds) * 0.15 if int(suits["WEAVE"]) + int(suits["REACTIVE"]) > 0 else 0.0),
	}
	for k: String in t.keys():
		t[k] = maxf(0.0, float(t[k]))
	var top := "balanced"
	var top_v := 1.6 # a lineup needs a real lean before it reads as a style
	for k: String in t.keys():
		if float(t[k]) > top_v:
			top_v = float(t[k])
			top = k
	return {"counts": counts, "stats": stats, "tendencies": t, "style": top, "smoke": smoke,
		"long_barrels": long_barrels, "deep": deep, "wide": wide, "wide_side": signf(wide_z), "size": lineup.size(),
		"suits": int(suits["WEAVE"]) + int(suits["REACTIVE"]), "visors": visors}

static func describe_lineup(report: Dictionary) -> String:
	var parts: Array[String] = []
	var counts: Dictionary = report["counts"]
	for k in A.values():
		if int(counts[k]) > 0:
			parts.append("%d %s" % [int(counts[k]), SHORT_NAMES[k] + ("s" if int(counts[k]) > 1 else "")])
	return ", ".join(parts)

static func style_label(style: String) -> String:
	match style:
		"aggression":
			return "rush-heavy"
		"flank":
			return "flank-heavy"
		"lane":
			return "lane-holding"
		"suppress":
			return "paint-heavy"
		"fragility":
			return "green (low composure)"
		"stealth":
			return "camo-heavy"
	return "balanced"

# ------------------------------------------------------------- the counter

## Desired weight per archetype against the scouted report.
## `memory` is {archetype: tags scored by that archetype against us so far}.
static func archetype_weights(report: Dictionary, iq: float, memory: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var t: Dictionary = report["tendencies"]
	var w := {
		A.ANCHOR: 1.0 + float(t["aggression"]) * 0.9,
		A.SNAKE: 1.0 + float(t["lane"]) * 0.9,
		A.SUPPORT: 1.0 + float(t["flank"]) * 0.9 + float(t["fragility"]) * 0.6,
		A.FRONT_RUNNER: 1.0 + float(t["suppress"]) * 0.9,
		A.ROOKIE: 0.75 + float(t["aggression"]) * 0.15,
	}
	# Camo squads get painted out by Supports and out-angled by Snakes.
	w[A.SUPPORT] = float(w[A.SUPPORT]) + float(t.get("stealth", 0.0)) * 0.45
	w[A.SNAKE] = float(w[A.SNAKE]) + float(t.get("stealth", 0.0)) * 0.2
	# Whatever has been tagging us gets its counter bumped.
	for arch in memory.keys():
		var c: int = COUNTER_OF[int(arch)]
		w[c] = float(w[c]) + float(memory[arch]) * 0.35
	for k in w.keys():
		w[k] = lerpf(1.0, float(w[k]), iq) + rng.randf_range(0.0, 0.6) * (1.0 - iq)
	return w

## Builds the full counter: starters, per-slot gear/rules/break, and the read.
static func build(report: Dictionary, roster: Array[PlayerProfile], n: int, iq: float, memory: Dictionary,
		rng: RandomNumberGenerator, mode: String, arena_w: float, arena_d: float, fs: float) -> Dictionary:
	var w := archetype_weights(report, iq, memory, rng)
	var picked: Array[PlayerProfile] = []
	var picked_counts := {}
	for i in mini(n, roster.size()):
		var best: PlayerProfile = null
		var best_s := -INF
		for p in roster:
			if picked.has(p):
				continue
			var s := float(w[p.archetype]) * (0.55 + float(p.overall()) / 100.0 * 0.6) * (1.0 - p.fatigue * 0.5)
			s *= pow(0.78, float(picked_counts.get(p.archetype, 0))) # still want a mix
			if s > best_s:
				best_s = s
				best = p
		picked.append(best)
		picked_counts[best.archetype] = int(picked_counts.get(best.archetype, 0)) + 1

	var t: Dictionary = report["tendencies"]
	var style: String = report["style"]
	var players: Array = []
	var flank_sent := false
	for p in picked:
		players.append(_slot_plan(p, t, style, report, iq, mode, arena_w, arena_d, fs, flank_sent))
		if players[-1].has("waypoint"):
			flank_sent = true

	var notes: Array[String] = []
	notes.append("Scouted you as %s: %s." % [style_label(style), describe_lineup(report)])
	var answer := {}
	for p in picked:
		answer[p.archetype] = int(answer.get(p.archetype, 0)) + 1
	var ans_parts: Array[String] = []
	for k in answer.keys():
		ans_parts.append("%d %s" % [int(answer[k]), SHORT_NAMES[int(k)] + ("s" if int(answer[k]) > 1 else "")])
	notes.append("Their answer: %s." % ", ".join(ans_parts))
	notes.append_array(_why(style, t, report, flank_sent, memory))
	return {"lineup": picked, "players": players, "notes": notes, "weights": w}

static func _slot_plan(p: PlayerProfile, t: Dictionary, style: String, report: Dictionary, iq: float,
		mode: String, arena_w: float, arena_d: float, fs: float, flank_sent: bool) -> Dictionary:
	var gear := {"fire_mode": "RAMP", "barrel": "SHORT", "smoke": 0}
	var rules: Array = []
	match p.archetype:
		A.ANCHOR:
			gear["barrel"] = "LONG"
			gear["fire_mode"] = "SEMI" if float(t["aggression"]) < 1.0 else "RAMP"
			if float(t["aggression"]) > 1.0:
				rules.append({"condition": "ENEMY_CENTER", "boost_action": "HOLD_SNAP", "weight": 0.25})
			rules.append({"condition": "ALLY_DOWN", "boost_action": "HOLD_SNAP", "weight": 0.2})
		A.SNAKE:
			gear["smoke"] = 1 if float(t["lane"]) > 1.2 else 0
			rules.append({"condition": "ALWAYS", "boost_action": "FLANK", "weight": 0.2 + 0.1 * float(t["lane"] > 1.2)})
		A.SUPPORT:
			rules.append({"condition": "ENEMY_CENTER", "boost_action": "SUPPRESS", "weight": 0.25})
			if float(t["flank"]) > 1.0 or float(t["fragility"]) > 1.0:
				rules.append({"condition": "ALWAYS", "boost_action": "SUPPRESS", "weight": 0.2})
		A.FRONT_RUNNER:
			gear["smoke"] = 1 + int(float(t["lane"]) > 1.5)
			rules.append({"condition": "ALWAYS", "boost_action": "ADVANCE", "weight": 0.1 + 0.15 * float(t["suppress"] > 1.0)})
			rules.append({"condition": "CLOCK_LOW_TRAILING", "boost_action": "RUSH_SURRENDER", "weight": 0.3})
		A.ROOKIE:
			rules.append({"condition": "SUPPRESSED_HIGH", "boost_action": "HOLD_SNAP", "weight": 0.25})
	if style == "aggression":
		rules.append({"condition": "OUTNUMBERED", "boost_action": "HOLD_SNAP", "weight": 0.2})
	if mode == "FLAG":
		rules.append({"condition": "THEY_HAVE_FLAG", "boost_action": "FLAG_RUN", "weight": 0.2})
	elif mode == "CAPTURE":
		rules.push_front({"condition": "ZONE_LOST", "boost_action": "ZONE_PLAY", "weight": 0.25})
	elif mode == "STORM":
		rules.push_front({"condition": "FOAM_RISING", "boost_action": "ADVANCE", "weight": 0.2})
	var out := gear.duplicate()
	var stealth := float(t.get("stealth", 0.0))
	if stealth >= 1.0 and iq > 0.4 and mode != "STORM":
		# Counter-loadout: strip their backdrops and see through the suits.
		# In Paint Capture, stripping can't own a zone, so they paint over the
		# backdrop with High-Viscosity instead (same effect on the camo, and it scores).
		var strip_ammo := "VISCO" if mode == "CAPTURE" else "SOLVENT"
		match p.archetype:
			A.SUPPORT:
				out.merge({"ammo": strip_ammo, "tip": "SPREAD"}, true)
				rules.push_front({"condition": "CAMO_SPOTTED", "boost_action": "PAINT_OUT", "weight": 0.3})
			A.ANCHOR:
				out.merge({"visor": "THERMAL", "tip": "SIGHT"}, true)
				rules.push_front({"condition": "CAMO_SPOTTED", "boost_action": "PAINT_OUT", "weight": 0.2})
			A.ROOKIE:
				out.merge({"ammo": strip_ammo, "visor": "MOTION"}, true)
				rules.push_front({"condition": "CAMO_SPOTTED", "boost_action": "PAINT_OUT", "weight": 0.25})
			_:
				out.merge({"visor": "MOTION"}, true)
				rules.push_front({"condition": "CAMO_SPOTTED", "boost_action": "FLANK", "weight": 0.25})
	else:
		out.merge(mode_gear(p.archetype, mode, null, int(report.get("visors", 0)) >= 2), true)
	out["rules"] = rules.slice(0, 3)
	# Mirror your wide sprint: a Support or Anchor breaks to that tape to meet it.
	if not flank_sent and int(report["wide"]) > 0 and iq > 0.5 and p.archetype in [A.SUPPORT, A.ANCHOR]:
		out["waypoint"] = Vector3(-fs * arena_w * 0.22, 0.0, float(report["wide_side"]) * arena_d * 0.33)
	return out

## What a club carries when it is not answering camo: Snakes wear Chroma-Weave,
## Supports load High-Viscosity to paint their backdrops, Anchors go armoured.
## `no_suits` when the other side wears visors that would see straight through.
static func default_gear(arch: int, rng: RandomNumberGenerator = null, no_suits: bool = false) -> Dictionary:
	var roll := rng.randf() if rng else 0.5
	match arch:
		A.SNAKE:
			return {"suit": "JERSEY" if no_suits else "WEAVE", "ammo": "HV", "tip": "SHROUD", "finish": "MATTE"}
		A.SUPPORT:
			return {"suit": "JERSEY", "ammo": "HV" if no_suits else "VISCO", "tip": "SPREAD" if roll < 0.4 else "NONE"}
		A.ANCHOR:
			return {"suit": "REACTIVE" if roll < 0.6 and not no_suits else "JERSEY", "ammo": "HV", "tip": "SIGHT"}
		A.ROOKIE:
			return {"suit": "JERSEY", "ammo": "HV", "finish": "NEON"}
	return {"suit": "JERSEY", "ammo": "HV"}

## Gear adapted to the mode:
##  CAPTURE - zones are owned by paint, so Supports and Rookies load
##            High-Viscosity and wide tips to paint fast, Snakes and Anchors
##            wear suits to vanish in their own zone.
##  STORM   - foam scrubs paint and shorts out suits, so nobody wears one;
##            everyone loads fast High-Velocity rounds for the open firefights
##            and Anchors bring the sight tip.
static func mode_gear(arch: int, mode: String, rng: RandomNumberGenerator = null, no_suits: bool = false) -> Dictionary:
	var g := default_gear(arch, rng, no_suits or mode == "STORM")
	match mode:
		"CAPTURE":
			match arch:
				A.SUPPORT, A.ROOKIE:
					g.merge({"ammo": "VISCO", "tip": "SPREAD"}, true)
				A.ANCHOR:
					g.merge({"suit": "JERSEY" if no_suits else "WEAVE", "finish": "MATTE"}, true)
		"STORM":
			g.merge({"ammo": "HV", "visor": "CLEAR"}, true)
			if g.get("tip", "NONE") == "SHROUD":
				g["tip"] = "SIGHT"
			if arch in [A.SNAKE, A.FRONT_RUNNER]:
				g["finish"] = "TEAM"
	return g

static func _why(style: String, t: Dictionary, report: Dictionary, flank_sent: bool, memory: Dictionary) -> Array[String]:
	var out: Array[String] = []
	match style:
		"aggression":
			out.append("Long-barrel Anchors lock the lanes your runners sprint through.")
		"flank":
			out.append("Supports paint the tapes so your Snakes can't crawl.")
		"lane":
			out.append("Snakes go wide to angle your static Anchors; runners carry smoke.")
		"suppress":
			out.append("Front Runners push through your paint and bunker players who reload.")
		"fragility":
			out.append("Heavy paint to rattle your low-composure players.")
		"stealth":
			out.append("Supports paint out your backdrops; everyone reads camo.")
		_:
			out.append("A balanced lineup gives them no single counter — they play straight up.")
	if flank_sent:
		out.append("They saw your wide sprint and sent a player to meet it.")
	if float(t.get("stealth", 0.0)) >= 1.0:
		out.append("You run %d Chroma-Suit%s, so they load Solvent Rounds and wide-spread tips and wear thermal/motion visors." % [int(report.get("suits", 0)), "" if int(report.get("suits", 0)) == 1 else "s"])
	elif int(report.get("visors", 0)) >= 2:
		out.append("Your visors would see through camo, so they leave their suits at home.")
	if int(report.get("smoke", 0)) == 0 and float(t["lane"]) > 1.5:
		out.append("You carry no smoke, so their lanes stay open.")
	var top_arch := -1
	var top_k := 0
	for arch in memory.keys():
		if int(memory[arch]) > top_k:
			top_k = int(memory[arch])
			top_arch = int(arch)
	if top_k >= 2:
		out.append("Adjusting: your %ss have %d tags, so they bring more %ss." % [SHORT_NAMES[top_arch], top_k, SHORT_NAMES[COUNTER_OF[top_arch]]])
	return out

## How exposed a lineup is to the best counter this roster can field:
## 0 = nothing on their bench answers it, 1 = they hold its hard counter in depth.
static func exposure(report: Dictionary, roster: Array[PlayerProfile]) -> float:
	var counts: Dictionary = report["counts"]
	var n := maxf(1.0, float(report["size"]))
	var bench := {}
	for p in roster:
		bench[p.archetype] = int(bench.get(p.archetype, 0)) + 1
	var e := 0.0
	for arch in counts.keys():
		var share := float(counts[arch]) / n
		var answer := float(bench.get(COUNTER_OF[int(arch)], 0))
		e += share * share * minf(answer, float(counts[arch])) / maxf(1.0, float(counts[arch])) * 2.0
	return clampf(e, 0.0, 1.0)
