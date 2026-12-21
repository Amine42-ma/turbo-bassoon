#!/usr/bin/env python3
"""
Generates the detailed 3D models (3 cars, wheel, ball) as .glb files with Blender's Python API.

    pip install bpy numpy scipy
    python3 build_models.py . [striker volt titan wheel ball]

Cars: lofted superelliptic hull + cabin, real wheel arches (boolean), decals projected onto the
surface with a BVH tree (racing stripes, light bars, panel seams, fender flares, vents), wings
(airfoil profile), mirrors, exhausts, diffuser...   Front of the car = +Y in Blender (-Z in Godot).
"""
import math
import os
import sys

import bpy  # must come first: registers bmesh / mathutils
import bmesh
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
from scipy.interpolate import PchipInterpolator

OUT = sys.argv[1] if len(sys.argv) > 1 else "models"
os.makedirs(OUT, exist_ok=True)

MAT_DEFS = {
    "paint":      dict(color=(0.92, 0.92, 0.92), metallic=0.45, rough=0.22),
    "accent":     dict(color=(0.93, 0.93, 0.95), metallic=0.2, rough=0.32),
    "trim":       dict(color=(0.02, 0.02, 0.025), metallic=0.1, rough=0.55),
    "carbon":     dict(color=(0.035, 0.037, 0.045), metallic=0.45, rough=0.34),
    "glass":      dict(color=(0.02, 0.045, 0.075), metallic=0.85, rough=0.05),
    "light_f":    dict(color=(1, 1, 0.9), metallic=0.0, rough=0.15, emit=(1, 0.95, 0.8), strength=5.0),
    "led":        dict(color=(0.8, 0.92, 1), metallic=0.0, rough=0.2, emit=(0.75, 0.9, 1.0), strength=7.0),
    "light_r":    dict(color=(1, 0.04, 0.04), metallic=0.0, rough=0.2, emit=(1, 0.03, 0.02), strength=5.0),
    "metal":      dict(color=(0.7, 0.72, 0.76), metallic=1.0, rough=0.28),
    "chrome":     dict(color=(0.92, 0.93, 0.95), metallic=1.0, rough=0.07),
    "caliper":    dict(color=(0.9, 0.05, 0.03), metallic=0.3, rough=0.35),
    "plate":      dict(color=(0.88, 0.88, 0.82), metallic=0.0, rough=0.4),
    "tire":       dict(color=(0.018, 0.018, 0.02), metallic=0.0, rough=0.8),
    "rim":        dict(color=(0.86, 0.88, 0.92), metallic=1.0, rough=0.16),
    "rim_dark":   dict(color=(0.04, 0.04, 0.05), metallic=0.5, rough=0.4),
    "brake":      dict(color=(0.16, 0.16, 0.17), metallic=0.9, rough=0.4),
    "ball_panel": dict(color=(0.07, 0.09, 0.13), metallic=0.85, rough=0.2),
    "ball_glow":  dict(color=(0.2, 0.9, 1.0), metallic=0.0, rough=0.3, emit=(0.2, 0.9, 1.0), strength=3.5),
}


# --------------------------------------------------------------------------- helpers
def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_materials(names):
    mats = []
    for n in names:
        d = MAT_DEFS[n]
        m = bpy.data.materials.new(n)
        m.use_nodes = True
        b = m.node_tree.nodes["Principled BSDF"]
        b.inputs["Base Color"].default_value = (*d["color"], 1.0)
        b.inputs["Metallic"].default_value = d["metallic"]
        b.inputs["Roughness"].default_value = d["rough"]
        if "emit" in d:
            b.inputs["Emission Color"].default_value = (*d["emit"], 1.0)
            b.inputs["Emission Strength"].default_value = d["strength"]
        mats.append(m)
    return mats


class Collector:
    """Merges many bmesh parts into one final mesh with a shared material list."""

    def __init__(self, mat_names):
        self.mat_names = list(mat_names)
        self.bm = bmesh.new()

    def mi(self, name):
        return self.mat_names.index(name)

    def add_bm(self, part, recalc=True):
        if recalc:
            bmesh.ops.recalc_face_normals(part, faces=part.faces[:])
        me = bpy.data.meshes.new("tmp")
        part.to_mesh(me)
        part.free()
        self.bm.from_mesh(me)
        bpy.data.meshes.remove(me)

    def add_mesh(self, me):
        self.bm.from_mesh(me)

    def finish(self, name, sharp_angle=40.0):
        bm = self.bm
        for f in bm.faces:
            f.smooth = True
        lim = math.radians(sharp_angle)
        for e in bm.edges:
            if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > lim:
                e.smooth = False
        me = bpy.data.meshes.new(name)
        bm.to_mesh(me)
        bm.free()
        for m in make_materials(self.mat_names):
            me.materials.append(m)
        ob = bpy.data.objects.new(name, me)
        bpy.context.collection.objects.link(ob)
        return ob


def set_mat(bm, idx):
    for f in bm.faces:
        f.material_index = idx


