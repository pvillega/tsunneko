# Procedural mascot builder for Blender 4.5 (headless).
# blender -b --factory-startup --python mascot.py -- MODE OUT RES SAMPLES
# MODE: turnaround | expr | idle | lineup | export
# Every mascot shares one rig: Root > Body > Head > (Ear.L/R, Eye.L/R > Lid, Brow.L/R, Mouth), Body > TailRig(Tail.0-3).
# Head and body sizes are fixed; only ears, tail, colours and accessories change per mascot.
import bpy, bmesh, math, sys, os
from mathutils import Vector, Quaternion

argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
MODE = argv[0] if argv else 'turnaround'
OUT = argv[1] if len(argv) > 1 else '/tmp/mascot'
RES = int(argv[2]) if len(argv) > 2 else 512
SAMPLES = int(argv[3]) if len(argv) > 3 else 48
KEY = os.environ.get('MASCOT', 'cat')  # which SPECS entry turnaround, expr, idle and export build
os.makedirs(OUT, exist_ok=True)

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
COLL = scene.collection


def lin(h):
    h = h.lstrip('#')
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return tuple(((x + 0.055) / 1.055) ** 2.4 if x > 0.04045 else x / 12.92 for x in c) + (1.0,)


def mix(a, b, t):
    t = max(0.0, min(1.0, t))
    return tuple(a[i] * (1 - t) + b[i] * t for i in range(4))


# ---------------------------------------------------------------- specs
SPECS = {
    'cat': dict(fur='#DDD3F8', fur2='#F1ECFD', a1='#5446E6', a2='#A23BE8', inner='#F3A9C6',
                iris='#4B3FE0', nose='#F08DB0', collar='#4B3FE0', whisker='#FBFAFF',
                ear='cat', tail='cat', muzzle=False),
    'fox': dict(fur='#F4A66C', fur2='#FFF4E6', a1='#B8502E', a2='#3E2346', inner='#FFD9C2',
                iris='#7A3FE0', nose='#3E2346', collar='#7A3FE0', whisker='#3E2346',
                ear='fox', tail='fox', muzzle=True),
    'bunny': dict(fur='#DCEFF6', fur2='#FFFFFF', a1='#7C9BFF', a2='#A88BFF', inner='#F7C3D6',
                  iris='#3F63E0', nose='#F08DB0', collar='#3F8FE0', whisker='#FBFAFF',
                  ear='bunny', tail='bunny', muzzle=True),
}
EARS = {  # scale of tapered sphere, centre height above pivot, taper, outward tilt
    'cat': ((0.22, 0.10, 0.30), 0.20, 0.55, 0.38),
    'fox': ((0.24, 0.10, 0.38), 0.26, 0.68, 0.30),
    'bunny': ((0.13, 0.075, 0.46), 0.40, 0.25, 0.14),
}
HEAD = (0.74, 0.64, 0.60)
HZ = 0.47  # head centre in Head space

EXPR = {
    'neutral': dict(lid=-30, look=(-0.03, 0), brow=((0.10, 0), (0.10, 0)), mouth='frown', ears=(0, 0), head=(0.04, 0), blush=1.0),
    'smug': dict(lid=-12, look=(0.045, 0.0), brow=((0.18, -0.005), (-0.30, 0.035)), mouth='smirk', ears=(0, 0), head=(-0.10, -0.06), blush=0.8),
    'pleased': dict(lid=88, look=(0, 0), brow=((-0.15, 0.02), (-0.15, 0.02)), mouth='smile', ears=(-0.08, 0.05), head=(0.14, 0), blush=1.6),
    'annoyed': dict(lid=-8, look=(0.05, 0.0), brow=((0.50, -0.02), (0.50, -0.02)), mouth='pout', ears=(0.55, -0.35), head=(-0.06, 0.04), blush=1.0),
    'worried': dict(lid=-88, look=(-0.01, -0.01), brow=((-0.45, 0.03), (-0.45, 0.03)), mouth='wobbly', ears=(1.0, -0.15), head=(0.0, 0.10), blush=1.0),
    'sleepy': dict(lid=45, look=(0, -0.01), brow=((-0.10, -0.01), (-0.10, -0.01)), mouth='yawn', ears=(0.35, 0.0), head=(0.18, 0.14), blush=0.9),
    'proud': dict(lid=88, look=(0, 0), brow=((-0.20, 0.035), (-0.20, 0.035)), mouth='grin', ears=(-0.05, 0), head=(-0.08, -0.20), blush=1.2),
}

