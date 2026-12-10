# Splatterline

Plan your squad’s moves and watch the match unfold in a tactical paintball game.

**On this page:** [Start here](#start-here) · [Guide](#help-and-reference)

## Start here

Playable from source in Godot. There is no published Windows download here. The packaging steps below are for building your own.

## Run

Open the folder in Godot 4.7.2 and press F5, or run the build from `dist/`.

| Key | Action |
| --- | --- |
| WASD / screen edge | Pan |
| Q / E | Rotate the camera 90° |
| C | Command view (default): a long-lens 45° overhead view of the whole field that drifts after the action. Pan or zoom to take over; it eases back after 6 s |
| Mouse wheel | Zoom (in close view the camera tilts between 38° and 55°) |
| Click a player | Select them and open the AI inspector |
| Space · 1 · 2 · 3 | Pause · 1x · 2x · 0.35x |
| F · I · H | Follow cam · AI inspector · heatmap (in round review) |

## Help and reference

<details>
<summary>Usage and troubleshooting</summary>

A tactical paintball auto-battler for Windows, built with Godot 4.7 (Forward+, Jolt Physics). You plan the break, the playbook and the gear, then you watch your squad play it out.

## What's in it

- **Arenas** (`arenas/ArenaBuilder.gd`, layouts in `data/arenas.json`): Hyperball Yard, Abandoned Foundry and Pine Creek Woods. Each arena is built from its JSON layout. The builder adds filler cover from a fixed seed, placed point-symmetrically so both sides get a fair field, and bakes the navmesh at runtime. Every bunker gets cover nodes with low or high height, a peek width and a protection direction.
- **Ballistics** (`entities/projectiles/`): a pool of 400 paintballs. Each ball has gravity, quadratic drag (k ≈ 0.0207 for a 3.2 g, 17.3 mm ball), wind and a random knuckle curve. Swept raycasts stop fast balls from tunnelling through targets. The chance that a ball breaks on a player depends on its speed, so far shots often bounce. Near misses add suppression. `SquadAgent.solve_aim` works out the elevation needed for the drop.
- **Splatter**: fresh splats are a 420-decal ring buffer (glossy wet paint, kept under Forward+'s clustered-decal limit). Paint that builds up on the ground through the whole point is drawn by the floor shader from the PaintMap grid, so the Paint Capture zones and foam scrubbing show directly on the field.
- **Modes** (pick on the tactics board; picking one re-kits the squad for it):
  - *Elimination*: tag out the whole other side.
  - *Center Flag Push*: grab the neutral flag at midfield and hang it on the other side's start station; tagging everyone out still wins. A tagged carrier drops the flag, and a dropped flag returns to center after 20 s. Tournament semifinals default to Elimination and the final to Flag Push.
  - *Paint Capture* (`entities/world/CaptureZones.gd`): three zones (A, B, C) down the middle belong to whichever team's paint covers them. Each owned zone fills that team's meter; first to 100% wins the point (or whoever leads at time). A zone your team owns counts as a solid Chroma-Camo backdrop, so suited defenders vanish in it, and attackers have to paint it over before they can see who holds it. Tagged players re-enter at their gate after 9 s. The AI paints the barest patch of its zone, defends it from cover and spreads across zones.
  - *Paintstorm* (`entities/world/FoamStorm.gd`): from 0:15 and every 20 s, foam pools rise over the bunkers players have held longest. A white ring flashes 3.5 s before each one. Foam halves movement speed, scrubs paint (killing camo backdrops), shorts out Chroma-Suits and floods the bunkers it covers, so the AI breaks cover and fights in the open. It's a tag race to 20, with re-entry after 7 s. The coach and default kits drop suits and load High-Velocity for it.
- **Closing tape** (Elimination): from 2:30 left, the refs pull both side tapes toward midfield. Anyone left outside for 4 s is out, so long-range standoffs can't run out the clock.
- **Chroma-Camo & paint-splatter stealth** (`core/PaintMap.gd`, `core/Loadout.gd`): every splat also writes its team's paint into a half-metre coverage grid, and a team's paint wipes out part of the other team's colour underneath it.
  - **Suits:** a player in a Chroma-Suit who stands still in front of their own team's paint is only spotted from close range. Light Chroma-Weave gives up to 95% camo but is thin; Heavy Reactive Armor only blurs you (45%) but bounces 28% more balls.
  - **No stealth button:** camo is worked out per viewer from the patch of paint that viewer sees behind you. It holds partly while crawling, drops while moving, and flickers for 0.9 s after any shot without a Suppressor Shroud.
  - **Ammo:** High-Velocity (standard), High-Viscosity (big splats that build camo backdrops; Supports splash them behind suited teammates) and Solvent (strips enemy paint).
  - **Counter-play:** enemies who watch you vanish call it out ("Lost one in the paint!"), then paint over or dissolve your backdrop, or flank so it stops lining up.
  - **Feedback:** a cyan shimmer and dissolve on the suit, a soft hum when camo engages, a crackle when enemy paint breaks it, plus HUD, feed and replay markers.
- **Loadout** (tactics board, per player): fire mode, barrel and smoke, plus suit, ammo, marker tip (Shroud, Wide-Spread, Sight Rail), visor (Thermal sees through 65% of camo; Motion reveals anyone moving or firing) and kit finish (Matte for +8% camo, Neon for +8% composure but easier to spot). A one-line readout shows what the picks do to that player.
- **Opposing coach** (`core/CounterCoach.gd`): before every point it reads your lineup, rules, drawn sprints and gear, then picks starters, gear and rules to punish them.
  - **Archetype cycle:** Front Runner beats Support, Support beats Snake, Snake beats Anchor, Anchor beats Front Runner, and Supports also prey on Rookies. Stacking one archetype gets countered.
  - **Camo answer:** a camo-heavy squad faces Solvent Rounds, wide-spread tips and thermal or motion visors. If you wear visors, they leave their own suits at home.
  - **Learning:** the coach sharpens if you repeat a lineup. The board shows a scouting panel with their bench, your counter exposure and their likely answer, and you can swap bench players in (rosters are 8 deep).
- **Squad AI** (`entities/player/UtilityAI.gd`): every 0.25 s, staggered across agents, each player scores its actions (hold & snap, suppress, advance, flank, reload, bunker rush/surrender, paint out camo, paint camo backdrops, plus play the flag or play the zones by mode, and escape rising foam). The scores are biased by archetype and boosted by playbook rules. Agents snap-shoot with a tuck cooldown, kneel to peek over low cover and lean around tall cover. They call out contacts to a shared team blackboard and throw smoke when pushing. The last few metres of a sprint into a bunker are a feet-first **slide**: faster and lower, but loud, so nearby enemies get a contact on the slider.
- **Articulated players** ([docs/MOVEMENT_RIG.md](docs/MOVEMENT_RIG.md), `entities/player/rig/`): a jointed rig (pelvis, spine, neck, head, shoulders, elbows, wrists, hips, knees, ankles) posed by two-bone IK with joint limits.
  - **Independent upper body:** players sprint, side-step or backpedal while the chest and marker track the target.
  - **Movement:** breakout lean and arm pump, pivot steps instead of spinning in place, kneel and lean peeks, feet-first slides or head-first dives, and marker recoil.
  - **Hits:** a hit flinch, then the walk-off with the marker overhead. Leaning round a bunker moves a head-and-shoulder hurtbox out past the edge, and shooters aim at it, so peeking carries real risk.
  - **Tuning:** movement uses acceleration and slide friction. Every number is in `data/MovementTuning.gd`.
- **Tactics board** (`ui/PreMatchTacticsBoard.gd`): a blueprint map where you click to set each player's opening sprint. Each player can have up to 3 IF/THEN rules and a gear choice (ramping or semi fire mode, barrel, smoke). You can save the playbook.
- **Live HUD**: symmetrical roster bar (a tagged player's name is struck through and greyed, never renamed; re-entry modes show a "Back in Ns" countdown), 5:00 clock, playback speeds, auto slow-mo during close trades, follow cam, an AI thought inspector and a callout feed.
- **Replay**: snapshots at 20 Hz. After each point you can scrub or play the replay, with markers for eliminations, surrenders, bounces, reloads and smoke, plus a heatmap of eliminations and sightlines.
- **Tournament** (`core/TournamentManager.gd`): a 4-team single-elimination bracket of best-of-5 elimination matches. Players earn XP and level up, unlocking perks (Quick Pod Swap, Dead-Eye Snap, Iron Nerves). Confidence and fatigue carry over between points and matches. Progress is saved as JSON in `user://saves/`.
- **Audio**: foley is synthesized at runtime. To replace a sound, drop `res://audio/<name>.ogg` into the project (pop, splat, thwack, horn, reload, whistle, click, bark, smoke, camo_hum, camo_crack, camo_flicker, slide).
- **Art style** ([docs/ART_DIRECTION.md](docs/ART_DIRECTION.md)): a *Lacquered Miniature* tabletop world (stepped clear-coat gloss, gilded ink edges) with *Chibi + Low-Poly* cel-shaded figures. Toon shaders for props, floors and team kits, driven by per-arena and per-team palettes in `core/ArtStyle.gd`. `tools/blender/stylize_assets.py` bakes the same kit look into GLBs in batch (posterize, ink outline and camo variants).

## Rendering and performance

See [docs/RENDERING_BLUEPRINT.md](docs/RENDERING_BLUEPRINT.md): the Forward+ settings, frame budget, shader patterns, LOD/culling plan, profiling workflow, a Potato-to-High tuning table and verified reference links.

## Not built yet

- GodotSteam integration.
- Skinned meshes: the procedural rig poses Kenney's rigid parts. A skinned paintball-player model with a Skeleton3D could reuse the same PoseController targets through SkeletonIK/bone poses.
- One `.tscn` per arena: arenas are built from the data file instead.

## Credits

The character models are Kenney's Blocky Characters (CC0). The font is Atkinson Hyperlegible Next (SIL OFL). The licences are in `assets/` and are shipped in `licenses/` with every build.

</details>

<details>
<summary>Build, tests and automation</summary>

## Testing and tuning

```powershell
# Headless smoke test: plays a full best-of-5 and logs every elimination with cover and peek state.
& "$env:LOCALAPPDATA\Programs\Godot\Godot_v4.7.2-stable_win64.exe" --headless --path . --fixed-fps 60 -- --autoplay=hyperball_yard
```

```powershell
# Ballistics calibration: per-ball hit and elimination rates at 10, 20, 30 and 45 m.
& "$env:LOCALAPPDATA\Programs\Godot\Godot_v4.7.2-stable_win64.exe" --headless --path . --fixed-fps 60 res://tests/BallisticsTest.tscn
```

```powershell
# Pose gallery: every rig state side by side, saved to user://shots/rig_gallery.png.
& "$env:LOCALAPPDATA\Programs\Godot\Godot_v4.7.2-stable_win64.exe" --path . res://tests/RigGallery.tscn
```

```powershell
# Lineup and gear sims: SIM RESULT a-b after N points. Add --nocounter to switch the opposing coach off.
& "$env:LOCALAPPDATA\Programs\Godot\Godot_v4.7.2-stable_win64.exe" --headless --path . -- --autoplay=hyperball_yard --points=12 --oppteam=3 --lineup=SSPPA --gear0=suit:WEAVE,ammo:VISCO,tip:SHROUD
```

Lineup codes: R runner, A anchor, S snake, P support, K rookie. `--opp=` fixes their lineup. `--gear0=` and `--gear1=` take `key:ID` pairs or `default` (each archetype's standard kit). `--closecam` follows the first player to go camo.

Add `--mode=flag`, `--mode=capture` or `--mode=storm` to either `--autoplay` or `--board` to pick the mode. Sims print `ZONE:`/`FOAM:` events and a per-point `SLIDES n  PAINT a / b` line. Other flags: `--board=<arena_id>` opens a quick match on the tactics board, `--shot=<seconds>` saves a screenshot to `user://shots/`, and `--hold` stops at the first round review. Autoplay runs never write to the save file.

## Packaging

```powershell
powershell -ExecutionPolicy Bypass -File tools\package_windows_release.ps1
```

The script writes `dist/Splatterline-Portable.zip` and, if Inno Setup is installed, `dist/Splatterline-Setup.exe`. With WiX v4+ installed (`dotnet tool install --global wix`) it also builds `dist/Splatterline-Setup.msi`.

</details>
