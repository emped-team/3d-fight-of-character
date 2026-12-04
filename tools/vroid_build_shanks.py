"""VRoid High-Craft Character Builder: Red-Haired Shanks (1.86m).

Transforms VRoid_V110_Male_v1.1.3.vrm into Red-Haired Shanks:
- +8% shoulder/chest maturation + adult jaw/brow proportions, 1.86m height, -Y forward (glTF +Z), Z=0 grounded
- Preserved 123 facial shape keys, VRoid anime eyes/thickened adult brows/mouth, and HairJoint* bones
- Wild center-parted adult Yonko crimson hair + lengthened side/back locks (#B81E24)
- Mature sun-tanned pirate skin, 3D-projected 3-line Left-Eye scar (+X), and rugged adult stubble shading
- Anti-aliased 2K open V-neck white pirate shirt + 3D folded linen lapel trim, crimson waist sash, navy trousers
- Gravity-draped empty left sleeve (-Z downward fold tucked cleanly inside cloak, 0% horizontal protrusion, no Hand_L_Weapon)
- Multi-harmonic wrinkled Yonko captain's coat with curved turnover shawl collar + 7-bone Cloak_* SpringBone chains
- Palm-centered beveled Gryphon saber in RightHand (0% finger-knuckleguard collision) + Gryphon_Sheathed_Hilt scabbard
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Dict, List, Tuple

import bmesh
import bpy
import numpy as np
from mathutils import Euler, Matrix, Vector

from vroid_common import (
    Image,
    add_bone_chain,
    blender_image_to_pil,
    create_rigged_mesh_object,
    enforce_four_bone_weights,
    ensure_sockets,
    export_character_glb_and_manifest,
    find_material_image,
    ground_and_verify_art_constitution,
    import_vrm_clean,
    make_pbr_mat,
    orient_and_scale_vroid,
    pil_to_blender_image,
    rasterize_triangles_3d_to_uv,
    rename_vroid_bones,
    render_5_angles_eevee,
    sample_surface_radii,
    shift_arm_bones_x,
    transfer_weights_from_body,
    upgrade_vroid_material_to_pbr,
)

LEFT_AMPUTATED_BONES = (
    "LeftLowerArm",
    "LeftHand",
    "LeftThumbMetacarpal",
    "LeftThumbProximal",
    "LeftThumbDistal",
    "LeftIndexProximal",
    "LeftIndexIntermediate",
    "LeftIndexDistal",
    "LeftMiddleProximal",
    "LeftMiddleIntermediate",
    "LeftMiddleDistal",
    "LeftRingProximal",
    "LeftRingIntermediate",
    "LeftRingDistal",
    "LeftLittleProximal",
    "LeftLittleIntermediate",
    "LeftLittleDistal",
)


CLOAK_SPRING_BONES = (
    "Cloak_Back_01",
    "Cloak_Back_02",
    "Cloak_Back_03",
    "Cloak_L_01",
    "Cloak_L_02",
    "Cloak_R_01",
    "Cloak_R_02",
)


def _smoothstep(e0: float, e1: float, x: float) -> float:
    if abs(e1 - e0) < 1e-8:
        return 1.0 if x >= e1 else 0.0
    t = min(max((x - e0) / (e1 - e0), 0.0), 1.0)
    return t * t * (3.0 - 2.0 * t)


def _smoothstep_np(e0: np.ndarray | float, e1: np.ndarray | float, x: np.ndarray) -> np.ndarray:
    denom = np.maximum(np.abs(e1 - e0), 1e-6)
    t = np.clip((x - e0) / np.where((e1 - e0) >= 0.0, denom, -denom), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def _upscale_rgba_np(arr: np.ndarray, target_h: int, target_w: int) -> np.ndarray:
    h, w = arr.shape[:2]
    if h >= target_h and w >= target_w:
        return arr
    ys = np.linspace(0.0, h - 1.0, target_h, dtype=np.float32)
    xs = np.linspace(0.0, w - 1.0, target_w, dtype=np.float32)
    y0 = np.floor(ys).astype(np.int32)
    x0 = np.floor(xs).astype(np.int32)
    y1 = np.minimum(y0 + 1, h - 1)
    x1 = np.minimum(x0 + 1, w - 1)
    wy = (ys - y0)[:, None, None]
    wx = (xs - x0)[None, :, None]
    top = arr[y0][:, x0] * (1.0 - wx) + arr[y0][:, x1] * wx
    bot = arr[y1][:, x0] * (1.0 - wx) + arr[y1][:, x1] * wx
    return top * (1.0 - wy) + bot * wy


def _sculpt_adult_head_and_parted_hair(
    face_ob: bpy.types.Object,
    hair_ob: bpy.types.Object,
    body_ob: bpy.types.Object,
) -> None:
    """Mature boyish VRoid face into adult Yonko proportions & sculpt 6:4 forehead-exposing spiky crimson hair."""
    face_me = face_ob.data
    n_fv = len(face_me.vertices)
    deltas = [Vector((0.0, 0.0, 0.0)) for _ in range(n_fv)]

    # True 1.86m VRoid_V110 Face Z landmarks: chin=1.569, mouth=1.607, nose=1.640, eyes=1.682, brows=1.710
    for vi, v in enumerate(face_me.vertices):
        co = v.co
        ax = abs(co.x)
        sx = 1.0 if co.x >= 0.0 else -1.0
        dx = dy = dz = 0.0

        # Stronger adult masculine jawline & squared-off chin pad (eliminates boyish V-chin)
        if 1.565 <= co.z <= 1.660 and co.y < 0.032:
            t_jaw = math.sin(math.pi * min(max((co.z - 1.565) / 0.095, 0.0), 1.0))
            if ax > 0.014:
                dx += sx * min(ax * 0.096, 0.0060) * t_jaw
            if co.z <= 1.598 and ax < 0.029 and co.y < -0.038:
                w_chin = (1.0 - ax / 0.029) * _smoothstep(1.598, 1.572, co.z)
                dz -= 0.0014 * w_chin
                dy -= 0.0024 * w_chin
                dx += sx * 0.0032 * (ax / 0.029) * _smoothstep(1.598, 1.574, co.z)

        # Composed, sharper adult Yonko brow ridge & upper-lid contour
        if 1.680 <= co.z <= 1.726 and co.y < -0.052 and ax < 0.062:
            w_brow = math.sin(math.pi * min(max((co.z - 1.680) / 0.046, 0.0), 1.0)) * (1.0 - 0.32 * (ax / 0.062))
            dz -= 0.0028 * w_brow
            dy -= 0.0016 * w_brow

        if abs(dx) > 1e-7 or abs(dy) > 1e-7 or abs(dz) > 1e-7:
            deltas[vi] = Vector((dx, dy, dz))

    # Apply identical delta once to Basis, mesh vertices, and all 123 facial blendshapes
    if face_me.shape_keys and face_me.shape_keys.key_blocks:
        for kb in face_me.shape_keys.key_blocks:
            for vi, dvec in enumerate(deltas):
                if dvec.length_squared > 1e-13:
                    kb.data[vi].co += dvec
        basis_kb = face_me.shape_keys.key_blocks[0]
        for vi, dvec in enumerate(deltas):
            if dvec.length_squared > 1e-13:
                face_me.vertices[vi].co = basis_kb.data[vi].co.copy()
    else:
        for vi, dvec in enumerate(deltas):
            if dvec.length_squared > 1e-13:
                face_me.vertices[vi].co += dvec
    face_me.update()

    # Group Hair001 strand islands (merging tiny 3-4 vert tip caps into their parent strand so 0 detached triangles!)
    hair_me = hair_ob.data
    bm_h = bmesh.new()
    bm_h.from_mesh(hair_me)
    bm_h.verts.ensure_lookup_table()

    visited_h = [False] * len(bm_h.verts)
    raw_islands: List[List[bmesh.types.BMVert]] = []
    for sv in bm_h.verts:
        if visited_h[sv.index]:
            continue
        comp: List[bmesh.types.BMVert] = []
        stack = [sv]
        visited_h[sv.index] = True
        while stack:
            cv = stack.pop()
            comp.append(cv)
            for ed in cv.link_edges:
                ov = ed.other_vert(cv)
                if not visited_h[ov.index]:
                    visited_h[ov.index] = True
                    stack.append(ov)
        raw_islands.append(comp)

    major_islands = [c for c in raw_islands if len(c) > 12]
    minor_islands = [c for c in raw_islands if len(c) <= 12]
    major_Sample = [
        [v.co.copy() for v in c[:: max(len(c) // 16, 1)]] for c in major_islands
    ]
    for mc in minor_islands:
        m_ctr = sum((v.co for v in mc), Vector((0.0, 0.0, 0.0))) / len(mc)
        best_i = min(
            range(len(major_islands)),
            key=lambda idx: min((p - m_ctr).length_squared for p in major_Sample[idx]),
        )
        major_islands[best_i].extend(mc)

    # 6:4 off-center Yonko parting axis (x_part = -0.011m): boldly sweeps center bangs (-0.035..+0.042)
    # outward & upward to expose center forehead, adult brows, and the upper 3 Left-Eye scars (+X)!
    x_part = -0.011
    for isl_idx, isl in enumerate(major_islands):
        ys = [v.co.y for v in isl]
        zs = [v.co.z for v in isl]
        min_y = min(ys)
        min_z = min(zs)
        max_z = max(zs)

        # Measure lower-strand centroid (below crown root) to classify true fall direction of each lock
        low_vs = [v.co for v in isl if v.co.z < 1.765] or [v.co for v in isl]
        cx_low = sum(p.x for p in low_vs) / len(low_vs)
        cy_low = sum(p.y for p in low_vs) / len(low_vs)

        is_front_forehead = (min_y < -0.042) and (abs(cx_low) < 0.082)
        p_sign = 1.0 if cx_low >= x_part else -1.0
        dist_part = abs(cx_low - x_part)
        center_prox = math.exp(-((dist_part / 0.044) ** 2))

        # Deterministic per-lock spike variation so adjacent side/back locks form wild uneven Yonko spikes
        ang_isl = math.atan2(cy_low - 0.015, cx_low)
        spike_var = 0.72 + 0.34 * math.sin(ang_isl * 7.0 + isl_idx * 1.7) + 0.22 * math.cos(ang_isl * 13.0)

        for v in isl:
            co = v.co
            # 1) De-bulb spherical crown bowl top without exposing side temple skin
            if co.z > 1.740:
                t_crown = _smoothstep(1.740, 1.855, co.z)
                co.z -= 0.014 * t_crown
                if abs(co.x) > 0.068 and co.z > 1.760:
                    bell = math.sin(math.pi * min(max((co.z - 1.760) / 0.095, 0.0), 1.0))
                    co.x *= 1.0 - 0.038 * bell

            # 2) Bold 6:4 Yonko curtain parting on front bangs (roots sealed at z>=1.772 -> 0 dark apex gap!)
            if is_front_forehead:
                span_z = max(max_z - min_z, 0.030)
                t_strand = min(max((max_z - co.z) / span_z, 0.0), 1.0)
                t_world = _smoothstep(1.772, 1.678, co.z)
                t_eff = (t_strand ** 0.72) * t_world

                # Asymmetric 6:4 sweep: +X side sweeps past +0.046m to expose center forehead, brows & 3 scar tops!
                base_sweep = (0.052 if p_sign > 0 else 0.040) * center_prox + 0.009
                dx_part = p_sign * base_sweep * t_eff
                dz_lift = (0.017 * center_prox + 0.005) * (t_eff ** 0.92)
                x_after = abs(co.x + dx_part)
                temple_wrap_y = 0.018 * _smoothstep(0.045, 0.088, x_after) * t_eff - 0.004 * math.sin(t_eff * math.pi) * center_prox

                co.x += dx_part
                co.z += dz_lift
                co.y += temple_wrap_y

            # 3) Break round bob-cut inward curl -> lengthen & flare side/back locks into wild jagged Yonko spikes!
            if co.z < 1.745 and (abs(cx_low) > 0.044 or cy_low > -0.012):
                t_low = _smoothstep(1.745, 1.615, co.z)
                rad_xy = math.hypot(co.x, co.y - 0.015)
                if rad_xy > 1e-4:
                    ux, uy = co.x / rad_xy, (co.y - 0.015) / rad_xy
                else:
                    ux, uy = (1.0 if co.x >= 0 else -1.0), 0.0

                is_side_frame = (cy_low < 0.055) and (abs(cx_low) > 0.046)
                drop_z = (0.048 if is_side_frame else 0.036) * spike_var * (t_low ** 1.05)
                out_kick = (0.026 if is_side_frame else 0.018) * spike_var * (t_low ** 1.15)

                # Keep lower back hair neatly above cloak shawl collar (collar tops at z~1.594 at y>0.08)
                if co.y > 0.068 and (co.z - drop_z) < 1.602:
                    drop_z = max(0.0, co.z - 1.602)
                    out_kick *= 0.45

                co.z -= drop_z
                co.x += ux * out_kick
                co.y += uy * out_kick * (0.55 if co.y > 0.05 else 0.80)

    bmesh.ops.recalc_face_normals(bm_h, faces=bm_h.faces)
    bm_h.to_mesh(hair_me)
    bm_h.free()
    hair_me.update()

    # Taper Body HairBack shell to match jagged side/nape silhouette without touching cloak collar
    hair_back_slot = next((i for i, ms in enumerate(body_ob.material_slots) if ms.material and "HAIR" in ms.material.name), -1)
    if hair_back_slot >= 0:
        hb_verts = {vi for p in body_ob.data.polygons if p.material_index == hair_back_slot for vi in p.vertices}
        for vi in hb_verts:
            v = body_ob.data.vertices[vi]
            if v.co.z > 1.730 and abs(v.co.x) > 0.055:
                v.co.x *= 0.94
            if v.co.z < 1.690 and abs(v.co.x) > 0.055 and v.co.y < 0.065:
                t_hb = _smoothstep(1.690, 1.585, v.co.z)
                v.co.z -= 0.022 * t_hb
                v.co.x += (1.0 if v.co.x >= 0.0 else -1.0) * 0.010 * t_hb
        body_ob.data.update()


def _grade_crimson_hair(pil_img: Image.Image) -> Image.Image:
    arr = np.asarray(pil_img.convert("RGBA"), dtype=np.float32) / 255.0
    rgb, alpha = arr[..., :3], arr[..., 3:4]
    lum = 0.299 * rgb[..., 0] + 0.587 * rgb[..., 1] + 0.114 * rgb[..., 2]
    p10, p95 = float(np.percentile(lum, 10)), float(np.percentile(lum, 95))
    t = np.clip((lum - p10) / max(p95 - p10, 0.12), 0.0, 1.0)

    c_dark = np.array([0.23, 0.032, 0.048], dtype=np.float32)   # Rich deep wine root/crevice
    c_mid = np.array([0.685, 0.105, 0.128], dtype=np.float32)   # Mature Yonko Crimson #AF1B21
    c_hi = np.array([0.86, 0.21, 0.22], dtype=np.float32)       # Crisp strand highlight

    low_m = (t < 0.55)[..., None]
    s_lo = np.clip(t / 0.55, 0.0, 1.0)[..., None]
    s_hi = np.clip((t - 0.55) / 0.45, 0.0, 1.0)[..., None]
    graded = np.where(low_m, c_dark * (1.0 - s_lo) + c_mid * s_lo, c_mid * (1.0 - s_hi) + c_hi * s_hi)

    # Deeper crown root shading -> vibrant tips
    v_grad = np.linspace(0.82, 1.04, arr.shape[0], dtype=np.float32)[:, None, None]
    out = np.concatenate([np.clip(graded * v_grad, 0.0, 1.0), alpha], axis=-1)
    return Image.fromarray(np.clip(out * 255.0 + 0.5, 0.0, 255.0).astype(np.uint8), mode="RGBA")


def _grade_shanks_skin_and_scars(face_ob: bpy.types.Object, body_ob: bpy.types.Object) -> Tuple[bpy.types.Image, bpy.types.Image]:
    face_slot = next(i for i, ms in enumerate(face_ob.material_slots) if ms.material and "Face_00_SKIN" in ms.material.name)
    iris_slot = next(i for i, ms in enumerate(face_ob.material_slots) if ms.material and "EyeIris" in ms.material.name)
    body_slot = next(i for i, ms in enumerate(body_ob.material_slots) if ms.material and "Body_00_SKIN" in ms.material.name)

    face_pil = blender_image_to_pil(find_material_image(face_ob.material_slots[face_slot].material))
    body_pil = blender_image_to_pil(find_material_image(body_ob.material_slots[body_slot].material))

    def apply_pirate_tan(im: Image.Image, force_opaque: bool, target_res: int = 2048) -> np.ndarray:
        a = np.asarray(im.convert("RGBA"), dtype=np.float32) / 255.0
        a = _upscale_rgba_np(a, target_res, target_res)
        rgb = a[..., :3]
        if force_opaque:
            valid = a[..., 3] > 0.5
            if np.any(valid):
                med = np.median(rgb[valid], axis=0)
                rgb = np.where(valid[..., None], rgb, med)
            a[..., 3] = 1.0
        # Mature sun-weathered bronze-warm pirate skin tone
        rgb = np.power(np.clip(rgb, 0.0, 1.0), 1.11) * np.array([0.965, 0.828, 0.722], dtype=np.float32)
        a[..., :3] = np.clip(rgb, 0.0, 1.0)
        return a

    f_arr = apply_pirate_tan(face_pil, force_opaque=True, target_res=2048)
    b_arr = apply_pirate_tan(body_pil, force_opaque=True, target_res=2048)

    # Locate anatomical Left Eye (+X), Nose tip, and Chin directly from matured Face mesh
    iris_verts: List[Vector] = []
    face_me = face_ob.data
    for poly in face_me.polygons:
        if poly.material_index == iris_slot:
            for vi in poly.vertices:
                co = face_me.vertices[vi].co
                if co.x > 0.005:
                    iris_verts.append(co.copy())
    eye_cx = float(np.mean([v.x for v in iris_verts]))
    eye_cz = float(np.mean([v.z for v in iris_verts]))

    front_face_verts = [v.co for v in face_me.vertices if abs(v.co.x) < 0.032 and v.co.y < -0.035]
    chin_z = min(v.z for v in front_face_verts)
    # True 1.86m nose tip lies ~4.2cm below eye_cz (~1.640m); mouth slit lies ~53% from chin to nose (~1.607m)
    nose_v = min(
        (v.co for v in face_me.vertices if abs(v.co.x) < 0.018 and (eye_cz - 0.062) <= v.co.z <= (eye_cz - 0.016)),
        key=lambda c: c.y,
    )
    nose_z = float(nose_v.z)
    mouth_z = chin_z + 0.53 * (nose_z - chin_z)

    # Rasterize full front/side face onto 2048x2048 Face_00_SKIN UV for scars, adult contours & rugged stubble
    fh, fw = f_arr.shape[:2]
    pos_map, cov = rasterize_triangles_3d_to_uv(
        face_me,
        face_slot,
        fw,
        fh,
        lambda v, n: v.y < 0.018 and (chin_z - 0.014) <= v.z <= (eye_cz + 0.085),
    )
    px = pos_map[..., 0]
    py = pos_map[..., 1]
    pz = pos_map[..., 2]
    apx = np.abs(px)

    # 1) Subtle adult masculine facial plane shading (brow ridge, nose bridge, cheekbone hollows)
    brow_shade = np.exp(-(((pz - (eye_cz + 0.021)) / 0.0075) ** 2)) * (apx < 0.054) * (py < -0.055) * cov * 0.088
    nose_side = np.exp(-(((apx - 0.0085) / 0.0042) ** 2)) * ((pz > nose_z - 0.004) & (pz < eye_cz + 0.010)) * (py < -0.065) * cov * 0.075
    cheek_hollow = (
        np.exp(-(((apx - 0.046) / 0.013) ** 2))
        * np.exp(-(((pz - (mouth_z + 0.014)) / 0.018) ** 2))
        * (py < -0.035)
        * cov
        * 0.070
    )
    plane_shadow = np.clip(brow_shade + nose_side + cheek_hollow, 0.0, 0.16)[..., None]
    f_arr[..., :3] *= 1.0 - plane_shadow * np.array([0.85, 1.05, 1.15], dtype=np.float32)

    # 2) High-Visibility Adult Yonko Stubble (2.5x clearer dark-umber shadow band + 3D coarse bristle dots!)
    front_jaw_mask = cov & (py < -0.004)
    # Philtrum / upper-lip mustache stubble (strictly between upper lip and subnasale!)
    must_zc = (mouth_z + 0.0125) - 0.18 * apx
    must_env = (
        np.exp(-(((pz - must_zc) / 0.0056) ** 2))
        * _smoothstep_np(0.028, 0.016, apx)
        * _smoothstep_np(mouth_z + 0.0038, mouth_z + 0.0070, pz)
        * _smoothstep_np(nose_z - 0.0070, nose_z - 0.0120, pz)
        * (1.0 - 0.18 * np.exp(-((px / 0.0032) ** 2)))
        * (py < -0.058)
    )
    # Chin tip & goatee pad + under-lip soul patch
    chin_env = (
        _smoothstep_np(mouth_z - 0.008, mouth_z - 0.016, pz)
        * _smoothstep_np(chin_z - 0.006, chin_z + 0.002, pz)
        * _smoothstep_np(0.036, 0.018, apx)
        * (py < -0.028)
    )
    soul_env = (
        np.exp(-((px / 0.0062) ** 2))
        * np.exp(-(((pz - (mouth_z - 0.0090)) / 0.0048) ** 2))
        * (py < -0.058)
    )
    # Mandible / lower jawline stubble band (visible in closeup, front, and side angles!)
    jaw_line_z = chin_z + 0.0035 + 0.56 * apx
    jaw_env = (
        np.exp(-(((pz - jaw_line_z) / 0.0120) ** 2))
        * _smoothstep_np(0.014, 0.026, apx)
        * _smoothstep_np(0.076, 0.052, apx)
    )

    stubble_env = np.clip(
        np.maximum.reduce([must_env * 0.96, chin_env * 1.00, soul_env * 0.95, jaw_env * 0.86]),
        0.0,
        1.0,
    ) * front_jaw_mask

    m_stub = stubble_env > 0.015
    if np.any(m_stub):
        env_s = stubble_env[m_stub]
        sx_p = px[m_stub]
        sz_p = pz[m_stub]

        # Layer A: Natural masculine 5-o'clock dark-umber shadow band
        band_col = np.array([0.205, 0.155, 0.142], dtype=np.float32)
        band_w = (env_s * 0.40)[:, None]
        rgb_sub = f_arr[m_stub, :3]
        rgb_sub = rgb_sub * (1.0 - band_w) + band_col[None, :] * band_w

        # Layer B: Mipmap-proof 3D cellular coarse dark-brown/black stubble bristles (~3-4 UV px per follicle)
        gx = sx_p / 0.00112
        gz = sz_p / 0.00155
        ix0 = np.floor(gx).astype(np.int32)
        iz0 = np.floor(gz).astype(np.int32)
        best_dot = np.zeros_like(env_s)
        for ox in (-1, 0, 1):
            for oz in (-1, 0, 1):
                cx_i = (ix0 + ox).astype(np.float32)
                cz_i = (iz0 + oz).astype(np.float32)
                h1 = np.mod(np.sin(cx_i * 127.1 + cz_i * 311.7) * 43758.5453, 1.0)
                h2 = np.mod(np.sin(cx_i * 269.5 + cz_i * 183.3) * 28461.7123, 1.0)
                h3 = np.mod(np.sin(cx_i * 419.2 + cz_i * 97.1) * 19384.3197, 1.0)
                active = h3 > 0.18
                fx_c = cx_i + 0.16 + 0.68 * h1
                fz_c = cz_i + 0.16 + 0.68 * h2
                rad_b = 0.27 + 0.11 * h3
                d_b = np.hypot((gx - fx_c) / rad_b, (gz - fz_c) / (rad_b * 1.25))
                dot_v = _smoothstep_np(1.05, 0.26, d_b) * (0.65 + 0.35 * h1) * active
                best_dot = np.maximum(best_dot, dot_v)

        dot_col = np.array([0.105, 0.070, 0.062], dtype=np.float32)
        dot_w = ((env_s ** 0.75) * best_dot * 0.60)[:, None]
        rgb_sub = rgb_sub * (1.0 - dot_w) + dot_col[None, :] * dot_w
        f_arr[m_stub, :3] = np.clip(rgb_sub, 0.0, 1.0)

    # 3) Iconic 3 parallel diagonal scars across Shanks's Left Eye (+X, top exposed by 6:4 hair parting!)
    z_top = eye_cz + 0.052
    z_bot = eye_cz - 0.054
    in_span = (
        cov
        & (px > 0.004)
        & (py < -0.025)
        & (pz >= z_bot)
        & (pz <= z_top)
        & ~((pz > eye_cz - 0.011) & (pz < eye_cz + 0.012))
    )
    scar_col = np.array([0.44, 0.135, 0.125], dtype=np.float32)
    rim_col = np.array([0.76, 0.54, 0.46], dtype=np.float32)
    for x_off in (-0.0092, 0.0, 0.0092):
        line_x = (eye_cx + x_off) + 0.14 * (pz - eye_cz)
        dist = np.abs(px - line_x)
        t_tip = np.minimum((pz - z_bot) / 0.014, (z_top - pz) / 0.014)
        half_w = 0.0021 * np.clip(t_tip, 0.15, 1.0)
        core_w = _smoothstep_np(half_w + 0.0005, half_w * 0.25, dist) * in_span
        rim_w = np.clip(1.0 - np.abs(dist - half_w * 1.15) / 0.0011, 0.0, 1.0) * in_span * 0.32
        f_arr[..., :3] = f_arr[..., :3] * (1.0 - rim_w[..., None]) + rim_col * rim_w[..., None]
        f_arr[..., :3] = f_arr[..., :3] * (1.0 - 0.88 * core_w[..., None]) + scar_col * (0.88 * core_w[..., None])

    # 4) Masculine chest & clavicle definition aligned to true 1.86m upper-chest V-neck opening
    bh, bw = b_arr.shape[:2]
    b_pos, b_cov = rasterize_triangles_3d_to_uv(
        body_ob.data,
        body_slot,
        bw,
        bh,
        lambda v, n: 1.24 <= v.z <= 1.58 and v.y < -0.01 and abs(v.x) < 0.18,
    )
    bx, bz = b_pos[..., 0], b_pos[..., 2]
    abx = np.abs(bx)
    sternum = np.exp(-((bx / 0.0072) ** 2)) * ((bz > 1.28) & (bz < 1.51)) * b_cov * 0.16
    pec_line = np.exp(-(((bz - (1.358 + 0.12 * abx)) / 0.0088) ** 2)) * ((abx > 0.014) & (abx < 0.126)) * b_cov * 0.17
    clavicle = np.exp(-(((bz - (1.498 + 0.07 * abx)) / 0.0068) ** 2)) * ((abx > 0.020) & (abx < 0.118)) * b_cov * 0.12
    shade = np.clip(sternum + pec_line + clavicle, 0.0, 0.24)[..., None]
    b_arr[..., :3] *= 1.0 - shade * np.array([0.84, 1.04, 1.14], dtype=np.float32)

    f_img = pil_to_blender_image(Image.fromarray(np.clip(f_arr * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA"), "Shanks_FaceSkin_Tex")
    b_img = pil_to_blender_image(Image.fromarray(np.clip(b_arr * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA"), "Shanks_BodySkin_Tex")
    return f_img, b_img


def _thicken_adult_brows(brow_pil: Image.Image) -> Image.Image:
    """Thicken paper-thin VRoid eyebrow alpha into bold, mature Yonko brows."""
    a = np.asarray(brow_pil.convert("RGBA"), dtype=np.float32) / 255.0
    alpha = a[..., 3]
    # Vertical + slight horizontal morphological dilation with soft anti-aliased falloff
    dil = alpha.copy()
    for dy in (-3, -2, -1, 1, 2, 3):
        w_y = 0.92 if abs(dy) <= 1 else (0.72 if abs(dy) == 2 else 0.42)
        shifted = np.roll(alpha, dy, axis=0)
        if dy > 0:
            shifted[:dy, :] = 0.0
        else:
            shifted[dy:, :] = 0.0
        dil = np.maximum(dil, shifted * w_y)
    for dx in (-1, 1):
        shifted = np.roll(dil, dx, axis=1)
        dil = np.maximum(dil, shifted * 0.85)
    a[..., 0] = 0.24
    a[..., 1] = 0.048
    a[..., 2] = 0.058
    a[..., 3] = np.clip(dil * 1.18, 0.0, 1.0)
    return Image.fromarray(np.clip(a * 255.0 + 0.5, 0.0, 255.0).astype(np.uint8), "RGBA")


def _ensure_cloak_spring_bones(arm_obj: bpy.types.Object) -> None:
    """Create dedicated 3-stage center + 2-stage L/R Yonko Cloak SpringBone chains parented to UpperChest."""
    add_bone_chain(
        arm_obj,
        "UpperChest",
        [
            ("Cloak_Back_01", (0.0, 0.17, 1.45), (0.0, 0.21, 1.08)),
            ("Cloak_Back_02", (0.0, 0.21, 1.08), (0.0, 0.26, 0.70)),
            ("Cloak_Back_03", (0.0, 0.26, 0.70), (0.0, 0.31, 0.33)),
        ],
    )
    add_bone_chain(
        arm_obj,
        "UpperChest",
        [
            ("Cloak_L_01", (0.22, 0.09, 1.44), (0.29, 0.14, 0.88)),
            ("Cloak_L_02", (0.29, 0.14, 0.88), (0.36, 0.19, 0.35)),
        ],
    )
    add_bone_chain(
        arm_obj,
        "UpperChest",
        [
            ("Cloak_R_01", (-0.22, 0.12, 1.44), (-0.29, 0.16, 0.88)),
            ("Cloak_R_02", (-0.29, 0.16, 0.88), (-0.36, 0.21, 0.35)),
        ],
    )


def _v_neck_half_width(z: float | np.ndarray) -> float | np.ndarray:
    """Natural curved One Piece pirate shirt V-neck opening from chest-mid (1.318m) to neck collar (1.562m)."""
    t = np.clip((z - 1.318) / 0.244, 0.0, 1.12)
    return 0.0035 + 0.076 * (0.38 * np.power(t, 0.78) + 0.62 * np.power(t, 1.55))


def _build_shirt_lapel_trim(arm_obj: bpy.types.Object, body_ob: bpy.types.Object, tops_slot: int) -> bpy.types.Object:
    """Build soft folded pirate-shirt turn-down collar & chest-mid placket lapels (0% UV staircase)."""
    lapel_mat = make_pbr_mat("Shanks_Tops_Lapel", (0.90, 0.89, 0.86, 1.0), roughness=0.84)

    # Sample actual +0.6cm-expanded Tops shirt surface so lapels hug the shirt with 0mm gap
    tops_v_idx = {vi for p in body_ob.data.polygons if p.material_index == tops_slot for vi in p.vertices}
    shirt_verts = np.array(
        [
            (body_ob.data.vertices[vi].co.x, body_ob.data.vertices[vi].co.y, body_ob.data.vertices[vi].co.z)
            for vi in tops_v_idx
            if 1.24 <= body_ob.data.vertices[vi].co.z <= 1.58 and abs(body_ob.data.vertices[vi].co.x) <= 0.19
        ],
        dtype=np.float32,
    )

    def sample_shirt_front_y(xq: float, zq: float) -> float:
        m = (np.abs(shirt_verts[:, 0] - xq) < 0.026) & (np.abs(shirt_verts[:, 2] - zq) < 0.026) & (shirt_verts[:, 1] < 0.020)
        if np.any(m):
            return float(np.min(shirt_verts[m, 1]))
        return -0.115

    # Trace continuous U-shaped collar & lapel path: chest-mid placket (1.308m) -> Right neck -> Back nape -> Left neck -> chest-mid
    stations: List[Tuple[Vector, Vector, float, float]] = []  # (inner_pt, outer_dir, lapel_width, roll_lift)
    z_front = np.linspace(1.308, 1.548, 17)

    # Smooth sampled chest Y across Z stations so lapel inner edge has 0 polygon-stepping waviness!
    raw_yr = np.array([sample_shirt_front_y(-float(_v_neck_half_width(float(zv))), float(zv)) for zv in z_front], dtype=np.float32)
    raw_yl = np.array([sample_shirt_front_y(float(_v_neck_half_width(float(zv))), float(zv)) for zv in z_front], dtype=np.float32)
    sm_yr, sm_yl = raw_yr.copy(), raw_yl.copy()
    for _ in range(4):
        sm_yr[1:-1] = 0.25 * sm_yr[:-2] + 0.50 * sm_yr[1:-1] + 0.25 * sm_yr[2:]
        sm_yl[1:-1] = 0.25 * sm_yl[:-2] + 0.50 * sm_yl[1:-1] + 0.25 * sm_yl[2:]
    sm_yr = np.minimum(sm_yr, raw_yr) - 0.0018
    sm_yl = np.minimum(sm_yl, raw_yl) - 0.0018

    # Right lapel ascending (-X): flares from neat 1.0cm mid-chest placket into soft 3.3cm turn-down pirate collar wing!
    for idx_z, zv in enumerate(z_front):
        zf = float(zv)
        hw = float(_v_neck_half_width(zf))
        xv = -hw
        yv = float(sm_yr[idx_z])
        collar_wing = math.sin(math.pi * min(max((zf - 1.335) / 0.225, 0.0), 0.86))
        w_lap = 0.0100 + 0.0230 * (collar_wing ** 1.15)
        roll_h = 0.0014 + 0.0020 * collar_wing
        dy_slope = 0.22 + 0.20 * _smoothstep(1.38, 1.53, zf)
        out_dir = Vector((-0.94, dy_slope, -0.12 + 0.20 * _smoothstep(1.44, 1.55, zf))).normalized()
        stations.append((Vector((xv, yv, zf)), out_dir, w_lap, roll_h))

    # Back-of-neck open collar arc (-X -> +Y -> +X) tucked cleanly inside Yonko cloak shawl collar
    for bi in range(1, 8):
        u_b = bi / 8.0
        ang_c = math.pi * (1.0 - u_b)
        xv = 0.078 * math.cos(ang_c)
        yv = 0.018 + 0.058 * math.sin(ang_c)
        zv = 1.552 + 0.008 * math.sin(math.pi * u_b)
        out_dir = Vector((math.cos(ang_c) * 0.88, math.sin(ang_c) * 0.88, -0.28)).normalized()
        stations.append((Vector((xv, yv, zv)), out_dir, 0.021, 0.0022))

    # Left lapel descending (+X)
    for idx_z in range(len(z_front) - 1, -1, -1):
        zf = float(z_front[idx_z])
        hw = float(_v_neck_half_width(zf))
        xv = hw
        yv = float(sm_yl[idx_z])
        collar_wing = math.sin(math.pi * min(max((zf - 1.335) / 0.225, 0.0), 0.86))
        w_lap = 0.0100 + 0.0230 * (collar_wing ** 1.15)
        roll_h = 0.0014 + 0.0020 * collar_wing
        dy_slope = 0.22 + 0.20 * _smoothstep(1.38, 1.53, zf)
        out_dir = Vector((0.94, dy_slope, -0.12 + 0.20 * _smoothstep(1.44, 1.55, zf))).normalized()
        stations.append((Vector((xv, yv, zf)), out_dir, w_lap, roll_h))

    bm = bmesh.new()
    uv_lay = bm.loops.layers.uv.new("UVMap")
    prof_rows: List[List[bmesh.types.BMVert]] = []
    for p_in, out_d, wid, roll_h in stations:
        n_lift = Vector((out_d.x * 0.22, -0.92 if p_in.y < 0.01 else 0.92, 0.16)).normalized()
        v0 = bm.verts.new(p_in + out_d * (-0.0015) + n_lift * (-0.0008))
        v1 = bm.verts.new(p_in + out_d * (wid * 0.42) + n_lift * roll_h)
        v2 = bm.verts.new(p_in + out_d * wid + n_lift * 0.0004)
        prof_rows.append([v0, v1, v2])

    n_st = len(prof_rows)
    for si in range(n_st - 1):
        v_a, v_b = si / max(n_st - 1, 1), (si + 1) / max(n_st - 1, 1)
        for pi in range(2):
            f = bm.faces.new((prof_rows[si][pi], prof_rows[si][pi + 1], prof_rows[si + 1][pi + 1], prof_rows[si + 1][pi]))
            for lp, uv in zip(f.loops, ((pi * 0.5, v_a), ((pi + 1) * 0.5, v_a), ((pi + 1) * 0.5, v_b), (pi * 0.5, v_b))):
                lp[uv_lay].uv = uv

    lapel_ob = create_rigged_mesh_object("Shanks_ShirtLapel", bm, [lapel_mat], arm_obj)
    sol = lapel_ob.modifiers.new(name="Solidify", type="SOLIDIFY")
    sol.thickness = 0.0020
    sol.offset = -1.0
    bpy.ops.object.select_all(action="DESELECT")
    lapel_ob.select_set(True)
    bpy.context.view_layer.objects.active = lapel_ob
    with bpy.context.temp_override(object=lapel_ob, active_object=lapel_ob, selected_objects=[lapel_ob], selected_editable_objects=[lapel_ob]):
        bpy.ops.object.modifier_apply(modifier=sol.name)
    transfer_weights_from_body(body_ob, lapel_ob)
    return lapel_ob


def _style_shanks_clothes_and_amputate(arm_obj: bpy.types.Object, body_ob: bpy.types.Object, face_ob: bpy.types.Object) -> None:
    _ = face_ob
    tops_slot = next(i for i, ms in enumerate(body_ob.material_slots) if ms.material and "Tops" in ms.material.name)
    bot_slot = next(i for i, ms in enumerate(body_ob.material_slots) if ms.material and "Bottoms" in ms.material.name)
    shoe_slot = next(i for i, ms in enumerate(body_ob.material_slots) if ms.material and "Shoes" in ms.material.name)

    # 1. Maturate chest/shoulders +8% and shift arm bones identically
    dx_arm = 0.0128
    shift_arm_bones_x(arm_obj, dx_arm)
    for v in body_ob.data.vertices:
        vz = v.co.z
        if vz > 1.06:
            ax = abs(v.co.x)
            sx = 1.0 if v.co.x >= 0.0 else -1.0
            t_z = math.sin(math.pi * min(max((vz - 1.06) / 0.50, 0.0), 1.0))
            if ax > 0.165 and vz > 1.32:
                v.co.x += sx * dx_arm
            else:
                v.co.x += sx * min(ax * 0.085, dx_arm) * t_z
            if 1.24 <= vz <= 1.50 and ax < 0.15 and v.co.y < 0.0:
                v.co.y *= 1.0 + 0.065 * math.sin(math.pi * (vz - 1.24) / 0.26)

    # Expand upper shirt (Tops) vertices outward by +0.62cm over shoulders/collarbone (seals left-shoulder skin 100%!)
    # and relax stiff upward T-pose bell-cuff flare on outer right short sleeve (x < -0.255)
    tops_v_set = {vi for p in body_ob.data.polygons if p.material_index == tops_slot for vi in p.vertices}
    for vi in tops_v_set:
        v = body_ob.data.vertices[vi]
        if v.co.z > 1.33 and v.co.x > -0.245:
            w_up = _smoothstep(1.33, 1.45, v.co.z) * _smoothstep(-0.245, -0.185, v.co.x)
            rad_dir = Vector((v.co.x * 0.55, v.co.y - 0.015, max(v.co.z - 1.41, 0.02) * 1.15))
            if rad_dir.length > 1e-5:
                v.co += rad_dir.normalized() * (0.0062 * w_up)
        if v.co.x < -0.245 and v.co.z > 1.472:
            t_cuff = _smoothstep(-0.245, -0.325, v.co.x)
            v.co.z -= 0.52 * (v.co.z - 1.472) * t_cuff
    body_ob.data.update()

    # 2. Grade 2048x2048 Anti-Aliased Chest-Mid Pirate Shirt, Dark Navy Trousers, and Boots textures
    tops_pil = blender_image_to_pil(find_material_image(body_ob.material_slots[tops_slot].material))
    t_arr = _upscale_rgba_np(np.asarray(tops_pil.convert("RGBA"), dtype=np.float32) / 255.0, 2048, 2048)
    th, tw = t_arr.shape[:2]
    orig_alpha = t_arr[..., 3]
    raw_lum = 0.299 * t_arr[..., 0] + 0.587 * t_arr[..., 1] + 0.114 * t_arr[..., 2]
    t_lum = np.where(orig_alpha > 0.55, np.maximum(raw_lum, 0.78), 0.90)
    t_shade = np.clip(0.82 + 0.16 * ((t_lum - 0.55) / 0.40), 0.84, 0.96)
    t_arr[..., 0] = t_shade * 0.96
    t_arr[..., 1] = t_shade * 0.95
    t_arr[..., 2] = t_shade * 0.92

    t_pos, t_cov = rasterize_triangles_3d_to_uv(body_ob.data, tops_slot, tw, th, lambda v, n: True)
    tx, ty, tz = t_pos[..., 0], t_pos[..., 1], t_pos[..., 2]
    # Natural curved pirate neckline opening only down to chest-mid (z=1.318m), buttoned placket below!
    v_width = _v_neck_half_width(tz)
    y_cut_limit = np.where(tz > 1.485, 0.032, -0.008)
    in_v_zone = t_cov & (tz > 1.316) & (ty < y_cut_limit)
    sdf_v = np.abs(tx) - v_width
    alpha_v = _smoothstep_np(-0.0016, 0.0016, sdf_v)
    seam_tint = 1.0 - 0.05 * np.exp(-(((sdf_v - 0.006) / 0.004) ** 2)) * in_v_zone
    # Subtle tailored front placket fold below chest-mid (1.08m..1.318m)
    placket_fold = (
        0.048
        * np.exp(-(((tx - 0.005) / 0.0026) ** 2))
        * (t_cov & (tz >= 1.08) & (tz <= 1.320) & (ty < -0.04))
    )
    t_arr[..., :3] *= (seam_tint - placket_fold)[..., None]
    base_shirt_alpha = np.where(t_cov & (tz >= 0.96), 1.0, orig_alpha)
    t_arr[..., 3] = np.where(in_v_zone, base_shirt_alpha * alpha_v, base_shirt_alpha)
    tops_img = pil_to_blender_image(Image.fromarray(np.clip(t_arr * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA"), "Shanks_Tops_Tex")
    upgrade_vroid_material_to_pbr(body_ob.material_slots[tops_slot].material, "Shanks_Tops", image_override=tops_img, alpha_mode="MASK", roughness=0.84)

    # Full-length Dark Navy Trousers
    bot_pil = blender_image_to_pil(find_material_image(body_ob.material_slots[bot_slot].material))
    b_arr = np.asarray(bot_pil.convert("RGBA"), dtype=np.float32) / 255.0
    b_lum = 0.299 * b_arr[..., 0] + 0.587 * b_arr[..., 1] + 0.114 * b_arr[..., 2]
    f_sh = np.clip(0.65 + 0.55 * b_lum, 0.55, 1.15)[..., None]
    b_arr[..., :3] = np.clip(np.array([0.11, 0.14, 0.21], dtype=np.float32) * f_sh, 0.0, 1.0)
    b_arr[..., 3] = 1.0
    bot_img = pil_to_blender_image(Image.fromarray(np.clip(b_arr * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA"), "Shanks_Bottoms_Tex")
    upgrade_vroid_material_to_pbr(body_ob.material_slots[bot_slot].material, "Shanks_Bottoms", image_override=bot_img, alpha_mode="OPAQUE", roughness=0.82)

    shoe_pil = blender_image_to_pil(find_material_image(body_ob.material_slots[shoe_slot].material))
    s_arr = np.asarray(shoe_pil.convert("RGBA"), dtype=np.float32) / 255.0
    s_lum = (0.3 * s_arr[..., 0] + 0.6 * s_arr[..., 1] + 0.1 * s_arr[..., 2])[..., None]
    s_arr[..., :3] = np.clip(np.array([0.15, 0.11, 0.095], dtype=np.float32) * (0.65 + 0.6 * s_lum), 0.0, 1.0)
    s_arr[..., 3] = 1.0
    shoe_img = pil_to_blender_image(Image.fromarray(np.clip(s_arr * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA"), "Shanks_Shoes_Tex")
    upgrade_vroid_material_to_pbr(body_ob.material_slots[shoe_slot].material, "Shanks_Shoes", image_override=shoe_img, alpha_mode="OPAQUE", roughness=0.62)

    # Build soft folded linen pirate-shirt collar lapels conforming to +0.6cm expanded shirt
    _build_shirt_lapel_trim(arm_obj, body_ob, tops_slot)

    # 3. Left Arm Amputation (+X side) + Gravity-Draped Empty Left Sleeve (-Z downward, 0% shoulder skin hole!)
    skin_slot = next(i for i, ms in enumerate(body_ob.material_slots) if ms.material and "SKIN" in ms.material.name)
    bm = bmesh.new()
    bm.from_mesh(body_ob.data)
    uv_lay = bm.loops.layers.uv.active

    # Delete hidden left-shoulder/arm skin past x=0.112 (well outside hw_max=0.079 -> 0% left shoulder skin poke!),
    # excess outer T-pose sleeve past x=0.284, and covered lower-leg skin
    del_verts = [
        v for v in bm.verts
        if (v.co.x > 0.112 and v.co.z > 1.24 and len(v.link_faces) > 0 and all(f.material_index == skin_slot for f in v.link_faces))
        or (v.co.x > 0.284 and v.co.z > 1.24 and any(f.material_index == tops_slot for f in v.link_faces))
        or (0.09 <= v.co.z <= 0.99 and len(v.link_faces) > 0 and all(f.material_index == skin_slot for f in v.link_faces))
    ]
    if del_verts:
        bmesh.ops.delete(bm, geom=del_verts, context="VERTS")

    # Keep full rounded left shirt shoulder cap (x <= 0.200) intact at true 1.86m shoulder height (z=1.482),
    # then drape empty sleeve (x > 0.200) straight DOWN (-Z) inside cloak!
    sleeve_verts = [
        v for v in bm.verts
        if v.co.x > 0.200 and v.co.z > 1.24 and any(f.material_index == tops_slot for f in v.link_faces)
    ]
    for v in sleeve_verts:
        xo, yo, zo = v.co.x, v.co.y, v.co.z
        s = min(max((xo - 0.200) / (0.284 - 0.200), 0.0), 1.0)
        dz_rel = zo - 1.482
        dy_rel = yo - 0.020
        v.co.x = 0.200 + 0.016 * math.sin(s * math.pi * 0.50) + max(dz_rel, -0.04) * 0.08 * (1.0 - 0.80 * s)
        v.co.y = 0.020 + dy_rel * (1.0 - 0.52 * s) + 0.004 * math.sin(s * math.pi)
        v.co.z = (1.482 + dz_rel * (1.0 - 0.72 * s)) - 0.175 * (s ** 1.08)

    # Seal bottom boundary of the downward-hanging empty sleeve into a flat creased hem
    cuff_edges = [
        e for e in bm.edges
        if e.is_boundary
        and e.verts[0].co.x > 0.190
        and 1.22 <= e.verts[0].co.z <= 1.42
        and any(f.material_index == tops_slot for f in e.link_faces)
    ]
    if cuff_edges:
        cuff_verts = list({v for e in cuff_edges for v in e.verts})
        ctr = sum((v.co for v in cuff_verts), Vector((0.0, 0.0, 0.0))) / len(cuff_verts)
        for cv in cuff_verts:
            cv.co.y = ctr.y + (cv.co.y - ctr.y) * 0.45
        tip_v = bm.verts.new(Vector((ctr.x - 0.003, ctr.y, ctr.z - 0.010)))
        for e in cuff_edges:
            try:
                nf = bm.faces.new((e.verts[0], e.verts[1], tip_v))
                nf.material_index = tops_slot
                nf.smooth = True
                if uv_lay is not None:
                    for lp in nf.loops:
                        lp[uv_lay].uv = (0.5, 0.5)
            except ValueError:
                pass

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(body_ob.data)
    bm.free()
    body_ob.data.update()

    # Guarantee 0 vertices weighted to LeftLowerArm / LeftHand / LeftFingers
    uc_vg = body_ob.vertex_groups.get("UpperChest") or body_ob.vertex_groups.new(name="UpperChest")
    cl_l1_vg = body_ob.vertex_groups.get("Cloak_L_01") or body_ob.vertex_groups.new(name="Cloak_L_01")
    for b_amp in LEFT_AMPUTATED_BONES:
        vg = body_ob.vertex_groups.get(b_amp)
        if vg is not None:
            body_ob.vertex_groups.remove(vg)

    # Bind gravity-draped empty left sleeve to UpperChest + Cloak_L_01 so it hangs calmly & sways with cloak physics
    tops_poly_verts = {
        vi for p in body_ob.data.polygons if p.material_index == tops_slot for vi in p.vertices
    }
    draped_indices = [
        vi for vi in tops_poly_verts
        if body_ob.data.vertices[vi].co.x > 0.162 and body_ob.data.vertices[vi].co.z > 1.20
    ]
    if draped_indices:
        for vg in body_ob.vertex_groups:
            vg.remove(draped_indices)
        for vi in draped_indices:
            vz = body_ob.data.vertices[vi].co.z
            w_sway = 0.36 * _smoothstep(1.48, 1.28, vz)
            uc_vg.add([vi], 1.0 - w_sway, "REPLACE")
            if w_sway > 0.005:
                cl_l1_vg.add([vi], w_sway, "REPLACE")


def _build_shanks_sash(arm_obj: bpy.types.Object, body_ob: bpy.types.Object) -> bpy.types.Object:
    w_px = np.zeros((256, 256, 4), dtype=np.uint8)
    yy, xx = np.mgrid[0:256, 0:256]
    fold = 0.85 + 0.15 * np.sin(yy * (2.0 * math.pi / 42.0) + 0.3 * np.sin(xx * 0.08))
    w_px[..., 0] = np.clip(168 * fold, 0, 255).astype(np.uint8)
    w_px[..., 1] = np.clip(24 * fold, 0, 255).astype(np.uint8)
    w_px[..., 2] = np.clip(32 * fold, 0, 255).astype(np.uint8)
    w_px[..., 3] = 255
    sash_mat = make_pbr_mat("Shanks_Sash", (0.64, 0.09, 0.12, 1.0), roughness=0.78, pil_tex=Image.fromarray(w_px, "RGBA"))

    z_lvls = [0.955, 0.99, 1.025, 1.06, 1.095]
    n_ang = 40
    radii = sample_surface_radii(body_ob.data, (0.0, 0.0), z_lvls, n_ang, z_band=0.022)

    bm = bmesh.new()
    uv_lay = bm.loops.layers.uv.new("UVMap")
    rings: List[List[bmesh.types.BMVert]] = []
    for zi, zv in enumerate(z_lvls):
        bulge = 0.010 + 0.004 * math.sin(math.pi * zi / (len(z_lvls) - 1))
        row: List[bmesh.types.BMVert] = []
        for ai in range(n_ang):
            ang = ai * (2.0 * math.pi / n_ang)
            pleat = 0.0018 * math.sin(ang * 3.0 + zi * 0.9)
            r = float(radii[zi, ai]) + bulge + pleat
            row.append(bm.verts.new((r * math.cos(ang), r * math.sin(ang), zv)))
        rings.append(row)

    for zi in range(len(z_lvls) - 1):
        for ai in range(n_ang):
            an = (ai + 1) % n_ang
            f = bm.faces.new((rings[zi][ai], rings[zi][an], rings[zi + 1][an], rings[zi + 1][ai]))
            for lp, uv in zip(f.loops, ((ai / n_ang, zi / 4.0), ((ai + 1) / n_ang, zi / 4.0), ((ai + 1) / n_ang, (zi + 1) / 4.0), (ai / n_ang, (zi + 1) / 4.0))):
                lp[uv_lay].uv = uv

    r_hip = float(np.max(radii[2, n_ang // 2 - 2 : n_ang // 2 + 3])) + 0.016
    for tail_i, (y_off, len_z) in enumerate(((-0.025, 0.27), (0.022, 0.23))):
        prev_pair = None
        for si in range(7):
            t = si / 6.0
            hw = 0.026 * (1.0 - 0.35 * t)
            x_p = -(r_hip + 0.010 * t)
            z_p = 1.01 - len_z * t
            y_c = y_off + 0.012 * math.sin(t * 2.4 + tail_i)
            v_a = bm.verts.new((x_p, y_c - hw, z_p))
            v_b = bm.verts.new((x_p - 0.004, y_c + hw, z_p))
            if prev_pair is not None:
                f = bm.faces.new((prev_pair[0], prev_pair[1], v_b, v_a))
                for lp, uv in zip(f.loops, ((0.0, (si - 1) / 6.0), (1.0, (si - 1) / 6.0), (1.0, t), (0.0, t))):
                    lp[uv_lay].uv = uv
            prev_pair = (v_a, v_b)

    sash_ob = create_rigged_mesh_object("Shanks_Sash", bm, [sash_mat], arm_obj)
    sol = sash_ob.modifiers.new(name="Solidify", type="SOLIDIFY")
    sol.thickness = 0.0036
    sol.offset = 1.0
    bpy.ops.object.select_all(action="DESELECT")
    sash_ob.select_set(True)
    bpy.context.view_layer.objects.active = sash_ob
    with bpy.context.temp_override(object=sash_ob, active_object=sash_ob, selected_objects=[sash_ob], selected_editable_objects=[sash_ob]):
        bpy.ops.object.modifier_apply(modifier=sol.name)
    transfer_weights_from_body(body_ob, sash_ob)
    return sash_ob


def _make_cloak_wool_textures() -> Tuple[Image.Image, Image.Image]:
    """Generate woven obsidian captain's wool + royal burgundy lining textures with rich 6-fold drape AO."""
    h, w = 512, 512
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / (w - 1.0)
    v = 1.0 - yy / (h - 1.0)  # v=0 hem -> v=1 collar

    drape_env = np.clip((0.76 - v) / 0.76, 0.0, 1.0) ** 0.70
    fold_ao = (
        0.28 * np.sin(u * math.pi * 6.0 - 0.32 * (1.0 - v))
        + 0.11 * np.cos(u * math.pi * 12.0 + 0.45 * (1.0 - v))
        - 0.06 * np.cos(u * math.pi * 4.0)
    ) * drape_env
    weave = 0.020 * np.sin((xx + yy * 0.7) * 0.85)
    sh = np.clip(1.0 + fold_ao + weave, 0.52, 1.28)[..., None]

    outer = np.empty((h, w, 4), dtype=np.uint8)
    outer[..., :3] = np.clip(np.array([25.0, 29.0, 42.0], dtype=np.float32) * sh, 0, 255).astype(np.uint8)
    outer[..., 3] = 255

    lining = np.empty((h, w, 4), dtype=np.uint8)
    lining[..., :3] = np.clip(np.array([108.0, 16.0, 26.0], dtype=np.float32) * sh, 0, 255).astype(np.uint8)
    lining[..., 3] = 255
    return Image.fromarray(outer, "RGBA"), Image.fromarray(lining, "RGBA")


