"""The real shape of every tower scoop, for stacking them on each other (02.12.2026, the stacking bug).

A tower used one fixed distance between scoop centres (Config/Tower scoopSpacing 1.5), but the Meshy scoops reach
0.74 to 1.11 above their centre: tall ones sank into the scoop above, flat ones left air. This measures, per flavor,
how high the scoop's top surface and how low its underside reach at a few distances from its axis (rays straight
down and straight up, the highest and lowest hit round the axis), so TowerStack can set each scoop on the one below
where they really touch.

Source: the newest LOD0 FBX of each flavor in Desktop/roblox-assets/TowerScoops/meshy_scoops/<round> (the files that
were uploaded; a later round replaces an earlier one). Placed as build_meshy.py writes them: 1 unit = 1 stud, Z up,
the scoop's centre at the origin.

A hole in the underside counts as the flat bottom at -DRIP there, else the next scoop would sink into it (bubblegum
was a hollow shell until close_bottom.py gave it a bottom on 03.12.2026).

Run inside Blender (Blender MCP); it imports into a scene of its own and removes it again:
    ASSET_DIR = r"<repo>/assets/TowerScoops"
    exec(open(ASSET_DIR + "/measure_shapes.py").read())
Writes src/shared/Config/ScoopShapes.luau.
"""

import math
import os

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

ASSET_DIR = globals().get("ASSET_DIR") or os.path.dirname(bpy.data.filepath)
REPO = os.path.dirname(os.path.dirname(ASSET_DIR))
OUT = os.path.join(REPO, "src", "shared", "Config", "ScoopShapes.luau")
FBX_ROOT = os.path.join(os.path.expanduser("~"), "Desktop", "roblox-assets", "TowerScoops", "meshy_scoops")
# the rounds of tower scoops (build_meshy.py ROUND); "show" and "ring" hold other placements of the same meshes
ROUNDS = ("legendary_epic", "rare", "uncommon", "common", "fix_18", "neu_8", "fix_bottom", "retry_back")

STEP = 0.1  # studs between two sampled distances from the axis
SAMPLES = 12  # 0 to 1.1
AROUND = 48  # rays round the axis per distance
DRIP = 0.86  # Config/TowerScoops dripDepth
HOLE_UP_TO = 0.8  # a hit this close to the axis ...
HOLE_ABOVE = -0.5  # ... higher than this on the underside is a hole in the mesh


def newest_fbx():
    found = {}
    for round_name in ROUNDS:
        folder = os.path.join(FBX_ROOT, round_name)
        if not os.path.isdir(folder):
            continue
        for name in os.listdir(folder):
            if not name.endswith("_LOD0.fbx"):
                continue
            fid = name[: -len("_LOD0.fbx")]
            path = os.path.join(folder, name)
            if fid not in found or os.path.getmtime(path) > os.path.getmtime(found[fid]):
                found[fid] = path
    return found


def measure(obj):
    depsgraph = bpy.context.evaluated_depsgraph_get()
    evaluated = obj.evaluated_get(depsgraph)
    mesh = evaluated.to_mesh()
    world = obj.matrix_world
    verts = [world @ v.co for v in mesh.vertices]
    polys = [list(p.vertices) for p in mesh.polygons]
    evaluated.to_mesh_clear()
    tree = BVHTree.FromPolygons(verts, polys)
    tops, bottoms = [], []
    for index in range(SAMPLES):
        radius = max(index * STEP, 0.03)  # a small ring at the axis: one ray could pass through a seam
        top, bottom = None, None
        for k in range(AROUND):
            angle = 2 * math.pi * k / AROUND
            x, y = radius * math.cos(angle), radius * math.sin(angle)
            hit = tree.ray_cast(Vector((x, y, 10)), Vector((0, 0, -1)))[0]
            if hit is not None:
                top = hit.z if top is None else max(top, hit.z)
            hit = tree.ray_cast(Vector((x, y, -10)), Vector((0, 0, 1)))[0]
            if hit is not None:
                bottom = hit.z if bottom is None else min(bottom, hit.z)
        if bottom is not None and index * STEP <= HOLE_UP_TO and bottom > HOLE_ABOVE:
            bottom = -DRIP
        tops.append(top)
        bottoms.append(bottom)
    # the surface ends where the scoop does: keep the samples up to the first miss
    def cut(values):
        kept = []
        for value in values:
            if value is None:
                break
            kept.append(round(value, 3))
        return kept

    return cut(tops), cut(bottoms)


def run():
    files = newest_fbx()
    scene = bpy.data.scenes.new("MeasureShapes")
    window = bpy.context.window
    before_scene = window.scene
    window.scene = scene
    shapes = {}
    try:
        for fid in sorted(files):
            before = set(bpy.data.objects)
            bpy.ops.import_scene.fbx(filepath=files[fid])
            new = [o for o in bpy.data.objects if o not in before]
            meshes = [o for o in new if o.type == "MESH"]
            shapes[fid] = measure(meshes[0])
            for o in new:
                bpy.data.objects.remove(o)
    finally:
        window.scene = before_scene
        bpy.data.scenes.remove(scene)

    def row(values):
        return "{ " + ", ".join(f"{v:g}" for v in values) + " }"

    lines = [
        "--!strict",
        "-- GENERATED by assets/TowerScoops/measure_shapes.py (Blender) from the scoops' LOD0 FBX; do not edit by hand.",
        "-- Per flavor the scoop's surface at `step` studs, 2 * step, ... from its axis (index 1 = on the axis), in studs",
        "-- from the scoop's centre at scale 1: `top` the highest point of its top surface there, `bottom` the lowest of",
        "-- its underside. A list ends where the scoop does. TowerStack sets each scoop on the one below with them.",
        "",
        "export type Shape = { top: { number }, bottom: { number } }",
        "",
        "local shapes: { [string]: Shape } = {",
    ]
    for fid in sorted(shapes):
        top, bottom = shapes[fid]
        lines.append(f"\t{fid} = {{")
        lines.append(f"\t\ttop = {row(top)},")
        lines.append(f"\t\tbottom = {row(bottom)},")
        lines.append("\t},")
    lines += ["}", "", f"return {{ step = {STEP:g}, shapes = shapes }}", ""]
    with open(OUT, "w", encoding="utf-8", newline="\n") as handle:
        handle.write("\n".join(lines))
    print(f"{len(shapes)} flavors -> {OUT}")


run()
