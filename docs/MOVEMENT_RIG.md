# Player rig and movement

Every player is an articulated, IK-solved figure. Upper and lower body move
independently, so a player can sprint, side-step, backpedal, crouch, slide or
lean while the chest and marker stay on target.

**References:** the reference clips supplied for this pass couldn't be watched
directly, so the mechanics follow standard paintball body mechanics:
- breakout sprint from the gate;
- slide or dive into the first bunker;
- snap-shooting: tuck, step out, shoot, tuck;
- kneeling over low cover and leaning round tall cover;
- marker shouldered when aimed, low ready otherwise;
- a hit player raises the marker overhead and walks off.

## Code layout

| File | Role |
|---|---|
| `entities/player/rig/CharacterRig.gd` | Joint hierarchy, meshes, analytic two-bone IK, joint limits |
| `entities/player/rig/PoseController.gd` | State blending, gait cycle, upper/lower split, marker holds, recoil and flinch springs |
| `data/MovementTuning.gd` | Every tunable (`@export_group`ed Resource; one shared instance) |
| `entities/player/SquadAgent.gd` | Movement physics (acceleration, slide momentum, turn rate). Feeds the pose controller each frame in `_update_pose()` |
| `tests/RigGallery.tscn` | Every pose state side by side; saves `user://shots/rig_gallery.png` |

Data flow is one-way ("call down"): `SquadAgent` → `PoseController.update()`
→ `RigPose` → `CharacterRig.apply()`. The rig never reads gameplay state.

## Skeleton

```
Pelvis
├─ Spine (torso) ─ Neck ─ Head
│   ├─ Shoulder.L/R ─ UpperArm ─ Forearm (elbow) ─ Hand (wrist)
│   ├─ MarkerFrame   marker body, hopper, tank
│   └─ Pack          pod pack
└─ Hip.L/R ─ Thigh ─ Shin (knee) ─ Foot (ankle)
```

The Kenney GLBs have no skeleton; they are rigid parts. The rig reuses the
Kenney head, torso, forearm (with hand) and shin (with shoe) meshes, so faces
and team kits stay the same. It adds kit-coloured upper arms, thighs, hips,
gloves and toe caps (`assets/shaders/limb.gdshader`, the same cel bands,
lacquer gloss, finish and Chroma-Camo dither as the kit shader).

**Joint limits.** Elbows and knees are solved analytically:
- The reach is clamped between `elbow_min_deg` / `knee_min_deg` (most folded) and `limb_max_reach` (never fully straight).
- The bend always goes toward a pole (knees forward, elbows down and out), so limbs can't hyperextend, invert or fold through themselves.
- Spine pitch and roll, chest twist and neck yaw and pitch are clamped by the `Joint limits` and `aim_yaw_limit_deg` tunables.

## States (blended, not switched)

| State | What the body does |
|---|---|
| IDLE / AIM | Low-ready, or marker shouldered with eyes level on the target. |
| RUN / SPRINT | **Breakout:** forward lean and knee drive. The marker is carried in one hand at the hip while the free arm pumps against the legs. **Gait:** the stride lengthens with speed, and the phase advances by distance, so planted feet don't skate. |
| STRAFE / BACKPEDAL | The hips turn up to `hip_twist_deg` toward the direction of travel; past that the legs backpedal. The spine twists back so the chest and marker stay on target. |
| PIVOT | Standing still, the feet stay planted while the chest turns. Past `pivot_step_deg` they re-plant with a quick step (no spinning in place). |
| CROUCH | Tucked behind cover: kneeling (right foot forward, left knee down), torso hunched, head low. |
| KNEEL_AIM | Peeking over low cover: tall kneel, upright torso, marker shouldered. |
| LEAN_AIM | Peeking round tall cover: spine roll plus a hip shift toward the edge, with weight on the outside foot. |
| SLIDE | Feet first, leaning back, lead leg out along the slide, trailing leg folded under. Momentum decays by `slide_friction`, then the player recovers into a shooting crouch over `slide_recover`. |
| DIVE | Head first, flat along the ground, legs trailing. Used instead of a slide when suppressed (or often by Snakes). Same speed and hitbox as a slide. |
| RELOAD | Crouched, marker tipped up; the free hand goes from the pod pack to the hopper. |
| HIT / WALK_OFF | A strong flinch away from the shooter, a stagger for `elim_stagger` s, then the marker goes overhead in both hands and the player walks off at `walkoff_speed`. |

**Recoil:** each shot kicks the marker back and up on a damped spring
(`recoil_kick`, `recoil_climb_deg`, `recoil_spring`, `recoil_damp`), and the
chest gives a little with it. **Flinch:** near misses and bounces rock the torso
away from the source (`flinch_*`).

## Movement physics (gameplay)

- **Acceleration:** speed builds at `accel` and brakes at `decel` instead of changing instantly.
- **Bunker shuffles:** short moves at a bunker (stepping out to peek, tucking back) use `peek_accel`. A snap-shot peek lasts only about half a second; sims showed that normal acceleration made peeks too slow to clear the bunker edge, which led to more 1v1 standoffs.
- **Slide:** enters at `slide_boost` × run speed, then friction bleeds it down to `slide_min_mult` × run speed.
- **Turning:** the upper body turns at `turn_rate`. `sprint_turn_mult` slows turning at full sprint; it defaults to 1.0 (off) because it lowers how quickly sprinting players spot targets. The hip twist and pivot steps already show the turn visually.

**Leaning carries risk.** While a player leans round tall cover, a lean hurtbox
(a capsule over the head and shoulder, 0.75 m tall) moves out past the bunker
edge with them. It sits on the projectile layer only, so it never blocks
movement, and a ball that hits it counts as hitting the player. Shooters aim at
that exposed head and shoulder (`SquadAgent.target_point()`), not at the
centre mass still behind the bunker. In sims this raised the share of tags
landed on peeking players from 47% to 52%.

Otherwise the hitbox, muzzle and perception didn't change: the main capsule
still shrinks with the stance, and the lean offset still moves the eye and
muzzle. The rig is visual, so balance tuning still uses the sims.

## Tuning

1. Create the resource: in the editor, **New Resource → MovementTuning** → save as `res://data/movement_tuning.tres`. It is picked up automatically.
2. Check the poses:

   ```powershell
   & "$env:LOCALAPPDATA\Programs\Godot\Godot_v4.7.2-stable_win64.exe" --path . res://tests/RigGallery.tscn
   ```

   Add `-- --hold` to keep the window open, and `--variant=c` for another model.
3. Re-run the balance sims after changing anything in "Locomotion physics" or "Slide and dive".
