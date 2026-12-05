extends RefCounted
class_name Loadout
## Pre-match gear catalog: Chroma-Suits, paint (ammo), marker tips, visors and
## kit finishes. One table drives the tactics board, the agents' stats and the
## opposing coach, so a tooltip always matches what the sim actually does.
##
## Chroma-Camo in one paragraph: a suited player standing still in front of
## paint in their own team colour is hard to see (PaintMap decides how much
## of their background is painted). Moving, or firing without a shroud,
## flickers it. The other side answers by painting over that background,
## stripping it with Solvent, flanking so the backdrop no longer lines up, or
## wearing visors that see through it.

const SUITS := {
	"JERSEY": {"label": "Team Jersey", "camo": 0.0, "move_camo": 0.0, "crawl_camo": 0.0, "sprint_camo": 0.0, "break": 1.0, "speed": 1.0,
		"tip": "Plain jersey. No camo, no armour, no speed penalty."},
	"WEAVE": {"label": "Light Chroma-Weave", "camo": 0.95, "move_camo": 0.25, "crawl_camo": 0.6, "sprint_camo": 0.0, "break": 1.1, "speed": 1.03,
		"tip": "Near-invisible while still in front of your team's paint; holds 60% while crawling.\nThin: balls break on you 10% more often. 3% faster."},
	"REACTIVE": {"label": "Heavy Reactive Armor", "camo": 0.45, "move_camo": 0.6, "crawl_camo": 0.7, "sprint_camo": 0.25, "break": 0.72, "speed": 0.9,
		"tip": "Only blurs your outline in matching paint, but holds up while moving.\nPadded: 28% more balls bounce off. 10% slower."},
}

const AMMO := {
	"HV": {"label": "High-Velocity", "velocity": 4.0, "brittle": 0.9, "spread": 1.0, "splat": 1.0, "paint": 0.1, "radius": 0.35, "strip": 0.0,
		"tip": "Fast, brittle shells for direct fights. Leaves small splats."},
	"VISCO": {"label": "High-Viscosity", "velocity": -3.0, "brittle": 0.85, "spread": 1.05, "splat": 2.3, "paint": 0.32, "radius": 0.9, "strip": 0.0,
		"tip": "Thick paint that covers big patches: sets up camo backdrops for suited teammates.\nSlower, drops more, bounces a bit more."},
	"SOLVENT": {"label": "Solvent Rounds", "velocity": -2.0, "brittle": 0.82, "spread": 1.0, "splat": 1.6, "paint": 0.0, "radius": 1.0, "strip": 0.55,
		"tip": "Strips enemy paint off surfaces, so their Chroma-Suits lose their backdrop.\nLeaves no paint of your own."},
}

const TIPS := {
	"NONE": {"label": "Stock tip", "velocity": 0.0, "spread": 1.0, "paint_radius": 1.0, "snap": 0.0, "shroud": false,
		"tip": "No attachment."},
	"SHROUD": {"label": "Suppressor Shroud", "velocity": -2.0, "spread": 1.0, "paint_radius": 1.0, "snap": 0.0, "shroud": true,
		"tip": "Quiet shots: firing doesn't flicker your camo and gives your position away less.\n2 m/s slower."},
	"SPREAD": {"label": "Wide-Spread Tip", "velocity": 0.0, "spread": 1.55, "paint_radius": 1.5, "snap": 0.0, "shroud": false,
		"tip": "Sprays a wide pattern: great for painting out camo and suppressing, bad for picks."},
	"SIGHT": {"label": "Sight Rail", "velocity": 0.0, "spread": 0.85, "paint_radius": 1.0, "snap": 0.1, "shroud": false,
		"tip": "15% tighter groups, but each snap-shot takes 0.1 s longer to line up."},
}

