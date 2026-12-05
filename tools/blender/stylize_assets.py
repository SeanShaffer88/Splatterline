"""Splatterline batch stylizer for Blender (tested on Blender 5.3).

Bakes the game's art direction into character GLBs so the look also holds up
outside Godot (store art, trailers, other engines). It does to the texture
what assets/shaders/kit.gdshader does at runtime:

  * team-kit recolour of the jersey/sleeve and pants regions of the shared
    Kenney atlas, keeping each pixel's relative brightness (the artist's
    shading survives), plus skin and the dark atlas padding left untouched;
  * the team's jersey pattern (hoops / chevron / sash / halftone);
  * optional screen-print posterize (N tone steps per channel);
  * optional ink outline (inverted-hull shell, exported with the mesh);
  * optional camo variant: Chroma-Weave tint + dither mask in the texture.

Usage (background, no UI):

  blender -b --factory-startup -P tools/blender/stylize_assets.py -- \
      --in assets/characters --out build/stylized --kits all --posterize 5 --ink

Options:
  --in DIR          folder of .glb files (every file is processed)
  --out DIR         output folder (created). Writes <name>_<kit>.glb and Textures/
  --kits LIST       comma list of kit keys or "all" (vipers,ravens,hornets,lancers)
  --posterize N     0 = off, else tone steps per channel (4-6 looks best)
  --ink             add a 2.2 cm black inverted-hull outline
  --camo            also write a <name>_<kit>_camo.glb Chroma-Weave variant
  --limit N         only the first N files (quick tests)
"""

import argparse
import os
import sys

import bpy
import numpy as np

# Same values as core/ArtStyle.gd TEAM_KITS (sRGB hex).
KITS = {
    "vipers": {"primary": "#D92332", "secondary": "#1B1C22", "accent": "#F2E9DC", "pattern": 1},
    "ravens": {"primary": "#1E6FD9", "secondary": "#10203A", "accent": "#BFE3FF", "pattern": 2},
    "hornets": {"primary": "#E6D819", "secondary": "#16161A", "accent": "#16161A", "pattern": 0},
    "lancers": {"primary": "#43A047", "secondary": "#233B1E", "accent": "#E7F5C8", "pattern": 3},
}

# Atlas regions in Godot-style UV (origin top-left), same as kit.gdshader.
TORSO = (0.0, 0.672, 0.438, 1.0)
ARMS = (0.469, 0.521, 1.0, 0.75)
LEGS = (0.469, 0.781, 1.0, 1.0)
SKIN_PROBE = (0.19, 0.33)
CAMO_TINT = np.array([0.62, 0.96, 1.0])


def hex_rgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)])


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument("--in", dest="src", required=True)
    p.add_argument("--out", dest="dst", required=True)
    p.add_argument("--kits", default="all")
    p.add_argument("--posterize", type=int, default=0)
    p.add_argument("--ink", action="store_true")
    p.add_argument("--camo", action="store_true")
    p.add_argument("--limit", type=int, default=0)
    return p.parse_args(argv)


def luma(c):
    return c[..., 0] * 0.299 + c[..., 1] * 0.587 + c[..., 2] * 0.114


def region(u, v, r):
    return (u >= r[0]) & (u <= r[2]) & (v >= r[1]) & (v <= r[3])


def reshade(src, target, ref):
    k = np.clip(luma(src) / ref, 0.35, 1.45)[..., None]
    return target * k + np.maximum(k - 1.0, 0.0) * 0.25


def kit_pattern(u, v, pattern):
    tx = u / 0.438
    ty = (v - 0.672) / 0.328
    if pattern == 0:  # hoops
        return ((np.mod(ty * 4.0, 1.0) >= 0.5) & (ty >= 0.3)).astype(np.float32)
    if pattern == 1:  # chevron
        return (np.mod((ty + np.abs(tx - 0.5) * 0.8) * 3.0, 1.0) >= 0.55).astype(np.float32)
    if pattern == 2:  # sash
        d = np.mod((tx + ty) * 1.2, 1.0)
        return ((d >= 0.42) & (d <= 0.62)).astype(np.float32)
    gx = np.mod(tx * 10.0, 1.0) - 0.5  # halftone
    gy = np.mod(ty * 8.0, 1.0) - 0.5
    return (np.sqrt(gx * gx + gy * gy) <= (0.12 + (0.38 - 0.12) * np.clip(ty, 0, 1))).astype(np.float32)


