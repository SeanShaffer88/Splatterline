# Splatterline art direction

**One line:** a *lacquered miniature* of a paintball park, played by chunky
cel-shaded figures. Flat toon bands, cool tinted shadows, a hard clear-coat
gloss and a gilded ink edge on every prop, and paint everywhere: old paint
from past games, live wet paint from this one, and Chroma-Camo shimmer on top.

## 0. Style decision (from the style boards)

The three boards offered 24 bespoke directions, 24 classic game styles and a
list of character + world fusions. The pick:

| Layer | Style | Why it fits Splatterline |
|---|---|---|
| **World** | **Lacquered Miniature** (bespoke board) | The default camera is a long-lens tabletop command view. A varnished diorama is exactly what that lens looks at. Gloss highlights read at 110 m where texture detail can't, and deep lacquer base tones make neon paint pop. |
| **Characters** | **Chibi + Low-Poly 3D, cel-shaded** (fusion board) | The Kenney blocky figures already have chibi proportions and low-poly faces. Cel bands plus a single gloss highlight make them read as painted game pieces on the board. Team kits keep pattern + colour for colour-blind play. |
| **Paint** | Wet gloss over matte | Fresh paint is glossy (low-roughness decals and floor), old overspray is matte. Readable "new vs old" without UI. |
| **Effects** | Clean graphic shapes, no realism | Foam is an opaque bubbling toon dome; zone and foam warnings are flat white rings. No smoke-and-light realism, which fights readability at distance. |

Rejected, and why: *Hyperrealism*, *Noir* and *Smoke-and-Light* (paint colour is
gameplay; they mute it). *Pixel*, *Voxel* and *Retro 16-bit* (lose silhouette
at command-view distance). *Watercolor*, *Chalk Pastel* and *Impressionist*
(soft edges blur where cover starts and stops, which is the one thing that must
be exact).

Implementation:
- `field.gdshader`: `lacquer` (per kind, `ArtStyle.LACQUER`), stepped two-level gloss, and a `edge_gold` line inside the silhouette before the inked rim.
- `kit.gdshader`: one hard highlight, removed by the Matte finish.
- `SplatterDecalPool`: wet ORM (roughness 0.12).
- `ground.gdshader`: live PaintMap paint with gloss.
- `foam.gdshader`: banded foam dome.

The look is built in code, so it applies to every file automatically:

| Layer | Where | What it does |
|---|---|---|
| Props and bunkers | `assets/shaders/field.gdshader` via `ArtStyle.field_material()` | Material-specific variation, low overspray, ground grime, inked rim, banded light, dithered occluder fade |
| Floor | `assets/shaders/ground.gdshader` via `ArtStyle.ground_material()` | Mowed turf, concrete slabs or forest floor, plus faded splats |
| Characters | `assets/shaders/kit.gdshader` via `ArtStyle.apply_kit()` | Team kit recolour and pattern on the stock atlas, kit finish, Chroma-Camo dissolve and shimmer |
| Grade | `ArenaBuilder._build_environment()` | Saturation 1.18, contrast 1.06, filmic tonemap, light glow |
| Offline bake | `tools/blender/stylize_assets.py` | The same kit recolour baked into GLBs and PNGs, with posterize, ink outline and camo variants |

All palette values live in `core/ArtStyle.gd`. Change them there and every arena, kit and material follows.

---

## 1. Review of the current assets

### Characters: Kenney blocky set (`assets/characters/character-a..r.glb`)
- **Strengths:** clean low-poly silhouettes and readable animations. Every model shares one 1024² atlas layout: head top-left, torso bottom-left, sleeves and legs bottom-right.
- **Why it reads generic:** the stock colours are a widely recognised free-asset palette, mostly flat. Teams were told apart only by the ring under each player.
- **Changes made:**
  - The jersey and sleeves are recoloured to the team primary and the pants to the team secondary. The shift keeps each pixel's relative brightness, so the artist's shading survives.
  - Each team gets a printed pattern on the torso: chevron, sash, hoops or halftone.
  - Skin is sampled from the face and left alone, as is the dark atlas padding.
  - A team-coloured rim light is added.
  - Kit finishes are now gear: Matte desaturates the kit, Neon adds glow.
- **Next (manual art pass):** model a pod pack and a mask visor for each team so the head region carries identity too. Today the head stays stock.

### Arena props: procedural meshes (`arenas/ArenaBuilder.gd`)
- **Strengths:** clear, gameplay-first shapes in fixed fair layouts.
- **Why it reads generic:** each surface was one flat StandardMaterial colour, so plywood, steel and rock differed only in hue.
- **Changes made:** every material key maps to a surface kind with its own procedural treatment, applied in world space so there are no UV seams.

| Kind | Keys | Variation |
|---|---|---|
| Wood | ply, crate, bark, bridge | Long grain, plank seams |
| Metal | pipe, can, tower, catwalk, truss, furnace, post, gates | Brushed streaks, rust bloom low down, stepped specular glint |
| Concrete | wall, concrete, slag, rock, deadbox | Speckle, rain streaks, stains |
| Rubber | tire | Dusty tops, scuffs |
| Foliage | pine, brush | Clumped hue shifts so trees don't read as one colour |
| Fabric | tape | Weave |

  Every kind except foliage gets old-paint overspray, mostly below waist height, plus ground-contact grime so props sit in the field instead of floating.

### Floor (previously a noise texture)
- **Hyperball Yard:** mowed turf stripes running toward each base, like a sports pitch.
- **Abandoned Foundry:** 6 m poured slabs with dark expansion joints and oil stains.
- **Pine Creek Woods:** leaf litter with dirt showing through on worn paths along the river.
- **All arenas:** sparse, faded splats from earlier games (low contrast, so live paint still pops).