def tf(bm, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
    m = Matrix.Translation(loc) @ Matrix.Rotation(rot[2], 4, "Z") @ Matrix.Rotation(rot[1], 4, "Y") \
        @ Matrix.Rotation(rot[0], 4, "X") @ Matrix.Diagonal((*scale, 1.0))
    bmesh.ops.transform(bm, matrix=m, verts=bm.verts)


def box(size, loc, mat_i, rot=(0, 0, 0), bevel=0.0):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x *= size[0]
        v.co.y *= size[1]
        v.co.z *= size[2]
    if bevel > 0:
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=bevel, segments=2, affect="EDGES", profile=0.5)
    tf(bm, loc, rot)
    set_mat(bm, mat_i)
    return bm


def ellipsoid(radii, loc, mat_i, rot=(0, 0, 0), seg=20):
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=max(8, seg // 2), radius=1.0)
    tf(bm, loc, rot, radii)
    set_mat(bm, mat_i)
    return bm


def cylinder(radius, depth, loc, mat_i, rot=(0, 0, 0), seg=24, radius2=None):
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=seg, radius1=radius,
                          radius2=radius if radius2 is None else radius2, depth=depth)
    tf(bm, loc, rot)
    set_mat(bm, mat_i)
    return bm


def beam(a, b, r, mat_i, seg=10):
    """Round bar from a to b."""
    a, b = Vector(a), Vector(b)
    d = b - a
    bm = bmesh.new()
    bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=seg, radius1=r, radius2=r, depth=d.length)
    rot = Vector((0, 0, 1)).rotation_difference(d.normalized()).to_matrix().to_4x4()
    bmesh.ops.transform(bm, matrix=Matrix.Translation((a + b) / 2) @ rot, verts=bm.verts)
    set_mat(bm, mat_i)
    return bm


def superellipse(hw, zb, zt, n, k):
    zc = (zb + zt) / 2.0
    hh = (zt - zb) / 2.0
    pts = []
    for i in range(k):
        t = 2 * math.pi * i / k
        c, s = math.cos(t), math.sin(t)
        x = hw * math.copysign(abs(c) ** (2.0 / n), c)
        z = zc + hh * math.copysign(abs(s) ** (2.0 / n), s)
        pts.append((x, z))
    return pts


