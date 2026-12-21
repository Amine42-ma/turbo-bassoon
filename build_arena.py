#!/usr/bin/env python3
"""
Generates the stadium (floor, curved walls, goals, roof ring) as arena.glb with Blender's bpy.

Usage: python3 build_arena.py .

Blender axes: X = width, Y = length. Orange goal at +Y, blue goal at -Y.
(glTF/Godot: Blender +Y -> Godot -Z, so the orange goal ends up at z = -HL.)
"""
import math
import os
import sys

import bpy
import bmesh
from mathutils import Vector

OUT = sys.argv[1] if len(sys.argv) > 1 else "models"
os.makedirs(OUT, exist_ok=True)

HW, HL, H = 40.0, 55.0, 24.0      # half width, half length, ceiling height
R, R2 = 6.0, 5.0                  # floor cove radius, top cove radius
C = 14.0                          # corner chamfer
GW, GH, GD = 11.0, 8.0, 7.5       # goal half width, height, depth
SEG = 2.5                         # target subdivision length
TILE = 8.0                        # wall texture tile size (m)

ARENA_MATS = {
    "floor":          dict(color=(1, 1, 1), metallic=0.15, rough=0.38),
    "wall_blue":      dict(color=(0.30, 0.45, 0.85), metallic=0.4, rough=0.45),
    "wall_orange":    dict(color=(0.90, 0.52, 0.25), metallic=0.4, rough=0.45),
    "cove_blue":      dict(color=(0.05, 0.12, 0.35), metallic=0.6, rough=0.3, emit=(0.05, 0.25, 1.0), strength=0.3),
    "cove_orange":    dict(color=(0.35, 0.12, 0.03), metallic=0.6, rough=0.3, emit=(1.0, 0.3, 0.03), strength=0.3),
    "glow_blue":      dict(color=(0.1, 0.4, 1), metallic=0.0, rough=0.4, emit=(0.1, 0.45, 1.0), strength=1.8),
    "glow_orange":    dict(color=(1, 0.4, 0.05), metallic=0.0, rough=0.4, emit=(1.0, 0.42, 0.05), strength=1.8),
    "glass":          dict(color=(0.55, 0.75, 1.0), metallic=0.0, rough=0.05),
    "net":            dict(color=(0.8, 0.9, 1), metallic=0.0, rough=0.6),
    "goal_back_blue": dict(color=(0.05, 0.2, 0.7), metallic=0.0, rough=0.5, emit=(0.1, 0.4, 1.0), strength=1.5),
    "goal_back_orange": dict(color=(0.7, 0.25, 0.03), metallic=0.0, rough=0.5, emit=(1.0, 0.4, 0.05), strength=1.5),
    "frame_blue":     dict(color=(0.1, 0.4, 1), metallic=0.2, rough=0.3, emit=(0.1, 0.45, 1.0), strength=3.0),
    "frame_orange":   dict(color=(1, 0.4, 0.05), metallic=0.2, rough=0.3, emit=(1.0, 0.42, 0.05), strength=3.0),
}
ARENA_ORDER = list(ARENA_MATS.keys())
STANDS_MATS = {
    "apron":       dict(color=(0.03, 0.035, 0.05), metallic=0.3, rough=0.6),
    "seat":        dict(color=(0.04, 0.045, 0.07), metallic=0.1, rough=0.8),
    "crowd":       dict(color=(1, 1, 1), metallic=0.0, rough=1.0),
    "crowd_blue":  dict(color=(1, 1, 1), metallic=0.0, rough=1.0),
    "crowd_orange": dict(color=(1, 1, 1), metallic=0.0, rough=1.0),
    "ad_blue":     dict(color=(1, 1, 1), metallic=0.0, rough=0.5),
    "ad_orange":   dict(color=(1, 1, 1), metallic=0.0, rough=0.5),
    "ad_white":    dict(color=(1, 1, 1), metallic=0.0, rough=0.5),
    "ad_cap":      dict(color=(0.02, 0.02, 0.03), metallic=0.5, rough=0.4),
    "back_wall":   dict(color=(0.025, 0.03, 0.045), metallic=0.3, rough=0.7),
    "lamp":        dict(color=(1, 1, 1), metallic=0.0, rough=0.5, emit=(0.8, 0.9, 1.0), strength=2.2),
}
PROPS_MATS = {
    "mullion": dict(color=(0.07, 0.075, 0.09), metallic=0.8, rough=0.35),
}
ROOF_MATS = {
    "roof":       dict(color=(0.04, 0.045, 0.06), metallic=0.7, rough=0.4),
    "roof_light": dict(color=(1, 1, 1), metallic=0.0, rough=0.5, emit=(0.85, 0.93, 1.0), strength=3.5),
}