def _build_yonko_cloak(arm_obj: bpy.types.Object, body_ob: bpy.types.Object) -> bpy.types.Object:
    _ensure_cloak_spring_bones(arm_obj)

    outer_pil, lining_pil = _make_cloak_wool_textures()
    mat_outer = make_pbr_mat("Yonko_Cloak", (0.10, 0.11, 0.16, 1.0), roughness=0.72, pil_tex=outer_pil)
    mat_lining = make_pbr_mat("Yonko_Cloak_Lining", (0.42, 0.065, 0.10, 1.0), roughness=0.74, pil_tex=lining_pil)
    mat_gold = make_pbr_mat("Yonko_Cloak_Gold", (0.85, 0.68, 0.24, 1.0), roughness=0.28, metallic=0.88)

    z_torso_samples = np.linspace(0.34, 1.54, 25)
    body_r = sample_surface_radii(
        body_ob.data, (0.0, 0.025), z_torso_samples, 48, z_band=0.045, x_filter=lambda x: abs(x) < 0.215
    )

    bm = bmesh.new()
    uv_lay = bm.loops.layers.uv.new("UVMap")
    outer_grid: List[List[bmesh.types.BMVert]] = []
    inner_grid: List[List[bmesh.types.BMVert]] = []
    n_u = 64
    coat_rows = 24  # ri = 0..24: unified C1-smooth hem -> rounded shoulder dome (0% horizontal cylinder cut!)
    total_rows = 31  # ri = 25..30: curved turnover shawl collar
    thick = 0.0040

    # +2.8cm..+3.4cm lateral & depth shoulder offset over previous (0.264 -> 0.298m) for 0% sleeve penetration
    shoulder_rx_base = 0.298
    top_ry = max(0.214, float(np.max(body_r[-1])) + 0.058)
    center_y = 0.028

    def shoulder_cap_z(theta_rad: float, right_side_w: float = 0.0) -> float:
        # Quarter-ellipse arch from z=1.476m (above outer R-SLEEVE z<=1.460m!) up to z=1.560m at neck base
        base_z = 1.476 + 0.084 * (max(math.sin(theta_rad), 0.0) ** 0.84)
        r_arch = 0.014 * right_side_w * max(math.sin(theta_rad * 0.85 + 0.25), 0.0)
        return base_z + r_arch

    for ri in range(total_rows):
        row_out: List[bmesh.types.BMVert] = []
        row_in: List[bmesh.types.BMVert] = []

        for ui in range(n_u):
            u = ui / (n_u - 1.0)
            sin_u = max(math.sin(u * math.pi), 0.0)

            if ri <= coat_rows:
                s = ri / float(coat_rows)  # 0.0 hem -> 0.72 upper coat -> 1.0 snug neck collar base (z=1.560m)
                if s <= 0.72:
                    q = s / 0.72
                    zv = 0.335 + (1.476 - 0.335) * q
                    flare = max(1.0 - q, 0.0) ** 1.15
                    rx_prof = shoulder_rx_base + 0.178 * flare
                    ry_prof = top_ry + 0.105 * flare
                    nz_tilt = 0.12 * _smoothstep(0.75, 1.0, q)
                    r_side_w = _smoothstep(0.68, 1.0, u) * _smoothstep(0.82, 1.0, q)
                    z_r_arch = 0.014 * r_side_w * math.sin(0.25)
                else:
                    # True rounded elliptic shoulder mantle cap over BOTH shoulders (zero horizontal cylinder cut!)
                    theta = ((s - 0.72) / 0.28) * (math.pi * 0.5)
                    c_th = max(math.cos(theta), 0.0) ** 1.12
                    rx_prof = 0.108 + (shoulder_rx_base - 0.108) * c_th
                    ry_prof = 0.100 + (top_ry - 0.100) * c_th
                    r_side_w = _smoothstep(0.68, 1.0, u)
                    zv = shoulder_cap_z(theta, r_side_w)
                    nz_tilt = 0.12 + 0.78 * max(math.sin(theta), 0.0)
                    z_r_arch = 0.0

                # Left (+X, u=0): drapes heroically over empty left shoulder; Right (-X, u=1): full shoulder cap + clean armhole!
                ease_neck = _smoothstep(0.74, 1.0, s)
                q_low = min(s / 0.72, 1.0)
                a_start_coat = (-0.092 + 0.145 * (max(1.0 - q_low, 0.0) ** 1.15)) * math.pi
                a_start = a_start_coat * (1.0 - ease_neck) + (0.078 * math.pi) * ease_neck

                # Right side (-X): smooth S-curve over 7.5 rows (s=0.45..0.76) from behind the sword arm onto the full rounded shoulder cap!
                armhole_recess = _smoothstep(0.14, 0.42, s) * (1.0 - _smoothstep(0.45, 0.76, s))
                a_end_hem_to_arm = (0.825 * (1.0 - armhole_recess) + 0.725 * armhole_recess) * math.pi
                ease_r_shoulder = _smoothstep(0.46, 0.76, s)
                a_end_cap = (0.955 * (1.0 - _smoothstep(0.78, 1.0, s)) + 0.922 * _smoothstep(0.78, 1.0, s)) * math.pi
                a_end = a_end_hem_to_arm * (1.0 - ease_r_shoulder) + a_end_cap * ease_r_shoulder

                ang = a_start + u * (a_end - a_start)

                z_idx = min(int(round(s * (len(z_torso_samples) - 1))), len(z_torso_samples) - 1)
                ai_lookup = int(round(((ang % (2.0 * math.pi)) / (2.0 * math.pi)) * 48)) % 48
                base_clear = min(float(body_r[z_idx, ai_lookup]), 0.175) + 0.056

                # Deep 6-fold multi-harmonic coat drape tapering smoothly to 0 before the rounded shoulder cap
                drape_amp = (_smoothstep(0.70, 0.0, s) ** 0.80) * (0.28 + 0.72 * (sin_u ** 0.45))
                fold_wave = (
                    0.044 * math.sin(u * math.pi * 6.0 - 0.32 * (1.0 - s))
                    + 0.016 * math.cos(u * math.pi * 12.0 + 0.45 * (1.0 - s))
                    - 0.011 * math.cos(u * math.pi * 4.0)
                ) * drape_amp

                clear_scale = 1.0 - 0.65 * _smoothstep(0.72, 1.0, s)
                rx = max(rx_prof, base_clear * clear_scale) + fold_wave
                ry = max(ry_prof, base_clear * clear_scale) + fold_wave
                x = rx * math.cos(ang)
                y = center_y + ry * math.sin(ang)
                z_hem_wave = -0.018 * math.cos(u * math.pi * 6.0 - 0.32) * _smoothstep(0.18, 0.0, s) * sin_u
                z_out = zv + z_r_arch + z_hem_wave
                n_out = Vector((math.cos(ang) * (1.0 - 0.42 * nz_tilt), math.sin(ang) * (1.0 - 0.42 * nz_tilt), nz_tilt)).normalized()

            else:
                # Curved Folded Shawl Collar (rows 25..30): frames neck at true 1.86m height (1.560->1.595m) below hair
                t_col = (ri - coat_rows) / float(total_rows - 1 - coat_rows)
                a_start = (0.078 + 0.032 * t_col) * math.pi
                a_end = (0.922 - 0.032 * t_col) * math.pi
                ang = a_start + u * (a_end - a_start)

                h_env = sin_u ** 0.72
                rise_curve = math.sin(min(t_col / 0.78, 1.0) * math.pi * 0.5) - 0.14 * max(t_col - 0.74, 0.0) / 0.26
                roll_out = 0.010 * t_col + 0.022 * (max(t_col - 0.48, 0.0) / 0.52) ** 1.30 * (0.55 + 0.45 * (1.0 - sin_u))

                rx = 0.108 + roll_out
                ry = 0.100 + roll_out * 0.92
                x = rx * math.cos(ang)
                y = center_y + ry * math.sin(ang)
                z_out = 1.560 + (0.036 * h_env + 0.010 * (1.0 - h_env)) * rise_curve
                n_out = Vector((math.cos(ang), math.sin(ang), 0.22 * t_col)).normalized()

            p_out = Vector((x, y, z_out))
            p_in = p_out - n_out * thick
            row_out.append(bm.verts.new(p_out))
            row_in.append(bm.verts.new(p_in))

        outer_grid.append(row_out)
        inner_grid.append(row_in)

    # Build guaranteed-clean outer wool faces (slot 0) + inner crimson silk faces (slot 1) + stitched wool edge rim!
    for ri in range(total_rows - 1):
        v0, v1 = ri / (total_rows - 1.0), (ri + 1) / (total_rows - 1.0)
        for ui in range(n_u - 1):
            u0, u1 = ui / (n_u - 1.0), (ui + 1) / (n_u - 1.0)
            # In (ang increasing 0 -> pi, ri increasing +Z), (o00, o01, o11, o10) points radially OUTWARD!
            fo = bm.faces.new((outer_grid[ri][ui], outer_grid[ri][ui + 1], outer_grid[ri + 1][ui + 1], outer_grid[ri + 1][ui]))
            fo.material_index = 0
            for lp, uv in zip(fo.loops, ((u0, v0), (u1, v0), (u1, v1), (u0, v1))):
                lp[uv_lay].uv = uv

            fi = bm.faces.new((inner_grid[ri][ui], inner_grid[ri + 1][ui], inner_grid[ri + 1][ui + 1], inner_grid[ri][ui + 1]))
            fi.material_index = 1
            for lp, uv in zip(fi.loops, ((u0, v0), (u0, v1), (u1, v1), (u1, v0))):
                lp[uv_lay].uv = uv

    # Stitch perimeter rim cleanly in obsidian wool (slot 0)
    for ui in range(n_u - 1):
        u0, u1 = ui / (n_u - 1.0), (ui + 1) / (n_u - 1.0)
        fb = bm.faces.new((outer_grid[0][ui + 1], outer_grid[0][ui], inner_grid[0][ui], inner_grid[0][ui + 1]))
        ft = bm.faces.new((outer_grid[-1][ui], outer_grid[-1][ui + 1], inner_grid[-1][ui + 1], inner_grid[-1][ui]))
        for rf, vv in ((fb, 0.0), (ft, 1.0)):
            rf.material_index = 0
            for lp, uv in zip(rf.loops, ((u0, vv), (u1, vv), (u1, vv), (u0, vv))):
                lp[uv_lay].uv = uv

    for ri in range(total_rows - 1):
        v0, v1 = ri / (total_rows - 1.0), (ri + 1) / (total_rows - 1.0)
        fr = bm.faces.new((outer_grid[ri][0], outer_grid[ri + 1][0], inner_grid[ri + 1][0], inner_grid[ri][0]))
        fl = bm.faces.new((outer_grid[ri + 1][-1], outer_grid[ri][-1], inner_grid[ri][-1], inner_grid[ri + 1][-1]))
        for rf, uu in ((fr, 0.0), (fl, 1.0)):
            rf.material_index = 0
            for lp, uv in zip(rf.loops, ((uu, v0), (uu, v1), (uu, v1), (uu, v0))):
                lp[uv_lay].uv = uv

    outer_coords = [[v.co.copy() for v in row] for row in outer_grid]
    cloak_ob = create_rigged_mesh_object("Yonko_Cloak", bm, [mat_outer, mat_lining, mat_gold], arm_obj)

    def interp_cloak_outer(r_f: float, u_f: float) -> Vector:
        r_cl = min(max(r_f, 0.0), float(total_rows - 1))
        u_cl = min(max(u_f * (n_u - 1.0), 0.0), float(n_u - 1))
        r0, u0 = int(math.floor(r_cl)), int(math.floor(u_cl))
        r1, u1 = min(r0 + 1, total_rows - 1), min(u0 + 1, n_u - 1)
        tr, tu = r_cl - r0, u_cl - u0
        p0 = outer_coords[r0][u0].lerp(outer_coords[r0][u1], tu)
        p1 = outer_coords[r1][u0].lerp(outer_coords[r1][u1], tu)
        return p0.lerp(p1, tr)

    # Append curved shoulder-conforming Gold Captain Epaulettes resting cleanly ON TOP of outer_grid (0% lining poke, 0% float!)
    bm_ep = bmesh.new()
    bm_ep.from_mesh(cloak_ob.data)
    uv_ep = bm_ep.loops.layers.uv.active or bm_ep.loops.layers.uv.new("UVMap")
    for sx, u_f0, u_b0 in ((1.0, 0.038, 0.132), (-1.0, 0.962, 0.868)):
        ep_rings: List[List[bmesh.types.BMVert]] = []
        for si in range(7):
            t_ep = si / 6.0  # 0 near collar -> 1 outer shoulder crest
            r_pos = 23.2 - 4.4 * t_ep
            p_f = interp_cloak_outer(r_pos, u_f0)
            p_b = interp_cloak_outer(r_pos, u_b0)
            n_ep = Vector((sx * 0.26 * t_ep, 0.0, 0.96)).normalized()
            ring = [
                bm_ep.verts.new(p_f + n_ep * 0.0004),
                bm_ep.verts.new(p_b + n_ep * 0.0004),
                bm_ep.verts.new(p_b + n_ep * 0.0056),
                bm_ep.verts.new(p_f + n_ep * 0.0056),
            ]
            ep_rings.append(ring)
        for si in range(6):
            for pi in range(4):
                pn = (pi + 1) % 4
                verts_q = (
                    (ep_rings[si][pi], ep_rings[si][pn], ep_rings[si + 1][pn], ep_rings[si + 1][pi])
                    if sx < 0
                    else (ep_rings[si][pn], ep_rings[si][pi], ep_rings[si + 1][pi], ep_rings[si + 1][pn])
                )
                f = bm_ep.faces.new(verts_q)
                f.material_index = 2
                f.smooth = True
                for lp in f.loops:
                    lp[uv_ep].uv = (0.5, 0.5)
        cap0 = bm_ep.faces.new(ep_rings[0] if sx > 0 else list(reversed(ep_rings[0])))
        cap1 = bm_ep.faces.new(ep_rings[-1] if sx < 0 else list(reversed(ep_rings[-1])))
        for cf in (cap0, cap1):
            cf.material_index = 2
            for lp in cf.loops:
                lp[uv_ep].uv = (0.5, 0.5)

    bmesh.ops.recalc_face_normals(bm_ep, faces=bm_ep.faces)
    bm_ep.to_mesh(cloak_ob.data)
    bm_ep.free()
    cloak_ob.data.update()

    # Smoothly distribute cloak weights across UpperChest/Chest/Spine + all 7 Cloak_* SpringBone chains!
    vg_names = (
        "UpperChest",
        "Chest",
        "Spine",
        "Cloak_Back_01",
        "Cloak_Back_02",
        "Cloak_Back_03",
        "Cloak_L_01",
        "Cloak_L_02",
        "Cloak_R_01",
        "Cloak_R_02",
    )
    vgs = {bn: cloak_ob.vertex_groups.new(name=bn) for bn in vg_names}

    for v in cloak_ob.data.vertices:
        x, z = v.co.x, v.co.z
        lat_w = _smoothstep(0.06, 0.24, abs(x))  # 0 center back -> 1 side wing
        side_1 = "Cloak_L_01" if x >= 0.0 else "Cloak_R_01"
        side_2 = "Cloak_L_02" if x >= 0.0 else "Cloak_R_02"

        if z >= 1.41:
            vgs["UpperChest"].add([v.index], 0.82, "REPLACE")
            vgs["Chest"].add([v.index], 0.18, "REPLACE")
        elif z >= 1.04:
            t = (1.41 - z) / 0.37  # 0 at shoulder -> 1 at mid-back
            w_torso = (1.0 - t) ** 1.15
            w_dyn = 1.0 - w_torso
            vgs["UpperChest"].add([v.index], 0.78 * w_torso, "REPLACE")
            vgs["Spine"].add([v.index], 0.22 * w_torso, "REPLACE")
            vgs["Cloak_Back_01"].add([v.index], w_dyn * (1.0 - 0.58 * lat_w), "REPLACE")
            if lat_w > 0.01:
                vgs[side_1].add([v.index], w_dyn * 0.58 * lat_w, "REPLACE")
        elif z >= 0.68:
            t = (1.04 - z) / 0.36  # 0 at 1.04 -> 1 at 0.68
            w_b1 = (1.0 - t) * (1.0 - 0.62 * lat_w)
            w_b2 = t * (1.0 - 0.62 * lat_w)
            w_s1 = (1.0 - t) * 0.62 * lat_w
            w_s2 = t * 0.62 * lat_w
            if w_b1 > 0.005:
                vgs["Cloak_Back_01"].add([v.index], w_b1, "REPLACE")
            if w_b2 > 0.005:
                vgs["Cloak_Back_02"].add([v.index], w_b2, "REPLACE")
            if w_s1 > 0.005:
                vgs[side_1].add([v.index], w_s1, "REPLACE")
            if w_s2 > 0.005:
                vgs[side_2].add([v.index], w_s2, "REPLACE")
        else:
            t = min(max((0.68 - z) / 0.35, 0.0), 1.0)  # 0 at 0.68 -> 1 at hem 0.33
            w_b2 = (1.0 - t) * (1.0 - 0.65 * lat_w)
            w_b3 = t * (1.0 - 0.65 * lat_w)
            w_s1 = 0.22 * (1.0 - t) * 0.65 * lat_w
            w_s2 = (1.0 - 0.22 * (1.0 - t)) * 0.65 * lat_w
            if w_b2 > 0.005:
                vgs["Cloak_Back_02"].add([v.index], w_b2, "REPLACE")
            if w_b3 > 0.005:
                vgs["Cloak_Back_03"].add([v.index], w_b3, "REPLACE")
            if w_s1 > 0.005:
                vgs[side_1].add([v.index], w_s1, "REPLACE")
            if w_s2 > 0.005:
                vgs[side_2].add([v.index], w_s2, "REPLACE")

    return cloak_ob


