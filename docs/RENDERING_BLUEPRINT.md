# Splatterline rendering, lighting and optimization blueprint

**Scope:** Godot 4.7, Forward+ renderer, Windows desktop. Written for Splatterline's own scene, not a generic project:

- **Camera:** a long-lens command view. FOV 21°, pitch 50°, roughly 70–165 m from the field. This is the default camera, so the whole arena is on screen most of the time.
- **Characters:** 10 skinned characters, each with a Label3D, team ring and gear meshes.
- **Projectiles and paint:**
  - Up to 400 pooled paintballs in flight.
  - A splat decal pool.
  - A 0.5 m PaintMap grid that drives Chroma-Camo, Paint Capture zones and the floor's live paint.
- **Arenas:** procedural, built in code at load time. Three of them: an open yard, a walled foundry, and a pine wood with river.
- **Mode effects:** Paintstorm foam pools (up to 5 translucent-looking domes), Capture zone discs, smoke grenades.

**Targets:**
- **Frame rate:** 60 fps at 1080p on a GTX 1060 / RX 580-class GPU, which is the "Medium" preset below.
- **High:** 1440p at 60+ fps.
- **Low/Potato:** integrated graphics at 720p, 30–60 fps.

Every value below is a starting point. Change one at a time and measure it with the workflow in §9.

---

## 1. Frame budget

At 60 fps the frame is 16.6 ms. Plan it like this, and treat anything over budget in the profiler as the bug to fix first.

| Slice | Budget | What lives here in Splatterline |
|---|---|---|
| Game logic (physics + scripts) | 4.0 ms | 10 agents × UtilityAI (staggered 0.25 s), paintball raycasts, PaintMap writes, CaptureZones/FoamStorm ticks |
| Navigation | 0.5 ms | NavigationAgent3D path queries (on move orders only) |
| Render CPU (culling, draw submission) | 2.5 ms | ~300–600 draw calls after culling |
| GPU: depth prepass + opaque | 5.0 ms | Toon field shader, ground shader with live paint, kit shader |
| GPU: shadows | 1.5 ms | One directional light, 4096 atlas |
| GPU: decals + transparent + post | 2.0 ms | Splat decals, foam, glow, SSAO, tonemap |
| Headroom | 1.1 ms | Spikes: wave spawns, burst fire, GC |

Watch the per-frame numbers, not averages. A single 40 ms hitch at a foam wave or a bunker rush is worse than a steady 15 ms.

---

## 2. `project.godot` rendering settings (Forward+)

Current project settings are minimal: MSAA 2× and a 4096 directional shadow atlas. This is the recommended "Medium" baseline. Paste it into the `[rendering]` section, then use the tuning table in §10 for the other presets.

```ini
[rendering]

renderer/rendering_method="forward_plus"

; --- Anti-aliasing ---------------------------------------------------------
; MSAA cleans the geometric edges the toon look depends on (bunker silhouettes,
; inked rims). TAA is OFF: 20 mm paintballs moving 90 m/s ghost and smear under
; TAA, and the dithered Chroma-Camo pattern shimmers through TAA's history.
anti_aliasing/quality/msaa_3d=2
anti_aliasing/quality/screen_space_aa=0
anti_aliasing/quality/use_taa=false
anti_aliasing/quality/use_debanding=true

; --- Resolution scaling ----------------------------------------------------
; 1.0 on Medium/High. Low drops to 0.77 with FSR 1 (spatial, no history, so no
; ghosting on paintballs). FSR 2 is temporal: only use it at <= 0.67 scale and
; accept some ball smear.
scaling_3d/mode=0          ; 0 bilinear (native at 1.0), 1 FSR 1, 2 FSR 2
scaling_3d/scale=1.0
scaling_3d/fsr_sharpness=0.2

; --- Shadows ---------------------------------------------------------------
; One sun. The command view sees ~110 m of field, so the sun's
; directional_shadow_max_distance is 260 m (set in ArenaBuilder). Use 2 PSSM
; splits: near players stay crisp, far bunkers still ground themselves.
lights_and_shadows/directional_shadow/size=4096
lights_and_shadows/directional_shadow/soft_shadow_filter_quality=1
lights_and_shadows/directional_shadow/16_bits=true
; No omni/spot shadows are used; keep the positional atlas small.
lights_and_shadows/positional_shadow/atlas_size=1024

; --- Clustered elements ----------------------------------------------------
; Decals + omni/spot lights + reflection probes visible at once share this
; cap (default 512). The splat decal pool is kept at 420 so the whole-field
; command view never drops decals; older ground paint is drawn from the
; PaintMap texture in ground.gdshader instead.
limits/cluster_builder/max_clustered_elements=512

; --- Textures --------------------------------------------------------------
textures/vram_compression/import_s3tc_bptc=true
textures/default_filters/anisotropic_filtering_level=2

; --- Occlusion culling (see section 6) ---------------------------------------
occlusion_culling/use_occlusion_culling=false
```