def make_mats(defs):
    out = []
    for n, d in defs.items():
        m = bpy.data.materials.new(n)
        m.use_nodes = True
        b = m.node_tree.nodes["Principled BSDF"]
        b.inputs["Base Color"].default_value = (*d["color"], 1.0)
        b.inputs["Metallic"].default_value = d["metallic"]
        b.inputs["Roughness"].default_value = d["rough"]
        if "emit" in d:
            b.inputs["Emission Color"].default_value = (*d["emit"], 1.0)
            b.inputs["Emission Strength"].default_value = d["strength"]
        out.append(m)
    return out


# ------------------------------------------------------------------ perimeter rings
P = [(HW, -HL + C), (HW, HL - C), (HW - C, HL), (-HW + C, HL), (-HW, HL - C), (-HW, -HL + C),
     (-HW + C, -HL), (HW - C, -HL)]
N = len(P)


def edge_dir(i):
    a, b = Vector(P[i]), Vector(P[(i + 1) % N])
    return (b - a).normalized()


def inward(i):
    e = edge_dir(i)
    return Vector((-e.y, e.x))


def corner(i, d):
    """Offset corner i of the polygon inward by d (mitered)."""
    n0, n1 = inward((i - 1) % N), inward(i)
    v = Vector(P[i])
    return v + d * (n0 + n1) / (1.0 + n0.dot(n1))


END_EDGES = {2: -1, 6: +1}  # edge index -> x direction (towards decreasing / increasing x)


def ring_points(d):
    """Returns (points[(x, y)], mouth ranges {edge: (first, last)}) for the ring offset by d."""
    pts = []
    mouth = {}
    for i in range(N):
        A, B = corner(i, d), corner((i + 1) % N, d)
        if i in END_EDGES:
            sgn = END_EDGES[i]
            # x positions: A.x -> start of mouth -> end of mouth -> B.x
            x_m0, x_m1 = -sgn * GW, sgn * GW
            n_side = int(math.ceil((HW - C - GW) / SEG))
            n_mid = int(math.ceil(2 * GW / SEG))
            xs = []
            for k in range(n_side):
                xs.append(A.x + (x_m0 - A.x) * k / n_side)
            first = len(pts) + len(xs)
            for k in range(n_mid):
                xs.append(x_m0 + (x_m1 - x_m0) * k / n_mid)
            for k in range(n_side + 1):
                xs.append(x_m1 + (B.x - x_m1) * k / n_side)
            xs = xs[:-1]  # B belongs to the next edge
            last = first + n_mid
            for x in xs:
                pts.append((x, A.y))
            mouth[i] = (first, last)
        else:
            n = int(math.ceil((Vector(P[(i + 1) % N]) - Vector(P[i])).length / SEG))
            for k in range(n):
                t = k / n
                q = A + (B - A) * t
                pts.append((q.x, q.y))
    return pts, mouth


def profile():
    """[(d, h)] from the floor, up the cove, up the wall, into the top cove."""
    pr = []
    steps = 10
    for k in range(steps + 1):
        th = math.radians(90.0 * k / steps)
        pr.append((R - R * math.sin(th), R - R * math.cos(th)))
    for h in (GH, 10.0, 10.8, H - R2):
        pr.append((0.0, h))
    for k in range(1, 9):
        ph = math.radians(90.0 * k / 8)
        pr.append((R2 - R2 * math.cos(ph), H - R2 + R2 * math.sin(ph)))
    return pr


def seg_kind(h0, h1, d0, d1):
    if h1 <= R + 1e-6 and (d0 > 1e-6 or d1 > 1e-6) and h0 < R - 1e-6:
        return "cove"
    if abs(h0 - 10.0) < 1e-6 and abs(h1 - 10.8) < 1e-6:
        return "glow"
    if h0 >= H - R2 - 1e-6:
        return "topcove"
    if h0 >= 10.8 - 1e-6:
        return "glass"
    return "wall"