def loft(keys, n, taper, k=64, mid_step=0.06, tip_steps=10):
    """keys: [(y, half_width, z_bottom, z_top)] -> closed smooth bmesh with rounded tips."""
    a = np.array(keys, dtype=float)
    ys = a[:, 0]
    fhw = PchipInterpolator(ys, a[:, 1])
    fzb = PchipInterpolator(ys, a[:, 2])
    fzt = PchipInterpolator(ys, a[:, 3])
    y0, y1 = float(ys[0]), float(ys[-1])

    stations = []
    for i in range(1, tip_steps):
        phi = (math.pi / 2) * i / tip_steps
        stations.append((y0 + taper * (1 - math.cos(phi)), math.sin(phi)))
    mid0, mid1 = y0 + taper, y1 - taper
    cnt = max(2, int((mid1 - mid0) / mid_step))
    for yy in np.linspace(mid0, mid1, cnt + 1):
        stations.append((float(yy), 1.0))
    for i in range(tip_steps - 1, 0, -1):
        phi = (math.pi / 2) * i / tip_steps
        stations.append((y1 - taper * (1 - math.cos(phi)), math.sin(phi)))

    bm = bmesh.new()
    rings = []
    for y, s in stations:
        hw, zb, zt = float(fhw(y)), float(fzb(y)), float(fzt(y))
        zc = (zb + zt) / 2.0
        hh = (zt - zb) / 2.0 * s
        pts = superellipse(hw * s, zc - hh, zc + hh, n, k)
        rings.append([bm.verts.new((x, y, z)) for x, z in pts])

    def apex(y):
        zc = (float(fzb(y)) + float(fzt(y))) / 2.0
        return bm.verts.new((0.0, y, zc))

    for r0, r1 in zip(rings[:-1], rings[1:]):
        for j in range(k):
            bm.faces.new((r0[j], r0[(j + 1) % k], r1[(j + 1) % k], r1[j]))
    a0, a1 = apex(y0), apex(y1)
    for j in range(k):
        bm.faces.new((a0, rings[0][(j + 1) % k], rings[0][j]))
        bm.faces.new((a1, rings[-1][j], rings[-1][(j + 1) % k]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm, (fhw, fzb, fzt)


# --------------------------------------------------------------------------- decals (BVH projection)
class Surface:
    """Ray-casts onto the car body so that decals hug the real surface."""

    def __init__(self, col):
        self.col = col
        col.bm.faces.ensure_lookup_table()
        col.bm.faces.index_update()
        self.bvh = BVHTree.FromBMesh(col.bm, epsilon=0.0)
        self.mats = [f.material_index for f in col.bm.faces]   # snapshot: later decals change the table

    def hit(self, origin, direction, allow=None, min_abs_x=0.0):
        loc, nor, idx, _d = self.bvh.ray_cast(Vector(origin), Vector(direction).normalized())
        if loc is None or abs(loc.x) < min_abs_x:
            return None
        if allow is not None:
            mi = self.mats[idx]
            if mi not in allow:
                return None
        return loc, nor

    def path(self, origins, direction, allow=None, min_abs_x=0.0):
        """Returns list of runs; every run is a list of (loc, normal) with valid hits."""
        runs, cur = [], []
        for o in origins:
            h = self.hit(o, direction, allow, min_abs_x)
            if h is None:
                if len(cur) > 1:
                    runs.append(cur)
                cur = []
            else:
                cur.append(h)
        if len(cur) > 1:
            runs.append(cur)
        return runs


def ribbon(col, run, width, off, mat_i, lift=0.0, widths=None):
    """Flat strip (optionally with a raised lip of height `lift`) following hits."""
    if len(run) < 2:
        return
    # smooth normals a little to avoid facet jitter
    ns = []
    for i in range(len(run)):
        n = Vector((0, 0, 0))
        for j in range(max(0, i - 2), min(len(run), i + 3)):
            n += run[j][1]
        ns.append(n.normalized())
    bm = bmesh.new()
    A, B, A2, B2 = [], [], [], []
    for i, (p, _n) in enumerate(run):
        a = run[max(i - 1, 0)][0]
        b = run[min(i + 1, len(run) - 1)][0]
        t = b - a
        if t.length < 1e-6:
            t = Vector((0, 1, 0))
        t.normalize()
        n = ns[i]
        w = n.cross(t)
        if w.length < 1e-6:
            continue
        w.normalize()
        hw = (widths[i] if widths else width) * 0.5
        o = off
        A.append(bm.verts.new(p + w * hw + n * o))
        B.append(bm.verts.new(p - w * hw + n * o))
        if lift > 0:
            A2.append(bm.verts.new(p + w * hw + n * (o + lift)))
            B2.append(bm.verts.new(p - w * hw + n * (o + lift)))
    top_a, top_b = (A2, B2) if lift > 0 else (A, B)
    faces = []
    for i in range(len(A) - 1):
        faces.append(bm.faces.new((top_a[i], top_a[i + 1], top_b[i + 1], top_b[i])))
        if lift > 0:
            faces.append(bm.faces.new((A[i], A[i + 1], A2[i + 1], A2[i])))
            faces.append(bm.faces.new((B[i + 1], B[i], B2[i], B2[i + 1])))
    # orient: every face normal should agree with the surface normal
    for f in faces:
        c = f.calc_center_median()
        if f.normal.dot(ns[min(len(ns) - 1, len(ns) // 2)]) < 0 and lift == 0:
            f.normal_flip()
    if lift > 0:
        # raised lip: make all faces point away from the strip centre line
        cen = Vector((0, 0, 0))
        for v in bm.verts:
            cen += v.co
        cen /= len(bm.verts)
        for f in faces:
            pass
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    set_mat(bm, mat_i)
    col.add_bm(bm, recalc=False)


def line_origins(a, b, n):
    a, b = Vector(a), Vector(b)
    return [a.lerp(b, i / (n - 1)) for i in range(n)]


# --------------------------------------------------------------------------- cars
CAR_MATS = ["paint", "accent", "trim", "glass", "light_f", "light_r", "metal", "carbon", "caliper",
            "plate", "led", "chrome", "tire"]

CAR_SPECS = {
    "striker": dict(
        hull=[(-1.98, 0.80, -0.16, 0.30), (-1.65, 0.93, -0.18, 0.57), (-1.25, 0.98, -0.19, 0.61),
              (-0.60, 0.93, -0.20, 0.50), (0.20, 0.90, -0.20, 0.47), (0.90, 0.93, -0.19, 0.53),
              (1.25, 0.98, -0.18, 0.59), (1.68, 0.90, -0.14, 0.40), (1.98, 0.72, -0.08, 0.17)],
        cabin=[(-1.05, 0.56, 0.38, 0.52), (-0.78, 0.67, 0.38, 0.76), (-0.40, 0.71, 0.38, 0.87),
               (0.10, 0.72, 0.38, 0.89), (0.45, 0.71, 0.38, 0.84), (0.82, 0.64, 0.38, 0.62),
               (1.08, 0.54, 0.38, 0.49)],
        roof=(-0.45, 0.42), wheels=dict(fy=1.25, ry=-1.22, x=0.96, r=0.41),
        wing=dict(span=1.58, y=-1.76, z=0.86, chord=0.44, post_x=0.44, post_h=0.28, style="gt"),
        hn=3.6, hood_y=(0.95, 1.38), vents=True, scoop=True, roof_bar=False, bull=False, hl=1.98),
    "volt": dict(
        hull=[(-2.07, 0.78, -0.15, 0.27), (-1.68, 0.90, -0.17, 0.50), (-1.30, 0.95, -0.18, 0.58),
              (-0.60, 0.90, -0.19, 0.46), (0.30, 0.88, -0.19, 0.42), (1.00, 0.90, -0.18, 0.46),
              (1.40, 0.94, -0.17, 0.57), (1.78, 0.84, -0.13, 0.35), (2.07, 0.62, -0.06, 0.15)],
        cabin=[(-1.0, 0.52, 0.34, 0.47), (-0.68, 0.62, 0.34, 0.70), (-0.25, 0.66, 0.34, 0.79),
               (0.25, 0.66, 0.34, 0.79), (0.62, 0.62, 0.34, 0.62), (0.98, 0.54, 0.34, 0.47)],
        roof=(-0.32, 0.30), wheels=dict(fy=1.38, ry=-1.30, x=0.93, r=0.40),
        wing=dict(span=1.9, y=-1.95, z=1.04, chord=0.55, post_x=0.55, post_h=0.52, style="swan"),
        hn=3.9, hood_y=(1.0, 1.5), vents=True, scoop=False, roof_bar=False, bull=False, hl=2.07),
    "titan": dict(
        hull=[(-1.86, 0.88, -0.12, 0.40), (-1.50, 1.01, -0.14, 0.71), (-1.12, 1.05, -0.16, 0.79),
              (-0.50, 1.00, -0.17, 0.66), (0.30, 0.98, -0.17, 0.62), (0.90, 1.00, -0.16, 0.69),
              (1.18, 1.04, -0.15, 0.77), (1.56, 0.97, -0.10, 0.63), (1.86, 0.80, -0.04, 0.40)],
        cabin=[(-0.92, 0.70, 0.50, 0.70), (-0.62, 0.76, 0.50, 0.99), (-0.10, 0.78, 0.50, 1.09),
               (0.40, 0.76, 0.50, 1.03), (0.82, 0.70, 0.50, 0.83), (1.06, 0.62, 0.50, 0.66)],
        roof=(-0.35, 0.35), wheels=dict(fy=1.18, ry=-1.12, x=1.06, r=0.46),
        wing=None, hn=3.2, hood_y=(0.8, 1.3), vents=False, scoop=False, roof_bar=True, bull=True, hl=1.86),
}


def airfoil(span, chord, thick, loc, mat_i, tilt=0.12):
    N = 16
    prof = []
    for i in range(N + 1):
        t = i / N
        prof.append(((0.5 - t) * chord, thick * (4 * t * (1 - t)) ** 0.62))
    for i in range(N - 1, 0, -1):
        t = i / N
        prof.append(((0.5 - t) * chord, -0.28 * thick * (4 * t * (1 - t)) ** 0.62))
    bm = bmesh.new()
    left = [bm.verts.new((-span / 2, y, z)) for y, z in prof]
    right = [bm.verts.new((span / 2, y, z)) for y, z in prof]
    m = len(prof)
    for i in range(m):
        j = (i + 1) % m
        bm.faces.new((left[i], left[j], right[j], right[i]))
    bm.faces.new(left[::-1])
    bm.faces.new(right)
    tf(bm, loc, (tilt, 0, 0))
    set_mat(bm, mat_i)
    return bm


def build_car(name):
    reset_scene()
    sp = CAR_SPECS[name]
    col = Collector(CAR_MATS)
    M = col.mi
    W = sp["wheels"]

    # ---- hull (paint above the sill, dark carbon underneath) ----------------------------
    hull_bm, (fhw, fzb, fzt) = loft(sp["hull"], sp["hn"], taper=0.5, k=72)
    for f in hull_bm.faces:
        c = f.calc_center_median()
        f.material_index = M("carbon") if (f.normal.z < -0.55 or c.z < -0.06) else M("paint")
    me = bpy.data.meshes.new("hull")
    hull_bm.to_mesh(me)
    hull_bm.free()
    for m in make_materials(CAR_MATS):
        me.materials.append(m)
    hull = bpy.data.objects.new("hull", me)
    bpy.context.collection.objects.link(hull)

    # wheel arches (boolean cut with an inner dark cap)
    cb = bmesh.new()
    arch_r = W["r"] + 0.075
    x_in = W["x"] - 0.34
    depth = 1.0
    for sx in (-1, 1):
        for y in (W["fy"], W["ry"]):
            cx = sx * (x_in + depth / 2.0)
            bmesh.ops.create_cone(cb, cap_ends=True, cap_tris=False, segments=48, radius1=arch_r,
                                  radius2=arch_r, depth=depth,
                                  matrix=Matrix.Translation((cx, y, 0.0)) @ Matrix.Rotation(math.pi / 2, 4, "Y"))
    set_mat(cb, M("trim"))
    cme = bpy.data.meshes.new("cutter")
    cb.to_mesh(cme)
    cb.free()
    for m in make_materials(CAR_MATS):
        cme.materials.append(m)
    cutter = bpy.data.objects.new("cutter", cme)
    bpy.context.collection.objects.link(cutter)
    mod = hull.modifiers.new("arches", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    mod.object = cutter
    mod.solver = "EXACT"
    dg = bpy.context.evaluated_depsgraph_get()
    ev = hull.evaluated_get(dg)
    evme = ev.to_mesh()
    col.add_mesh(evme)
    ev.to_mesh_clear()

    # ---- cabin ----------------------------------------------------------------------------
    cab_bm, _ = loft(sp["cabin"], 2.5, taper=0.3, k=48)
    r0, r1 = sp["roof"]
    for f in cab_bm.faces:
        c = f.calc_center_median()
        f.material_index = M("paint") if (f.normal.z > 0.5 and r0 <= c.y <= r1) else M("glass")
    col.add_bm(cab_bm, recalc=False)

    S = Surface(col)
    PAINT = {M("paint")}
    PAINT_GLASS = {M("paint"), M("glass")}
    hy = max(k[0] for k in sp["hull"])
    ry_ = min(k[0] for k in sp["hull"])

    # ---- decals: racing stripes over bonnet / roof / boot -------------------------------------
    if name != "titan":
        for sx in (-1, 1):
            origins = line_origins((sx * 0.16, ry_ + 0.12, 3.0), (sx * 0.16, hy - 0.12, 3.0), 240)
            for run in S.path(origins, (0, 0, -1), PAINT):
                ribbon(col, run, 0.15, 0.006, M("accent"))
    else:
        # titan: single wide centre stripe + hood/roof split
        origins = line_origins((0, ry_ + 0.1, 3.0), (0, hy - 0.1, 3.0), 240)
        for run in S.path(origins, (0, 0, -1), PAINT):
            ribbon(col, run, 0.34, 0.006, M("accent"))
    # side rocker stripe
    for sx in (-1, 1):
        origins = line_origins((sx * 3.0, ry_ + 0.3, -0.02), (sx * 3.0, hy - 0.3, -0.02), 260)
        for run in S.path(origins, (-sx, 0, 0), PAINT):
            ribbon(col, run, 0.07, 0.006, M("accent"))

    # ---- panel seams ---------------------------------------------------------------------------
    seams_y = [hy - 0.78 - sp["hood_y"][0] * 0 + 0.0]
    hood0, hood1 = sp["hood_y"]
    for yy in (hood0 - 0.05, -1.28 if name != "titan" else -1.05):
        origins = line_origins((-0.9, yy, 3.0), (0.9, yy, 3.0), 90)
        for run in S.path(origins, (0, 0, -1), PAINT):
            ribbon(col, run, 0.014, 0.005, M("trim"))
    for sx in (-1, 1):
        for yy in (0.62 if name != "volt" else 0.7, -0.55):
            origins = line_origins((sx * 3.0, yy, -0.12), (sx * 3.0, yy, 0.52), 40)
            for run in S.path(origins, (-sx, 0, 0), PAINT):
                ribbon(col, run, 0.014, 0.005, M("trim"))
        # door handle
        for run in S.path(line_origins((sx * 3.0, -0.18, 0.30), (sx * 3.0, 0.02, 0.30), 6), (-sx, 0, 0), PAINT):
            ribbon(col, run, 0.035, 0.014, M("trim"))
        # pillar behind the door glass
        for run in S.path(line_origins((sx * 3.0, -0.12, 0.45), (sx * 3.0, -0.12, 0.95), 24), (-sx, 0, 0),
                          {M("glass")}):
            ribbon(col, run, 0.05, 0.004, M("carbon"))

    # ---- fender flares (raised lip around every arch) -------------------------------------------
    flare_w = 0.10 if name != "titan" else 0.15
    flare_h = 0.03 if name != "titan" else 0.05
    for sx in (-1, 1):
        for wy in (W["fy"], W["ry"]):
            rr = arch_r + flare_w * 0.5 - 0.005
            origins = []
            for i in range(0, 61):
                th = math.radians(-6 + 192 * i / 60)
                origins.append((sx * 3.0, wy + rr * math.cos(th) * 1.0, rr * math.sin(th)))
            # keep only the upper arc (z > -0.05)
            for run in S.path(origins, (-sx, 0, 0), PAINT, min_abs_x=0.66):
                ribbon(col, run, flare_w, 0.004, M("carbon"), lift=flare_h)

    # ---- light bars -------------------------------------------------------------------------------
    zb_f = float(fzb(hy - 0.3))
    zt_f = float(fzt(hy - 0.3))
    z_head = zb_f + (zt_f - zb_f) * 0.64
    for run in S.path(line_origins((-0.82, 6.0, z_head), (0.82, 6.0, z_head), 90), (0, -1, 0), PAINT | {M("carbon")}):
        # slim LED strip (DRL) + dark housing around the headlamps
        ribbon(col, run, 0.075, 0.006, M("carbon"))
    for sx in (-1, 1):
        for run in S.path(line_origins((sx * 0.78, 6.0, z_head), (sx * 0.28, 6.0, z_head), 40), (0, -1, 0),
                          PAINT | {M("carbon")}):
            ribbon(col, run, 0.035, 0.012, M("led"))
        for run in S.path(line_origins((sx * 0.74, 6.0, z_head - 0.065), (sx * 0.36, 6.0, z_head - 0.065), 30),
                          (0, -1, 0), PAINT | {M("carbon")}):
            ribbon(col, run, 0.05, 0.010, M("light_f"))
    # rear: full-width tail light bar
    zt_r = float(fzt(ry_ + 0.35))
    zb_r = float(fzb(ry_ + 0.35))
    z_tail = zb_r + (zt_r - zb_r) * 0.62
    for run in S.path(line_origins((-0.85, -6.0, z_tail), (0.85, -6.0, z_tail), 120), (0, 1, 0), PAINT | {M("carbon")}):
        ribbon(col, run, 0.07, 0.006, M("light_r"))
    for run in S.path(line_origins((-0.85, -6.0, z_tail - 0.1), (0.85, -6.0, z_tail - 0.1), 120), (0, 1, 0),
                      PAINT | {M("carbon")}):
        ribbon(col, run, 0.022, 0.006, M("carbon"))

    # ---- front grille + lower intake ------------------------------------------------------------------
    z_gr = zb_f + (zt_f - zb_f) * 0.26
    for run in S.path(line_origins((-0.55, 6.0, z_gr), (0.55, 6.0, z_gr), 40), (0, -1, 0), PAINT | {M("carbon")}):
        ribbon(col, run, 0.16, 0.006, M("trim"))
    for k in range(3):
        zz = z_gr - 0.05 + k * 0.05
        for run in S.path(line_origins((-0.5, 6.0, zz), (0.5, 6.0, zz), 30), (0, -1, 0), PAINT | {M("carbon"), M("trim")}):
            ribbon(col, run, 0.012, 0.012, M("chrome"))

    # ---- bonnet vents ----------------------------------------------------------------------------------
    if sp["vents"]:
        for sx in (-1, 1):
            for k in range(5):
                yy = hood0 + 0.12 + k * 0.065
                origins = line_origins((sx * 0.1, yy, 3.0), (sx * 0.4, yy, 3.0), 12)
                for run in S.path(origins, (0, 0, -1), PAINT | {M("accent")}):
                    ribbon(col, run, 0.028, 0.012, M("trim"))
    # side intakes behind the front wheel
    for sx in (-1, 1):
        for run in S.path(line_origins((sx * 3.0, W["fy"] - 0.75, 0.12), (sx * 3.0, W["fy"] - 0.45, 0.12), 20),
                          (-sx, 0, 0), PAINT):
            ribbon(col, run, 0.16, 0.007, M("trim"))
        for k in range(3):
            for run in S.path(line_origins((sx * 3.0, W["fy"] - 0.74, 0.07 + k * 0.05),
                                           (sx * 3.0, W["fy"] - 0.46, 0.07 + k * 0.05), 14), (-sx, 0, 0), PAINT | {M("trim")}):
                ribbon(col, run, 0.012, 0.011, M("chrome"))

    # ---- solid parts --------------------------------------------------------------------------------------
    parts = []
    zb2, zt2 = zb_r, zt_r
    hw2 = float(fhw(ry_ + 0.35))
    hwv = float(fhw(hy - 0.3))
    # splitter + diffuser
    parts.append(box((hwv * 2.0 - 0.06, 0.5, 0.04), (0, hy - 0.2, zb_f - 0.02), M("carbon"), bevel=0.016))
    parts.append(box((hw2 * 1.55, 0.42, 0.045), (0, ry_ + 0.18, zb2 - 0.0), M("carbon"), bevel=0.014))
    for k in range(-3, 4):
        parts.append(box((0.025, 0.4, 0.16), (k * 0.2, ry_ + 0.2, zb2 + 0.07), M("carbon")))
    # exhaust tips
    for sx in (-1, 1):
        parts.append(cylinder(0.082, 0.3, (sx * 0.4, ry_ + 0.1, zb2 + 0.13), M("chrome"), rot=(math.pi / 2, 0, 0)))
        parts.append(cylinder(0.062, 0.31, (sx * 0.4, ry_ + 0.1, zb2 + 0.13), M("trim"), rot=(math.pi / 2, 0, 0)))
    # side skirts
    sy = (W["fy"] + W["ry"]) / 2.0
    for sx in (-1, 1):
        parts.append(box((0.07, abs(W["fy"] - W["ry"]) - 1.1, 0.1), (sx * 0.95, sy, -0.12), M("carbon"), bevel=0.02))
    # mirrors
    for sx in (-1, 1):
        parts.append(box((0.19, 0.11, 0.08), (sx * 0.82, 0.62, 0.62), M("paint"), rot=(0, 0, -sx * 0.15), bevel=0.025))
        parts.append(beam((sx * 0.68, 0.6, 0.5), (sx * 0.77, 0.62, 0.58), 0.016, M("carbon")))
    # plate + antenna
    parts.append(box((0.4, 0.02, 0.16), (0, ry_ + 0.14, zt2 - 0.22), M("plate"), bevel=0.004))
    parts.append(beam((0.32, -0.95, 0.74), (0.34, -1.28, 1.0), 0.008, M("carbon"), seg=6))
    # hood scoop
    if sp["scoop"]:
        parts.append(box((0.3, 0.48, 0.07), (0, 1.0, 0.57), M("carbon"), rot=(-0.1, 0, 0), bevel=0.02))
    # wing
    w = sp["wing"]
    if w:
        for sx in (-1, 1):
            if w["style"] == "swan":
                parts.append(beam((sx * w["post_x"], w["y"] + 0.18, w["z"] - w["post_h"] - 0.0),
                                  (sx * w["post_x"], w["y"] + 0.1, w["z"] - 0.04), 0.03, M("carbon")))
                parts.append(beam((sx * w["post_x"], w["y"] + 0.3, w["z"] - w["post_h"] - 0.02),
                                  (sx * w["post_x"], w["y"] + 0.18, w["z"] - w["post_h"]), 0.03, M("carbon")))
            else:
                parts.append(box((0.07, 0.14, w["post_h"]), (sx * w["post_x"], w["y"] + 0.04, w["z"] - w["post_h"] / 2 - 0.03),
                                 M("carbon"), bevel=0.015))
        parts.append(airfoil(w["span"], w["chord"], 0.045, (0, w["y"], w["z"]), M("accent"), 0.14))
        parts.append(airfoil(w["span"] * 0.96, w["chord"] * 0.4, 0.02, (0, w["y"] + 0.12, w["z"] + 0.1), M("paint"), 0.35))
        for sx in (-1, 1):
            parts.append(box((0.045, w["chord"] + 0.14, 0.24), (sx * w["span"] / 2, w["y"], w["z"] + 0.05), M("paint"), bevel=0.012))
            parts.append(box((0.05, w["chord"] * 0.6, 0.05), (sx * w["span"] / 2, w["y"] + 0.05, w["z"] - 0.09), M("accent"), bevel=0.01))
    if sp["roof_bar"]:
        parts.append(box((1.2, 0.17, 0.1), (0, 0.38, 1.16), M("carbon"), bevel=0.03))
        for sx in (-0.4, -0.2, 0.0, 0.2, 0.4):
            parts.append(box((0.14, 0.05, 0.07), (sx, 0.465, 1.16), M("led"), bevel=0.01))
        for sx in (-1, 1):
            parts.append(beam((sx * 0.55, 0.38, 1.1), (sx * 0.5, 0.38, 1.04), 0.02, M("carbon")))
    if sp["bull"]:
        parts.append(box((hwv * 2.0 + 0.04, 0.22, 0.22), (0, hy - 0.04, zb_f + 0.1), M("carbon"), bevel=0.05))
        for sx in (-1, 1):
            parts.append(beam((sx * 0.55, hy - 0.05, zb_f + 0.05), (sx * 0.5, hy - 0.1, zb_f + 0.55), 0.035, M("chrome")))
        parts.append(beam((-0.55, hy - 0.1, zb_f + 0.55), (0.55, hy - 0.1, zb_f + 0.55), 0.03, M("chrome")))
        for sx in (-1, 1):
            parts.append(box((0.18, 0.06, 0.07), (sx * 0.62, hy - 0.2, zb_f + 0.38), M("led"), bevel=0.012))
        # side steps + rear tow bar + spare box
        for sx in (-1, 1):
            parts.append(box((0.16, abs(W["fy"] - W["ry"]) - 0.9, 0.05), (sx * 1.03, sy, -0.18), M("carbon"), bevel=0.012))
        parts.append(box((0.5, 0.2, 0.08), (0, ry_ + 0.05, zb2 + 0.1), M("carbon"), bevel=0.02))
        parts.append(cylinder(0.3, 0.16, (0, ry_ - 0.08, 0.35), M("tire"), rot=(math.pi / 2, 0, 0), seg=32))
        parts.append(cylinder(0.17, 0.17, (0, ry_ - 0.085, 0.35), M("metal"), rot=(math.pi / 2, 0, 0), seg=24))
    for p in parts:
        col.add_bm(p)

    return col.finish("Body", sharp_angle=38.0)


# --------------------------------------------------------------------------- wheel
WHEEL_MATS = ["tire", "rim", "rim_dark", "metal", "brake", "caliper", "chrome"]


def spin_profile(bm, profile, mat_i, steps=48):
    vs = [bm.verts.new((x, 0.0, r)) for x, r in profile]
    es = [bm.edges.new((vs[i], vs[(i + 1) % len(vs)])) for i in range(len(vs))]
    res = bmesh.ops.spin(bm, geom=vs + es, cent=(0, 0, 0), axis=(1, 0, 0), dvec=(0, 0, 0),
                         angle=2 * math.pi, steps=steps, use_merge=True, use_duplicate=False)
    for g in res["geom_last"]:
        if isinstance(g, bmesh.types.BMFace):
            g.material_index = mat_i
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])


def tapered_bar(r0, r1, w0, w1, depth, x, mat_i, angle):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        tt = v.co.z + 0.5            # 0 at hub .. 1 at rim
        rad = r0 + tt * (r1 - r0)
        hw = (w0 + tt * (w1 - w0)) * 0.5
        v.co = Vector((x + v.co.x * depth, v.co.y * 2 * hw, rad))
    bmesh.ops.rotate(bm, cent=(0, 0, 0), matrix=Matrix.Rotation(angle, 3, "X"), verts=bm.verts)
    set_mat(bm, mat_i)
    return bm


def build_wheel():
    reset_scene()
    col = Collector(WHEEL_MATS)
    M = col.mi
    # tyre: sidewall with rim protector + shoulder grooves
    tire = [(-0.175, 0.272), (-0.2, 0.31), (-0.205, 0.36), (-0.185, 0.392), (-0.12, 0.408), (-0.07, 0.41),
            (-0.052, 0.398), (-0.035, 0.41), (0.035, 0.41), (0.052, 0.398), (0.07, 0.41), (0.12, 0.408),
            (0.185, 0.392), (0.205, 0.36), (0.2, 0.31), (0.175, 0.272)]
    bm = bmesh.new()
    spin_profile(bm, tire, M("tire"), 64)
    col.add_bm(bm, recalc=False)
    # rim barrel + polished lip
    barrel = [(-0.17, 0.262), (0.19, 0.262), (0.212, 0.282), (0.208, 0.30), (0.19, 0.296), (0.12, 0.296),
              (-0.17, 0.296)]
    bm = bmesh.new()
    spin_profile(bm, barrel, M("rim"), 56)
    col.add_bm(bm, recalc=False)
    lip = [(0.19, 0.262), (0.212, 0.282), (0.208, 0.30), (0.19, 0.285)]
    bm = bmesh.new()
    spin_profile(bm, lip, M("chrome"), 56)
    col.add_bm(bm, recalc=False)
    # dark dish behind the spokes
    dish = [(0.03, 0.0), (0.03, 0.27), (0.055, 0.27), (0.055, 0.0)]
    bm = bmesh.new()
    spin_profile(bm, dish, M("rim_dark"), 40)
    col.add_bm(bm, recalc=False)
    # brake disc + caliper (visible between the spokes)
    disc = [(-0.02, 0.0), (-0.02, 0.235), (0.0, 0.245), (0.02, 0.235), (0.02, 0.0)]
    bm = bmesh.new()
    spin_profile(bm, disc, M("brake"), 48)
    col.add_bm(bm, recalc=False)
    col.add_bm(box((0.075, 0.12, 0.085), (0.03, 0.0, 0.2), M("caliper"), bevel=0.014))
    # 5 twin spokes
    for i in range(5):
        a = i * math.tau / 5
        for off in (-0.085, 0.085):
            col.add_bm(tapered_bar(0.075, 0.268, 0.034, 0.052, 0.03, 0.135, M("rim"), a + off))
        col.add_bm(tapered_bar(0.07, 0.15, 0.09, 0.05, 0.026, 0.138, M("rim"), a))
    # hub cap + lug nuts
    hub = [(0.05, 0.0), (0.05, 0.085), (0.16, 0.085), (0.18, 0.06), (0.18, 0.0)]
    bm = bmesh.new()
    spin_profile(bm, hub, M("metal"), 36)
    col.add_bm(bm, recalc=False)
    for i in range(5):
        a = i * math.tau / 5 + math.pi / 5
        col.add_bm(cylinder(0.014, 0.03, (0.17, 0.11 * math.sin(a), 0.11 * math.cos(a)), M("chrome"),
                            rot=(0, math.pi / 2, 0), seg=6))
    return col.finish("Wheel", sharp_angle=50.0)


# --------------------------------------------------------------------------- ball
BALL_MATS = ["ball_panel", "ball_glow"]


def build_ball(radius=2.0):
    reset_scene()
    ico = bmesh.new()
    bmesh.ops.create_icosphere(ico, subdivisions=3, radius=1.0)
    ico.verts.ensure_lookup_table()
    ico.faces.ensure_lookup_table()
    fcent = {f.index: f.calc_center_median().normalized() for f in ico.faces}
    bm = bmesh.new()
    cache = {}

    def nv(face_idx):
        if face_idx not in cache:
            cache[face_idx] = bm.verts.new(fcent[face_idx])
        return cache[face_idx]

    for v in ico.verts:
        n = v.co.normalized()
        faces = list(v.link_faces)
        ref = (fcent[faces[0].index] - n * n.dot(fcent[faces[0].index])).normalized()
        side = n.cross(ref)

        def ang(f):
            c = fcent[f.index]
            d = c - n * n.dot(c)
            return math.atan2(d.dot(side), d.dot(ref))

        faces.sort(key=ang)
        try:
            bm.faces.new([nv(f.index) for f in faces])
        except ValueError:
            pass
    ico.free()
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.inset_individual(bm, faces=bm.faces[:], thickness=0.045, depth=0.022, use_even_offset=True)
    for f in bm.faces:
        f.material_index = 1 if len(f.verts) == 4 else 0
    for v in bm.verts:
        v.co *= radius
    col = Collector(BALL_MATS)
    col.add_bm(bm, recalc=False)
    return col.finish("Ball", sharp_angle=35.0)


# --------------------------------------------------------------------------- export
def export(ob, path):
    for o in bpy.data.objects:
        o.select_set(False)
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True,
                              export_yup=True, export_apply=False, export_materials="EXPORT",
                              export_cameras=False, export_lights=False)
    print("wrote", path, os.path.getsize(path) // 1024, "KB")


if __name__ == "__main__":
    try:
        bpy.ops.preferences.addon_enable(module="io_scene_gltf2")
    except Exception as e:  # noqa
        print("gltf addon:", e)
    which = sys.argv[2:] or ["striker", "volt", "titan", "wheel", "ball"]
    for w in which:
        if w in CAR_SPECS:
            export(build_car(w), os.path.join(OUT, f"car_{w}.glb"))
        elif w == "wheel":
            export(build_wheel(), os.path.join(OUT, "wheel.glb"))
        elif w == "ball":
            export(build_ball(), os.path.join(OUT, "ball.glb"))