# ---------------------------------------------------------------- helpers
MATS = {}


def mat_solid(name, col, rough=0.45, sss=0.0, emit=0.0, trans=0.0, alpha=1.0, sheen=0.0):
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value = lin(col) if isinstance(col, str) else col
    b.inputs['Roughness'].default_value = rough
    b.inputs['Subsurface Weight'].default_value = sss
    b.inputs['Subsurface Scale'].default_value = 0.04
    b.inputs['Sheen Weight'].default_value = sheen
    b.inputs['Transmission Weight'].default_value = trans
    b.inputs['Coat Weight'].default_value = 1.0 if trans else 0.0
    b.inputs['Alpha'].default_value = alpha
    if emit:
        b.inputs['Emission Color'].default_value = lin(col)
        b.inputs['Emission Strength'].default_value = emit
    MATS[name] = m
    return m


def mat_fur(name):
    if name in MATS:
        return MATS[name]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes['Principled BSDF']
    a = nt.nodes.new('ShaderNodeVertexColor')
    a.layer_name = 'Col'
    nt.links.new(a.outputs['Color'], b.inputs['Base Color'])
    b.inputs['Roughness'].default_value = 0.55
    b.inputs['Subsurface Weight'].default_value = 0.12
    b.inputs['Subsurface Scale'].default_value = 0.04
    b.inputs['Sheen Weight'].default_value = 0.35
    b.inputs['Sheen Roughness'].default_value = 0.4
    MATS[name] = m
    return m


def link(ob, parent=None, loc=(0, 0, 0), rot=(0, 0, 0), scale=(1, 1, 1)):
    COLL.objects.link(ob)
    ob.parent = parent
    ob.location = loc
    ob.rotation_euler = rot
    ob.scale = scale
    return ob


def node(name, parent=None, loc=(0, 0, 0), rot=(0, 0, 0), quat=None, scale=(1, 1, 1)):
    ob = link(bpy.data.objects.new(name, None), parent, loc, rot, scale)
    ob.empty_display_size = 0.05
    if quat is not None:
        ob.rotation_mode = 'QUATERNION'
        ob.rotation_quaternion = quat
    return ob


def uvsphere_mesh(name, taper=0.0, upper=False, seg=48, ring=24):
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=seg, v_segments=ring, radius=1.0)
    if upper:
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.z < -1e-4], context='VERTS')
    if taper:
        for v in bm.verts:
            f = 1 - taper * (v.co.z + 1) / 2
            v.co.x *= f
            v.co.y *= f
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = True
    return me


def sphere(name, parent, loc, scale, mat, rot=(0, 0, 0), **kw):
    me = uvsphere_mesh(name, **kw)
    me.materials.append(mat)
    return link(bpy.data.objects.new(name, me), parent, loc, rot, scale)


def curve(name, parent, pts, bevel, mat, radii=None, closed=False, loc=(0, 0, 0), rot=(0, 0, 0)):
    cu = bpy.data.curves.new(name, 'CURVE')
    cu.dimensions = '3D'
    cu.bevel_depth = bevel
    cu.bevel_resolution = 4
    cu.use_fill_caps = True
    sp = cu.splines.new('BEZIER')
    sp.bezier_points.add(len(pts) - 1)
    for i, p in enumerate(pts):
        bp = sp.bezier_points[i]
        bp.co = p
        bp.handle_left_type = bp.handle_right_type = 'AUTO'
        if radii:
            bp.radius = radii[i]
    sp.use_cyclic_u = closed
    cu.materials.append(mat)
    return link(bpy.data.objects.new(name, cu), parent, loc, rot)