def build_arena():
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    prof = profile()
    rings = []
    mouths = None
    for d, h in prof:
        pts, mouth = ring_points(d)
        mouths = mouth
        rings.append([bm.verts.new((x, y, h)) for x, y in pts])
    M = len(rings[0])

    # arc length along the outer ring (d = 0) for the u coordinate of walls
    outer = ring_points(0.0)[0]
    s = [0.0]
    for j in range(1, M + 1):
        a, b = Vector(outer[j - 1]), Vector(outer[j % M])
        s.append(s[-1] + (b - a).length)
    # v coordinate = distance along profile
    lv = [0.0]
    for k in range(1, len(prof)):
        lv.append(lv[-1] + math.hypot(prof[k][0] - prof[k - 1][0], prof[k][1] - prof[k - 1][1]))

    mi = ARENA_ORDER.index

    def mouth_quad(j):
        for _e, (f, l) in mouths.items():
            if f <= j < l:
                return True
        return False

    for k in range(len(prof) - 1):
        d0, h0 = prof[k]
        d1, h1 = prof[k + 1]
        kind = seg_kind(h0, h1, d0, d1)
        for j in range(M):
            j2 = (j + 1) % M
            if h1 <= GH + 1e-6 and mouth_quad(j):
                continue
            f = bm.faces.new((rings[k][j], rings[k + 1][j], rings[k + 1][j2], rings[k][j2]))
            c = f.calc_center_median()
            team = "blue" if c.y < 0 else "orange"
            if kind == "glass":
                f.material_index = mi("glass")
            elif kind == "topcove":
                f.material_index = mi(f"cove_{team}")
            else:
                f.material_index = mi(f"{kind}_{team}")
            u0, u1 = s[j] / TILE, s[j + 1] / TILE
            v0, v1 = lv[k] / TILE, lv[k + 1] / TILE
            uvs = [(u0, v0), (u0, v1), (u1, v1), (u1, v0)]
            for loop, t in zip(f.loops, uvs):
                loop[uv].uv = t

    # floor: fan from the centre
    floor_c = bm.verts.new((0, 0, 0))
    for j in range(M):
        j2 = (j + 1) % M
        f = bm.faces.new((floor_c, rings[0][j], rings[0][j2]))
        f.material_index = mi("floor")
        for loop in f.loops:
            p = loop.vert.co
            loop[uv].uv = ((p.x + HW) / (2 * HW), (p.y + HL) / (2 * HL))

    # goals ------------------------------------------------------------------------
    def quad(p0, p1, p2, p3, mat, uvfn):
        vs = [bm.verts.new(p) for p in (p0, p1, p2, p3)]
        f = bm.faces.new(vs)
        f.material_index = mi(mat)
        for loop in f.loops:
            loop[uv].uv = uvfn(loop.vert.co)
        return f

    for sy in (+1, -1):
        team = "orange" if sy > 0 else "blue"
        y0 = sy * (HL - R)
        y1 = sy * (HL + GD)
        yw = sy * HL
        grid = lambda p: ((p.x + p.y) / 2.0, p.z / 2.0)  # noqa
        # floor (normal +z)
        pts = [(-GW, y0, 0), (GW, y0, 0), (GW, y1, 0), (-GW, y1, 0)]
        if sy < 0:
            pts = pts[::-1]
        quad(*pts, "floor", lambda p: ((p.x + HW) / (2 * HW), (p.y + HL) / (2 * HL)))
        # side walls (normal towards the goal centre), net
        for sx in (-1, 1):
            if sx * sy > 0:
                pts = [(sx * GW, y0, 0), (sx * GW, y1, 0), (sx * GW, y1, GH), (sx * GW, y0, GH)]
            else:
                pts = [(sx * GW, y0, 0), (sx * GW, y0, GH), (sx * GW, y1, GH), (sx * GW, y1, 0)]
            quad(*pts, "net", lambda p: (p.y / 2.0, p.z / 2.0))
        # back wall (normal towards the field)
        if sy > 0:
            pts = [(GW, y1, 0), (-GW, y1, 0), (-GW, y1, GH), (GW, y1, GH)]
        else:
            pts = [(-GW, y1, 0), (GW, y1, 0), (GW, y1, GH), (-GW, y1, GH)]
        quad(*pts, f"goal_back_{team}", lambda p: (p.x / 6.0, p.z / 6.0))
        # ceiling (normal down)
        if sy > 0:
            pts = [(-GW, yw, GH), (GW, yw, GH), (GW, y1, GH), (-GW, y1, GH)][::-1]
        else:
            pts = [(-GW, yw, GH), (GW, yw, GH), (GW, y1, GH), (-GW, y1, GH)]
        quad(*pts, "net", lambda p: (p.x / 2.0, p.y / 2.0))

        # frame: two posts + crossbar
        for sx in (-1, 1):
            add_cyl(bm, uv, (sx * GW, yw, 0.0), (sx * GW, yw, GH), 0.45, f"frame_{team}")
        add_cyl(bm, uv, (-GW, yw, GH), (GW, yw, GH), 0.45, f"frame_{team}")

    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-4)
    return bm