def stylize_pixels(px, w, h, kit, posterize, camo):
    """px: (h, w, 4) float array, Blender row order (row 0 = bottom)."""
    rgb = px[..., :3].copy()
    rows = np.arange(h, dtype=np.float32)[:, None]
    cols = np.arange(w, dtype=np.float32)[None, :]
    u = np.broadcast_to((cols + 0.5) / w, (h, w))
    v = np.broadcast_to(1.0 - (rows + 0.5) / h, (h, w))  # Godot UV: origin top-left

    sx = int(SKIN_PROBE[0] * w)
    sy = int((1.0 - SKIN_PROBE[1]) * h)
    skin = rgb[sy, sx]
    is_skin = np.linalg.norm(rgb - skin, axis=-1) < 0.16
    background = (luma(rgb) < 0.16) & (np.abs(rgb[..., 0] - rgb[..., 2]) < 0.04)
    paintable = ~is_skin & ~background

    torso = region(u, v, TORSO) & paintable
    arms = region(u, v, ARMS) & paintable
    legs = region(u, v, LEGS) & paintable & ~arms

    prim = hex_rgb(kit["primary"])
    sec = hex_rgb(kit["secondary"])
    acc = hex_rgb(kit["accent"])
    jersey = torso | arms
    out = rgb.copy()
    out[jersey] = reshade(rgb, prim, 0.55)[jersey]
    pat = kit_pattern(u, v, kit["pattern"]) * 0.85
    accent = reshade(rgb, acc, 0.55)
    mix = (pat[..., None] * torso[..., None])
    out = out * (1.0 - mix) + accent * mix
    out[legs] = reshade(rgb, sec, 0.5)[legs]

    if camo:
        # Chroma-Weave print: cool tint plus a 4x4 ordered-dither mesh.
        bayer = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]], dtype=np.float32) / 16.0
        mesh = bayer[(np.arange(h) // 2 % 4)[:, None], (np.arange(w) // 2 % 4)[None, :]] < 0.35
        sel = (jersey | legs) & mesh
        out[sel] = out[sel] * 0.55 + CAMO_TINT * 0.45

    if posterize and posterize > 1:
        out = np.round(np.clip(out, 0, 1) * (posterize - 1)) / (posterize - 1)

    px[..., :3] = np.clip(out, 0.0, 1.0)
    return px


def process_image(img, kit, posterize, camo, tex_dir, tag):
    w, h = img.size
    if w == 0 or h == 0:
        return None
    flat = np.empty(w * h * 4, dtype=np.float32)
    img.pixels.foreach_get(flat)
    px = stylize_pixels(flat.reshape(h, w, 4), w, h, kit, posterize, camo)
    base = os.path.splitext(os.path.basename(img.filepath or img.name))[0]
    new = bpy.data.images.new(f"{base}_{tag}", w, h, alpha=True)
    new.pixels.foreach_set(px.ravel())
    path = os.path.join(tex_dir, f"{base}_{tag}.png")
    new.filepath_raw = path
    new.file_format = "PNG"
    new.save()
    return new


def add_ink(obj, thickness=0.022):
    """Inverted hull: a black, back-face-only shell pushed out along normals."""
    mat = bpy.data.materials.get("SL_Ink") or bpy.data.materials.new("SL_Ink")
    if mat.node_tree is None and hasattr(mat, "use_nodes"):
        mat.use_nodes = True  # Blender < 6; newer materials always have a node tree
    bsdf = mat.node_tree.nodes.get("Principled BSDF") if mat.node_tree else None
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (0.02, 0.02, 0.03, 1.0)
        bsdf.inputs["Roughness"].default_value = 1.0
    mat.use_backface_culling = True
    obj.data.materials.append(mat)
    mod = obj.modifiers.new("SL_Ink", "SOLIDIFY")
    mod.thickness = -thickness
    mod.use_flip_normals = True
    mod.use_rim = False
    mod.material_offset = len(obj.data.materials) - 1


def clear_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def stylize_file(path, out_dir, kit_key, args, camo):
    clear_scene()
    bpy.ops.import_scene.gltf(filepath=path)
    tex_dir = os.path.join(out_dir, "Textures")
    os.makedirs(tex_dir, exist_ok=True)
    kit = KITS[kit_key]
    tag = kit_key + ("_camo" if camo else "")
    done = {}
    for mat in bpy.data.materials:
        if mat.node_tree is None:
            continue
        for node in mat.node_tree.nodes:
            if node.type == "TEX_IMAGE" and node.image:
                src = node.image
                if src.name not in done:
                    done[src.name] = process_image(src, kit, args.posterize, camo, tex_dir, tag)
                if done[src.name]:
                    node.image = done[src.name]
    if args.ink:
        for obj in list(bpy.context.scene.objects):
            if obj.type == "MESH" and not obj.name.startswith("SL_"):
                add_ink(obj)
    name = os.path.splitext(os.path.basename(path))[0]
    out_path = os.path.join(out_dir, f"{name}_{tag}.glb")
    bpy.ops.export_scene.gltf(filepath=out_path, export_format="GLB", export_apply=True)
    return out_path


def main():
    args = parse_args()
    src = os.path.abspath(args.src)
    dst = os.path.abspath(args.dst)
    os.makedirs(dst, exist_ok=True)
    kits = list(KITS.keys()) if args.kits == "all" else [k.strip() for k in args.kits.split(",") if k.strip() in KITS]
    files = sorted(f for f in os.listdir(src) if f.lower().endswith(".glb"))
    if args.limit:
        files = files[:args.limit]
    written = 0
    for f in files:
        for k in kits:
            for camo in ([False, True] if args.camo else [False]):
                out = stylize_file(os.path.join(src, f), dst, k, args, camo)
                written += 1
                print(f"STYLIZED {f} -> {os.path.basename(out)}")
    print(f"STYLIZE DONE {written} files from {len(files)} models x {len(kits)} kits")


if __name__ == "__main__":
    main()