def catmull(ctrl, n=10):
    P = [Vector(ctrl[0])] + [Vector(c) for c in ctrl] + [Vector(ctrl[-1])]
    out = []
    for i in range(1, len(P) - 2):
        p0, p1, p2, p3 = P[i - 1], P[i], P[i + 1], P[i + 2]
        for k in range(n):
            t = k / n
            t2, t3 = t * t, t * t * t
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3))
    out.append(Vector(ctrl[-1]))
    return out


def tube_mesh(name, parent, pts, radii, bevel, mat, cap=True):
    """Poly tube along pts with per-point radius and a round end cap. Returns mesh object."""
    pts, radii = list(pts), list(radii)
    if cap:
        d = (pts[-1] - pts[-2]).normalized()
        r = bevel * radii[-1]
        end = pts[-1]
        pts = pts + [end + d * (r * math.sin(k / 6 * math.pi / 2)) for k in range(1, 7)]
        radii = radii + [radii[-1] * math.cos(k / 6 * math.pi / 2) + 1e-3 for k in range(1, 7)]
    cu = bpy.data.curves.new(name, 'CURVE')
    cu.dimensions = '3D'
    cu.bevel_depth = bevel
    cu.bevel_resolution = 6
    cu.use_fill_caps = True
    sp = cu.splines.new('POLY')
    sp.points.add(len(pts) - 1)
    for i, p in enumerate(pts):
        sp.points[i].co = (p.x, p.y, p.z, 1)
        sp.points[i].radius = radii[i]
    tmp = link(bpy.data.objects.new(name + '_c', cu), parent)
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(tmp.evaluated_get(dg))
    bpy.data.objects.remove(tmp)
    for p in me.polygons:
        p.use_smooth = True
    me.materials.clear()
    me.materials.append(mat)
    return link(bpy.data.objects.new(name, me), parent)


def paint(ob, fn, local=False):
    bpy.context.view_layer.update()
    me = ob.data
    attr = me.color_attributes.new('Col', 'FLOAT_COLOR', 'POINT')
    mw = ob.matrix_world
    for i, v in enumerate(me.vertices):
        attr.data[i].color = fn(v.co if local else mw @ v.co)


def surf(x, zr, off=0.0):
    A, B, C = HEAD
    s = 1 - (x / A) ** 2 - (zr / C) ** 2
    y = -B * math.sqrt(max(s, 5e-4))
    n = Vector((x / A ** 2, y / B ** 2, zr / C ** 2)).normalized()
    return Vector((x, y, HZ + zr)) + n * off, n


def face_quat(n):
    return Vector((0, -1, 0)).rotation_difference(n)