def add_cyl(bm, uv, a, b, r, mat, seg=14):
    a, b = Vector(a), Vector(b)
    axis = (b - a)
    length = axis.length
    axis.normalize()
    ref = Vector((0, 0, 1)) if abs(axis.z) < 0.9 else Vector((1, 0, 0))
    u = axis.cross(ref).normalized()
    v = axis.cross(u).normalized()
    ra, rb = [], []
    for i in range(seg):
        t = 2 * math.pi * i / seg
        off = (u * math.cos(t) + v * math.sin(t)) * r
        ra.append(bm.verts.new(a + off))
        rb.append(bm.verts.new(b + off))
    mi = ARENA_ORDER.index(mat)
    for i in range(seg):
        j = (i + 1) % seg
        f = bm.faces.new((ra[i], ra[j], rb[j], rb[i]))
        f.material_index = mi
        for loop in f.loops:
            loop[uv].uv = (0.0, 0.0)
    # make normals point outwards
    return bm


def build_roof():
    bm = bmesh.new()
    d0, d1 = R2, R2 + 9.0
    ra, _ = ring_points(d0)
    rb, _ = ring_points(d1)
    va = [bm.verts.new((x, y, H)) for x, y in ra]
    vb = [bm.verts.new((x, y, H - 0.4)) for x, y in rb]
    M = len(va)
    for j in range(M):
        j2 = (j + 1) % M
        f = bm.faces.new((va[j], vb[j], vb[j2], va[j2]))
        f.material_index = 1 if (j % 3 == 1) else 0
    return bm



# ------------------------------------------------------------------ stands, ad boards, mullions
SEG_S = 4.0                       # segment length of the stand rings
APRON_H = 10.8                    # walkway height (bottom of the glass)
E0, TREAD, RISE, TIERS = 2.6, 1.6, 1.25, 14
BACK_EXTRA = 16.0                 # height of the back wall above the last tier


def ring_simple(d):
    """Ring offset by d with a fixed number of points per polygon edge (rings stay in correspondence)."""
    pts = []
    for i in range(N):
        a0, b0 = Vector(P[i]), Vector(P[(i + 1) % N])
        n = max(1, int(math.ceil((b0 - a0).length / SEG_S)))
        A, B = corner(i, d), corner((i + 1) % N, d)
        for k in range(n):
            pts.append(A + (B - A) * (k / n))
    return pts


def ring_arc(pts):
    s = [0.0]
    for j in range(1, len(pts) + 1):
        s.append(s[-1] + (pts[j % len(pts)] - pts[j - 1]).length)
    return s


def ring_team(pts, j):
    c = (pts[j] + pts[(j + 1) % len(pts)]) * 0.5
    return "orange" if c.y > 0 else "blue"


def add_face(bm, uv, vs, normal, mat_index, uvs):
    """Face from vertices `vs` (uvs given per vertex) whose normal points along `normal`."""
    f = bm.faces.new(vs)
    f.normal_update()
    if f.normal.dot(normal) < 0:
        f.normal_flip()
    f.material_index = mat_index
    per_vert = {v: t for v, t in zip(vs, uvs)}
    for loop in f.loops:
        loop[uv].uv = per_vert[loop.vert]
    return f