def _build_gryphon_saber_and_sheath(arm_obj: bpy.types.Object, body_ob: bpy.types.Object) -> Tuple[bpy.types.Object, bpy.types.Object]:
    mat_blade = make_pbr_mat("Gryphon_Blade", (0.86, 0.89, 0.93, 1.0), roughness=0.18, metallic=0.93)
    mat_gold = make_pbr_mat("Gryphon_Gold", (0.85, 0.67, 0.23, 1.0), roughness=0.26, metallic=0.89)
    mat_grip = make_pbr_mat("Gryphon_GripWrap", (0.11, 0.24, 0.23, 1.0), roughness=0.72)
    mat_sheath = make_pbr_mat("Gryphon_ScabbardCloth", (0.09, 0.08, 0.10, 1.0), roughness=0.52)

    rh_bone = arm_obj.data.bones["RightHand"]
    mid_bone = arm_obj.data.bones["RightMiddleProximal"]
    # Align Gryphon hilt axis directly through the anatomical center of RightHand's palm!
    palm_center = rh_bone.head_local.lerp(mid_bone.head_local, 0.56)
    gx = float(palm_center.x)
    gy = float(palm_center.y) - 0.003
    gz = float(palm_center.z) - 0.0145

    # Curl right-hand 4 fingers + thumb around palm-centered grip cylinder with generous guard clearance
    r_finger_vgs = {vg.index for vg in body_ob.vertex_groups if vg.name.startswith(("RightIndex", "RightMiddle", "RightRing", "RightLittle"))}
    r_thumb_vgs = {vg.index for vg in body_ob.vertex_groups if vg.name.startswith("RightThumb")}
    for v in body_ob.data.vertices:
        if v.co.x < gx + 0.024 and any(g.group in r_finger_vgs and g.weight > 0.20 for g in v.groups):
            reach = max(-(v.co.x - (gx + 0.011)), 0.0)
            ang = min(reach * 33.0, 2.28)
            r_wrap = 0.0160
            v.co.x = gx - r_wrap * math.sin(ang)
            v.co.z = gz + r_wrap * math.cos(ang)
        elif v.co.x < rh_bone.head_local.x - 0.008 and any(g.group in r_thumb_vgs and g.weight > 0.25 for g in v.groups):
            v.co.z = max(v.co.z - 0.006, gz - 0.0165)
            v.co.x = max(v.co.x, gx - 0.0145)
    body_ob.data.update()

    bm = bmesh.new()
    uv_lay = bm.loops.layers.uv.new("UVMap")

    # 1) Wrapped Grip centered on (gx, gy, gz) (y: +0.105 to -0.058)
    n_seg = 12
    grip_rings = []
    for yi, y_rel in enumerate(np.linspace(0.105, -0.058, 9)):
        ring = []
        ridge = 1.0 + 0.07 * (yi % 2)
        for ai in range(n_seg):
            a = ai * (2.0 * math.pi / n_seg)
            ring.append(bm.verts.new((gx + 0.0110 * ridge * math.cos(a), gy + y_rel, gz + 0.0135 * ridge * math.sin(a))))
        grip_rings.append(ring)
    for yi in range(len(grip_rings) - 1):
        for ai in range(n_seg):
            an = (ai + 1) % n_seg
            f = bm.faces.new((grip_rings[yi][ai], grip_rings[yi][an], grip_rings[yi + 1][an], grip_rings[yi + 1][ai]))
            f.material_index = 2
            for lp, uv in zip(f.loops, ((ai / n_seg, yi / 8.0), ((ai + 1) / n_seg, yi / 8.0), ((ai + 1) / n_seg, (yi + 1) / 8.0), (ai / n_seg, (yi + 1) / 8.0))):
                lp[uv_lay].uv = uv

    # 2) Brass Oval Guard + Wide-Clearance Curved Knuckle D-Guard (0% finger collision!)
    guard_res = bmesh.ops.create_cube(bm, size=1.0)
    for v in guard_res["verts"]:
        v.co = Vector((gx + v.co.x * 0.044, gy - 0.066 + v.co.y * 0.015, gz + v.co.z * 0.068))
    for f in bm.faces:
        if all(v in guard_res["verts"] for v in f.verts):
            f.material_index = 1

    bow_rings = []
    for bi in range(11):
        t = bi / 10.0
        by = gy - 0.066 + t * 0.174
        arch = math.sin(t * math.pi) ** 0.82
        # Generous 45mm knuckle clearance well outside 16mm curled finger ring
        bx = gx - 0.045 * arch
        bz = gz - 0.039 * arch
        ring = [bm.verts.new((bx + 0.0052 * math.cos(a), by, bz + 0.0052 * math.sin(a))) for a in np.linspace(0, 2 * math.pi, 8, endpoint=False)]
        bow_rings.append(ring)
    for bi in range(10):
        for ai in range(8):
            an = (ai + 1) % 8
            f = bm.faces.new((bow_rings[bi][ai], bow_rings[bi][an], bow_rings[bi + 1][an], bow_rings[bi + 1][ai]))
            f.material_index = 1
            for lp in f.loops:
                lp[uv_lay].uv = (0.5, 0.5)

    # 3) Beveled Single-Edged Curved Saber Blade (slot 0 = Gryphon_Blade, 0.94m long)
    blade_profiles = []
    for si in range(13):
        t = si / 12.0
        by = gy - 0.074 - t * 0.94
        sori = 0.038 * (t ** 2.1)
        w_taper = 1.0 - 0.82 * (t ** 3.2)
        thick = 0.0042 * (1.0 - 0.65 * t)
        spine_z = gz + 0.012 + sori
        edge_z = gz - 0.020 * w_taper + sori
        mid_z = (spine_z + edge_z) * 0.52
        prof = [
            bm.verts.new((gx - thick, by, spine_z)),
            bm.verts.new((gx + thick, by, spine_z)),
            bm.verts.new((gx + thick * 0.65, by, mid_z)),
            bm.verts.new((gx, by, edge_z)),
            bm.verts.new((gx - thick * 0.65, by, mid_z)),
        ]
        blade_profiles.append(prof)
    for si in range(12):
        for pi in range(5):
            pn = (pi + 1) % 5
            f = bm.faces.new((blade_profiles[si][pi], blade_profiles[si][pn], blade_profiles[si + 1][pn], blade_profiles[si + 1][pi]))
            f.material_index = 0
            for lp, uv in zip(f.loops, ((pi / 5.0, si / 12.0), ((pi + 1) / 5.0, si / 12.0), ((pi + 1) / 5.0, (si + 1) / 12.0), (pi / 5.0, (si + 1) / 12.0))):
                lp[uv_lay].uv = uv
    tip_v = bm.verts.new((gx, gy - 1.039, gz + 0.044))
    for pi in range(5):
        pn = (pi + 1) % 5
        f = bm.faces.new((blade_profiles[-1][pi], blade_profiles[-1][pn], tip_v))
        f.material_index = 0
        for lp in f.loops:
            lp[uv_lay].uv = (0.5, 1.0)

    saber_ob = create_rigged_mesh_object("Gryphon_Saber", bm, [mat_blade, mat_gold, mat_grip], arm_obj)
    vg_rh = saber_ob.vertex_groups.new(name="RightHand")
    vg_rh.add([v.index for v in saber_ob.data.vertices], 1.0, "REPLACE")

    # Gryphon_Sheathed_Hilt scabbard tucked cleanly along Shanks's left hip (+X) inside cloak clearance
    bm_s = bmesh.new()
    uv_s = bm_s.loops.layers.uv.new("UVMap")
    s_rings = []
    for si in range(9):
        t = si / 8.0
        sy = -0.11 + t * 0.30
        sz = 1.03 - t * 0.36
        sx = 0.160 + t * 0.018
        ring = [bm_s.verts.new((sx + 0.009 * math.cos(a), sy, sz + 0.018 * math.sin(a))) for a in np.linspace(0, 2 * math.pi, 10, endpoint=False)]
        s_rings.append(ring)
    for si in range(8):
        mat_idx = 1 if si in (0, 7) else 0
        for ai in range(10):
            an = (ai + 1) % 10
            f = bm_s.faces.new((s_rings[si][ai], s_rings[si][an], s_rings[si + 1][an], s_rings[si + 1][ai]))
            f.material_index = mat_idx
            for lp in f.loops:
                lp[uv_s].uv = (ai / 10.0, si / 8.0)
    bm_s.faces.new(s_rings[0]).material_index = 1
    bm_s.faces.new(list(reversed(s_rings[-1]))).material_index = 1

    sheath_ob = create_rigged_mesh_object("Gryphon_Sheathed_Hilt", bm_s, [mat_sheath, mat_gold], arm_obj)
    vg_hips = sheath_ob.vertex_groups.new(name="Hips")
    vg_hips.add([v.index for v in sheath_ob.data.vertices], 1.0, "REPLACE")
    return saber_ob, sheath_ob


