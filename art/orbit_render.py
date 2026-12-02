"""ORBIT hero renders (Blender 4.5, EEVEE): the cinematic loops behind ORBIT 2.0's screens.

    blender -b -P art/orbit_render.py -- --hero orb --mode still --out art/out/orb.png --res 50 --samples 16
    blender -b -P art/orbit_render.py -- --hero orb --mode anim  --out art/out/orb/ --res 100 --samples 48

Each hero is a seamless loop (every motion is a whole turn over the loop). Look: void black, a glossy mirror
floor, a stacked glass pedestal with emissive rings, star dust, violet / electric-blue / ice light, bloom and a
touch of chromatic dispersion (compositor), AgX tone mapping. Portrait 1170x2532 (iPhone 16e native).
"""
import math
import random
import sys

import bmesh
import bpy
from mathutils import Vector

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    if name in ARGV:
        return ARGV[ARGV.index(name) + 1]
    return default


HERO = arg("--hero", "orb")
MODE = arg("--mode", "still")
OUT = arg("--out", "C:/Users/vibez/biz/orbit/art/out/orb.png")
PCT = int(arg("--res", "50"))
SAMPLES = int(arg("--samples", "24"))
FRAMES = int(arg("--frames", "360"))          # 6 s at 60 fps
STILL_FRAME = int(arg("--frame", "40"))
KOFF = int(arg("--koff", "0"))                 # shifts every loop key (the intro ends where the loop begins)

VIOLET = (0.50, 0.30, 1.00)
BLUE = (0.22, 0.45, 1.00)
ICE = (0.78, 0.88, 1.00)
MAGENTA = (0.85, 0.30, 1.00)


def rgb_arg(name, default):
    """--accent / --second as r,g,b in linear light: Shape-shifter (ORBIT 3.0 #16) re-colours Home with these."""
    v = arg(name)
    if not v:
        return default
    return tuple(max(0.0, min(1.0, float(x))) for x in v.split(",")[:3])


ICE = rgb_arg("--accent", ICE)                        # the ring, rims, beam glow and low flare
HALO = tuple(0.7 * c for c in ICE) if arg("--accent") else (0.55, 0.65, 1.0)
CHROME = rgb_arg("--second", (0.93, 0.95, 1.0))       # the metal of Home's rings and ribbons
FLOOR_Z = -1.44

random.seed(7)


# ---------------------------------------------------------------- scene

def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.preferences.edit.keyframe_new_interpolation_type = "LINEAR"
    sc = bpy.context.scene
    for eng in ("BLENDER_EEVEE_NEXT", "BLENDER_EEVEE"):
        try:
            sc.render.engine = eng
            break
        except TypeError:
            continue
    sc.render.resolution_x = 1170
    sc.render.resolution_y = 2532
    sc.render.resolution_percentage = PCT
    sc.render.fps = 60
    sc.frame_start = 1
    sc.frame_end = FRAMES
    ee = sc.eevee
    ee.taa_render_samples = SAMPLES
    for attr, val in (("use_raytracing", True), ("volumetric_tile_size", "4"), ("volumetric_samples", 48),
                      ("use_volumetric_shadows", False), ("use_shadows", True), ("use_gtao", True),
                      ("volumetric_end", 40.0), ("fast_gi_method", "GLOBAL_ILLUMINATION")):
        try:
            setattr(ee, attr, val)
        except (AttributeError, TypeError):
            pass
    try:
        ee.ray_tracing_options.resolution_scale = "1"
        ee.ray_tracing_options.screen_trace_quality = 0.75
    except (AttributeError, TypeError):
        pass
    vs = sc.view_settings
    try:
        vs.view_transform = "Standard"
        vs.look = "None"
    except TypeError:
        pass
    vs.exposure = -0.45
    world = bpy.data.worlds.new("void")
    sc.world = world
    try:
        world.use_nodes = True
    except (AttributeError, TypeError):
        pass
    bg = world.node_tree.nodes["Background"]
    bg.inputs[0].default_value = (0.0, 0.0, 0.0, 1)
    bg.inputs[1].default_value = 1.0
    return sc


def use_nodes(m):
    try:
        m.use_nodes = True
    except (AttributeError, TypeError):
        pass


def node_mat(name):
    m = bpy.data.materials.new(name)
    use_nodes(m)
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    return m, nt, out


def emission(name, color, strength):
    m, nt, out = node_mat(name)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    em.inputs["Strength"].default_value = strength
    nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def glossy_black(name, rough=0.12, metal=0.6):
    m = bpy.data.materials.new(name)
    use_nodes(m)
    p = m.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (0.012, 0.012, 0.022, 1)
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal
    for key, val in (("Coat Weight", 1.0), ("Coat Roughness", 0.03)):
        if key in p.inputs:
            p.inputs[key].default_value = val
    return m


def glass(name, tint=(0.92, 0.94, 1.0), rough=0.015, ior=1.45):
    m = bpy.data.materials.new(name)
    use_nodes(m)
    p = m.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*tint, 1)
    p.inputs["Roughness"].default_value = rough
    p.inputs["IOR"].default_value = ior
    for key in ("Transmission Weight", "Transmission"):
        if key in p.inputs:
            p.inputs[key].default_value = 1.0
    for attr, val in (("use_raytrace_refraction", True), ("surface_render_method", "DITHERED"),
                      ("use_screen_refraction", True), ("blend_method", "BLEND"), ("use_backface_culling", False),
                      ("thickness_mode", "SPHERE")):
        try:
            setattr(m, attr, val)
        except (AttributeError, TypeError):
            pass
    return m


def nebula_volume(name, strength=6.0):
    """Emission-only volume: swirling noise mapped through a void-indigo-violet-magenta-ice ramp, fading at the
    edge. Its Mapping node's Z rotation is keyed for a seamless swirl."""
    m, nt, out = node_mat(name)
    coord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.name = "swirl"
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = 2.2
    noise.inputs["Detail"].default_value = 9.0
    noise.inputs["Roughness"].default_value = 0.62
    noise.inputs["Distortion"].default_value = 1.4
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    cr = ramp.color_ramp
    cr.elements[0].position = 0.46
    cr.elements[0].color = (0, 0, 0, 1)
    cr.elements[1].position = 0.92
    cr.elements[1].color = (*ICE, 1)
    for pos, col in ((0.5, (0.06, 0.03, 0.30)), (0.62, VIOLET), (0.76, MAGENTA), (0.84, BLUE)):
        e = cr.elements.new(pos)
        e.color = (*col, 1)
    grad = nt.nodes.new("ShaderNodeTexGradient")
    grad.gradient_type = "SPHERICAL"
    fall = nt.nodes.new("ShaderNodeMath")
    fall.operation = "POWER"
    fall.inputs[1].default_value = 1.6
    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    mul.inputs[1].default_value = strength
    vol = nt.nodes.new("ShaderNodeVolumePrincipled")
    vol.inputs["Density"].default_value = 0.6
    vol.inputs["Color"].default_value = (0.02, 0.01, 0.05, 1)
    nt.links.new(coord.outputs["Object"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], noise.inputs["Vector"])
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], vol.inputs["Emission Color"])
    nt.links.new(coord.outputs["Object"], grad.inputs["Vector"])
    nt.links.new(grad.outputs["Fac"], fall.inputs[0])
    nt.links.new(fall.outputs[0], mul.inputs[0])
    nt.links.new(mul.outputs[0], vol.inputs["Emission Strength"])
    nt.links.new(vol.outputs[0], out.inputs["Volume"])
    return m


def blended(m):
    for attr, val in (("surface_render_method", "BLENDED"), ("blend_method", "BLEND"), ("use_backface_culling", False),
                      ("show_transparent_back", True), ("use_transparency_overlap", True)):
        try:
            setattr(m, attr, val)
        except (AttributeError, TypeError):
            pass


