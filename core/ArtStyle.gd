extends RefCounted
class_name ArtStyle
## Splatterline's art direction in code: per-arena palettes, per-team kits and
## the material factories that apply them (see docs/ART_DIRECTION.md).
## Arenas build every prop material through field_material(); characters get
## kit_material() over their own atlas texture.

const FIELD_SHADER := preload("res://assets/shaders/field.gdshader")
const KIT_SHADER := preload("res://assets/shaders/kit.gdshader")
const GROUND_SHADER := preload("res://assets/shaders/ground.gdshader")

enum Kind { PAINTED, WOOD, METAL, CONCRETE, RUBBER, FOLIAGE, FABRIC }

## Material key (ArenaBuilder) -> surface kind.
const KIND_BY_KEY := {
	"ply": Kind.WOOD, "crate": Kind.WOOD, "bark": Kind.WOOD, "bridge": Kind.WOOD,
	"pipe": Kind.METAL, "can": Kind.METAL, "tower": Kind.METAL, "catwalk": Kind.METAL, "truss": Kind.METAL,
	"furnace": Kind.METAL, "post": Kind.METAL, "gate0": Kind.METAL, "gate1": Kind.METAL,
	"wall": Kind.CONCRETE, "concrete": Kind.CONCRETE, "slag": Kind.CONCRETE, "rock": Kind.CONCRETE, "deadbox": Kind.CONCRETE,
	"tire": Kind.RUBBER, "pine": Kind.FOLIAGE, "brush": Kind.FOLIAGE, "tape": Kind.FABRIC,
}
## Keys that stay clean: field lines, team stripes, stations.
const NO_OVERSPRAY := ["line", "stripe", "station", "tape"]

## Per-arena palette: shadow tint, ground grime, and the three "old paint"
## colours sprayed over everything by past games.
const ARENA_PALETTES := {
	"yard": {"shadow": Color("#3A3F66"), "grime": Color("#2A2418"), "paint": [Color("#FF2E88"), Color("#B6FF1F"), Color("#FF8A1F")], "overspray": 0.55},
	"foundry": {"shadow": Color("#2B2440"), "grime": Color("#120F0E"), "paint": [Color("#FF6A00"), Color("#19D3E6"), Color("#F2F2F2")], "overspray": 0.4},
	"woods": {"shadow": Color("#233A4A"), "grime": Color("#241A10"), "paint": [Color("#FF4FA3"), Color("#FFD21F"), Color("#2FA8FF")], "overspray": 0.3},
}
## Base-colour overrides that push each arena away from generic greys.
const ARENA_TINTS := {
	"yard": {"dorito": Color("#25283A"), "can": Color("#2A2F45"), "tower": Color("#2C2F44"), "ply": Color("#C99A58")},
	"foundry": {"wall": Color("#5E5A57"), "concrete": Color("#6E6A66"), "slag": Color("#4F4540"), "pipe": Color("#7D8790")},
	"woods": {"rock": Color("#6A7266"), "bark": Color("#4E3524"), "pine": Color("#24533A"), "brush": Color("#3D6B2A")},
}

## Team kits: primary jersey, secondary pants, accent pattern, pattern id.
## 0 hoops, 1 chevron, 2 sash, 3 halftone.
const TEAM_KITS := [
	{"primary": Color("#D92332"), "secondary": Color("#1B1C22"), "accent": Color("#F2E9DC"), "pattern": 1}, # Crimson Vipers: scale chevrons
	{"primary": Color("#1E6FD9"), "secondary": Color("#10203A"), "accent": Color("#BFE3FF"), "pattern": 2}, # Cobalt Ravens: ice sash
	{"primary": Color("#E6D819"), "secondary": Color("#16161A"), "accent": Color("#16161A"), "pattern": 0}, # Acid Hornets: hornet hoops
	{"primary": Color("#43A047"), "secondary": Color("#233B1E"), "accent": Color("#E7F5C8"), "pattern": 3}, # Lime Lancers: halftone
]

static var _kit_cache: Dictionary = {}

static func palette(style: String) -> Dictionary:
	return ARENA_PALETTES.get(style, ARENA_PALETTES["yard"])