# ---------------------------------------------------------------- build
def build(key, offset=(0, 0, 0)):
    S = SPECS[key]
    fur, fur2, a1, a2 = lin(S['fur']), lin(S['fur2']), lin(S['a1']), lin(S['a2'])
    F = mat_fur('Fur.' + key)
    lidm = mat_solid('Lid.' + key, S['fur'], rough=0.55, sss=0.1, sheen=0.3)
    dark = mat_solid('Line', '#2A2366', rough=0.35)
    white = mat_solid('Sclera', '#FFFFFF', rough=0.25)
    hl = mat_solid('Highlight', '#FFFFFF', rough=0.1, emit=2.0)
    iris = mat_solid('Iris.' + key, S['iris'], rough=0.15)
    pupil = mat_solid('Pupil', '#1B1450', rough=0.15)
    inner = mat_solid('Inner.' + key, S['inner'], rough=0.5, sss=0.2)
    nose = mat_solid('Nose.' + key, S['nose'], rough=0.3)
    blushm = mat_solid('Blush', '#F49AB5', rough=0.6, alpha=0.55)
    whisk = mat_solid('Whisker.' + key, S['whisker'], rough=0.4)
    collar = mat_solid('Collar.' + key, S['collar'], rough=0.35, sheen=0.2)
    glass = mat_solid('Glass', '#D9D2FF', rough=0.18, trans=0.35, emit=0.12)
    check = mat_solid('Check', '#FFFFFF', rough=0.2, emit=0.6)
    mouthm = mat_solid('MouthIn', '#5A1E3A', rough=0.5)
    tongue = mat_solid('Tongue', '#F27FA0', rough=0.4)

    R = {}
    root = R['root'] = node(key + '.Root', None, offset)
    body = R['body'] = node(key + '.Body', root, (0, 0, 0.55))
    head = R['head'] = node(key + '.Head', body, (0, 0, 0.36))

    # body, arms, feet
    bm = sphere(key + '.BodyMesh', body, (0, 0.02, 0), (0.40, 0.36, 0.38), F)
    paint(bm, (lambda p: mix(fur, fur2, (-(p.y) - 0.15) / 0.12) if S['muzzle'] else fur), local=False)

    def arm(name, p, q, r):
        p, q = Vector(p), Vector(q)
        d = q - p
        ob = sphere(name, body, (p + q) / 2, (d.length / 2 + r * 0.4, r, r), F)
        ob.rotation_mode = 'QUATERNION'
        ob.rotation_quaternion = Vector((1, 0, 0)).rotation_difference(d)
        paint(ob, lambda c: fur)
    arm(key + '.Arm.L', (-0.30, -0.14, 0.02), (0.13, -0.35, -0.10), 0.10)
    arm(key + '.Arm.R', (0.30, -0.14, -0.01), (-0.13, -0.38, -0.05), 0.10)
    for sx in (-1, 1):
        f = sphere(key + '.Foot', body, (sx * 0.14, -0.08, -0.35), (0.13, 0.16, 0.11), F)
        paint(f, lambda c: fur)

    # collar + glass check tag (shared brand accessory)
    ring = [Vector((0.33 * math.cos(a), 0.30 * math.sin(a), 0.22)) for a in [i / 48 * 2 * math.pi for i in range(49)]]
    tube_mesh(key + '.Collar', body, ring, [1] * len(ring), 0.042, collar, cap=False)
    tagn = node(key + '.Tag', body, (0, -0.37, 0.115), (math.pi / 2, 0, 0))
    me = bpy.data.meshes.new('tag')
    bmm = bmesh.new()
    bmesh.ops.create_cone(bmm, cap_ends=True, segments=40, radius1=0.075, radius2=0.075, depth=0.026)
    bmesh.ops.bevel(bmm, geom=[e for e in bmm.edges if len(e.link_faces) == 2 and abs(e.calc_face_angle()) > 1.0], offset=0.009, segments=3)
    bmm.to_mesh(me)
    bmm.free()
    for p in me.polygons:
        p.use_smooth = True
    me.materials.append(glass)
    link(bpy.data.objects.new(key + '.TagGlass', me), tagn)
    curve(key + '.Check', body, [(-0.032, -0.388, 0.117), (-0.010, -0.388, 0.093), (0.034, -0.388, 0.141)], 0.008, check)
    bpy.data.objects[key + '.Check'].data.splines[0].bezier_points[1].handle_left_type = 'VECTOR'
    bpy.data.objects[key + '.Check'].data.splines[0].bezier_points[1].handle_right_type = 'VECTOR'

    # head
    hm = sphere(key + '.HeadMesh', head, (0, 0, HZ), HEAD, F, seg=64, ring=32)

    def headcol(p):  # p in unit-sphere space
        c = mix(fur, fur2, (-p.z - 0.3) / 0.7)
        if S['muzzle']:
            c = mix(c, fur2, min((-p.y - 0.72) / 0.12, (-p.z - 0.18) / 0.12))
        return c
    paint(hm, headcol, local=True)

    # ears
    (es, ez, et, etilt) = EARS[S['ear']]
    R['ears'] = []
    for sx, side in ((-1, 'L'), (1, 'R')):
        piv = node(f'{key}.EarPivot.{side}', head, (sx * 0.40, 0.02, 0.91), (0, sx * etilt, 0))
        ctrl = node(f'{key}.Ear.{side}', piv)
        e = sphere(f'{key}.EarMesh.{side}', ctrl, (0, 0, ez), es, F, taper=et)

        def earcol(p):
            if p.z < -0.45:
                return fur
            if p.z < 0.5:
                return mix(fur, a1, (p.z + 0.45) / 0.85)
            return mix(a1, a2, (p.z - 0.5) / 0.5)
        paint(e, earcol, local=True)
        sphere(f'{key}.EarInner.{side}', ctrl, (0, -es[1] * 0.72, ez * 0.92), (es[0] * 0.62, es[1] * 0.4, es[2] * 0.72), inner, taper=et)
        R['ears'].append((ctrl, sx))

    # eyes
    R['eyes'] = []
    for sx, side in ((-1, 'L'), (1, 'R')):
        p, n = surf(sx * 0.28, -0.04, -0.045)
        piv = node(f'{key}.Eye.{side}', head, p, quat=face_quat(n), scale=(1.12, 1.12, 1.12))
        sphere(f'{key}.Sclera.{side}', piv, (0, 0, 0), (0.15, 0.07, 0.18), white)
        look = node(f'{key}.Look.{side}', piv)
        sphere(f'{key}.Iris.{side}', look, (0, -0.032, -0.015), (0.115, 0.045, 0.14), iris)
        sphere(f'{key}.Pupil.{side}', look, (0, -0.052, -0.02), (0.06, 0.02, 0.08), pupil)
        sphere(f'{key}.HL1.{side}', look, (0.04, -0.07, 0.05), (0.036, 0.015, 0.036), hl)
        sphere(f'{key}.HL2.{side}', look, (-0.035, -0.066, -0.065), (0.016, 0.01, 0.016), hl)
        lp = node(f'{key}.LidPivot.{side}', piv, scale=(0.158, 0.08, 0.19))
        lid = node(f'{key}.Lid.{side}', lp, rot=(math.radians(-55), 0, 0))
        sphere(f'{key}.LidMesh.{side}', lid, (0, 0, 0), (1, 1, 1), lidm, upper=True)
        arc = [(math.cos(a), math.sin(a), 0) for a in [math.pi - 0.28 + i / 16 * (math.pi + 0.56) for i in range(17)]]
        curve(f'{key}.Lash.{side}', lid, arc, 0.085, dark, radii=[0.4] + [1] * 15 + [0.4])
        bp, bn = surf(sx * 0.27, 0.22, 0.0)
        bpiv = node(f'{key}.BrowPivot.{side}', head, bp, quat=face_quat(bn))
        bctrl = node(f'{key}.Brow.{side}', bpiv)
        curve(f'{key}.BrowMesh.{side}', bctrl, [(-0.10, 0, -0.012), (0, 0, 0.016), (0.10, 0, -0.012)], 0.02, dark, radii=[0.55, 1, 0.55])
        R['eyes'].append(dict(lid=lid, look=look, brow=bctrl, sx=sx))

    # nose, blush, whiskers
    p, n = surf(0, -0.17, 0.0)
    sphere(key + '.Nose', node(key + '.NosePiv', head, p, quat=face_quat(n)), (0, 0, 0), (0.038, 0.022, 0.026), nose)
    R['blush'] = []
    for sx in (-1, 1):
        p, n = surf(sx * 0.44, -0.20, -0.004)
        R['blush'].append(sphere(key + '.Blush', node(key + '.BlushPiv', head, p, quat=face_quat(n)), (0, 0, 0), (0.075, 0.012, 0.045), blushm))
        for zr, dz in ((-0.17, 0.04), (-0.25, -0.03)):
            s, _ = surf(sx * 0.52, zr, -0.01)
            e = s + Vector((sx * 0.36, -0.03, dz))
            m = (s + e) / 2 + Vector((0, -0.02, 0.012))
            curve(key + '.Whisker', head, [tuple(s), tuple(m), tuple(e)], 0.011, whisk, radii=[1, 0.8, 0.35])

    # mouths
    p, n = surf(0, -0.235, 0.004)
    mp = node(key + '.Mouth', head, p, quat=face_quat(n))
    MV = {}
    shapes = {
        'frown': [(-0.035, 0, -0.008), (0, 0, 0.01), (0.035, 0, -0.008)],
        'smirk': [(-0.05, 0, 0.004), (-0.005, 0, -0.012), (0.045, 0, 0.0), (0.06, 0, 0.016)],
        'smile': [(-0.065, 0, 0.012), (-0.033, 0, -0.016), (0, 0, 0.002), (0.033, 0, -0.016), (0.065, 0, 0.012)],
        'pout': [(-0.03, 0, -0.004), (-0.012, 0, 0.012), (0.008, 0, -0.008), (0.03, 0, 0.006)],
        'wobbly': [(-0.065, 0, -0.006), (-0.033, 0, 0.01), (0, 0, -0.006), (0.033, 0, 0.01), (0.065, 0, -0.006)],
        'grin': [(-0.075, 0, 0.018), (-0.038, 0, -0.022), (0, 0, 0.0), (0.038, 0, -0.022), (0.075, 0, 0.018)],
    }
    for k, pts in shapes.items():
        MV[k] = [curve(f'{key}.Mouth.{k}', mp, pts, 0.011, dark)]
    MV['yawn'] = [sphere(key + '.Yawn', mp, (0, 0.004, -0.03), (0.055, 0.02, 0.07), mouthm),
                  sphere(key + '.Tongue', mp, (0, -0.006, -0.065), (0.04, 0.014, 0.028), tongue)]
    R['mouths'] = MV

    # tail
    sx = 1
    R['tailrig'] = None
    if S['tail'] == 'bunny':
        t = sphere(key + '.Tail', body, (0, 0.36, -0.2), (0.15, 0.15, 0.15), F)
        paint(t, lambda c: fur2)
    else:
        if S['tail'] == 'cat':
            ctrl = [(0.12, 0.22, -0.22), (0.42, 0.30, -0.25), (0.62, 0.32, -0.02), (0.66, 0.30, 0.24), (0.78, 0.28, 0.33), (0.84, 0.26, 0.22)]
            prof = lambda u: 1.0 - 0.1 * u
            bev = 0.08
        else:
            ctrl = [(0.10, 0.25, -0.22), (0.45, 0.42, -0.30), (0.78, 0.45, -0.02), (0.84, 0.40, 0.34), (0.68, 0.34, 0.62)]
            prof = lambda u: 0.35 + 1.6 * u * (1 - u) * 1.6 if u < 0.85 else 0.35 + 1.6 * u * (1 - u) * 1.6
            bev = 0.17
        ctrl = [(sx * c[0], c[1], c[2]) for c in ctrl]
        pts = catmull(ctrl, 10)
        N = len(pts)
        radii = [max(0.25, prof(i / (N - 1))) for i in range(N)]
        tail = tube_mesh(key + '.Tail', body, pts, radii, bev, F)

        def tailcol(p):
            d = [(p - q).length for q in pts]
            u = d.index(min(d)) / (N - 1)
            if S['tail'] == 'cat':
                return fur if u < 0.25 else (mix(fur, a1, (u - 0.25) / 0.4) if u < 0.65 else mix(a1, a2, (u - 0.65) / 0.35))
            return mix(fur, fur2, (u - 0.72) / 0.1)
        paint(tail, tailcol)
        # armature along the tail
        arm_d = bpy.data.armatures.new(key + '.TailRig')
        ao = link(bpy.data.objects.new(key + '.TailRig', arm_d), body)
        bpy.context.view_layer.objects.active = ao
        bpy.ops.object.mode_set(mode='EDIT')
        idx = [round(i * (N - 1) / 4) for i in range(5)]
        prev = None
        for i in range(4):
            eb = arm_d.edit_bones.new(f'Tail.{i}')
            eb.head, eb.tail = pts[idx[i]], pts[idx[i + 1]]
            if prev:
                eb.parent = prev
                eb.use_connect = True
            prev = eb
        bpy.ops.object.mode_set(mode='OBJECT')
        for o in bpy.context.selected_objects:
            o.select_set(False)
        tail.select_set(True)
        ao.select_set(True)
        bpy.context.view_layer.objects.active = ao
        bpy.ops.object.parent_set(type='ARMATURE_AUTO')
        tail.matrix_parent_inverse.identity()
        R['tailrig'] = ao
    return R