const VISORS := {
	"CLEAR": {"label": "Clear goggle", "camo_mult": 1.0, "motion": false, "fov": 0.0, "range": 1.0,
		"tip": "Standard lens. Full field of view."},
	"THERMAL": {"label": "Thermal visor", "camo_mult": 0.35, "motion": false, "fov": -25.0, "range": 1.0,
		"tip": "Sees through 65% of any Chroma-Suit's camo, but narrows your field of view."},
	"MOTION": {"label": "Motion visor", "camo_mult": 1.0, "motion": true, "fov": 0.0, "range": 0.82,
		"tip": "Anyone moving or firing shows up regardless of camo.\nShorter spotting range (82%)."},
}

const FINISHES := {
	"TEAM": {"label": "Team colours", "camo": 0.0, "spot": 1.0, "composure": 0.0, "bright": 0.0, "dull": 0.0,
		"tip": "Your club's standard kit."},
	"MATTE": {"label": "Matte field", "camo": 0.08, "spot": 0.95, "composure": -0.04, "bright": 0.0, "dull": 0.45,
		"tip": "Flat, dull kit: +8% camo and slightly harder to spot.\nLess hype: composure -4%."},
	"NEON": {"label": "Neon flash", "camo": -0.1, "spot": 1.15, "composure": 0.08, "bright": 1.0, "dull": 0.0,
		"tip": "Loud kit that fires the team up: composure +8%.\nSpotted from 15% further and camo -10%."},
}

const KEYS := ["suit", "ammo", "tip", "visor", "finish"]
const TABLES := {"suit": SUITS, "ammo": AMMO, "tip": TIPS, "visor": VISORS, "finish": FINISHES}
const DEFAULTS := {"suit": "JERSEY", "ammo": "HV", "tip": "NONE", "visor": "CLEAR", "finish": "TEAM"}

static func get_entry(kind: String, id: String) -> Dictionary:
	var table: Dictionary = TABLES[kind]
	return table.get(id, table[DEFAULTS[kind]])

static func pick(plan: Dictionary, kind: String) -> String:
	var id := str(plan.get(kind, DEFAULTS[kind]))
	return id if (TABLES[kind] as Dictionary).has(id) else str(DEFAULTS[kind])

static func ids(kind: String) -> Array:
	return (TABLES[kind] as Dictionary).keys()

static func labels(kind: String) -> Array:
	var out: Array = []
	for id in ids(kind):
		out.append(str((TABLES[kind][id] as Dictionary)["label"]))
	return out

## Combined tooltip for a picker: every option and what it does.
static func tooltip(kind: String) -> String:
	var parts: PackedStringArray = []
	for id in ids(kind):
		var e: Dictionary = TABLES[kind][id]
		parts.append("%s: %s" % [e["label"], e["tip"]])
	return "\n\n".join(parts)

## One plain line on what a slot's gear does to that player, for the card.
static func summary(plan: Dictionary) -> String:
	var suit := get_entry("suit", pick(plan, "suit"))
	var ammo := get_entry("ammo", pick(plan, "ammo"))
	var tip := get_entry("tip", pick(plan, "tip"))
	var visor := get_entry("visor", pick(plan, "visor"))
	var fin := get_entry("finish", pick(plan, "finish"))
	var camo := clampf(float(suit["camo"]) + (float(fin["camo"]) if float(suit["camo"]) > 0.0 else 0.0), 0.0, 0.98)
	var bits: PackedStringArray = []
	bits.append("Speed %d%%" % int(round(float(suit["speed"]) * 100.0)))
	bits.append("Hits that break %d%%" % int(round(float(suit["break"]) * 100.0)))
	if camo > 0.0:
		bits.append("Camo up to %d%% still" % int(round(camo * 100.0)))
	bits.append("%s paint %+d m/s" % [ammo["label"], int(float(ammo["velocity"]) + float(tip["velocity"]))])
	if float(ammo["strip"]) > 0.0:
		bits.append("strips enemy paint")
	if bool(tip["shroud"]):
		bits.append("silent")
	if float(visor["camo_mult"]) < 1.0:
		bits.append("sees through %d%% camo" % int(round((1.0 - float(visor["camo_mult"])) * 100.0)))
	if bool(visor["motion"]):
		bits.append("tracks movers")
	return " · ".join(bits)