### Splats (`entities/world/SplatterDecalPool.gd`)
- Procedural splat masks (blob, droplets, streaks) tinted by team colour. Each splat now records which team owns it.
- High-Viscosity paint leaves splats 2.3× bigger. Solvent dissolves the other team's splats and leaves a pale wet wash.

### Sky and environment
- Procedural skies per arena, kept as they were. Woods fog was lowered (0.0007) so the long-lens command view isn't washed out.
- Directional shadows now reach 260 m, because the command view sits about 110 m out.

### UI (`ui/UITheme.gd`)
- A dark panel UI with a red accent, already distinct. Camo states use one fixed colour, ice cyan `#9FF6FF`, everywhere: HUD, feed, inspector, replay marker and suit shimmer.

---

## 2. Palettes

### Arena palettes
Each arena has a shadow tint, a ground grime colour and three "old paint" colours from past games.

| Arena | Shadow | Grime | Old paint A | B | C | Overspray |
|---|---|---|---|---|---|---|
| Hyperball Yard | `#3A3F66` | `#2A2418` | `#FF2E88` hot pink | `#B6FF1F` acid lime | `#FF8A1F` safety orange | 0.55 |
| Abandoned Foundry | `#2B2440` | `#120F0E` | `#FF6A00` molten | `#19D3E6` coolant cyan | `#F2F2F2` primer white | 0.40 |
| Pine Creek Woods | `#233A4A` | `#241A10` | `#FF4FA3` | `#FFD21F` | `#2FA8FF` | 0.30 |

Floor colours (low → high, accent):
- Yard turf: `#3F7A2E` → `#5E9B3E`, accent `#8A6A3A`
- Foundry slab: `#4A4A4E` → `#66666A`, accent `#1C1A1E`
- Woods floor: `#34502A` → `#4F6E33`, accent `#6B4A2B`

### Team kits
| Club | Primary | Secondary | Accent | Pattern |
|---|---|---|---|---|
| Crimson Vipers | `#D92332` | `#1B1C22` | `#F2E9DC` | Scale chevrons |
| Cobalt Ravens | `#1E6FD9` | `#10203A` | `#BFE3FF` | Ice sash |
| Acid Hornets | `#E6D819` | `#16161A` | `#16161A` | Hornet hoops |
| Lime Lancers | `#43A047` | `#233B1E` | `#E7F5C8` | Halftone dots |

### Gameplay colours
- Chroma-Camo shimmer: `#9FF6FF`, mixed 35% toward the kit primary.
- Solvent rounds and wash: `#D8F4FF`.

---

## 3. Style-transfer directions

These are the rules for any new asset, made by hand or generated.

1. **Screen-print lighting.** Three toon bands (`bands = 3`). Shadows are tinted toward the arena's shadow colour, never neutral grey. No smooth CG falloff. Speculars are stepped, and only on metal.
2. **Paint is the texture.** Every surface below about 1.8 m carries overspray from the arena palette. Clean surfaces only where it makes sense: field lines, team stripes, start stations, tape.
3. **Ink edges.** Silhouettes are darkened slightly by an inked rim, because the camera is high and far away and shape must read before detail. Offline, use the inverted-hull outline (`--ink`).
4. **Big shapes, small noise.** All variation is low-frequency and world-space: grain, slabs, clumps. Never fine photographic texture, which turns to mush at command-view distance.
5. **Team identity on the torso.** Pattern plus colour, so teams are readable even for colour-blind players. Every kit pairs a colour with a distinct shape language: chevrons, a diagonal sash, horizontal hoops or dots.
6. **Camo is digital, not transparent.** A suited player dissolves in a coarse ordered dither with a rippling cyan rim, rather than fading out with alpha. It reads as "hidden but tracked" and never has sorting problems.
7. **Readable from the tabletop.** At the command-view lens (21° FOV, 50° pitch, ~110 m) a player is about 25 px tall. Team ring, kit colour and pattern carry identity, and labels scale down to 50%.

For AI or style-transfer tools, use this prompt direction: *"lacquered tabletop miniature, glossy varnish highlight, thin gilded edge lines, 3 flat light bands, cool indigo shadows, neon paint overspray low on every surface, chunky chibi low-poly cel-shaded figures, no photoreal texture."* Avoid "realistic", "PBR" and "gritty".

---

## 4. Automating it across many files

### In Godot (runtime, every asset)
Nothing to run. `ArenaBuilder._mat()` sends every prop material through `ArtStyle.field_material()`, and `SquadAgent._build_model()` applies `ArtStyle.apply_kit()`. To restyle:
- **Change a palette:** edit `ARENA_PALETTES`, `ARENA_TINTS`, `GROUND` or `TEAM_KITS` in `core/ArtStyle.gd`.
- **Add a surface kind:** add the key to `KIND_BY_KEY` and a branch in `surface_variation()` in `field.gdshader`.
- **Add a kit pattern:** add a branch in `kit_pattern()` in both `kit.gdshader` and the Blender script.

### In Blender (offline bake: store art, trailers, other engines)
```
blender -b --factory-startup -P tools/blender/stylize_assets.py -- --in assets/characters --out build/stylized --kits all --posterize 5 --ink --camo
```
For each `.glb` × kit it writes:
- `<name>_<kit>.glb`
- `<name>_<kit>_camo.glb` (with `--camo`)
- the recoloured textures in `Textures/`

The atlas regions and the recolour maths are the same as `kit.gdshader`, so the baked look matches the game. Verified on Blender 5.3: 2 models × 2 kits × camo gives 8 GLBs and 8 textures.