static func field_material(key: String, color: Color, rough: float, metal: float, style: String) -> ShaderMaterial:
	var pal := palette(style)
	var base_key := key.rstrip("0123456789") if not KIND_BY_KEY.has(key) else key
	var tints: Dictionary = ARENA_TINTS.get(style, {})
	var m := ShaderMaterial.new()
	m.shader = FIELD_SHADER
	m.set_shader_parameter("kind", int(KIND_BY_KEY.get(key, KIND_BY_KEY.get(base_key, Kind.PAINTED))))
	m.set_shader_parameter("base_color", tints.get(key, color))
	m.set_shader_parameter("shadow_tint", pal["shadow"])
	m.set_shader_parameter("grime_color", pal["grime"])
	var paints: Array = pal["paint"]
	m.set_shader_parameter("paint_a", paints[0])
	m.set_shader_parameter("paint_b", paints[1])
	m.set_shader_parameter("paint_c", paints[2])
	m.set_shader_parameter("overspray", 0.0 if NO_OVERSPRAY.has(base_key) else float(pal["overspray"]))
	m.set_shader_parameter("roughness_value", rough)
	m.set_shader_parameter("metallic_value", metal)
	m.set_shader_parameter("lacquer", float(LACQUER[int(KIND_BY_KEY.get(key, KIND_BY_KEY.get(base_key, Kind.PAINTED)))]))
	return m

## Clear-coat strength per surface kind (Lacquered Miniature world):
## painted inflatables and plywood gleam, concrete and fabric barely do.
const LACQUER := [0.9, 0.65, 0.45, 0.22, 0.15, 0.3, 0.08]

## Floor per arena: surface id (0 turf, 1 slab, 2 forest), low/high colours, accent.
const GROUND := {
	"yard": {"surface": 0, "low": Color("#3F7A2E"), "high": Color("#5E9B3E"), "accent": Color("#8A6A3A"), "splat": 0.4},
	"foundry": {"surface": 1, "low": Color("#4A4A4E"), "high": Color("#66666A"), "accent": Color("#1C1A1E"), "splat": 0.3},
	"woods": {"surface": 2, "low": Color("#34502A"), "high": Color("#4F6E33"), "accent": Color("#6B4A2B"), "splat": 0.2},
}

static func ground_material(style: String) -> ShaderMaterial:
	var g: Dictionary = GROUND.get(style, GROUND["yard"])
	var pal := palette(style)
	var m := ShaderMaterial.new()
	m.shader = GROUND_SHADER
	m.set_shader_parameter("surface", int(g["surface"]))
	m.set_shader_parameter("col_low", g["low"])
	m.set_shader_parameter("col_high", g["high"])
	m.set_shader_parameter("accent", g["accent"])
	m.set_shader_parameter("shadow_tint", pal["shadow"])
	var paints: Array = pal["paint"]
	m.set_shader_parameter("paint_a", paints[0])
	m.set_shader_parameter("paint_b", paints[1])
	m.set_shader_parameter("paint_c", paints[2])
	m.set_shader_parameter("splat_amount", float(g["splat"]))
	return m

static func kit(team_color_idx: int) -> Dictionary:
	return TEAM_KITS[clampi(team_color_idx, 0, TEAM_KITS.size() - 1)]

## One material per (texture, team) pair, shared by every mesh that uses it.
static func kit_material(tex: Texture2D, team_color_idx: int) -> ShaderMaterial:
	var cache_key := "%s|%d" % [tex.resource_path if tex.resource_path != "" else str(tex.get_instance_id()), team_color_idx]
	if _kit_cache.has(cache_key):
		return _kit_cache[cache_key]
	var k := kit(team_color_idx)
	var m := ShaderMaterial.new()
	m.shader = KIT_SHADER
	m.set_shader_parameter("albedo_tex", tex)
	m.set_shader_parameter("kit_primary", k["primary"])
	m.set_shader_parameter("kit_secondary", k["secondary"])
	m.set_shader_parameter("kit_accent", k["accent"])
	m.set_shader_parameter("pattern", int(k["pattern"]))
	_kit_cache[cache_key] = m
	return m

## Applies team kits to every mesh of an imported character model.
static func apply_kit(model: Node, team_color_idx: int) -> void:
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		var src := mi.get_active_material(0)
		var tex: Texture2D = null
		if src is BaseMaterial3D:
			tex = (src as BaseMaterial3D).albedo_texture
		if tex:
			mi.material_override = kit_material(tex, team_color_idx)