Why each big switch is set the way it is:

- **SDFGI: off.**
  - The arenas are procedural and open-air, and the toon light model bands diffuse light into three steps. That throws away most of the bounce detail SDFGI pays 2–4 ms for.
  - Use sky ambient plus SSAO instead, as now, and fake bounce with the cool `shadow_tint` in the shaders.
- **LightmapGI: not usable as-is.**
  - Lightmaps are baked in the editor against saved scenes. Splatterline builds its geometry at runtime, so there is nothing to bake against.
  - If an arena is ever authored as a `.tscn`, bake it: static field, one sun, cheap at runtime. It is the right GI for a fixed field.
- **VoxelGI: off.** It has the same cost problem as SDFGI and needs a bake.
- **SSAO: on (Medium+).** It is cheap at command-view distance and grounds bunkers. Lower its radius on Low (§10).
- **Glow: on, light.** Intensity 0.4 with the default threshold. The only HDR-bright pixels are Neon kits, the Chroma-Camo shimmer and the foundry furnace. Keep it that way so glow stays a gameplay signal and doesn't haze the field.
- **Fog: depth fog only, and only in the woods.** Density 0.0007, `sky_affect` 0.4. Volumetric fog is off: at 110 m camera distance it costs a lot and washes out team colours.

---

## 3. Paintball-specific visual requirements