def set_quat_axis(pb, axis_arm, angle):
    ax = pb.bone.matrix_local.to_3x3().inverted() @ Vector(axis_arm)
    pb.rotation_mode = 'QUATERNION'
    pb.rotation_quaternion = Quaternion(ax.normalized(), angle)


def apply_expr(R, name, lid_override=None):
    E = EXPR[name]
    R['head'].rotation_euler = (E['head'][1], E['head'][0], 0)
    for e in R['eyes']:
        ang = lid_override if lid_override is not None else E['lid']
        e['lid'].rotation_euler.x = math.radians(ang)
        e['look'].scale = (1, 0.25 if ang > 60 else 1, 1)
        e['lid'].parent.parent.scale = (1.12, 1.12 * (0.45 if ang > 60 else 1), 1.12)
        e['look'].location = (E['look'][0], 0, E['look'][1])
        rot, dz = E['brow'][0] if e['sx'] < 0 else E['brow'][1]
        e['brow'].rotation_euler.y = rot if e['sx'] < 0 else -rot
        e['brow'].location.z = dz
    for ctrl, sx in R['ears']:
        ctrl.rotation_euler = (E['ears'][1], sx * E['ears'][0], 0)
    for b in R['blush']:
        b.scale = (0.075 * E['blush'], 0.012, 0.045 * E['blush'])
    for k, obs in R['mouths'].items():
        for o in obs:
            o.hide_render = o.hide_viewport = (k != E['mouth'])