def crystal_ball(name, rim_color=ICE, rim=2.4, alpha=0.05):
    """Glass you can see into: a faint reflective surface plus a bright fresnel rim (no refraction artifacts)."""
    m, nt, out = node_mat(name)
    pb = nt.nodes.new("ShaderNodeBsdfPrincipled")
    pb.inputs["Base Color"].default_value = (0.01, 0.01, 0.03, 1)
    pb.inputs["Roughness"].default_value = 0.02
    pb.inputs["Alpha"].default_value = alpha
    for key, val in (("Specular IOR Level", 1.0), ("Coat Weight", 1.0), ("Coat Roughness", 0.02)):
        if key in pb.inputs:
            pb.inputs[key].default_value = val
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.3
    pw = nt.nodes.new("ShaderNodeMath")
    pw.operation = "POWER"
    pw.inputs[1].default_value = 3.2
    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    mul.inputs[1].default_value = rim
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*rim_color, 1)
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(lw.outputs["Facing"], pw.inputs[0])
    nt.links.new(pw.outputs[0], mul.inputs[0])
    nt.links.new(mul.outputs[0], em.inputs["Strength"])
    nt.links.new(pb.outputs[0], add.inputs[0])
    nt.links.new(em.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    blended(m)
    return m


def nebula_shell(name, scale, strength, ramp_lo=0.5, detail=9.0):
    """One layer of nebula: noise through the palette ramp, added as light over transparency (stack 3 of these
    at different radii and spin rates and the parallax reads as a volume). Mapping 'swirl' rotation gets keyed."""
    m, nt, out = node_mat(name)
    coord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.name = "swirl"
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = scale
    noise.inputs["Detail"].default_value = detail
    noise.inputs["Roughness"].default_value = 0.6
    noise.inputs["Distortion"].default_value = 1.6
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    cr = ramp.color_ramp
    cr.elements[0].position = ramp_lo
    cr.elements[0].color = (0, 0, 0, 1)
    cr.elements[1].position = 0.95
    cr.elements[1].color = (*ICE, 1)
    for pos, col in ((ramp_lo + 0.07, (0.02, 0.0, 0.14)), (ramp_lo + 0.16, (0.40, 0.10, 1.0)),
                     (ramp_lo + 0.25, (0.95, 0.18, 0.85)), (ramp_lo + 0.33, (0.10, 0.32, 1.0))):
        e = cr.elements.new(min(pos, 0.94))
        e.color = (*col, 1)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Strength"].default_value = strength
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(coord.outputs["Object"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], noise.inputs["Vector"])
    nt.links.new(noise.outputs["Fac"], ramp.inputs["Fac"])
    nt.links.new(ramp.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    blended(m)
    return m


def key_swirl(mat, turns):
    sock = mat.node_tree.nodes["swirl"].inputs["Rotation"]
    sock.default_value = (0, 0, 0)
    sock.keyframe_insert("default_value", frame=1 + KOFF)
    sock.default_value = (0.0, 0.0, 2 * math.pi * turns)
    sock.keyframe_insert("default_value", frame=FRAMES + 1 + KOFF)


def link(obj):
    bpy.context.scene.collection.objects.link(obj)
    return obj


def sphere(name, r, mat, seg=96, loc=(0, 0, 0)):
    bpy.ops.mesh.primitive_uv_sphere_add(radius=r, segments=seg, ring_count=seg // 2, location=loc)
    o = bpy.context.active_object
    o.name = name
    bpy.ops.object.shade_smooth()
    o.data.materials.append(mat)
    return o


def torus(name, R, r, mat, loc=(0, 0, 0)):
    bpy.ops.mesh.primitive_torus_add(major_radius=R, minor_radius=r, major_segments=256, minor_segments=12,
                                     location=loc)
    o = bpy.context.active_object
    o.name = name
    bpy.ops.object.shade_smooth()
    o.data.materials.append(mat)
    return o


def cylinder(name, r, h, z, mat, verts=128):
    bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=h, vertices=verts, location=(0, 0, z))
    o = bpy.context.active_object
    o.name = name
    bpy.ops.object.shade_smooth()
    o.data.materials.append(mat)
    return o


def spin_forever(obj, axis="Z", turns=1.0):
    """Linear whole turns over the loop: seamless."""
    idx = "XYZ".index(axis)
    obj.rotation_euler[idx] = 0
    obj.keyframe_insert("rotation_euler", index=idx, frame=1 + KOFF)
    obj.rotation_euler[idx] = 2 * math.pi * turns
    obj.keyframe_insert("rotation_euler", index=idx, frame=FRAMES + 1 + KOFF)
    make_linear(obj)


def make_linear(obj):
    return      # keys are created linear (preferences), see reset()


def pulse(socket_owner, input_name, lo, hi, cycles=2):
    """Smooth periodic pulse on a node input (keys at whole cycles: seamless)."""
    sock = socket_owner.inputs[input_name]
    steps = cycles * 4
    for i in range(steps + 1):
        f = 1 + i * FRAMES / steps
        t = i / steps
        sock.default_value = lo + (hi - lo) * (0.5 - 0.5 * math.cos(2 * math.pi * cycles * t))
        sock.keyframe_insert("default_value", frame=f + KOFF)


# ---------------------------------------------------------------- the world (shared by every hero)

def soft_beam(z0, color, width=0.7, height=7.0, strength=1.6):
    m, nt, out = node_mat("soft_beam")
    coord = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    ax = nt.nodes.new("ShaderNodeMath")
    ax.operation = "ABSOLUTE"
    sc1 = nt.nodes.new("ShaderNodeMath")
    sc1.operation = "MULTIPLY"
    sc1.inputs[1].default_value = 2.0 / width
    inv = nt.nodes.new("ShaderNodeMath")
    inv.operation = "SUBTRACT"
    inv.inputs[0].default_value = 1.0
    cl = nt.nodes.new("ShaderNodeClamp")
    pw = nt.nodes.new("ShaderNodeMath")
    pw.operation = "POWER"
    pw.inputs[1].default_value = 3.0
    # vertical fade: strong at the pedestal, gone at the top
    vz = nt.nodes.new("ShaderNodeMath")
    vz.operation = "MULTIPLY_ADD"
    vz.inputs[1].default_value = -1.0 / height
    vz.inputs[2].default_value = 0.5
    vcl = nt.nodes.new("ShaderNodeClamp")
    both = nt.nodes.new("ShaderNodeMath")
    both.operation = "MULTIPLY"
    st = nt.nodes.new("ShaderNodeMath")
    st.operation = "MULTIPLY"
    st.inputs[1].default_value = strength
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(coord.outputs["Object"], sep.inputs[0])
    nt.links.new(sep.outputs["X"], ax.inputs[0])
    nt.links.new(ax.outputs[0], sc1.inputs[0])
    nt.links.new(sc1.outputs[0], inv.inputs[1])
    nt.links.new(inv.outputs[0], cl.inputs["Value"])
    nt.links.new(cl.outputs[0], pw.inputs[0])
    nt.links.new(sep.outputs["Y"], vz.inputs[0])
    nt.links.new(vz.outputs[0], vcl.inputs["Value"])
    nt.links.new(pw.outputs[0], both.inputs[0])
    nt.links.new(vcl.outputs[0], both.inputs[1])
    nt.links.new(both.outputs[0], st.inputs[0])
    nt.links.new(st.outputs[0], em.inputs["Strength"])
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    blended(m)
    bpy.ops.mesh.primitive_plane_add(size=1, location=(0, 0, z0 + height / 2))
    o = bpy.context.active_object
    o.name = "soft_beam"
    o.scale = (width, height, 1)
    o.rotation_euler = (math.radians(90), 0, 0)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    o.data.materials.append(m)
    o.visible_shadow = False
    return o


def stage(beam=True, beam_color=ICE, ring_color=VIOLET):
    floor_mat = glossy_black("floor", rough=0.05, metal=0.0)
    bpy.ops.mesh.primitive_plane_add(size=60, location=(0, 0, FLOOR_Z))
    bpy.context.active_object.data.materials.append(floor_mat)

    ped = glossy_black("pedestal", rough=0.1, metal=0.75)
    cylinder("ped_base", 1.55, 0.14, FLOOR_Z + 0.07, ped)
    cylinder("ped_mid", 1.28, 0.08, FLOOR_Z + 0.18, ped)
    cylinder("ped_top", 1.05, 0.05, FLOOR_Z + 0.245, ped)

    edge_a = emission("ped_edge_a", ring_color, 28)
    edge_b = emission("ped_edge_b", BLUE, 22)
    edge_c = emission("ped_edge_c", ICE, 18)
    torus("edge_base", 1.555, 0.006, edge_b, loc=(0, 0, FLOOR_Z + 0.14))
    torus("edge_mid", 1.285, 0.006, edge_a, loc=(0, 0, FLOOR_Z + 0.22))
    torus("edge_top", 1.055, 0.005, edge_c, loc=(0, 0, FLOOR_Z + 0.27))
    top_z = FLOOR_Z + 0.272
    for i, (R, s) in enumerate(((0.28, 30), (0.46, 16), (0.66, 10), (0.86, 7))):
        torus(f"inner_{i}", R, 0.0032, emission(f"inner_m{i}", ICE if i % 2 == 0 else ring_color, s),
              loc=(0, 0, top_z))
    # light pool on the pedestal top
    pool_m, nt, out = node_mat("pool")
    grad = nt.nodes.new("ShaderNodeTexGradient")
    grad.gradient_type = "SPHERICAL"
    coord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.inputs["Scale"].default_value = (1.1, 1.1, 1.1)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*ring_color, 1)
    p2 = nt.nodes.new("ShaderNodeMath")
    p2.operation = "POWER"
    p2.inputs[1].default_value = 3.0
    m2 = nt.nodes.new("ShaderNodeMath")
    m2.operation = "MULTIPLY"
    m2.inputs[1].default_value = 3.2
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(coord.outputs["Object"], mapping.inputs["Vector"])
    nt.links.new(mapping.outputs["Vector"], grad.inputs["Vector"])
    nt.links.new(grad.outputs["Fac"], p2.inputs[0])
    nt.links.new(p2.outputs[0], m2.inputs[0])
    nt.links.new(m2.outputs[0], em.inputs["Strength"])
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    try:
        pool_m.surface_render_method = "BLENDED"
    except (AttributeError, TypeError):
        pass
    bpy.ops.mesh.primitive_circle_add(vertices=128, radius=1.0, fill_type="NGON", location=(0, 0, top_z + 0.002))
    bpy.context.active_object.data.materials.append(pool_m)

    if beam:
        cylinder("beam_core", 0.0035, 7.0, top_z + 3.5, emission("beam_core_m", beam_color, 22), verts=16)
        soft_beam(top_z, beam_color)

    # rim lights: violet from the left, blue from the right, a cool key from above
    for name, loc, col, power in (("rimL", (-4.5, 1.5, 2.0), VIOLET, 140), ("rimR", (4.5, 1.0, 1.4), BLUE, 110),
                                  ("top", (0, -1.5, 6.0), ICE, 35)):
        ld = bpy.data.lights.new(name, "AREA")
        ld.color = col
        ld.energy = power
        ld.size = 3.0
        lo = bpy.data.objects.new(name, ld)
        lo.location = loc
        lo.rotation_euler = (Vector((0, 0, 0)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        link(lo)

    stars(900, 18, 40)


def dots(name, points, mat, spin=0.0):
    """Many tiny round lights in one mesh (icospheres)."""
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    from mathutils import Matrix
    for c, r in points:
        bmesh.ops.create_icosphere(bm, subdivisions=1, radius=r, matrix=Matrix.Translation(c))
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = True
    o = bpy.data.objects.new(name, me)
    o.data.materials.append(mat)
    link(o)
    if spin:
        spin_forever(o, "Z", spin)
    return o


def stars(n, rmin, rmax):
    pts = []
    for _ in range(n):
        theta = random.uniform(0, 2 * math.pi)
        phi = random.uniform(-0.15, 1.0) * math.pi / 2
        r = random.uniform(rmin, rmax)
        c = Vector((r * math.cos(phi) * math.cos(theta), abs(r * math.cos(phi) * math.sin(theta)) + 4,
                    r * math.sin(phi)))
        pts.append((c, random.choice((0.010, 0.014, 0.018, 0.026, 0.04))))
    return dots("stars", pts, emission("star_m", ICE, 14))


def sparkles(n, radius, z0=0.0, strength=40):
    pts = []
    for _ in range(n):
        d = Vector((random.gauss(0, 1), random.gauss(0, 1), random.gauss(0, 0.7))).normalized()
        c = d * random.uniform(radius * 0.55, radius) + Vector((0, 0, z0))
        pts.append((c, random.choice((0.004, 0.006, 0.009))))
    return dots("sparkles", pts, emission("spark_m", ICE, strength), spin=0.25)


def camera(loc, target, lens=38):
    cd = bpy.data.cameras.new("cam")
    cd.lens = lens
    cd.sensor_fit = "VERTICAL"
    cd.sensor_height = 24
    cd.clip_end = 200
    co = bpy.data.objects.new("cam", cd)
    co.location = loc
    co.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    link(co)
    bpy.context.scene.camera = co
    return co


def compositor(bloom_size=8, dispersion=0.012):
    sc = bpy.context.scene
    if hasattr(sc, "compositing_node_group"):
        nt = bpy.data.node_groups.new("ORBIT comp", "CompositorNodeTree")
        try:
            nt.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
        except Exception:
            pass
        sc.compositing_node_group = nt
        out = nt.nodes.new("NodeGroupOutput")
        out_sock = out.inputs[0]
    else:
        sc.use_nodes = True
        nt = sc.node_tree
        nt.nodes.clear()
        out = nt.nodes.new("CompositorNodeComposite")
        out_sock = out.inputs["Image"]
    rl = nt.nodes.new("CompositorNodeRLayers")
    glare = nt.nodes.new("CompositorNodeGlare")
    for attr, val in (("glare_type", "BLOOM"), ("quality", "HIGH"), ("size", bloom_size), ("threshold", 1.0),
                      ("mix", 0.0)):
        try:
            setattr(glare, attr, val)
        except (AttributeError, TypeError):
            pass
    for key, val in (("Type", "Bloom"), ("Quality", "High"), ("Threshold", 1.8), ("Strength", 0.45), ("Size", 0.42)):
        if key in glare.inputs:
            try:
                glare.inputs[key].default_value = val
            except (TypeError, AttributeError, ValueError):
                pass
    lens = nt.nodes.new("CompositorNodeLensdist")
    try:
        lens.use_fit = True
    except AttributeError:
        pass
    for key, val in (("Dispersion", dispersion), ("Fit", True)):
        if key in lens.inputs:
            try:
                lens.inputs[key].default_value = val
            except (TypeError, AttributeError):
                pass
    nt.links.new(rl.outputs["Image"], glare.inputs["Image"])
    nt.links.new(glare.outputs["Image"], lens.inputs["Image"])
    nt.links.new(lens.outputs["Image"], out_sock)


# ---------------------------------------------------------------- heroes

def hero_orb():
    stage(beam=True)
    center_z = 0.25
    shell = sphere("orb_glass", 0.78, crystal_ball("orb_glass_m", rim_color=(0.62, 0.66, 1.0), rim=2.6),
                   loc=(0, 0, center_z))
    shell.visible_shadow = False
    for i, (r, scale, strength, lo, turns) in enumerate(((0.74, 1.6, 2.6, 0.55, 1), (0.60, 2.6, 3.2, 0.53, -1),
                                                          (0.44, 3.8, 4.0, 0.5, 2))):
        nm = nebula_shell(f"nebula_{i}", scale, strength, ramp_lo=lo)
        key_swirl(nm, turns)
        o = sphere(f"orb_nebula_{i}", r, nm, seg=64, loc=(0, 0, center_z))
        o.rotation_euler = (0.4 * i, 0.3 * i, 0)
        o.visible_shadow = False
    core_m = emission("core_m", (1.0, 0.96, 1.0), 60)
    sphere("orb_core", 0.05, core_m, seg=24, loc=(0, 0, center_z))
    pulse(core_m.node_tree.nodes["Emission"], "Strength", 40, 90, cycles=2)
    ld = bpy.data.lights.new("orb_light", "POINT")
    ld.color = VIOLET
    ld.energy = 40
    ld.shadow_soft_size = 0.2
    lo = bpy.data.objects.new("orb_light", ld)
    lo.location = (0, 0, center_z)
    link(lo)
    for i, (R, tilt, lean, col, s, turns) in enumerate(((1.12, 14, -22, ICE, 14, 1),
                                                        (1.32, 24, 18, VIOLET, 16, -1),
                                                        (1.52, 8, 4, BLUE, 12, 1))):
        holder = bpy.data.objects.new(f"ring_holder_{i}", None)
        holder.location = (0, 0, center_z)
        holder.rotation_euler = (math.radians(tilt), math.radians(lean), 0)
        link(holder)
        ring = torus(f"ring_{i}", R, 0.0045, emission(f"ring_m{i}", col, s))
        ring.location = (0, 0, 0)
        ring.parent = holder
        spin_forever(ring, "Z", turns)
        moon = sphere(f"moon_{i}", 0.03 + 0.008 * i, emission(f"moon_m{i}", col, 60), seg=24, loc=(R, 0, 0))
        moon.parent = ring
    sparkles(70, 2.2, z0=center_z, strength=45)
    camera((0, -7.4, 0.95), (0, 0, -0.05), lens=40)
    compositor()



# ================================================================ ORBIT 2.0 "obsidian chrome"
# Reference: docs/reference/home-mockup.png. Black void, chrome light, a white beam with a flare, ice accents.

CAM_Y = -10.0
LENS = 35.0
WHITE = (1.0, 1.0, 1.0)
NOTES = []


def at(u, v, d):
    """World point that lands on screen (u, v) (0..1 from the top-left) at distance d in front of the camera."""
    h = d * 24.0 / LENS
    w = h * 1170.0 / 2532.0
    return Vector(((u - 0.5) * w, CAM_Y + d, (0.5 - v) * h))


def width_at(d):
    return d * 24.0 / LENS * 1170.0 / 2532.0


def key_cos(sock, lo, hi, cycles=1, index=None, phase=0.0):
    """Seamless cosine oscillation keyed on a node socket (scalar, or one component when index is given)."""
    steps = 24 * cycles
    for i in range(steps + 1):
        f = 1 + i * FRAMES / steps
        t = i / steps
        val = lo + (hi - lo) * (0.5 - 0.5 * math.cos(2 * math.pi * (cycles * t + phase)))
        if index is None:
            sock.default_value = val
            sock.keyframe_insert("default_value", frame=f + KOFF)
        else:
            sock.default_value[index] = val
            sock.keyframe_insert("default_value", index=index, frame=f + KOFF)


def math_node(nt, op, a=None, b=None):
    n = nt.nodes.new("ShaderNodeMath")
    n.operation = op
    if a is not None and not hasattr(a, "is_output"):
        n.inputs[0].default_value = a
    elif a is not None:
        nt.links.new(a, n.inputs[0])
    if b is not None and not hasattr(b, "is_output"):
        n.inputs[1].default_value = b
    elif b is not None:
        nt.links.new(b, n.inputs[1])
    return n


def ramp_node(nt, stops, interp="LINEAR"):
    """ColorRamp from [(position, value)] grey stops."""
    r = nt.nodes.new("ShaderNodeValToRGB")
    cr = r.color_ramp
    cr.interpolation = interp
    cr.elements[0].position = stops[0][0]
    cr.elements[0].color = (stops[0][1],) * 3 + (1,)
    cr.elements[1].position = stops[-1][0]
    cr.elements[1].color = (stops[-1][1],) * 3 + (1,)
    for pos, val in stops[1:-1]:
        e = cr.elements.new(pos)
        e.color = (val,) * 3 + (1,)
    return r


def studio_world(sway=0.10):
    """Black to the camera. To reflections: a studio of crisp strip lights and an overhead softbox, swaying slowly
    (chrome and black glass only look like chrome and glass when there is something bright to reflect)."""
    world = bpy.context.scene.world
    nt = world.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputWorld")
    coord = nt.nodes.new("ShaderNodeTexCoord")
    mapping = nt.nodes.new("ShaderNodeMapping")
    mapping.name = "env_sway"
    nt.links.new(coord.outputs["Generated"], mapping.inputs["Vector"])
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(mapping.outputs["Vector"], sep.inputs[0])
    # elevation bands: a thin horizon strip, a high strip, an overhead softbox
    elev = nt.nodes.new("ShaderNodeMapRange")
    elev.inputs["From Min"].default_value = -1.0
    elev.inputs["From Max"].default_value = 1.0
    nt.links.new(sep.outputs["Z"], elev.inputs["Value"])
    bands = ramp_node(nt, [(0.0, 0.0), (0.505, 0.0), (0.53, 1.0), (0.545, 1.0), (0.57, 0.0), (0.70, 0.0),
                           (0.715, 0.4), (0.73, 0.0), (0.86, 0.0), (0.93, 0.35), (1.0, 0.35)])
    nt.links.new(elev.outputs[0], bands.inputs["Fac"])
    # vertical strip lights at a few azimuths
    flat = nt.nodes.new("ShaderNodeCombineXYZ")
    nt.links.new(sep.outputs["X"], flat.inputs["X"])
    nt.links.new(sep.outputs["Y"], flat.inputs["Y"])
    norm = nt.nodes.new("ShaderNodeVectorMath")
    norm.operation = "NORMALIZE"
    nt.links.new(flat.outputs[0], norm.inputs[0])
    total = math_node(nt, "MULTIPLY", bands.outputs["Color"], 1.3)
    for ax, ay, width, gain in ((-0.80, -0.60, 0.06, 2.6), (0.92, -0.38, 0.05, 2.2), (-0.35, 0.94, 0.04, 3.0),
                                (0.55, 0.83, 0.035, 2.4)):
        dot = nt.nodes.new("ShaderNodeVectorMath")
        dot.operation = "DOT_PRODUCT"
        nt.links.new(norm.outputs["Vector"], dot.inputs[0])
        dot.inputs[1].default_value = (ax, ay, 0.0)
        mr = nt.nodes.new("ShaderNodeMapRange")
        mr.clamp = True
        mr.inputs["From Min"].default_value = math.cos(width)
        mr.inputs["From Max"].default_value = 1.0
        nt.links.new(dot.outputs["Value"], mr.inputs["Value"])
        # keep strips between -20 and +60 degrees of elevation
        win = nt.nodes.new("ShaderNodeMapRange")
        win.clamp = True
        win.inputs["From Min"].default_value = -0.45
        win.inputs["From Max"].default_value = -0.2
        nt.links.new(sep.outputs["Z"], win.inputs["Value"])
        strip = math_node(nt, "MULTIPLY", mr.outputs[0], win.outputs[0])
        strip = math_node(nt, "MULTIPLY", strip.outputs[0], gain)
        total = math_node(nt, "ADD", total.outputs[0], strip.outputs[0])
    # broad soft boxes behind the camera, left and right: smooth satin gradients on chrome
    for ax, ay, az, width, gain in ((-0.72, -0.62, 0.3, 0.75, 1.1), (0.78, -0.55, 0.2, 0.7, 0.9),
                                    (0.0, 0.85, 0.5, 0.5, 0.8)):
        dvec = Vector((ax, ay, az)).normalized()
        dot3 = nt.nodes.new("ShaderNodeVectorMath")
        dot3.operation = "DOT_PRODUCT"
        nt.links.new(mapping.outputs["Vector"], dot3.inputs[0])
        dot3.inputs[1].default_value = dvec
        soft = nt.nodes.new("ShaderNodeMapRange")
        soft.clamp = True
        soft.inputs["From Min"].default_value = math.cos(width)
        soft.inputs["From Max"].default_value = 1.0
        nt.links.new(dot3.outputs["Value"], soft.inputs["Value"])
        sq = math_node(nt, "POWER", soft.outputs[0], 1.6)
        sq = math_node(nt, "MULTIPLY", sq.outputs[0], gain)
        total = math_node(nt, "ADD", total.outputs[0], sq.outputs[0])
    env = nt.nodes.new("ShaderNodeBackground")
    env.inputs["Color"].default_value = (0.90, 0.94, 1.0, 1)
    nt.links.new(total.outputs[0], env.inputs["Strength"])
    black = nt.nodes.new("ShaderNodeBackground")
    black.inputs["Color"].default_value = (0, 0, 0, 1)
    lp = nt.nodes.new("ShaderNodeLightPath")
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(lp.outputs["Is Camera Ray"], mix.inputs[0])
    nt.links.new(env.outputs[0], mix.inputs[1])
    nt.links.new(black.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    if sway:
        key_cos(mapping.inputs["Rotation"], -sway, sway, cycles=1, index=2)
    return world


def principled(name, base, metallic=0.0, rough=0.1, coat=0.0, alpha=1.0):
    m = bpy.data.materials.new(name)
    use_nodes(m)
    pb = m.node_tree.nodes["Principled BSDF"]
    pb.inputs["Base Color"].default_value = (*base, 1)
    pb.inputs["Metallic"].default_value = metallic
    pb.inputs["Roughness"].default_value = rough
    if coat and "Coat Weight" in pb.inputs:
        pb.inputs["Coat Weight"].default_value = coat
        pb.inputs["Coat Roughness"].default_value = 0.015
    if alpha < 1.0:
        pb.inputs["Alpha"].default_value = alpha
        blended(m)
    return m, pb


def add_rim(m, color, strength, blend=0.3, power=3.0):
    """Adds a fresnel-driven emission over the material's current surface shader (light catching the edges)."""
    nt = m.node_tree
    out = next(n for n in nt.nodes if n.bl_idname == "ShaderNodeOutputMaterial")
    src = out.inputs["Surface"].links[0].from_socket
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = blend
    pw = math_node(nt, "POWER", lw.outputs["Facing"], power)
    mul = math_node(nt, "MULTIPLY", pw.outputs[0], strength)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    nt.links.new(mul.outputs[0], em.inputs["Strength"])
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(src, add.inputs[0])
    nt.links.new(em.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    return em


def chrome_mat(name, rough=0.05, rim=1.0, tint=(0.93, 0.95, 1.0)):
    m, pb = principled(name, tint, metallic=1.0, rough=rough)
    if rim:
        add_rim(m, WHITE, rim, blend=0.22, power=3.0)
    return m


def flat_ring(name, R, half_width, mat, flat=0.05, parent=None, segs=384):
    bpy.ops.mesh.primitive_torus_add(major_radius=R, minor_radius=half_width, major_segments=segs, minor_segments=16)
    o = bpy.context.active_object
    o.name = name
    o.scale = (1, 1, flat)
    bpy.ops.object.shade_smooth()
    o.data.materials.append(mat)
    if parent is not None:
        o.parent = parent
    return o


def holder(name, loc, rot_deg):
    h = bpy.data.objects.new(name, None)
    h.location = loc
    h.rotation_euler = tuple(math.radians(a) for a in rot_deg)
    link(h)
    return h


def line_emission(name, color, strength, stops, flow=0.0, flow_depth=0.5, additive=True):
    """Emission whose strength follows `stops` along the object's generated Z (0 = bottom, 1 = top)."""
    m, nt, out = node_mat(name)
    coord = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(coord.outputs["Generated"], sep.inputs[0])
    r = ramp_node(nt, stops, interp="EASE")
    nt.links.new(sep.outputs["Z"], r.inputs["Fac"])
    mul = math_node(nt, "MULTIPLY", r.outputs["Color"], strength)
    mul.name = "gain"
    src = mul
    if flow:
        wave = nt.nodes.new("ShaderNodeTexWave")
        wave.wave_type = "BANDS"
        wave.bands_direction = "Z"
        wave.inputs["Scale"].default_value = flow
        wave.inputs["Distortion"].default_value = 0.0
        nt.links.new(coord.outputs["Generated"], wave.inputs["Vector"])
        ph = wave.inputs["Phase Offset"]
        ph.default_value = 0.0
        ph.keyframe_insert("default_value", frame=1 + KOFF)
        ph.default_value = 2 * math.pi
        ph.keyframe_insert("default_value", frame=FRAMES + 1 + KOFF)
        lift = math_node(nt, "MULTIPLY_ADD", wave.outputs["Fac"], flow_depth)
        lift.inputs[2].default_value = 1.0 - flow_depth
        src = math_node(nt, "MULTIPLY", mul.outputs[0], lift.outputs[0])
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    nt.links.new(src.outputs[0], em.inputs["Strength"])
    if additive:
        tr = nt.nodes.new("ShaderNodeBsdfTransparent")
        add = nt.nodes.new("ShaderNodeAddShader")
        nt.links.new(em.outputs[0], add.inputs[0])
        nt.links.new(tr.outputs[0], add.inputs[1])
        nt.links.new(add.outputs[0], out.inputs["Surface"])
        blended(m)
    else:
        nt.links.new(em.outputs[0], out.inputs["Surface"])
    return m


def remap_stops(stops, h0, h1, top=0.0):
    """Profile stops for a line/card stretched from height h0 to h1 (same look below h0, fading to `top` above)."""
    k = h0 / h1
    out = [(pos * k, val) for pos, val in stops]
    out.append((1.0, top))
    return out


def glow_card(name, x, y, z0, z1, width, color, strength, stops, power=2.5, extend=0.0):
    """A camera-facing card of soft light: brightest on its vertical axis, profile `stops` from bottom to top."""
    m, nt, out = node_mat(name)
    coord = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    nt.links.new(coord.outputs["Generated"], sep.inputs[0])
    cx = math_node(nt, "SUBTRACT", sep.outputs["X"], 0.5)
    ax = math_node(nt, "ABSOLUTE", cx.outputs[0])
    lin = math_node(nt, "MULTIPLY", ax.outputs[0], 2.0)
    inv = math_node(nt, "SUBTRACT", 1.0, lin.outputs[0])
    inv.use_clamp = True
    pw = math_node(nt, "POWER", inv.outputs[0], power)
    if extend > 0:
        stops = remap_stops(stops, z1 - z0, z1 - z0 + extend)
        z1 = z1 + extend
    vr = ramp_node(nt, stops, interp="EASE")
    nt.links.new(sep.outputs["Z"], vr.inputs["Fac"])
    both = math_node(nt, "MULTIPLY", pw.outputs[0], vr.outputs["Color"])
    gain = math_node(nt, "MULTIPLY", both.outputs[0], strength)
    gain.name = "gain"
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    nt.links.new(gain.outputs[0], em.inputs["Strength"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    blended(m)
    bpy.ops.mesh.primitive_plane_add(size=1, location=(x, y, (z0 + z1) / 2))
    o = bpy.context.active_object
    o.name = name
    o.rotation_euler = (math.radians(90), 0, 0)
    o.scale = (width, z1 - z0, 1)
    bpy.ops.object.transform_apply(location=False, rotation=True, scale=True)
    o.data.materials.append(m)
    o.visible_shadow = False
    cam = bpy.context.scene.camera
    if cam is not None:                     # a soft light shaft looks the same from every angle (the intro flies around)
        c = o.constraints.new("LOCKED_TRACK")
        c.target = cam
        c.lock_axis = "LOCK_Z"
        c.track_axis = "TRACK_NEGATIVE_Y"
    return o, m


def beam_line(name, x, y, z0, z1, r, color, strength, stops, flow=0.0, extend=0.0):
    if extend > 0:
        stops = remap_stops(stops, z1 - z0, z1 - z0 + extend)
        z1 = z1 + extend
    bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=z1 - z0, vertices=12, location=(x, y, (z0 + z1) / 2))
    o = bpy.context.active_object
    o.name = name
    m = line_emission(name + "_m", color, strength, stops, flow=flow, flow_depth=0.35)
    o.data.materials.append(m)
    o.visible_shadow = False
    return o, m


def light_curtain(name, n, x_sigma, y0, y1, z0, z1, strength, seed, zb_frac=0.45, extend=0.0):
    """Faint vertical light threads behind the beam (depth and shimmer, like the mockup's light rain)."""
    rnd = random.Random(seed)
    z1_frame = z1
    z1 = z1 + extend
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    for _ in range(n):
        x = rnd.gauss(0, x_sigma)
        y = rnd.uniform(y0, y1)
        zb = rnd.uniform(z0, z0 + (z1_frame - z0) * zb_frac)
        w = rnd.choice((0.002, 0.003, 0.004, 0.006))
        verts = [bm.verts.new(c) for c in ((x - w, y, zb), (x + w, y, zb), (x + w, y, z1), (x - w, y, z1))]
        bm.faces.new(verts)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    prof = [(0.0, 0.0), (0.35, 0.25), (0.75, 1.0), (1.0, 0.6)]
    if extend > 0:
        prof = remap_stops(prof, z1_frame - z0, z1_frame - z0 + extend)
    m = line_emission(name + "_m", ICE, strength, prof, flow=2.0, flow_depth=0.7)
    blended(m)
    o.data.materials.append(m)
    o.visible_shadow = False
    link(o)
    return o


def symmetric_dust(name, center, rmin, rmax, n, sym=8, strength=25, sizes=(0.003, 0.0045, 0.006), zsig=0.5,
                   seed=11):
    """Dust in N-fold rotational symmetry, so a 1/N turn per loop is seamless."""
    rnd = random.Random(seed)
    base = []
    for _ in range(n):
        base.append((rnd.uniform(0, 2 * math.pi / sym), rnd.uniform(rmin, rmax), rnd.gauss(0, zsig),
                     rnd.choice(sizes)))
    pts = []
    for k in range(sym):
        for ang, rad, z, size in base:
            a = ang + k * 2 * math.pi / sym
            pts.append((Vector((rad * math.cos(a), rad * math.sin(a), z)), size))
    o = dots(name, pts, emission(name + "_m", ICE, strength))
    o.location = center
    spin_forever(o, "Z", 1.0 / sym)
    return o


def sky_stars(n, seed=3, strength=30.0):
    rnd = random.Random(seed)
    pts = []
    for _ in range(n):
        u = rnd.random()
        v = (rnd.random() ** 1.5) * 0.85
        d = rnd.uniform(90, 140)
        px = rnd.choice((0.55, 0.65, 0.75, 0.9, 0.9, 1.2, 1.6, 2.2))
        pts.append((at(u, v, d), px * width_at(d) / 1170.0))
    return dots("sky_stars", pts, emission("sky_star_m", WHITE, strength))


def rock_material(name, scale=40.0, lit_dir=(-0.45, 0.6, 0.66), limb=6.0):
    """Dark rock with relief, plus a thin limb glow on the side facing the light."""
    m, nt, out = node_mat(name)
    pb = nt.nodes.new("ShaderNodeBsdfPrincipled")
    pb.inputs["Roughness"].default_value = 0.38
    coord = nt.nodes.new("ShaderNodeTexCoord")
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = scale
    noise.inputs["Detail"].default_value = 15.0
    noise.inputs["Roughness"].default_value = 0.62
    nt.links.new(coord.outputs["Generated"], noise.inputs["Vector"])
    col = nt.nodes.new("ShaderNodeValToRGB")
    col.color_ramp.elements[0].position = 0.3
    col.color_ramp.elements[0].color = (0.0015, 0.0017, 0.0022, 1)
    col.color_ramp.elements[1].position = 0.75
    col.color_ramp.elements[1].color = (0.012, 0.013, 0.016, 1)
    nt.links.new(noise.outputs["Fac"], col.inputs["Fac"])
    nt.links.new(col.outputs["Color"], pb.inputs["Base Color"])
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.9
    bump.inputs["Distance"].default_value = 0.2
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], pb.inputs["Normal"])
    src = pb.outputs[0]
    if limb:
        geo = nt.nodes.new("ShaderNodeNewGeometry")
        dot = nt.nodes.new("ShaderNodeVectorMath")
        dot.operation = "DOT_PRODUCT"
        nt.links.new(geo.outputs["Normal"], dot.inputs[0])
        dot.inputs[1].default_value = Vector(lit_dir).normalized()
        lit = nt.nodes.new("ShaderNodeMapRange")
        lit.clamp = True
        lit.inputs["From Min"].default_value = -0.05
        lit.inputs["From Max"].default_value = 0.55
        nt.links.new(dot.outputs["Value"], lit.inputs["Value"])
        lw = nt.nodes.new("ShaderNodeLayerWeight")
        lw.inputs["Blend"].default_value = 0.08
        f = math_node(nt, "POWER", lw.outputs["Facing"], 7.0)
        g = math_node(nt, "MULTIPLY", f.outputs[0], lit.outputs[0])
        g = math_node(nt, "MULTIPLY", g.outputs[0], limb)
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs["Color"].default_value = (0.86, 0.92, 1.0, 1)
        nt.links.new(g.outputs[0], em.inputs["Strength"])
        add = nt.nodes.new("ShaderNodeAddShader")
        nt.links.new(src, add.inputs[0])
        nt.links.new(em.outputs[0], add.inputs[1])
        src = add.outputs[0]
    nt.links.new(src, out.inputs["Surface"])
    return m


def planet_material(name, lit_dir, limb=8.0, sheen=0.5, scale=36.0):
    """Black body; the light from behind reveals a thin bright limb and a band of rock texture just inside it."""
    m, nt, out = node_mat(name)
    pb = nt.nodes.new("ShaderNodeBsdfPrincipled")
    pb.inputs["Base Color"].default_value = (0.0, 0.0, 0.0, 1)
    pb.inputs["Roughness"].default_value = 0.42
    if "Specular IOR Level" in pb.inputs:
        pb.inputs["Specular IOR Level"].default_value = 0.0
    coord = nt.nodes.new("ShaderNodeTexCoord")
    noise = nt.nodes.new("ShaderNodeTexNoise")
    noise.inputs["Scale"].default_value = scale
    noise.inputs["Detail"].default_value = 15.0
    noise.inputs["Roughness"].default_value = 0.64
    nt.links.new(coord.outputs["Generated"], noise.inputs["Vector"])
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.7
    bump.inputs["Distance"].default_value = 0.2
    nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], pb.inputs["Normal"])
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    nt.links.new(geo.outputs["Normal"], dot.inputs[0])
    dot.inputs[1].default_value = Vector(lit_dir).normalized()
    lit = nt.nodes.new("ShaderNodeMapRange")
    lit.clamp = True
    lit.inputs["From Min"].default_value = -0.08
    lit.inputs["From Max"].default_value = 0.5
    nt.links.new(dot.outputs["Value"], lit.inputs["Value"])
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.08
    thin = math_node(nt, "POWER", lw.outputs["Facing"], 9.0)
    band = math_node(nt, "POWER", lw.outputs["Facing"], 1.4)
    g1 = math_node(nt, "MULTIPLY", thin.outputs[0], lit.outputs[0])
    g1 = math_node(nt, "MULTIPLY", g1.outputs[0], limb)
    rock = nt.nodes.new("ShaderNodeMapRange")
    rock.clamp = True
    rock.inputs["From Min"].default_value = 0.35
    rock.inputs["From Max"].default_value = 0.75
    nt.links.new(noise.outputs["Fac"], rock.inputs["Value"])
    g2 = math_node(nt, "MULTIPLY", band.outputs[0], lit.outputs[0])
    g2 = math_node(nt, "MULTIPLY", g2.outputs[0], rock.outputs[0])
    g2 = math_node(nt, "MULTIPLY", g2.outputs[0], sheen)
    tot = math_node(nt, "ADD", g1.outputs[0], g2.outputs[0])
    fade = math_node(nt, "MULTIPLY", tot.outputs[0], 1.0)
    fade.name = "fade"
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (0.84, 0.9, 1.0, 1)
    nt.links.new(fade.outputs[0], em.inputs["Strength"])
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(pb.outputs[0], add.inputs[0])
    nt.links.new(em.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    return m


def atmosphere_material(name, lit_dir, strength=6.0, power=3.5, color=(0.80, 0.88, 1.0)):
    m, nt, out = node_mat(name)
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    nt.links.new(geo.outputs["Normal"], dot.inputs[0])
    dot.inputs[1].default_value = Vector(lit_dir).normalized()
    lit = nt.nodes.new("ShaderNodeMapRange")
    lit.clamp = True
    lit.inputs["From Min"].default_value = -0.1
    lit.inputs["From Max"].default_value = 0.6
    nt.links.new(dot.outputs["Value"], lit.inputs["Value"])
    lw = nt.nodes.new("ShaderNodeLayerWeight")
    lw.inputs["Blend"].default_value = 0.1
    f = math_node(nt, "POWER", lw.outputs["Facing"], power)
    g = math_node(nt, "MULTIPLY", f.outputs[0], lit.outputs[0])
    g = math_node(nt, "MULTIPLY", g.outputs[0], strength)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*color, 1)
    nt.links.new(g.outputs[0], em.inputs["Strength"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    blended(m)
    return m


def ribbon_path(name, pts, width, tilts, mat, res=64):
    """A twisting flat chrome ribbon through screen-placed points [(u, v, depth)] (satin swooshes of the mockup)."""
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.resolution_u = res
    cu.extrude = width / 2
    cu.twist_mode = "Z_UP"
    sp = cu.splines.new("BEZIER")
    sp.bezier_points.add(len(pts) - 1)
    for bp, (u, v, d), tilt in zip(sp.bezier_points, pts, tilts):
        bp.co = at(u, v, d)
        bp.handle_left_type = "AUTO"
        bp.handle_right_type = "AUTO"
        bp.tilt = math.radians(tilt)
    o = bpy.data.objects.new(name, cu)
    o.data.materials.append(mat)
    o.visible_shadow = False
    link(o)
    return o


def sun(direction_to_light, strength, color=WHITE, angle=0.6):
    ld = bpy.data.lights.new("sun", "SUN")
    ld.energy = strength
    ld.color = color
    ld.angle = math.radians(angle)
    lo = bpy.data.objects.new("sun", ld)
    lo.rotation_euler = Vector(direction_to_light).normalized().to_track_quat("Z", "Y").to_euler()
    link(lo)
    return lo


def set_menu(node, name, value):
    try:
        node.inputs[name].default_value = value
    except (TypeError, ValueError, KeyError) as e:
        NOTES.append(f"menu {name}={value} failed: {e}")
    NOTES.append(f"{node.name}.{name} = {node.inputs[name].default_value}")


def compositor_flare(bloom=(1.1, 0.5, 0.6), streak_threshold=70.0, dispersion=0.006, star=True):
    sc = bpy.context.scene
    if hasattr(sc, "compositing_node_group"):
        nt = bpy.data.node_groups.new("ORBIT comp", "CompositorNodeTree")
        nt.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
        sc.compositing_node_group = nt
        out_sock = nt.nodes.new("NodeGroupOutput").inputs[0]
    else:
        sc.use_nodes = True
        nt = sc.node_tree
        nt.nodes.clear()
        out_sock = nt.nodes.new("CompositorNodeComposite").inputs["Image"]
    rl = nt.nodes.new("CompositorNodeRLayers")
    prev = rl.outputs["Image"]
    stages = [("Bloom", {"Threshold": bloom[0], "Strength": bloom[1], "Size": bloom[2]}),
              ("Streaks", {"Threshold": streak_threshold, "Streaks": 2, "Streaks Angle": 0.0, "Fade": 0.95,
                           "Strength": 0.4, "Color Modulation": 0.1, "Iterations": 5})]
    if star:
        stages.append(("Streaks", {"Threshold": streak_threshold, "Streaks": 4, "Streaks Angle": math.radians(45),
                                   "Fade": 0.88, "Strength": 0.3, "Color Modulation": 0.05}))
    for kind, vals in stages:
        g = nt.nodes.new("CompositorNodeGlare")
        set_menu(g, "Type", kind)
        set_menu(g, "Quality", "High")
        for key, val in vals.items():
            if key in g.inputs:
                g.inputs[key].default_value = val
        nt.links.new(prev, g.inputs["Image"])
        prev = g.outputs["Image"]
    lens = nt.nodes.new("CompositorNodeLensdist")
    lens.inputs["Dispersion"].default_value = dispersion
    lens.inputs["Fit"].default_value = True
    nt.links.new(prev, lens.inputs["Image"])
    nt.links.new(lens.outputs["Image"], out_sock)


def hero_home():
    """Home: the mockup's world. The UI floats over it; the sphere sits in the gap between the status cards and
    the ask bar (screen u 0.5, v 0.235)."""
    sc = bpy.context.scene
    sc.view_settings.exposure = -0.1
    studio_world(sway=0.12)
    camera((0, CAM_Y, 0), (0, 0, 0), lens=LENS)

    # light from behind, high on the left: rims every edge, lights the planet's limb
    sun((-0.28, 0.90, 0.33), 5.0, color=(0.92, 0.95, 1.0))

    # --- the obsidian sphere + chrome ring
    c = at(0.5, 0.235, 10.0)
    R = 0.29 * width_at(10.0) / 2
    m, pb = principled("obsidian", (0.002, 0.0025, 0.004), rough=0.02, coat=1.0, alpha=0.9)
    pb.inputs["IOR"].default_value = 1.55
    if "Specular IOR Level" in pb.inputs:
        pb.inputs["Specular IOR Level"].default_value = 1.0
    add_rim(m, ICE, 3.0, blend=0.2, power=4.0)
    orb = sphere("obsidian", R, m, seg=160, loc=c)
    orb.visible_shadow = False
    symmetric_dust("orb_dust", c, 0.05, R * 0.85, 5, sym=8, strength=7, sizes=(0.0025, 0.0035), zsig=R * 0.3,
                   seed=5)

    ring_h = holder("ring_h", c, (12, -20, 0))
    chrome = chrome_mat("ring_chrome", rough=0.04, rim=1.4, tint=CHROME)
    flat_ring("ring_main", R * 1.55, R * 0.21, chrome, flat=0.05, parent=ring_h)
    flat_ring("ring_outer", R * 1.80, R * 0.035, chrome, flat=0.12, parent=ring_h)
    flat_ring("ring_inner", R * 1.22, R * 0.02, chrome, flat=0.15, parent=ring_h)
    edge = emission("ring_edge_m", ICE, 5.0)
    flat_ring("ring_edge_o", R * 1.69, R * 0.0045, edge, flat=1.0, parent=ring_h)
    flat_ring("ring_edge_i", R * 1.35, R * 0.0035, edge, flat=1.0, parent=ring_h)

    # --- the beam: hairline core + soft glow, brightest at the sphere, fading at the bottom near the ask bar
    top = at(0.5, -0.02, 10.0).z
    bottom = at(0.5, 0.47, 10.0).z
    span = top - bottom
    t_orb_top = (c.z + R - bottom) / span
    t_orb_bot = (c.z - R - bottom) / span
    core, core_m = beam_line("beam_core", 0, -0.02, bottom, top, 0.0032, (0.9, 0.95, 1.0), 30.0,
                             [(0.0, 0.0), (0.22, 0.35), (t_orb_bot, 1.0), (t_orb_top, 1.0), (0.92, 0.75), (1.0, 0.55)],
                             flow=3.0, extend=16.0)
    key_cos(core_m.node_tree.nodes["gain"].inputs[1], 26.0, 34.0, cycles=2)
    glow_card("beam_glow", 0, 0.4, bottom, at(0.5, -0.03, 10.4).z, 0.7, ICE, 0.55,
              [(0.0, 0.0), (0.25, 0.25), (t_orb_bot, 0.8), (t_orb_top, 1.0), (1.0, 0.65)], power=3.0, extend=8.0)
    glow_card("beam_halo", 0, 1.5, bottom, at(0.5, -0.03, 11.5).z, 3.0, HALO, 0.07,
              [(0.0, 0.0), (0.4, 0.4), (t_orb_top, 1.0), (1.0, 0.8)], power=2.0, extend=8.0)
    light_curtain("curtain_a", 22, 0.40, 2.0, 9.0, c.z + R * 0.4, top + 3.0, 0.32, 21, zb_frac=0.4, extend=8.0)
    light_curtain("curtain_b", 10, 0.6, 4.0, 14.0, c.z + R, top + 4.0, 0.16, 22, zb_frac=0.4, extend=8.0)

    # flare: where the beam meets the sphere's crown (+ a smaller one at its base)
    fl_m = emission("flare_m", WHITE, 110)
    sphere("flare", 0.02, fl_m, seg=16, loc=(0, -R * 0.25, c.z + R * 0.985))
    key_cos(fl_m.node_tree.nodes["Emission"].inputs["Strength"], 90, 130, cycles=2)
    sphere("flare_low", 0.007, emission("flare_low_m", ICE, 40), seg=16, loc=(0, -R * 0.25, c.z - R * 0.985))

    # --- the planet: huge, lower right, only its limb lit
    pc = at(1.115, 0.98, 60.0)
    PR = 1.52 * width_at(60.0)
    planet = sphere("planet", PR, planet_material("planet_m", (0.30, 0.80, 0.52), limb=30.0, sheen=4.0), seg=256, loc=pc)
    planet.rotation_euler = (0.3, 0.2, 0.0)
    atm = sphere("atmosphere", PR * 1.004, atmosphere_material("atmo_m", (0.30, 0.80, 0.52), strength=22.0, power=9.0),
                 seg=256, loc=pc)
    atm.visible_shadow = False

    # --- chrome ribbons, placed on the mockup's swoosh paths (u, v, depth) and twisted to catch the light
    rib = chrome_mat("ribbon_chrome", rough=0.03, rim=2.4, tint=CHROME)
    ribbon_path("rib_r1", [(0.66, -0.03, 9.0), (0.55, 0.05, 9.0), (0.42, 0.14, 8.6), (0.25, 0.22, 8.2),
                           (0.08, 0.27, 7.8), (-0.14, 0.31, 7.5)], 0.055, [0, 30, 70, 110, 140, 170], rib)
    ribbon_path("rib_r1b", [(0.71, -0.03, 9.4), (0.60, 0.05, 9.4), (0.47, 0.145, 9.0), (0.30, 0.232, 8.6),
                            (0.11, 0.285, 8.2), (-0.14, 0.33, 7.9)], 0.012, [0, 20, 50, 80, 110, 140], rib)
    ribbon_path("rib_r2", [(-0.16, 0.25, 8.0), (0.05, 0.31, 8.2), (0.25, 0.355, 8.6), (0.5, 0.376, 9.2),
                           (0.75, 0.37, 9.6), (1.0, 0.345, 10.0), (1.2, 0.31, 10.5)], 0.065,
                [0, 40, 80, 120, 150, 180, 200], rib)
    ribbon_path("rib_r4", [(-0.12, 0.70, 8.0), (0.2, 0.716, 8.4), (0.5, 0.724, 8.6), (0.8, 0.72, 8.4),
                           (1.12, 0.705, 8.0)], 0.035, [0, 60, 120, 180, 240], rib)
    ribbon_path("rib_r5", [(-0.12, 0.80, 7.5), (0.15, 0.85, 7.7), (0.45, 0.872, 8.0), (0.75, 0.866, 8.2),
                           (1.12, 0.83, 8.5)], 0.05, [0, 50, 100, 150, 200], rib)
    ribbon_path("rib_r6", [(-0.12, 0.815, 7.9), (0.15, 0.864, 8.1), (0.45, 0.886, 8.4), (0.75, 0.88, 8.6),
                           (1.12, 0.846, 8.9)], 0.01, [0, 40, 80, 120, 160], rib)

    # --- rocky foreground at the bottom
    bpy.ops.mesh.primitive_grid_add(x_subdivisions=360, y_subdivisions=160, size=1, location=(0, 1.0, -3.5))
    ground = bpy.context.active_object
    ground.name = "ground"
    ground.scale = (14, 9, 1)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    tex = bpy.data.textures.new("rock_disp", type="VORONOI")
    tex.noise_scale = 0.9
    disp = ground.modifiers.new("disp", "DISPLACE")
    disp.texture = tex
    disp.strength = 0.55
    disp.texture_coords = "GLOBAL"
    tex2 = bpy.data.textures.new("rock_fine", type="CLOUDS")
    tex2.noise_scale = 0.18
    tex2.noise_depth = 4
    disp2 = ground.modifiers.new("disp2", "DISPLACE")
    disp2.texture = tex2
    disp2.strength = 0.16
    disp2.texture_coords = "GLOBAL"
    bpy.ops.object.shade_smooth()
    ground.data.materials.append(planet_material("ground_m", (0.0, 0.85, 0.55), limb=10.0, sheen=1.6, scale=70.0))

    sky_stars(220, strength=7.0)
    compositor_flare()


def hero_city():
    """The Active Mission card art: a holographic wireframe city on a glass slab, on black (screen-blend it)."""
    sc = bpy.context.scene
    sc.render.resolution_x = 900
    sc.render.resolution_y = 720
    sc.view_settings.exposure = -0.55
    rnd = random.Random(4)
    slab_m, _ = principled("slab", (0.006, 0.008, 0.014), metallic=0.4, rough=0.3)
    bpy.ops.mesh.primitive_cube_add(size=1, location=(0, 0, -0.05))
    slab = bpy.context.active_object
    slab.scale = (2.7, 2.1, 0.1)
    slab.data.materials.append(slab_m)
    edge_m = emission("slab_edge", (0.55, 0.72, 1.0), 6.0)
    for (x, y, sx, sy) in ((0, 1.05, 2.7, 0.012), (0, -1.05, 2.7, 0.012), (1.35, 0, 0.012, 2.1),
                           (-1.35, 0, 0.012, 2.1)):
        bpy.ops.mesh.primitive_cube_add(size=1, location=(x, y, 0.0))
        e = bpy.context.active_object
        e.scale = (sx, sy, 0.012)
        e.data.materials.append(edge_m)
    grid_m = emission("slab_grid", (0.45, 0.62, 1.0), 0.9)
    for i in range(1, 9):
        y = -1.05 + i * 2.1 / 9
        bpy.ops.mesh.primitive_cube_add(size=1, location=(0, y, 0.001))
        g = bpy.context.active_object
        g.scale = (2.7, 0.004, 0.002)
        g.data.materials.append(grid_m)
    for i in range(1, 12):
        x = -1.35 + i * 2.7 / 12
        bpy.ops.mesh.primitive_cube_add(size=1, location=(x, 0, 0.001))
        g = bpy.context.active_object
        g.scale = (0.004, 2.1, 0.002)
        g.data.materials.append(grid_m)

    glass_m, gp = principled("tower_glass", (0.004, 0.007, 0.016), rough=0.05, coat=1.0, alpha=0.42)
    add_rim(glass_m, (0.5, 0.68, 1.0), 0.45, blend=0.3, power=2.5)
    # windows: a faint brick pattern of light on the glass
    nt = glass_m.node_tree
    out = next(n for n in nt.nodes if n.bl_idname == "ShaderNodeOutputMaterial")
    src = out.inputs["Surface"].links[0].from_socket
    tc = nt.nodes.new("ShaderNodeTexCoord")
    brick = nt.nodes.new("ShaderNodeTexBrick")
    brick.inputs["Scale"].default_value = 26.0
    brick.inputs["Mortar Size"].default_value = 0.035
    brick.inputs["Color1"].default_value = (1, 1, 1, 1)
    brick.inputs["Color2"].default_value = (0.15, 0.15, 0.15, 1)
    brick.inputs["Mortar"].default_value = (0, 0, 0, 1)
    nt.links.new(tc.outputs["Object"], brick.inputs["Vector"])
    wm = math_node(nt, "MULTIPLY", brick.outputs["Color"], 0.22)
    wem = nt.nodes.new("ShaderNodeEmission")
    wem.inputs["Color"].default_value = (0.7, 0.82, 1.0, 1)
    nt.links.new(wm.outputs[0], wem.inputs["Strength"])
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(src, add.inputs[0])
    nt.links.new(wem.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    wire_m = emission("tower_wire", (0.6, 0.76, 1.0), 3.2)
    cols, rows = 7, 5
    for i in range(cols):
        for j in range(rows):
            if rnd.random() < 0.22:
                continue
            x = -1.2 + (i + 0.5) * 2.4 / cols + rnd.uniform(-0.04, 0.04)
            y = -0.9 + (j + 0.5) * 1.8 / rows + rnd.uniform(-0.04, 0.04)
            centrality = 1.0 - min(1.0, math.hypot(x / 1.3, y / 1.0))
            h = 0.18 + rnd.random() ** 1.6 * 0.9 + centrality * 1.25
            fw = rnd.uniform(0.17, 0.26)
            fd = rnd.uniform(0.17, 0.26)
            for mat, wire in ((glass_m, False), (wire_m, True)):
                bpy.ops.mesh.primitive_cube_add(size=1, location=(x, y, h / 2))
                t = bpy.context.active_object
                t.scale = (fw, fd, h)
                bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
                t.data.materials.append(mat)
                if wire:
                    mod = t.modifiers.new("wf", "WIREFRAME")
                    mod.thickness = 0.007
                    mod.use_replace = True
                    t.visible_shadow = False
                else:
                    t.visible_shadow = False
            if h > 1.2 and rnd.random() < 0.7:
                # spire
                bpy.ops.mesh.primitive_cylinder_add(radius=0.006, depth=0.35, vertices=8, location=(x, y, h + 0.17))
                bpy.context.active_object.data.materials.append(emission("spire_m", (0.8, 0.88, 1.0), 9.0))
    symmetric_dust("city_dust", Vector((0, 0, 0.8)), 0.4, 1.6, 10, sym=6, strength=20, sizes=(0.006, 0.009),
                   zsig=0.5, seed=3)
    sun((-0.5, 0.7, 0.5), 2.5)
    camera((3.5, -4.1, 2.5), (0.05, 0.1, 0.55), lens=40)
    compositor_flare(bloom=(1.4, 0.5, 0.5), streak_threshold=400.0, dispersion=0.0, star=False)


RES_DIR = "C:/Users/vibez/biz/orbit/Orbit/Resources/"


def earth_material(name, lit_dir):
    """Dark-side Earth: deep blue-black land and sea, glossy oceans, ice-white city lights, a lit limb."""
    m, nt, out = node_mat(name)
    uv = nt.nodes.new("ShaderNodeTexCoord")
    day = nt.nodes.new("ShaderNodeTexImage")
    day.image = bpy.data.images.load(RES_DIR + "earth-day.jpg")
    night = nt.nodes.new("ShaderNodeTexImage")
    night.image = bpy.data.images.load(RES_DIR + "earth-night.jpg")
    water = nt.nodes.new("ShaderNodeTexImage")
    water.image = bpy.data.images.load(RES_DIR + "earth-water.png")
    water.image.colorspace_settings.name = "Non-Color"
    topo = nt.nodes.new("ShaderNodeTexImage")
    topo.image = bpy.data.images.load(RES_DIR + "earth-topology.png")
    topo.image.colorspace_settings.name = "Non-Color"
    for tex in (day, night, water, topo):
        nt.links.new(uv.outputs["UV"], tex.inputs["Vector"])
    pb = nt.nodes.new("ShaderNodeBsdfPrincipled")
    # land: the day map, desaturated and pushed nearly black-blue
    hsv = nt.nodes.new("ShaderNodeHueSaturation")
    hsv.inputs["Saturation"].default_value = 0.25
    hsv.inputs["Value"].default_value = 0.12
    nt.links.new(day.outputs["Color"], hsv.inputs["Color"])
    tint = nt.nodes.new("ShaderNodeVectorMath")
    tint.operation = "MULTIPLY"
    tint.inputs[1].default_value = (0.55, 0.65, 1.0)
    nt.links.new(hsv.outputs["Color"], tint.inputs[0])
    nt.links.new(tint.outputs["Vector"], pb.inputs["Base Color"])
    # oceans glossy (they catch the studio strips like chrome), land matte
    rough = nt.nodes.new("ShaderNodeMapRange")
    rough.inputs["To Min"].default_value = 0.6
    rough.inputs["To Max"].default_value = 0.3
    nt.links.new(water.outputs["Color"], rough.inputs["Value"])
    nt.links.new(rough.outputs[0], pb.inputs["Roughness"])
    if "Specular IOR Level" in pb.inputs:
        pb.inputs["Specular IOR Level"].default_value = 0.35
    bump = nt.nodes.new("ShaderNodeBump")
    bump.inputs["Strength"].default_value = 0.35
    nt.links.new(topo.outputs["Color"], bump.inputs["Height"])
    nt.links.new(bump.outputs["Normal"], pb.inputs["Normal"])
    # city lights
    lights = math_node(nt, "POWER", night.outputs["Color"], 1.6)
    lights = math_node(nt, "MULTIPLY", lights.outputs[0], 22.0)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (0.78, 0.86, 1.0, 1)
    nt.links.new(lights.outputs[0], em.inputs["Strength"])
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(pb.outputs[0], add.inputs[0])
    nt.links.new(em.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    return m


def hero_earth():
    """Discover: the Earth at night, ringed by chrome orbits, lit from behind."""
    sc = bpy.context.scene
    sc.view_settings.exposure = -0.15
    studio_world(sway=0.10)
    camera((0, CAM_Y, 0), (0, 0, 0), lens=LENS)
    lit = (0.35, 0.75, 0.55)
    sun(lit, 3.0, color=(0.9, 0.94, 1.0))
    c = at(0.5, 0.27, 10.0)
    R = 0.40 * width_at(10.0)
    earth = sphere("earth", R, earth_material("earth_m", lit), seg=256, loc=c)
    earth.rotation_mode = "ZYX"
    earth.rotation_euler = (math.radians(30), math.radians(-6), math.radians(EARTH_SPIN))
    atm = sphere("earth_atmo", R * 1.012, atmosphere_material("earth_atmo_m", lit, strength=9.0, power=5.0,
                                                               color=(0.62, 0.78, 1.0)), seg=256, loc=c)
    atm.visible_shadow = False
    chrome = chrome_mat("orbit_chrome", rough=0.04, rim=1.6)
    for name, Rr, w, rot in (("orbit_a", R * 1.32, R * 0.012, (76, -14, 0)), ("orbit_b", R * 1.48, R * 0.006, (70, 16, 0))):
        h = holder(name + "_h", c, rot)
        flat_ring(name, Rr, w, chrome, flat=0.1, parent=h, segs=512)
        # three satellites 120 degrees apart ride the ring; a third of a turn per loop is seamless
        spinner = bpy.data.objects.new(name + "_spin", None)
        link(spinner)
        spinner.parent = h
        sat_m = emission(name + "_sat_m", WHITE, 40)
        for k in range(3):
            a = 2 * math.pi * k / 3 + (0.4 if name == "orbit_b" else 0.0)
            sat = sphere(f"{name}_sat{k}", R * 0.016, sat_m, seg=16, loc=(Rr * math.cos(a), Rr * math.sin(a), 0))
            sat.parent = spinner
        spin_forever(spinner, "Z", (1.0 if name == "orbit_a" else -1.0) / 3.0)
    rib = chrome_mat("ribbon_chrome", rough=0.03, rim=2.4)
    ribbon_path("rib_d1", [(-0.14, 0.50, 8.0), (0.15, 0.53, 8.4), (0.5, 0.545, 8.8), (0.85, 0.535, 9.2),
                           (1.14, 0.505, 9.6)], 0.05, [0, 50, 100, 150, 200], rib)
    ribbon_path("rib_d2", [(-0.14, 0.515, 8.4), (0.15, 0.545, 8.8), (0.5, 0.56, 9.2), (0.85, 0.55, 9.6),
                           (1.14, 0.52, 10.0)], 0.012, [0, 40, 80, 120, 160], rib)
    sky_stars(260, seed=8, strength=7.0)
    compositor_flare(streak_threshold=400.0)



INTRO_FRAMES = int(arg("--intro-frames", "240"))     # 4 s at 60 fps
IGNITE = 93                                             # 1.55 s: the beam ignites


def smooth01(a, b, x):
    if x <= a:
        return 0.0
    if x >= b:
        return 1.0
    u = (x - a) / (b - a)
    return u * u * (3 - 2 * u)


def key_points(sock, pts):
    """Absolute keys [(frame, value)] on a node socket."""
    for f, v in pts:
        sock.default_value = v
        sock.keyframe_insert("default_value", frame=f)


def hero_intro():
    """The cold-launch film (4 s): out of black, the camera flies in from deep space and swings around the sphere,
    the beam ignites in a flare burst, the ring and light threads come up, and the shot settles EXACTLY into
    hero_home's first frame. Render with `--koff <INTRO_FRAMES - 1>` so the loop's own keys start at the last frame."""
    from mathutils import Quaternion
    sc = bpy.context.scene
    hero_home()
    n = INTRO_FRAMES
    sc.frame_end = n
    cam = sc.camera
    cam.rotation_mode = "QUATERNION"
    prev = None
    for f in range(1, n + 1):
        t = (f - 1) / (n - 1)
        eq = 1 - (1 - t) ** 4
        dist = 10 + 34 * (1 - eq)
        phi = math.radians(-55) * (1 - smooth01(0.2, 1.0, t))
        theta = math.radians(22) * (1 - eq)
        k = smooth01(0.3, 1.0, t)
        look = Vector((0, 0, 1.8 * (1 - k)))
        pos = look + dist * Vector((math.sin(phi) * math.cos(theta), -math.cos(phi) * math.cos(theta), math.sin(theta)))
        roll = math.radians(-18) * (1 - smooth01(0.1, 0.9, t))
        q = (look - pos).to_track_quat("-Z", "Y") @ Quaternion((0, 0, 1), roll)
        if prev is not None and prev.dot(q) < 0:
            q.negate()
        prev = q.copy()
        cam.location = pos
        cam.rotation_quaternion = q
        cam.data.lens = 22 + (LENS - 22) * smooth01(0.2, 0.95, t)
        cam.keyframe_insert("location", frame=f)
        cam.keyframe_insert("rotation_quaternion", frame=f)
        cam.data.keyframe_insert("lens", frame=f)

    # ignition: everything that glows comes up from dark, with a flash
    mats = bpy.data.materials
    key_points(mats["beam_core_m"].node_tree.nodes["gain"].inputs[1],
               [(1, 0.0), (IGNITE - 3, 0.0), (IGNITE, 75.0), (IGNITE + 12, 38.0), (IGNITE + 40, 26.0)])
    key_points(mats["flare_m"].node_tree.nodes["Emission"].inputs["Strength"],
               [(1, 0.0), (IGNITE - 2, 0.0), (IGNITE + 2, 900.0), (IGNITE + 14, 260.0), (IGNITE + 45, 90.0)])
    key_points(mats["flare_low_m"].node_tree.nodes["Emission"].inputs["Strength"],
               [(1, 0.0), (IGNITE, 0.0), (IGNITE + 4, 160.0), (IGNITE + 40, 40.0)])
    for name, full in (("beam_glow", 0.55), ("beam_halo", 0.07)):
        key_points(mats[name].node_tree.nodes["gain"].inputs[1],
                   [(1, 0.0), (IGNITE - 1, 0.0), (IGNITE + 6, full * 2.2), (IGNITE + 34, full)])
    for name, full in (("curtain_a_m", 0.32), ("curtain_b_m", 0.16)):
        key_points(mats[name].node_tree.nodes["gain"].inputs[1], [(1, 0.0), (IGNITE + 4, 0.0), (IGNITE + 60, full)])
    key_points(mats["ring_edge_m"].node_tree.nodes["Emission"].inputs["Strength"],
               [(1, 0.4), (IGNITE, 0.4), (IGNITE + 22, 5.0)])

    ground = bpy.data.objects["ground"]
    ground.hide_render = True
    ground.keyframe_insert("hide_render", frame=1)
    ground.hide_render = False
    ground.keyframe_insert("hide_render", frame=118)
    key_points(mats["ground_m"].node_tree.nodes["fade"].inputs[1], [(1, 0.0), (118, 0.0), (165, 1.0)])

    # stars all around for the fly-in (the loop only has the ones its framing sees); they fade before the handoff
    rnd = random.Random(31)
    pts = []
    for _ in range(1400):
        z = rnd.uniform(-0.45, 1.0)
        a = rnd.uniform(0, 2 * math.pi)
        r = math.sqrt(max(0.0, 1 - z * z))
        pts.append((Vector((r * math.cos(a), r * math.sin(a), z)) * rnd.uniform(120, 200),
                    rnd.choice((0.04, 0.06, 0.08, 0.12))))
    dome_m = emission("dome_m", WHITE, 9.0)
    dots("dome_stars", pts, dome_m)
    key_points(dome_m.node_tree.nodes["Emission"].inputs["Strength"], [(1, 9.0), (150, 9.0), (215, 0.0)])

    # out of black, and streaks while the camera moves fast
    vs = sc.view_settings
    base = vs.exposure
    vs.exposure = -9.0
    vs.keyframe_insert("exposure", frame=1)
    vs.exposure = base
    vs.keyframe_insert("exposure", frame=20)
    sc.render.use_motion_blur = True
    sc.render.motion_blur_shutter = 0.9
    for attr, val in (("motion_blur_steps", 1), ("motion_blur_max", 48)):
        try:
            setattr(sc.eevee, attr, val)
        except (AttributeError, TypeError):
            pass


def chrome_pedestal(top, radius, ring_color=ICE):
    """Three stacked obsidian discs, each with a bright chrome-light edge, concentric light on the top, a light pool.
    `top` is the centre of the top surface. Returns the inner-ring materials (they pulse)."""
    ped = glossy_black("ped_obsidian", rough=0.08, metal=0.8)
    layers = ((radius, 0.05), (radius * 1.18, 0.08), (radius * 1.36, 0.14))
    z = top.z
    for i, (r, h) in enumerate(layers):
        bpy.ops.mesh.primitive_cylinder_add(radius=r, depth=h, vertices=192, location=(top.x, top.y, z - h / 2))
        o = bpy.context.active_object
        o.name = f"ped_{i}"
        bpy.ops.object.shade_smooth()
        o.data.materials.append(ped)
        bpy.ops.mesh.primitive_torus_add(major_radius=r + 0.004, minor_radius=0.006, major_segments=256,
                                         minor_segments=8, location=(top.x, top.y, z))
        e = bpy.context.active_object
        e.name = f"ped_edge_{i}"
        e.data.materials.append(emission(f"ped_edge_m{i}", WHITE if i == 0 else ring_color, (8, 6, 4)[i]))
        z -= h
    inner = []
    for i, (rr, st) in enumerate(((0.22, 12), (0.40, 7), (0.58, 5), (0.78, 3))):
        m = emission(f"ped_inner_m{i}", ICE if i % 2 == 0 else WHITE, st)
        bpy.ops.mesh.primitive_torus_add(major_radius=radius * rr / 0.86, minor_radius=0.0035, major_segments=256,
                                         minor_segments=6, location=(top.x, top.y, top.z + 0.002))
        bpy.context.active_object.data.materials.append(m)
        inner.append(m)
    pool_m, nt, out = node_mat("ped_pool")
    grad = nt.nodes.new("ShaderNodeTexGradient")
    grad.gradient_type = "SPHERICAL"
    coord = nt.nodes.new("ShaderNodeTexCoord")
    p2 = math_node(nt, "POWER", grad.outputs["Fac"], 2.6)
    p2.name = "pool_gain_src"
    gain = math_node(nt, "MULTIPLY", p2.outputs[0], 4.0)
    gain.name = "gain"
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = (*ICE, 1)
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(coord.outputs["Object"], grad.inputs["Vector"])
    nt.links.new(gain.outputs[0], em.inputs["Strength"])
    nt.links.new(em.outputs[0], add.inputs[0])
    nt.links.new(tr.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    blended(pool_m)
    bpy.ops.mesh.primitive_circle_add(vertices=128, radius=radius, fill_type="NGON", location=(top.x, top.y, top.z + 0.003))
    bpy.context.active_object.data.materials.append(pool_m)
    return inner, pool_m


def hero_voice():
    """Rose's listening chamber (VoiceView): an obsidian pedestal on a dark mirror floor under the beam, chrome orbit
    rings around the spot where the app draws Rose's orb (screen u 0.5, v 0.40), star dust, swaying chrome light."""
    sc = bpy.context.scene
    sc.view_settings.exposure = -0.15
    studio_world(sway=0.12)
    cam = camera((0, CAM_Y, 1.6), (0, 0, -0.1), lens=LENS)
    sun((-0.25, 0.9, 0.35), 4.0, color=(0.92, 0.95, 1.0))
    orb_c = Vector((0.0, 0.0, 0.35))                 # screen v ~0.435: where VoiceView draws Rose's orb (measured)
    top = Vector((0.0, 0.0, -0.49))                  # pedestal top at v ~0.555, just under the orb
    inner, pool = chrome_pedestal(top, 1.05)
    for i, m in enumerate(inner):
        key_cos(m.node_tree.nodes["Emission"].inputs["Strength"],
                m.node_tree.nodes["Emission"].inputs["Strength"].default_value * 0.65,
                m.node_tree.nodes["Emission"].inputs["Strength"].default_value * 1.15, cycles=2, phase=i * 0.12)
    key_cos(pool.node_tree.nodes["gain"].inputs[1], 0.9, 1.6, cycles=1)
    # the pedestal floats above a planet whose rim-lit edge arcs across the bottom of the screen
    pc = Vector((0.0, 16.0, -28.7))
    planet = sphere("planet", 20.0, planet_material("planet_m", (0.0, 0.95, 0.3), limb=30.0, sheen=1.2), seg=256,
                    loc=pc)
    planet.rotation_euler = (0.3, 0.2, 0.0)
    atm = sphere("atmosphere", 20.0 * 1.004, atmosphere_material("atmo_m", (0.0, 0.95, 0.3), strength=22.0, power=9.0),
                 seg=256, loc=pc)
    atm.visible_shadow = False
    # the beam from above into the orb and down to the pedestal
    frame_top = 9.0
    core, core_m = beam_line("beam_core", 0, 0.02, top.z, frame_top, 0.0032, (0.9, 0.95, 1.0), 26.0,
                             [(0.0, 0.6), (0.12, 1.0), (0.5, 0.8), (1.0, 0.3)], flow=3.0, extend=10.0)
    key_cos(core_m.node_tree.nodes["gain"].inputs[1], 22.0, 30.0, cycles=2)
    glow_card("beam_glow", 0, 0.4, top.z, frame_top, 0.8, ICE, 0.5,
              [(0.0, 0.5), (0.1, 1.0), (0.5, 0.6), (1.0, 0.3)], power=3.0, extend=8.0)
    glow_card("beam_halo", 0, 1.5, top.z, frame_top, 3.2, (0.55, 0.65, 1.0), 0.06,
              [(0.0, 0.6), (0.15, 1.0), (1.0, 0.5)], power=2.0, extend=8.0)
    # orbit rings around the orb, tilted like the mood board's listening rings
    chrome = chrome_mat("ring_chrome", rough=0.04, rim=1.6)
    edge = emission("ring_edge_m", ICE, 3.0)
    for name, R, w, rot in (("vring_a", 0.78, 0.022, (12, 0, 0)), ("vring_b", 0.98, 0.008, (16, 9, 0)),
                            ("vring_c", 1.22, 0.014, (8, -7, 0))):
        h = holder(name + "_h", orb_c, rot)
        flat_ring(name, R, w, chrome, flat=0.08, parent=h, segs=512)
        flat_ring(name + "_edge", R + w * 0.9, 0.003, edge, flat=1.0, parent=h, segs=512)
        sp = symmetric_dust(name + "_sparks", Vector((0, 0, 0)), R - 0.01, R + 0.01, 2, sym=12, strength=26,
                            sizes=(0.006, 0.009), zsig=0.002, seed=sum(map(ord, name)) % 97)
        sp.parent = h
    symmetric_dust("voice_dust", orb_c, 0.7, 2.2, 7, sym=8, strength=14, sizes=(0.004, 0.006), zsig=0.5, seed=13)
    # chrome ribbons at the edges and stars above the horizon
    sky_stars(200, seed=17, strength=7.0)
    compositor_flare(streak_threshold=70.0)


def hero_icon():
    """The app icon (1024 x 1024): Home's world, framed tight on the obsidian sphere, its ring, the beam and flare."""
    sc = bpy.context.scene
    hero_home()
    sc.render.resolution_x = 1024
    sc.render.resolution_y = 1024
    sc.render.resolution_percentage = PCT
    c = at(0.5, 0.235, 10.0)
    cam = sc.camera
    cam.location = (0.55, -6.2, c.z + 0.35)
    cam.rotation_euler = (Vector((0.0, 0.0, c.z - 0.02)) - Vector(cam.location)).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 78
    cam.data.sensor_fit = "VERTICAL"
    sc.view_settings.exposure = -0.2
    for o in bpy.data.objects:          # an icon is one idea: the sphere, its ring, the beam
        if o.name.startswith(("rib_", "curtain_", "beam_halo", "beam_glow", "ground")):
            o.hide_render = True
    compositor_flare(bloom=(1.2, 0.45, 0.5), streak_threshold=320.0, dispersion=0.004)

EARTH_SPIN = float(arg("--spin", "20"))

HEROES = {"orb": hero_orb, "home": hero_home, "city": hero_city, "earth": hero_earth, "intro": hero_intro, "voice": hero_voice, "icon": hero_icon}


def main():
    sc = reset()
    HEROES[HERO]()
    if MODE == "still":
        sc.frame_set(STILL_FRAME)
        sc.render.image_settings.file_format = "PNG"
        sc.render.filepath = OUT
        bpy.ops.render.render(write_still=True)
    else:
        sc.render.image_settings.file_format = "PNG"
        sc.render.filepath = OUT.rstrip("/\\") + "/f_"
        bpy.ops.render.render(animation=True)


LOG = OUT.rstrip("/\\") + ".log.txt"

try:
    main()
    with open(LOG, "w", encoding="utf-8") as f:
        f.write("done\n" + "\n".join(NOTES))
except Exception:
    import traceback
    with open(LOG, "w", encoding="utf-8") as f:
        f.write(traceback.format_exc())
    raise