| Need | Why it matters | How |
|---|---|---|
| **Balls readable in flight** | The whole game is reading where paint is going | Unshaded, emissive team colour on a 12-segment sphere. No shadow casting (already off). Glow picks them up slightly. Do **not** use particles or trails per ball: 400 balls × a trail is the single biggest overdraw risk. If you want streaks, stretch the ball mesh along velocity in `vertex()` (one draw, zero overdraw). |
| **Hits pop, misses don't** | Hits are the drama | Splat decal + "splat" SFX only on agent breaks and hard cover. Misses into ground write to the PaintMap and spawn a decal from the ring buffer. |
| **Paint persists all point** | Chroma-Camo and Paint Capture are about accumulated paint | Accumulated paint lives in the PaintMap grid and is rendered by `ground.gdshader` (`live_paint` sampler). Decals are a short ring buffer for fresh splat shapes and bunker faces. |
| **Team colours never ambiguous** | Colour-blind readability | Every team pairs a hue with a jersey pattern (`kit.gdshader`). Paint uses the same hue. Never tint the grade enough to shift team hues. |
| **Camo reads as "hidden but tracked"** | Fairness: the viewer must believe it | Ordered-dither dissolve, not alpha (no sorting issues, works with MSAA). Cyan shimmer rim. Stays opaque-pass. |
| **Foam is unmistakable** | Paintstorm telegraphs must be read before they rise | White, pulsing ring on the ground 3.5 s ahead (no depth test, so it's never hidden). Opaque toon foam dome, no alpha, no particles. |
| **Wet paint is glossy** | "Fresh" vs "old" paint at a glance | Decals carry a tiny ORM texture with roughness 0.12. The ground shader drops roughness where live paint is present. Old overspray stays matte. |

---

## 4. Shader patterns

### 4.1 Splat decals: albedo + wet ORM, pooled

```gdscript
# SplatterDecalPool._ready(): one shared 4x4 ORM texture (R=AO 1, G=roughness 0.12, B=metal 0).
var orm := Image.create(4, 4, false, Image.FORMAT_RGB8)
orm.fill(Color(1.0, 0.12, 0.0))
var wet_orm := ImageTexture.create_from_image(orm)
for i in max_decals:
	var d := Decal.new()
	d.texture_orm = wet_orm        # albedo alpha masks it to the splat shape
	d.cull_mask = 1                # world layer only: never paint onto agents
	d.normal_fade = 0.35           # no stretching down bunker sides
	d.upper_fade = 0.15
	d.lower_fade = 0.15
	d.visible = false
	add_child(d)
```

Rules:
- **Pool, never instance.** Recycle the oldest decal (ring buffer). Toggling `visible` is free. `add_child`/`queue_free` per shot is not.
- **Size the projection box tightly.** A tall box paints both faces of thin plywood.
- **Splat textures are generated once** (`generate_splat_textures`, 4 × 128² masks). Keep them small: at command-view distance a splat covers 6–20 px.
- **Decal normal maps:** skip them. Splats are flat paint, and the stepped toon light would only show the normal as noise.

### 4.2 Triplanar / world-space surfaces (bunkers, walls, props)

Procedural props have no authored UVs, so every surface pattern is computed in world space (`field.gdshader`). For imported, textured props, use true triplanar mapping:

```glsl
// Triplanar sample: blend three planar projections by the world normal.
vec3 triplanar(sampler2D tex, vec3 wp, vec3 wn, float scale) {
	vec3 w = pow(abs(wn), vec3(4.0));
	w /= (w.x + w.y + w.z);
	vec3 x = texture(tex, wp.zy * scale).rgb;
	vec3 y = texture(tex, wp.xz * scale).rgb;
	vec3 z = texture(tex, wp.xy * scale).rgb;
	return x * w.x + y * w.y + z * w.z;
}
```

Cost: 3 samples per texture. Use it for albedo only. Do roughness and AO with the procedural world-space noise already in `field.gdshader` rather than triplanar ORM (that would be another 3 samples).

### 4.3 Lean materials

- **One shader per surface family:** `field` (props), `ground` (floor), `kit` (characters), `foam`, plus a few StandardMaterial3D for water/glow. Fewer shaders means fewer pipeline variants and fewer compile stutters.
- **Vary materials with uniforms, not new shaders:** `kind`, `lacquer`, palette colours.
- **Per-instance values use `instance uniform`:** `camo`, `finish_bright`, `finish_dull` in `kit.gdshader`, set with `set_instance_shader_parameter`. Ten players share **one** material, so they batch and don't duplicate pipelines.
- **No `discard` except the dithers:** camo dissolve and occluder fade. `discard` disables early-Z for that material, so keep it out of the floor shader.
- **Avoid `SCREEN_TEXTURE`/`DEPTH_TEXTURE` reads in opaque materials.** Each one forces a copy.

### 4.4 ORM packing for imported assets

When real textured models arrive, pack Occlusion (R), Roughness (G) and Metallic (B) into one texture and use `ORMMaterial3D` (or one `sampler2D orm` in a shader):

| Channel | Data | Import |
|---|---|---|
| R | Ambient occlusion | Linear |
| G | Roughness | Linear |
| B | Metallic | Linear |

That is one fetch instead of three, and one VRAM-compressed texture. Import as **VRAM Compressed**, with **Normal Map** off and **sRGB** off for ORM.

### 4.5 Particles (GPUParticles3D) and overdraw

Splatterline uses almost no particles on purpose. When adding them, for example a splat burst on a hit, a slide dust puff, or foam bubbles:

```gdscript
var p := GPUParticles3D.new()
p.one_shot = true
p.emitting = false
p.amount = 12                  # a burst, not a fountain
p.lifetime = 0.35
p.explosiveness = 1.0
p.fixed_fps = 30               # simulation cost independent of frame rate
p.local_coords = false
p.visibility_aabb = AABB(Vector3(-1, -0.2, -1), Vector3(2, 1.4, 2))  # tight AABB = correct culling
var pm := ParticleProcessMaterial.new()
pm.initial_velocity_min = 2.0
pm.initial_velocity_max = 4.0
pm.gravity = Vector3(0, -12, 0)
p.process_material = pm
var quad := QuadMesh.new()
quad.size = Vector2(0.08, 0.08)  # small quads: overdraw scales with area
p.draw_pass_1 = quad
# Pool 16 of these and restart() the oldest on each hit.
```

Overdraw rules:
- **Keep particles small and opaque where possible.** Use alpha-scissor, not alpha-blend, for paint droplets.
- **No large soft smoke billboards stacked on top of each other.** Smoke grenades already use a few big meshes. That's fine at 1–3 grenades, but cap them.
- **Check with the overdraw view:** Perspective menu → Display Overdraw. Bright areas over 4× are the problem.

---

## 5. Occlusion culling and visibility ranges

- **OccluderInstance3D: honest assessment.** The default command view looks down at 50° on an open field. Almost nothing is hidden behind anything, so occlusion culling would mostly cost CPU and save little. It is **off** in the baseline. Turn it on when:
  - the close follow camera is used (behind-the-shoulder views in the Foundry); or
  - an arena is authored with tall walls, for example a future indoor or urban map.

  The arenas are procedural, so add occluders in code next to the big walls:

```gdscript
# ArenaBuilder, after building a wall/tower body (only for large, solid props):
var occ := OccluderInstance3D.new()
var box := BoxOccluder3D.new()
box.size = wall_size * Vector3(0.95, 0.95, 0.95)  # slightly inside the mesh: no false culling
occ.occluder = box
occ.position = wall_center
add_child(occ)
# and set rendering/occlusion_culling/use_occlusion_culling=true
```

- **Visibility ranges: use them now.** They are the cheaper win. Fade small props, tree detail and labels that don't read at command-view distance:

```gdscript
# Small clutter (cans, crates, tyres): gone past 140 m, faded out over 15 m.
mi.visibility_range_end = 140.0
mi.visibility_range_end_margin = 15.0
mi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
```

Two exceptions:
- **Bunkers:** never give them a visibility range. They are gameplay.
- **Label3D:** these are `fixed_size` and scaled by `SquadAgent.label_scale`. Don't range-cull them, because the player needs names.

---

## 6. LOD, impostors, MultiMesh, decal pooling

| Technique | Use in Splatterline | Notes |
|---|---|---|
| **Automatic mesh LOD** | Character GLBs (on import), any imported prop | On by default for imported meshes. Tune `Mesh LOD threshold` per viewport (`mesh_lod_threshold`, default 1.0). Raise it to 2–4 on Low. Procedural BoxMesh bunkers are too simple to need LOD. |
| **Impostors** | Pine Creek trees, if tree meshes get heavier | Swap to a camera-facing quad (or an octahedral impostor) past ~90 m using visibility ranges on the high mesh and the impostor. Godot has no built-in impostor baker. **Search the Asset Library for "impostor"** and evaluate a community addon. No specific addon is recommended here. |
| **MultiMesh** | Trees, brush, tyres, stakes, any repeated prop | One draw call for N instances. Put repeated props in a MultiMeshInstance3D with per-instance colour (`use_colors = true`) for variety. Each MultiMesh is culled as one AABB, so split large forests into 4–6 spatial chunks so off-screen chunks still cull. |
| **Decal pooling** | Splats (done) | 420-decal ring buffer, under the clustered cap. Accumulated paint moved to the PaintMap texture. |
| **Projectile pooling** | Paintballs (done) | 400 pre-made balls; `visible` + `set_physics_process` toggles. |
| **Label culling** | Names/barks | Hide bark labels when off-screen. `fixed_size` labels are cheap otherwise. |

### Texture compression and memory budgets

| Asset class | Import mode | Budget (VRAM) |
|---|---|---|
| Character atlas (1024², shared) | VRAM Compressed (BPTC/S3TC), mipmaps on | 1.4 MB per variant |
| Splat masks (4 × 128²) | Generated at runtime, RGBA8 | 0.3 MB |
| PaintMap live texture (~150 × 100 RG8) | Runtime ImageTexture, linear filter | < 0.1 MB |
| Sky, ground: procedural | — | 0 |
| Future prop textures | VRAM Compressed + ORM packed, ≤ 1024² | 32 MB total |
| Shadow atlas 4096² (16-bit) | — | 32 MB |
| **Total target** | | **≤ 512 MB VRAM on Medium; ≤ 256 MB on Low** |

Check real numbers with `Performance.RENDER_VIDEO_MEM_USED` (§9) at the start of a point and after a long Paintstorm point.

---

## 7. Paint system rendering: decals vs the PaintMap texture

This is the one architecture decision with the biggest performance impact.

- **Decals alone (before this change):**
  - Every splat was a Decal node, and the pool held 2,500.
  - Forward+ renders at most `max_clustered_elements` decals and lights per view (default 512), so the full-field command view silently dropped most of them.
  - Raising the cap to 2,500+ makes every cluster's decal list long, and GPU cost scales with that.
- **PaintMap texture (current):**
  - The 0.5 m paint grid the gameplay already maintains (camo backdrops, capture zones, foam scrub) is uploaded as a small RG8 texture at 5 Hz, only when it changed (`MatchDirector._push_paint`).
  - `ground.gdshader` samples it and breaks the cell edges with world-space noise so it reads as splatter, not squares.
  - The cost is one texture fetch per floor pixel.
- **Decals now only add detail:** fresh splat silhouettes, wet gloss, and paint on bunker faces.

The same texture could tint bunker bases in `field.gdshader` (sample at `wpos.xz`, fade with height). This is left as an optional next step.

---

## 8. Lighting summary

| Element | Setting | Reason |
|---|---|---|
| Sun | One DirectionalLight3D, shadows on, max distance 260 m, 2 splits | Command view is ~110 m out |
| Ambient | Sky, energy ~1.0 | Fills toon shadow band; no GI needed |
| Shadow colour | Baked into shaders (`shadow_tint`) | Cool indigo shadows are an art-direction rule; independent of GI |
| SSAO | On (radius ~1.0, intensity ~1.0) | Grounds bunkers cheaply |
| Glow | 0.4, default HDR threshold | Neon kits, camo shimmer, furnace only |
| Tonemap | Filmic, saturation 1.18, contrast 1.06 | Already in `ArenaBuilder._build_environment()` |
| Specular | Stepped "lacquer" highlight in shaders | Art direction (Lacquered Miniature); no reflection probes needed |

---

## 9. Profiling workflow

1. **Reproduce a worst case on purpose.** Run a sim that stresses the frame:

   ```
   Godot_v4.7.2-stable_win64.exe --path . -- --autoplay=pine_creek_woods --mode=storm --points=1
   ```

   That gives the most props, foam waves and long points. Do the same with `--mode=capture` for the paint-heavy case.
2. **Check the editor Debugger → Monitors tab** (run from the editor). Watch:
   - FPS and Process time
   - Physics time
   - Objects
   - `Render: Total Objects / Primitives / Draw Calls In Frame`
   - Video memory
3. **Use the Debugger → Profiler** for script hot spots. Expect `UtilityAI._evaluate_and_act`, `SquadAgent.scan`, `Paintball._physics_process` and `PaintMap._disc` near the top. The Visual Profiler gives the CPU/GPU split for each render pass.
4. **Add custom monitors** for game-specific load, which then show in the Monitors tab:

   ```gdscript
   # In MatchDirector._ready():
   Performance.add_custom_monitor("splatterline/balls_in_flight", func() -> int:
   	return projectile_pool.active_count() if projectile_pool.has_method("active_count") else 0)
   Performance.add_custom_monitor("splatterline/decals_visible", func() -> int:
   	return decal_pool.active_count)
   Performance.add_custom_monitor("splatterline/foam_pools", func() -> int:
   	return storm.pools.size() if storm else 0)
   ```

5. **Log frame numbers in headless/CI runs:**

   ```gdscript
   var vp := get_viewport().get_viewport_rid()
   RenderingServer.viewport_set_measure_render_time(vp, true)
   # each second:
   print("cpu %.2f ms gpu %.2f ms draws %d" % [
   	RenderingServer.viewport_get_measured_render_time_cpu(vp),
   	RenderingServer.viewport_get_measured_render_time_gpu(vp),
   	RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)])
   ```

6. **Use RenderDoc** for GPU-side questions: which pass, how much overdraw, which shader.
   - Launch the exported build (or the editor's game process) from RenderDoc with the Vulkan driver (`--rendering-driver vulkan`), capture a frame mid-firefight, and inspect it in the Event Browser.
   - Look at the decal/cluster pass, the shadow pass, and any full-screen pass that's more expensive than expected.
7. **Change one setting, re-run the same sim and compare.** Keep a small CSV: setting, cpu ms, gpu ms, draws, VRAM.

---

## 10. Tuning table

| Setting | Potato | Low | Medium (baseline) | High | GPU cost | Notes |
|---|---|---|---|---|---|---|
| `scaling_3d/scale` | 0.6 | 0.77 | 1.0 | 1.0 | ★★★ | Biggest single lever |
| `scaling_3d/mode` | FSR 1 | FSR 1 | Bilinear (off) | Bilinear (off) | — | Spatial upscale only; FSR 2 smears balls |
| `msaa_3d` | Off | Off | 2× | 4× | ★★ | Toon edges need it more than TAA |
| `screen_space_aa` | FXAA | FXAA | Off | Off | ★ | Only when MSAA is off |
| `use_taa` | Off | Off | Off | Off | ★★ | Ghosts paintballs and camo dither |
| Directional shadow size | 1024 | 2048 | 4096 | 4096 | ★★ | |
| Shadow `max_distance` | 140 | 200 | 260 | 260 | ★★ | Command view needs ~110 m minimum |
| Soft shadow filter | Hard | Hard | Low | Medium | ★ | Toon look prefers crisp |
| SSAO | Off | Off (or half-size) | On | On, quality High | ★★ | |
| Glow | Off | On | On | On | ★ | |
| Woods fog | Off | On | On | On | ★ | Depth fog only |
| SDFGI / VoxelGI | Off | Off | Off | Off | ★★★★ | See §2 |
| Decal pool (`max_decals`) | 120 | 240 | 420 | 480 | ★★ | Stay < `max_clustered_elements` |
| `max_clustered_elements` | 512 | 512 | 512 | 1024 | ★ | Raise only with a bigger decal pool |
| Mesh LOD threshold | 4.0 | 2.0 | 1.0 | 1.0 | ★ | |
| Visibility range (clutter) | 90 m | 120 m | 140 m | 180 m | ★ | |
| Anisotropic filtering | 0 | 2× | 2× | 8× | ★ | Floor at grazing angles |
| PaintMap upload rate | 2 Hz | 5 Hz | 5 Hz | 10 Hz | ★ (CPU) | `_paint_push` interval |
| Foam dome segments | 16 | 24 | 32 | 32 | ★ | `SphereMesh.radial_segments` |

★ = small, ★★★★ = large. Expose Potato/Low/Medium/High in the settings menu as presets that write these values at runtime: `get_viewport().scaling_3d_scale`, `RenderingServer.directional_shadow_atlas_set_size(...)`, and `Environment` toggles.

---

## 11. Curated resources (links verified 2026-12-04)

**Official Godot documentation (stable):**
- 3D rendering index: https://docs.godotengine.org/en/stable/tutorials/3d/index.html
- Lights and shadows: https://docs.godotengine.org/en/stable/tutorials/3d/lights_and_shadows.html
- Using decals: https://docs.godotengine.org/en/stable/tutorials/3d/using_decals.html
- 3D anti-aliasing (MSAA/TAA/FXAA/SMAA): https://docs.godotengine.org/en/stable/tutorials/3d/3d_antialiasing.html
- Resolution scaling (FSR 1/FSR 2): https://docs.godotengine.org/en/stable/tutorials/3d/resolution_scaling.html
- Environment and post-processing (fog, glow, SSAO, tonemap): https://docs.godotengine.org/en/stable/tutorials/3d/environment_and_post_processing.html
- Volumetric fog: https://docs.godotengine.org/en/stable/tutorials/3d/volumetric_fog.html
- Global illumination overview: https://docs.godotengine.org/en/stable/tutorials/3d/global_illumination/index.html
  - SDFGI: https://docs.godotengine.org/en/stable/tutorials/3d/global_illumination/using_sdfgi.html
  - LightmapGI: https://docs.godotengine.org/en/stable/tutorials/3d/global_illumination/using_lightmap_gi.html
  - Faking GI: https://docs.godotengine.org/en/stable/tutorials/3d/global_illumination/faking_global_illumination.html
- Occlusion culling: https://docs.godotengine.org/en/stable/tutorials/3d/occlusion_culling.html
- Visibility ranges (HLOD): https://docs.godotengine.org/en/stable/tutorials/3d/visibility_ranges.html
- Mesh LOD: https://docs.godotengine.org/en/stable/tutorials/3d/mesh_lod.html
- MultiMeshInstance3D: https://docs.godotengine.org/en/stable/tutorials/3d/using_multi_mesh_instance.html
- Particle systems (3D): https://docs.godotengine.org/en/stable/tutorials/3d/particles/index.html
- Spatial shader reference: https://docs.godotengine.org/en/stable/tutorials/shaders/shader_reference/spatial_shader.html
- Importing images (VRAM compression, mipmaps): https://docs.godotengine.org/en/stable/tutorials/assets_pipeline/importing_images.html
- Performance overview: https://docs.godotengine.org/en/stable/tutorials/performance/index.html
  - General optimization: https://docs.godotengine.org/en/stable/tutorials/performance/general_optimization.html
  - GPU optimization: https://docs.godotengine.org/en/stable/tutorials/performance/gpu_optimization.html
  - CPU optimization: https://docs.godotengine.org/en/stable/tutorials/performance/cpu_optimization.html
  - Optimizing 3D performance: https://docs.godotengine.org/en/stable/tutorials/performance/optimizing_3d_performance.html
  - MultiMesh optimization: https://docs.godotengine.org/en/stable/tutorials/performance/using_multimesh.html
  - Pipeline compilations (shader stutter): https://docs.godotengine.org/en/stable/tutorials/performance/pipeline_compilations.html
- Debugging tools overview: https://docs.godotengine.org/en/stable/tutorials/scripting/debug/overview_of_debugging_tools.html
  - Debugger panel (Monitors): https://docs.godotengine.org/en/stable/tutorials/scripting/debug/debugger_panel.html
  - The Profiler: https://docs.godotengine.org/en/stable/tutorials/scripting/debug/the_profiler.html
  - Custom performance monitors: https://docs.godotengine.org/en/stable/tutorials/scripting/debug/custom_performance_monitors.html
- ProjectSettings reference (all `rendering/*` keys): https://docs.godotengine.org/en/stable/classes/class_projectsettings.html

**Tools:**
- RenderDoc (frame debugger, MIT): https://renderdoc.org/

**Community:**
- Godot Asset Library: https://godotengine.org/asset-library/asset
- Godot Shaders (community shader library): https://godotshaders.com/

**Search these yourself.** No specific addon is linked, because quality and Godot 4.7 compatibility change often and none were verified here:
- *Impostor / octahedral impostor baker:* search the Asset Library for "impostor".
- *Grass/foliage scattering with MultiMesh chunks:* search "scatter" or "foliage".
- *Decal tools or paint-accumulation systems:* search "decal" and "splat".
- *Toon/cel shading references:* search godotshaders.com for "toon" or "cel".
- *Graphics settings menu templates (quality presets):* search "graphics settings".

Check each addon's supported Godot version, licence and last update before adopting it.