# ---------------------------------------------------------------- scene
def setup(cam_loc=(0, -7.5, 1.2), lens=85, rx=RES, ry=RES):
    r = scene.render
    r.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.samples = SAMPLES
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 8
    r.film_transparent = True
    r.resolution_x, r.resolution_y = rx, ry
    r.image_settings.file_format = 'PNG'
    r.image_settings.color_mode = 'RGBA'
    scene.view_settings.view_transform = 'Standard'
    w = bpy.data.worlds.new('W')
    w.use_nodes = True
    w.node_tree.nodes['Background'].inputs[0].default_value = lin('#D9D3F5')
    w.node_tree.nodes['Background'].inputs[1].default_value = 0.35
    scene.world = w
    cd = bpy.data.cameras.new('Cam')
    cd.lens = lens
    cam = link(bpy.data.objects.new('Cam', cd), None, cam_loc, (math.pi / 2, 0, 0))
    scene.camera = cam
    for name, loc, size, energy, col in (('Key', (-3.5, -4.5, 5), 4, 650, '#FFF8F0'),
                                          ('Fill', (4.5, -3.5, 1.5), 4, 160, '#E6E2FF'),
                                          ('Rim', (2.5, 4.5, 3.5), 2.5, 900, '#C9B8FF'),
                                          ('Rim2', (-3, 3.5, 2.5), 2.5, 500, '#B9C4FF')):
        ld = bpy.data.lights.new(name, 'AREA')
        ld.size = size
        ld.energy = energy
        ld.color = lin(col)[:3]
        lo = link(bpy.data.objects.new(name, ld), None, loc)
        lo.rotation_mode = 'QUATERNION'
        lo.rotation_quaternion = Vector((0, 0, -1)).rotation_difference(Vector((0, 0, 1.1)) - Vector(loc))