def build_stands():
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    mi = list(STANDS_MATS).index
    z_dir = Vector((0, 0, 1))

    def ring_v(d, h):
        return [bm.verts.new((p.x, p.y, h)) for p in ring_simple(d)]

    pts0 = ring_simple(0.0)
    M = len(pts0)

    # Quad strip between ring A (d_a, h_a) and ring B (d_b, h_b); normal chosen by `normal_fn(j)`.
    def strip(da, ha, db, hb, mat_fn, normal_fn, u_scale=1.0 / 8.0, v_len=1.0, u_off=0.0, v_const=None):
        ra = ring_v(da, ha)
        rb = ring_v(db, hb)
        pa, pb = ring_simple(da), ring_simple(db)
        arc = ring_arc(pa)
        for j in range(M):
            j2 = (j + 1) % M
            vs = [ra[j], rb[j], rb[j2], ra[j2]]
            u0, u1 = arc[j] * u_scale + u_off, arc[j + 1] * u_scale + u_off
            uvs = [(u0, 0.0), (u0, v_len), (u1, v_len), (u1, 0.0)]
            add_face(bm, uv, vs, normal_fn(j), mi(mat_fn(j)), uvs)

    def horiz_up(j):
        return z_dir

    def toward_field(j):
        # direction towards the field = inward normal of the ring segment
        a, b = pts0[j], pts0[(j + 1) % M]
        t = (b - a).normalized()
        n2 = Vector((-t.y, t.x))
        return Vector((n2.x, n2.y, 0.0))

    # apron (walkway) just outside the glass
    strip(0.15, APRON_H, -E0, APRON_H, lambda j: "apron", horiz_up)

    # LED ad boards standing on the apron, facing the field
    AD_D, AD_H = -1.3, 1.25
    ad_names = ("ad_blue", "ad_orange", "ad_white", "ad_orange", "ad_blue", "ad_white")
    strip(AD_D, APRON_H, AD_D, APRON_H + AD_H, lambda j: ad_names[j % len(ad_names)], toward_field, u_scale=1.0 / SEG_S)
    strip(AD_D, APRON_H + AD_H, AD_D - 0.25, APRON_H + AD_H, lambda j: "ad_cap", horiz_up)

    # tiers
    h = APRON_H + 1.0
    d = -E0
    # first riser (apron -> first tread)
    def crowd_for(j):
        t = ring_team(pts0, j)
        c = (pts0[j] + pts0[(j + 1) % M]) * 0.5
        if abs(c.y) < HL - C:
            return "crowd"
        return f"crowd_{t}"

    for t in range(TIERS):
        d_next = d - TREAD
        # riser facing the field, from previous tread height to this tread height
        h_prev = h - (RISE if t > 0 else 1.0)
        strip(d, h_prev, d, h, crowd_for, toward_field, u_scale=1.0 / 8.0, v_len=1.0, u_off=0.37 * t)
        # tread (seat row)
        strip(d, h, d_next, h, lambda j: "seat", horiz_up)
        d = d_next
        h += RISE

    # back wall with lamp bands
    base_h = h - RISE
    bands = [(0.0, 3.0, "back_wall"), (3.0, 4.2, "lamp"), (4.2, 8.5, "back_wall"), (8.5, 9.7, "lamp"),
             (9.7, BACK_EXTRA, "back_wall")]
    for a, b, mname in bands:
        strip(d, base_h + a, d, base_h + b, lambda j, m=mname: m, toward_field, u_scale=1.0 / 8.0)

    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-4)
    return bm


def build_props():
    """Glass mullions (thin dark posts between the glass panels)."""
    bm = bmesh.new()
    uv = bm.loops.layers.uv.new("UVMap")
    outer = ring_points(0.0)[0]
    M = len(outer)
    h0, h1 = 10.8, H - R2
    w, dep = 0.14, 0.13
    for j in range(0, M, 3):
        p = Vector(outer[j])
        t = (Vector(outer[(j + 1) % M]) - Vector(outer[j - 1])).normalized()
        n = Vector((-t.y, t.x))
        c = [p - t * w, p + t * w, p + t * w + n * dep, p - t * w + n * dep]
        centre = p + n * (dep * 0.5)
        lo = [bm.verts.new((q.x, q.y, h0)) for q in c]
        hi = [bm.verts.new((q.x, q.y, h1)) for q in c]
        for a_, b_ in ((0, 1), (1, 2), (2, 3), (3, 0)):
            mid = (c[a_] + c[b_]) * 0.5 - centre
            add_face(bm, uv, [lo[a_], lo[b_], hi[b_], hi[a_]], Vector((mid.x, mid.y, 0.0)), 0,
                     [(0, 0), (1, 0), (1, 1), (0, 1)])
    return bm


def to_obj(bm, name, mats_defs, order, sharp=35.0):
    for f in bm.faces:
        f.smooth = True
    lim = math.radians(sharp)
    for e in bm.edges:
        if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > lim:
            e.smooth = False
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for m in make_mats(mats_defs):
        me.materials.append(m)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    return ob


if __name__ == "__main__":
    bpy.ops.wm.read_factory_settings(use_empty=True)
    try:
        bpy.ops.preferences.addon_enable(module="io_scene_gltf2")
    except Exception as e:  # noqa
        print(e)
    arena = to_obj(build_arena(), "Arena", ARENA_MATS, ARENA_ORDER)
    roof = to_obj(build_roof(), "Roof", ROOF_MATS, list(ROOF_MATS))
    stands = to_obj(build_stands(), "Stands", STANDS_MATS, list(STANDS_MATS))
    props = to_obj(build_props(), "Props", PROPS_MATS, list(PROPS_MATS))
    for o in bpy.data.objects:
        o.select_set(True)
    path = os.path.join(OUT, "arena.glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_yup=True,
                              export_materials="EXPORT", export_cameras=False, export_lights=False)
    print("wrote", path, os.path.getsize(path) // 1024, "KB", "tris:", sum(len(p.vertices) - 2 for p in arena.data.polygons))
