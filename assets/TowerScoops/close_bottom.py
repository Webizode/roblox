"""Closes the open underside of a Meshy tower scoop (03.12.2026, bubblegum).

Meshy made bubblegum a thin hollow shell: the dome and its drips, no bottom, so from below one looked into it (found by
measure_shapes.py, rays from below hit the inside of the dome at 0.83). This adds a flat disc inside the drips, like
the flat bottoms of the other scoops, coloured from the texture just above the drips, to both LODs of the built
scoop (scene MeshyScoops, objects MS_<fid>_LOD0/LOD1 from build_meshy.py), and exports them again as FBX to
Desktop/roblox-assets/TowerScoops/meshy_scoops/<ROUND> (default "fix_bottom"). The bounding box stays as it was (the
drips still reach lowest), so the scoop's Centre attribute in Studio stays valid; only the mesh ids change.

Run inside Blender (Blender MCP), after build_meshy.py was exec'd (for export_fbx):
    ASSET_DIR = r"<repo>/assets/TowerScoops"
    ROUND = "fix_bottom"
    exec(open(ASSET_DIR + "/build_meshy.py").read())
    exec(open(ASSET_DIR + "/close_bottom.py").read())
    close_bottom("bubblegum")
"""

import math

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

CAP_HEIGHT = -0.80  # studs below the scoop's centre: inside the drips (they reach -0.86), below the closed wall
CAP_INSET = 0.005  # the disc this much inside the wall's inner side
CAP_SEGMENTS = {"LOD0": 48, "LOD1": 16}
COLOUR_AT = Vector((0.0, -0.86, -0.62))  # a point on the front just above the drips, whose texture colours the cap


def wall_radius(tree, z):
    """The wall's inner radius at height z: the nearest hit from the axis, round about."""
    radii = []
    for k in range(48):
        angle = 2 * math.pi * k / 48
        hit = tree.ray_cast(Vector((0, 0, z)), Vector((math.cos(angle), math.sin(angle), 0)))[0]
        if hit is not None:
            radii.append(hit.xy.length)
    return min(radii)


def close_ob(ob, lod):
    mesh = ob.data
    world = ob.matrix_world
    tree = BVHTree.FromPolygons([world @ v.co for v in mesh.vertices], [list(p.vertices) for p in mesh.polygons])
    radius = wall_radius(tree, CAP_HEIGHT) - CAP_INSET
    # the texture point for the cap: the UV of the nearest face to COLOUR_AT
    _, _, index, _ = tree.find_nearest(world @ COLOUR_AT)
    uv_layer = mesh.uv_layers.active
    polygon = mesh.polygons[index]
    uv = Vector((0.0, 0.0))
    for loop in polygon.loop_indices:
        uv += uv_layer.data[loop].uv
    uv /= len(polygon.loop_indices)

    bm = bmesh.new()
    bm.from_mesh(mesh)
    uv_bm = bm.loops.layers.uv.active
    inverse = world.inverted()
    segments = CAP_SEGMENTS[lod]
    centre = bm.verts.new(inverse @ Vector((0, 0, CAP_HEIGHT)))
    ring = []
    for k in range(segments):
        angle = 2 * math.pi * k / segments
        ring.append(bm.verts.new(inverse @ Vector((radius * math.cos(angle), radius * math.sin(angle), CAP_HEIGHT))))
    made = []
    for k in range(segments):
        # wound so the normal points down (-Z): it is seen from below
        face = bm.faces.new((centre, ring[(k + 1) % segments], ring[k]))
        face.smooth = False
        face.material_index = 0
        made.append(face)
    for face in made:
        for loop in face.loops:
            loop[uv_bm].uv = uv
    bm.normal_update()
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()
    return radius


def close_bottom(fid):
    scene = bpy.data.scenes["MeshyScoops"]
    window = bpy.context.window
    before = window.scene
    window.scene = scene
    try:
        out = {}
        for lod in ("LOD0", "LOD1"):
            ob = scene.objects[f"MS_{fid}_{lod}"]
            out[lod] = round(close_ob(ob, lod), 3)
            export_fbx(ob, fid, lod)  # noqa: F821 (build_meshy.py)
        print(fid, "cap radius", out)
        return out
    finally:
        window.scene = before