def render(path):
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)


def tail_pose(R, f, flick=0.0):
    ao = R['tailrig']
    if not ao:
        return
    for i in range(4):
        pb = ao.pose.bones[f'Tail.{i}']
        a = 0.10 * math.sin(2 * math.pi * f - i * 0.7) + flick * (0.25 + 0.25 * i)
        set_quat_axis(pb, (0, 1, 0), a)


if MODE == 'turnaround':
    setup()
    R = build(KEY)
    apply_expr(R, 'neutral')
    for i in range(8):
        R['root'].rotation_euler.z = math.radians(-45 * i)
        render(f'{OUT}/turn_{i:02d}.png')

elif MODE == 'expr':
    setup()
    R = build(KEY)
    R['root'].rotation_euler.z = -0.32
    for name in EXPR:
        apply_expr(R, name)
        render(f'{OUT}/expr3d_{name}.png')

elif MODE in ('idle', 'export'):
    if MODE == 'idle':
        setup()
    R = build(KEY)
    apply_expr(R, 'neutral')
    if MODE == 'idle':
        R['root'].rotation_euler.z = -0.32
    NF = 72
    scene.frame_start, scene.frame_end = 1, NF
    scene.render.fps = 24
    base_rz = R['root'].rotation_euler.z
    for fr in range(1, NF + 1):
        u = (fr - 1) / NF
        R['root'].location.z = 0.07 * math.sin(2 * math.pi * u)
        R['root'].rotation_euler = (0, 0.035 * math.sin(2 * math.pi * u + 1.0), base_rz)
        R['head'].rotation_euler = (0.03 * math.sin(2 * math.pi * u + 2.0), 0.04 + 0.05 * math.sin(2 * math.pi * u + 0.6), 0)
        # blink around frames 40-46
        b = max(0.0, 1 - abs(fr - 43) / 3.5)
        for e in R['eyes']:
            e['lid'].rotation_euler.x = math.radians(-30 + (90 + 30) * min(1.0, b * 1.3))
            e['lid'].keyframe_insert('rotation_euler', frame=fr)
            e['look'].scale = (1, 0.25 if b > 0.4 else 1, 1)
            e['look'].keyframe_insert('scale', frame=fr)
            piv = e['lid'].parent.parent
            piv.scale = (1.12, 1.12 * (0.55 if b > 0.4 else 1), 1.12)
            piv.keyframe_insert('scale', frame=fr)
        # tail flick around frames 52-64 and ear twitch at 18-23
        flick = math.sin(math.pi * min(1, max(0, (fr - 52) / 12))) * 0.9
        tail_pose(R, u, flick)
        tw = math.sin(math.pi * min(1, max(0, (fr - 18) / 5)))
        R['ears'][1][0].rotation_euler = (-0.25 * tw, 0.3 * tw, 0)
        R['ears'][1][0].keyframe_insert('rotation_euler', frame=fr)
        R['root'].keyframe_insert('location', frame=fr)
        R['root'].keyframe_insert('rotation_euler', frame=fr)
        R['head'].keyframe_insert('rotation_euler', frame=fr)
        if R['tailrig']:
            for pb in R['tailrig'].pose.bones:
                pb.keyframe_insert('rotation_quaternion', frame=fr)
    if MODE == 'idle':
        for fr in range(1, NF + 1):
            scene.frame_set(fr)
            render(f'{OUT}/idle_{fr:03d}.png')
    else:
        # bake curves to meshes for portable export, drop hidden mouth variants
        for k, obs in R['mouths'].items():
            if k != 'frown':
                for o in obs:
                    bpy.data.objects.remove(o)
        bpy.context.view_layer.update()
        dg = bpy.context.evaluated_depsgraph_get()
        for o in [o for o in scene.objects if o.type == 'CURVE']:
            me = bpy.data.meshes.new_from_object(o.evaluated_get(dg))
            m = bpy.data.objects.new(o.name, me)
            COLL.objects.link(m)
            m.parent = o.parent
            m.matrix_parent_inverse = o.matrix_parent_inverse
            m.matrix_basis = o.matrix_basis
            for c in list(o.children):
                c.parent = m
            bpy.data.objects.remove(o)
        bpy.ops.export_scene.gltf(filepath=f'{OUT}/cat.glb', export_format='GLB', export_animations=True)
        bpy.ops.wm.usd_export(filepath=f'{OUT}/cat.usdz', export_animation=True)
        bpy.ops.wm.save_as_mainfile(filepath=f'{OUT}/cat.blend')

elif MODE == 'lineup':
    setup(cam_loc=(0, -9.5, 1.2), lens=40, rx=RES * 2, ry=int(RES * 0.85))
    for key, x, ex in (('fox', -2.3, 'smug'), ('cat', 0, 'neutral'), ('bunny', 2.3, 'worried')):
        R = build(key, (x, 0, 0))
        apply_expr(R, ex)
        R['root'].rotation_euler.z = -0.25
    render(f'{OUT}/lineup.png')