def build_shanks(repo_root: Path, review_dir: Path) -> Dict[str, object]:
    vrm_path = repo_root / "assets_raw" / "models" / "vroid_male" / "VRoid_V110_Male_v1.1.3.vrm"
    arm_obj, mesh_objs = import_vrm_clean(vrm_path)
    scale_applied = orient_and_scale_vroid(arm_obj, mesh_objs, target_height=1.86)
    rename_plan = rename_vroid_bones(arm_obj, mesh_objs)

    body_ob = next(m for m in mesh_objs if m.name.startswith("Body"))
    face_ob = next(m for m in mesh_objs if m.name.startswith("Face"))
    hair_ob = next(m for m in mesh_objs if "Hair" in m.name)

    # 1) Mature head/jaw/brow & part front bangs into wild Yonko crimson locks BEFORE 3D->UV skin rasterization
    _sculpt_adult_head_and_parted_hair(face_ob, hair_ob, body_ob)

    # 2) Upgrade hair textures to rich Yonko Crimson while preserving HairJoint* bones
    for mob, mname in ((hair_ob, "Shanks_Hair"), (body_ob, "Shanks_HairBack")):
        for ms in mob.material_slots:
            if ms.material and "HAIR" in ms.material.name:
                src_im = find_material_image(ms.material)
                crim_im = pil_to_blender_image(_grade_crimson_hair(blender_image_to_pil(src_im)), f"{mname}_Tex")
                amode = "MASK" if "HairBack" in mname else "OPAQUE"
                upgrade_vroid_material_to_pbr(ms.material, mname, image_override=crim_im, alpha_mode=amode, roughness=0.52)

    # 3) Create Cloak_* SpringBones early so both draped empty left sleeve and Yonko coat bind cleanly
    _ensure_cloak_spring_bones(arm_obj)

    # 4) Grade mature pirate skin, rugged adult stubble, 3 left-eye scars (+X), and thickened brows
    f_skin_im, b_skin_im = _grade_shanks_skin_and_scars(face_ob, body_ob)
    for ms in face_ob.material_slots:
        mat = ms.material
        if not mat:
            continue
        mn = mat.name
        if "Face_00_SKIN" in mn:
            upgrade_vroid_material_to_pbr(mat, "Shanks_Face_00_SKIN", image_override=f_skin_im, alpha_mode="OPAQUE", roughness=0.82)
        elif "EyeIris" in mn:
            im = blender_image_to_pil(find_material_image(mat))
            a = np.asarray(im, dtype=np.float32) / 255.0
            lum = (0.3 * a[..., 0] + 0.59 * a[..., 1] + 0.11 * a[..., 2])[..., None]
            a[..., :3] = np.clip(np.array([0.22, 0.145, 0.14], dtype=np.float32) * (0.35 + 1.35 * lum), 0.0, 1.0)
            iris_im = pil_to_blender_image(Image.fromarray(np.clip(a * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA"), "Shanks_EyeIris_Tex")
            upgrade_vroid_material_to_pbr(mat, "Shanks_EyeIris", image_override=iris_im, alpha_mode="BLEND", roughness=0.35)
        elif "FaceBrow" in mn:
            brow_pil = _thicken_adult_brows(blender_image_to_pil(find_material_image(mat)))
            brow_im = pil_to_blender_image(brow_pil, "Shanks_FaceBrow_Tex")
            upgrade_vroid_material_to_pbr(mat, "Shanks_FaceBrow", image_override=brow_im, alpha_mode="BLEND", roughness=0.65)
        elif any(k in mn for k in ("EyeHighlight", "FaceEyelash", "FaceEyeline")):
            short = "EyeHighlight" if "Highlight" in mn else ("FaceEyelash" if "Eyelash" in mn else "FaceEyeline")
            upgrade_vroid_material_to_pbr(mat, f"Shanks_{short}", alpha_mode="BLEND", roughness=0.45)
        elif "EyeWhite" in mn:
            upgrade_vroid_material_to_pbr(mat, "Shanks_EyeWhite", alpha_mode="OPAQUE", roughness=0.50)
        elif "FaceMouth" in mn:
            upgrade_vroid_material_to_pbr(mat, "Shanks_FaceMouth", alpha_mode="OPAQUE", roughness=0.75)

    for ms in body_ob.material_slots:
        if ms.material and "Body_00_SKIN" in ms.material.name:
            upgrade_vroid_material_to_pbr(ms.material, "Shanks_Body_00_SKIN", image_override=b_skin_im, alpha_mode="OPAQUE", roughness=0.80)

    _style_shanks_clothes_and_amputate(arm_obj, body_ob, face_ob)
    _build_shanks_sash(arm_obj, body_ob)
    cloak_ob = _build_yonko_cloak(arm_obj, body_ob)
    _build_gryphon_saber_and_sheath(arm_obj, body_ob)

    all_meshes = [ob for ob in bpy.data.objects if ob.type == "MESH"]
    enforce_four_bone_weights(arm_obj, all_meshes, excluded_bones=LEFT_AMPUTATED_BONES)
    _, max_z = ground_and_verify_art_constitution(arm_obj, all_meshes, target_height=1.86)
    sockets = ensure_sockets(arm_obj, max_z, skip_sockets=("Hand_L_Weapon",))

    # Measure verified Cloak_* SpringBone hierarchy & vertex influence counts for manifest registration
    cloak_spring_report: List[Dict[str, object]] = []
    for c_bn in CLOAK_SPRING_BONES:
        b = arm_obj.data.bones.get(c_bn)
        vg = cloak_ob.vertex_groups.get(c_bn)
        weighted_v = 0
        if vg is not None:
            gi = vg.index
            weighted_v = sum(1 for v in cloak_ob.data.vertices if any(g.group == gi and g.weight > 1e-3 for g in v.groups))
        cloak_spring_report.append(
            {
                "bone": c_bn,
                "parent": b.parent.name if (b and b.parent) else None,
                "weighted_cloak_vertices": weighted_v,
            }
        )

    out_dir = repo_root / "assets" / "characters" / "shanks"
    out_manifest_path = out_dir / "manifest.json"
    manifest = export_character_glb_and_manifest(
        roster_id="shanks",
        source_vrm=vrm_path,
        scale_applied=scale_applied,
        target_height=1.86,
        rename_plan=rename_plan,
        sockets_created=sockets,
        out_glb=out_dir / "model.glb",
        out_manifest=out_manifest_path,
        extra_manifest_fields={
            "disabled_sockets": ["Hand_L_Weapon"],
            "spring_bones": {
                "cloak_chains": [
                    ["Cloak_Back_01", "Cloak_Back_02", "Cloak_Back_03"],
                    ["Cloak_L_01", "Cloak_L_02"],
                    ["Cloak_R_01", "Cloak_R_02"],
                ],
                "cloak_bones": cloak_spring_report,
            },
            "lore_signature": {
                "one_armed_left_amputated": True,
                "left_forearm_and_hand_vertices": 0,
                "empty_left_sleeve_gravity_draped": True,
                "adult_parted_crimson_hair_and_stubble": True,
                "obsidian_yonko_cloak": True,
                "cloak_spring_bones": list(CLOAK_SPRING_BONES),
                "weapon_name": "Gryphon",
                "weapon_socket": "Hand_R_Weapon",
                "hand_l_weapon_enabled": False,
            },
        },
    )
    # Also register secondary_physics_bones directly inside manifest["skeleton"] for downstream tools & auditors
    if isinstance(manifest.get("skeleton"), dict):
        manifest["skeleton"]["secondary_physics_bones"] = list(CLOAK_SPRING_BONES)
        manifest["skeleton"]["cloak_spring_bone_details"] = cloak_spring_report
        out_manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    neutral_pose = {
        "RightUpperArm": (0.0, -56.0, -8.0),
        "RightLowerArm": (-8.0, 0.0, -18.0),
        "RightHand": (-8.0, -6.0, 0.0),
        "LeftUpperArm": (0.0, 0.0, 0.0),
        "LeftUpperLeg": (0.0, -6.5, 0.0),
        "RightUpperLeg": (0.0, 6.5, 0.0),
    }
    combat_pose = {
        "Spine": (-6.0, 0.0, 12.0),
        "UpperChest": (-4.0, 0.0, 10.0),
        "Head": (4.0, 0.0, -14.0),
        "RightUpperArm": (-20.0, -34.0, -26.0),
        "RightLowerArm": (-16.0, 10.0, -38.0),
        "RightHand": (-10.0, 0.0, -8.0),
        "LeftUpperArm": (0.0, 0.0, 0.0),
        "LeftUpperLeg": (-18.0, -9.5, 8.0),
        "LeftLowerLeg": (22.0, 0.0, 0.0),
        "RightUpperLeg": (14.0, 9.5, -8.0),
        "RightLowerLeg": (14.0, 0.0, 0.0),
        "Cloak_Back_01": (-7.0, 0.0, 0.0),
        "Cloak_Back_02": (-11.0, 3.0, 0.0),
        "Cloak_Back_03": (-15.0, 5.0, 0.0),
        "Cloak_L_01": (-6.0, 5.0, 0.0),
        "Cloak_L_02": (-10.0, 8.0, 0.0),
        "Cloak_R_01": (-6.0, -4.0, 0.0),
        "Cloak_R_02": (-10.0, -7.0, 0.0),
    }
    head_z = arm_obj.data.bones["Head"].head_local.z + 0.055
    render_5_angles_eevee("shanks", arm_obj, review_dir, 1.86, head_z, neutral_pose, combat_pose, side_x_sign=-1.0)
    return manifest
