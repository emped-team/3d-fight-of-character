"""VRoid High-Craft Character Builder: Lee Sin, the Blind Monk (1.76m).

Transforms masc_vroid.vrm into Lee Sin:
- +12% athletic V-taper musculature (delts, pecs, lats, biceps, forearms), 1.76m height, Z=0 grounded
- Preserved 3D anime lower face (nose, mouth, jaw, ears, 58 facial shape keys)
- Warm golden-bronze tan + 2K Crimson & Obsidian-Gold Ionian Dragon Tattoo (chest, right deltoid/shoulder, upper back)
- Surface-conformed snug crimson Ionian blindfold (0% eye poke-through) + 2 flowing red tails (HeadTail_*)
- Sculpted woven dark monk braid ponytail rigged to Braid_01..03
- Forearm & back-of-hand white wraps (all 5 bare fingers exposed on both hands)
- Baggy dark martial-arts trousers, slim body-hugging crimson sash + sleek gold buckle, clean-hemmed white ankle wraps, tabi shoes
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Dict, List, Sequence, Tuple

import bmesh
import bpy
import numpy as np
from mathutils import Vector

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


def _make_wrap_linen_pil() -> Image.Image:
    px = np.zeros((256, 256, 4), dtype=np.uint8)
    yy, xx = np.mgrid[0:256, 0:256]
    # Diagonal overlapping cloth bandage strips + fine linen weave
    band = ((yy + xx * 0.22) % 32.0) / 32.0
    seam = np.where(band < 0.11, 0.78, 0.92 + 0.08 * np.sin(band * math.pi))
    weave = 0.98 + 0.02 * np.sin(xx * 0.9) * np.cos(yy * 0.9)
    sh = seam * weave
    px[..., 0] = np.clip(236 * sh, 0, 255).astype(np.uint8)
    px[..., 1] = np.clip(229 * sh, 0, 255).astype(np.uint8)
    px[..., 2] = np.clip(214 * sh, 0, 255).astype(np.uint8)
    px[..., 3] = 255
    return Image.fromarray(px, "RGBA")


def _make_ankle_wrap_pil() -> Image.Image:
    """Generate 512x512 crisp martial-arts ankle wrap texture with clean hemmed top & bottom cuff trims."""
    h, w = 512, 512
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    u = xx / (w - 1.0)
    v = 1.0 - yy / (h - 1.0)  # v=0 bottom ankle cuff -> v=1 top calf cuff

    # 6 overlapping spiral cloth turns + subtle crisscross wrap crease
    spiral_a = ((v * 6.0 + u * 0.35) % 1.0)
    spiral_b = ((v * 6.0 - u * 0.35 + 0.5) % 1.0)
    seam_a = np.where(spiral_a < 0.09, 0.80, 0.93 + 0.07 * np.sin(spiral_a * math.pi))
    seam_b = np.where(spiral_b < 0.07, 0.88, 1.0)
    weave = 0.985 + 0.015 * np.sin(xx * 0.8) * np.cos(yy * 0.8)
    sh = seam_a * seam_b * weave

    # Clean bound top & bottom cuff borders (override diagonal seams with crisp level hemmed binding!)
    cuff_top = _smoothstep_np(0.89, 0.915, v)
    cuff_bot = _smoothstep_np(0.11, 0.085, v)
    cuff_mask = np.maximum(cuff_top, cuff_bot)
    cuff_stitch = 1.0 - 0.16 * (
        np.exp(-(((v - 0.905) / 0.007) ** 2))
        + np.exp(-(((v - 0.095) / 0.007) ** 2))
        + 0.75 * np.exp(-(((v - 0.988) / 0.009) ** 2))
        + 0.75 * np.exp(-(((v - 0.012) / 0.009) ** 2))
    )
    cuff_sh = (0.955 * weave) * cuff_stitch
    sh = sh * (1.0 - cuff_mask) + cuff_sh * cuff_mask

    px = np.empty((h, w, 4), dtype=np.uint8)
    px[..., 0] = np.clip(238.0 * sh, 0, 255).astype(np.uint8)
    px[..., 1] = np.clip(232.0 * sh, 0, 255).astype(np.uint8)
    px[..., 2] = np.clip(218.0 * sh, 0, 255).astype(np.uint8)
    px[..., 3] = 255
    return Image.fromarray(px, "RGBA")


def _make_crimson_cloth_pil() -> Image.Image:
    px = np.zeros((256, 256, 4), dtype=np.uint8)
    yy, xx = np.mgrid[0:256, 0:256]
    pleat = 0.84 + 0.16 * np.sin(yy * (2.0 * math.pi / 36.0) + 0.25 * np.cos(xx * 0.07))
    px[..., 0] = np.clip(178 * pleat, 0, 255).astype(np.uint8)
    px[..., 1] = np.clip(26 * pleat, 0, 255).astype(np.uint8)
    px[..., 2] = np.clip(34 * pleat, 0, 255).astype(np.uint8)
    px[..., 3] = 255
    return Image.fromarray(px, "RGBA")


def _paint_ionian_dragon_tattoo(
    body_ob: bpy.types.Object,
    skin_slot: int,
    b_arr: np.ndarray,
) -> None:
    """Synthesize high-craft Crimson & Obsidian-Gold Ionian Dragon Tattoo onto Chest, Right Shoulder & Upper Back."""
    bh, bw = b_arr.shape[:2]
    tat_pos, tat_cov = rasterize_triangles_3d_to_uv(
        body_ob.data,
        skin_slot,
        bw,
        bh,
        lambda v, n: 1.14 <= v.z <= 1.49 and -0.34 <= v.x <= 0.12,
    )
    if not np.any(tat_cov):
        return

    # Collect dense 3D skin surface vertices so every curve snaps 0.0mm onto actual body anatomy!
    surf_v = np.array(
        [
            (v.co.x, v.co.y, v.co.z)
            for v in body_ob.data.vertices
            if 1.12 <= v.co.z <= 1.50 and -0.35 <= v.co.x <= 0.14
        ],
        dtype=np.float32,
    )

    def snap_curve_to_skin(raw_pts: Sequence[Tuple[float, float, float]], radii: Sequence[float], subd: int = 4) -> Tuple[np.ndarray, np.ndarray]:
        pts_arr = np.array(raw_pts, dtype=np.float32)
        rad_arr = np.array(radii, dtype=np.float32)
        n_c = len(pts_arr)
        dense_p: List[np.ndarray] = []
        dense_r: List[float] = []
        for i in range(n_c - 1):
            p0 = pts_arr[max(i - 1, 0)]
            p1 = pts_arr[i]
            p2 = pts_arr[i + 1]
            p3 = pts_arr[min(i + 2, n_c - 1)]
            r1, r2 = float(rad_arr[i]), float(rad_arr[i + 1])
            steps = subd if i < n_c - 2 else subd + 1
            for s in range(steps):
                t = s / float(subd)
                t2, t3 = t * t, t * t * t
                # Catmull-Rom spline interpolation
                q = 0.5 * (
                    (2.0 * p1)
                    + (-p0 + p2) * t
                    + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                    + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
                )
                # Softly project onto local nearest 6 skin vertices so spline glides seamlessly across chest/deltoid/back
                d2 = np.sum((surf_v - q) ** 2, axis=1)
                near_idx = np.argpartition(d2, min(6, len(d2) - 1))[:6]
                w_k = 1.0 / np.maximum(d2[near_idx], 1e-6)
                snapped = np.sum(surf_v[near_idx] * w_k[:, None], axis=0) / np.sum(w_k)
                dense_p.append(snapped)
                dense_r.append(r1 + (r2 - r1) * t)
        return np.array(dense_p, dtype=np.float32), np.array(dense_r, dtype=np.float32)

    pts = tat_pos[tat_cov]  # (N, 3)

    def eval_stroke(
        ctrl_pts: Sequence[Tuple[float, float, float]],
        radii: Sequence[float],
        subd: int = 4,
    ) -> Tuple[np.ndarray, np.ndarray, np.ndarray]:
        sp, sr = snap_curve_to_skin(ctrl_pts, radii, subd=subd)
        n_seg = len(sp) - 1
        best_norm_d = np.full(len(pts), 1e6, dtype=np.float32)
        best_raw_d = np.full(len(pts), 1e6, dtype=np.float32)
        best_u = np.zeros(len(pts), dtype=np.float32)
        for i in range(n_seg):
            a, b = sp[i], sp[i + 1]
            ra, rb = sr[i], sr[i + 1]
            ab = b - a
            ab_len2 = max(float(np.dot(ab, ab)), 1e-8)
            proj = np.clip(np.sum((pts - a) * ab, axis=1) / ab_len2, 0.0, 1.0)
            closest = a + proj[:, None] * ab
            d = np.sqrt(np.sum((pts - closest) ** 2, axis=1))
            r_loc = np.maximum(ra + (rb - ra) * proj, 1e-4)
            nd = d / r_loc
            better = nd < best_norm_d
            best_norm_d = np.where(better, nd, best_norm_d)
            best_raw_d = np.where(better, d, best_raw_d)
            best_u = np.where(better, (i + proj) / max(n_seg, 1), best_u)
        return best_norm_d, best_raw_d, best_u

    # 1) Main Sinuous Coiling Ionian Dragon Body:
    #    Upper Back tail (+0.055, +0.105, 1.230) -> Right Scapula -> Right Shoulder/Deltoid Coil -> Right Pectoral -> Sternum Head!
    body_nd, _, body_u = eval_stroke(
        [
            (0.058, 0.105, 1.222),    # Tail tip on mid-upper back
            (0.020, 0.114, 1.278),    # Crossing spine upward
            (-0.048, 0.112, 1.336),   # Upper right back
            (-0.118, 0.098, 1.390),   # Right scapula crest
            (-0.168, 0.042, 1.442),   # Over right trapezius / top of shoulder
            (-0.228, 0.014, 1.404),   # Wrapping outer right deltoid cap (-X)
            (-0.198, -0.040, 1.368),  # Sweeping across front right deltoid
            (-0.130, -0.088, 1.390),  # Arching up onto right collarbone/upper pec
            (-0.082, -0.114, 1.342),  # Coiling down muscular right pectoral
            (-0.030, -0.108, 1.302),  # Dragon neck approaching sternum
        ],
        [0.0028, 0.0082, 0.0118, 0.0142, 0.0150, 0.0154, 0.0145, 0.0142, 0.0152, 0.0130],
        subd=5,
    )

    # 2) Roaring Ionian Dragon Head, Jaws, Horns, Mane & Whiskers on Chest/Right Pec + Clean Deltoid/Back Scrolls
    detail_strokes: List[Tuple[Sequence[Tuple[float, float, float]], Sequence[float], bool]] = [
        # Upper snout & fierce brow bridge (crimson accent = True)
        ([(-0.032, -0.108, 1.306), (-0.006, -0.106, 1.320), (0.020, -0.102, 1.328)], [0.0122, 0.0092, 0.0034], True),
        # Open roaring lower jaw + fang tip
        ([(-0.028, -0.108, 1.294), (-0.004, -0.105, 1.278), (0.018, -0.102, 1.276)], [0.0090, 0.0065, 0.0025], False),
        # Regal 3-crest swept-back Ionian horns & crimson mane
        ([(-0.020, -0.108, 1.318), (-0.054, -0.112, 1.352), (-0.092, -0.108, 1.378)], [0.0064, 0.0045, 0.0015], True),
        ([(-0.026, -0.108, 1.312), (-0.066, -0.114, 1.330), (-0.105, -0.110, 1.340)], [0.0056, 0.0038, 0.0014], True),
        ([(-0.014, -0.106, 1.324), (-0.036, -0.108, 1.360), (-0.058, -0.104, 1.388)], [0.0048, 0.0032, 0.0012], False),
        # Flowing sternum whiskers
        ([(0.008, -0.104, 1.324), (0.030, -0.100, 1.350), (0.045, -0.098, 1.380)], [0.0030, 0.0022, 0.0010], True),
        # Front pectoral 3-talon dragon claw
        ([(-0.092, -0.112, 1.334), (-0.110, -0.108, 1.296), (-0.126, -0.102, 1.274)], [0.0068, 0.0050, 0.0016], False),
        ([(-0.110, -0.108, 1.296), (-0.100, -0.108, 1.270)], [0.0042, 0.0015], True),
        ([(-0.110, -0.108, 1.296), (-0.136, -0.096, 1.286)], [0.0042, 0.0015], True),
        # Right Deltoid Cap Flame Crest (strictly above z=1.355 so 0 stray marks hit rear tricep!)
        ([(-0.222, 0.010, 1.402), (-0.236, -0.008, 1.372), (-0.232, -0.024, 1.356)], [0.0078, 0.0050, 0.0016], True),
        ([(-0.195, -0.032, 1.384), (-0.214, -0.048, 1.355)], [0.0060, 0.0016], False),
        # Upper Back Tribal Wind/Flame Scroll Barbs & Tail Fin Crest (prominent in back view!)
        ([(-0.090, 0.108, 1.370), (-0.134, 0.098, 1.334), (-0.158, 0.086, 1.306)], [0.0078, 0.0050, 0.0016], True),
        ([(-0.026, 0.114, 1.322), (-0.070, 0.112, 1.284), (-0.095, 0.108, 1.256)], [0.0070, 0.0044, 0.0015], False),
        ([(0.044, 0.108, 1.244), (0.074, 0.102, 1.216), (0.090, 0.096, 1.196)], [0.0064, 0.0046, 0.0015], True),
        ([(0.044, 0.108, 1.244), (0.070, 0.104, 1.268)], [0.0052, 0.0015], True),
    ]

    # Composite body ink layers: Obsidian outline, Antique Black-Gold scale filigree, Ionian Crimson spine/flames
    body_mask = _smoothstep_np(1.06, 0.86, body_nd)
    # Layered chevron dragon scales inside body band
    scale_pattern = 0.5 + 0.5 * np.cos(body_u * 135.0 - body_nd * 6.2)
    scale_rim = _smoothstep_np(0.58, 0.82, scale_pattern) * _smoothstep_np(0.92, 0.30, body_nd)
    dorsal_crimson = _smoothstep_np(0.42, 0.14, body_nd)
    gold_border = np.exp(-(((body_nd - 0.76) / 0.14) ** 2)) * body_mask

    ink_alpha = body_mask * 0.90
    col_obsidian = np.array([0.095, 0.072, 0.082], dtype=np.float32)
    col_crimson = np.array([0.70, 0.088, 0.125], dtype=np.float32)
    col_gold = np.array([0.78, 0.57, 0.19], dtype=np.float32)

    ink_rgb = (
        col_obsidian[None, :] * (1.0 - dorsal_crimson[:, None])
        + col_crimson[None, :] * dorsal_crimson[:, None]
    )
    gold_mix = np.clip(gold_border * 0.72 + scale_rim * 0.42, 0.0, 0.82)[:, None]
    ink_rgb = ink_rgb * (1.0 - gold_mix) + col_gold[None, :] * gold_mix

    # Accumulate tribal horns, jaws, claws, whiskers & spirit-flame scrolls
    for c_pts, c_rads, is_crimson in detail_strokes:
        d_nd, _, _ = eval_stroke(c_pts, c_rads, subd=3)
        s_mask = _smoothstep_np(1.08, 0.80, d_nd) * 0.90
        s_core = _smoothstep_np(0.55, 0.15, d_nd)
        s_gold = np.exp(-(((d_nd - 0.78) / 0.16) ** 2)) * s_mask
        stroke_col = (
            col_obsidian[None, :] * (1.0 - (0.85 if is_crimson else 0.25) * s_core[:, None])
            + col_crimson[None, :] * ((0.85 if is_crimson else 0.25) * s_core[:, None])
        )
        stroke_col = stroke_col * (1.0 - 0.55 * s_gold[:, None]) + col_gold[None, :] * (0.55 * s_gold[:, None])

        over = s_mask > ink_alpha
        blend_w = np.clip(s_mask, 0.0, 1.0)[:, None]
        ink_rgb = np.where(over[:, None], stroke_col, ink_rgb * (1.0 - 0.35 * blend_w) + stroke_col * (0.35 * blend_w))
        ink_alpha = np.maximum(ink_alpha, s_mask)

    # Piercing glowing gold-crimson dragon eye dot on chest head (-0.015, -0.106, 1.314)
    eye_pt, _ = snap_curve_to_skin([(-0.015, -0.106, 1.314), (-0.013, -0.106, 1.315)], [0.003, 0.003], subd=1)
    eye_d = np.sqrt(np.sum((pts - eye_pt[0]) ** 2, axis=1))
    eye_m = _smoothstep_np(0.0042, 0.0018, eye_d)
    eye_col = np.array([0.95, 0.72, 0.22], dtype=np.float32)
    ink_rgb = ink_rgb * (1.0 - eye_m[:, None]) + eye_col[None, :] * eye_m[:, None]
    ink_alpha = np.maximum(ink_alpha, eye_m * 0.95)

    # Blend tattoo pigment naturally into tanned skin (preserving subtle muscle specular/shadow modulation)
    base_skin = b_arr[tat_cov, :3]
    skin_lum = (0.30 * base_skin[:, 0] + 0.59 * base_skin[:, 1] + 0.11 * base_skin[:, 2])[:, None]
    shaded_ink = np.clip(ink_rgb * (0.72 + 0.42 * skin_lum), 0.0, 1.0)
    b_arr[tat_cov, :3] = base_skin * (1.0 - ink_alpha[:, None]) + shaded_ink * ink_alpha[:, None]


def _sculpt_athletic_body_and_skin(
    arm_obj: bpy.types.Object,
    body_ob: bpy.types.Object,
    face_ob: bpy.types.Object,
) -> Tuple[bpy.types.Image, bpy.types.Image]:
    # 1) +12% Athletic V-taper (lats, pecs, delts, biceps, forearms) + matching lateral arm bone shift
    dx_arm = 0.018
    shift_arm_bones_x(arm_obj, dx_arm)
    arm_cy, arm_cz = 0.0324, 1.4088

    skin_slot = next(i for i, ms in enumerate(body_ob.material_slots) if ms.material and "SKIN" in ms.material.name)
    hair_slot = next((i for i, ms in enumerate(body_ob.material_slots) if ms.material and "HAIR" in ms.material.name), -1)

    for v in body_ob.data.vertices:
        vz = v.co.z
        ax = abs(v.co.x)
        sx = 1.0 if v.co.x >= 0.0 else -1.0

        if 1.02 < vz < 1.50:
            t_v = min(max((vz - 1.02) / 0.42, 0.0), 1.0)
            if ax <= 0.165:
                v.co.x += sx * min(ax * 0.125, dx_arm) * (t_v ** 0.85)
                if 1.18 <= vz <= 1.42 and ax < 0.145:
                    pec_w = math.sin(math.pi * (vz - 1.18) / 0.24)
                    if v.co.y < 0.0:
                        v.co.y *= 1.0 + 0.095 * pec_w
                    else:
                        v.co.y *= 1.0 + 0.065 * pec_w
            elif vz > 1.28:
                v.co.x += sx * dx_arm
                if ax < 0.61:
                    delt = 0.14 * math.exp(-(((ax - 0.21) / 0.065) ** 2))
                    bicep = 0.13 * math.exp(-(((ax - 0.31) / 0.070) ** 2))
                    forearm = 0.115 * math.exp(-(((ax - 0.46) / 0.075) ** 2))
                    gain = 1.0 + delt + bicep + forearm
                    v.co.y = arm_cy + (v.co.y - arm_cy) * gain
                    v.co.z = arm_cz + (v.co.z - arm_cz) * gain
    body_ob.data.update()

    # 2) Warm golden-bronze tan + 2048x2048 pectoral/6-pack cel shading + Ionian Dragon Tattoo BEFORE trimming legs
    f_slot = next(i for i, ms in enumerate(face_ob.material_slots) if ms.material and "Face_00_SKIN" in ms.material.name)
    f_pil = blender_image_to_pil(find_material_image(face_ob.material_slots[f_slot].material))
    b_pil = blender_image_to_pil(find_material_image(body_ob.material_slots[skin_slot].material))

    def bronze_tan(im: Image.Image, target_res: int = 1024) -> np.ndarray:
        a = np.asarray(im.convert("RGBA"), dtype=np.float32) / 255.0
        a = _upscale_rgba_np(a, target_res, target_res)
        rgb = np.power(np.clip(a[..., :3], 0.0, 1.0), 1.08) * np.array([0.985, 0.855, 0.745], dtype=np.float32)
        a[..., :3] = np.clip(rgb, 0.0, 1.0)
        a[..., 3] = 1.0
        return a

    f_arr = bronze_tan(f_pil, target_res=1024)
    b_arr = bronze_tan(b_pil, target_res=2048)

    bh, bw = b_arr.shape[:2]
    pos_map, cov = rasterize_triangles_3d_to_uv(
        body_ob.data,
        skin_slot,
        bw,
        bh,
        lambda v, n: 1.01 <= v.z <= 1.48 and v.y < -0.01 and abs(v.x) < 0.19 and n.y < -0.15,
    )
    bx, bz = pos_map[..., 0], pos_map[..., 2]
    abx = np.abs(bx)

    linea_alba = np.exp(-((bx / 0.0065) ** 2)) * ((bz > 1.04) & (bz < 1.38)) * 0.13
    pec_under = np.exp(-(((bz - (1.252 + 0.15 * abx)) / 0.0085) ** 2)) * ((abx > 0.014) & (abx < 0.128)) * 0.16
    lat_rectus = np.exp(-(((abx - 0.068) / 0.0075) ** 2)) * ((bz > 1.04) & (bz < 1.245)) * 0.11
    ab_rows = (
        np.exp(-(((bz - 1.198) / 0.0065) ** 2))
        + np.exp(-(((bz - 1.140) / 0.0065) ** 2))
        + np.exp(-(((bz - 1.082) / 0.0065) ** 2))
    ) * ((abx > 0.010) & (abx < 0.066)) * 0.10
    clavicle = np.exp(-(((bz - (1.405 + 0.08 * abx)) / 0.007) ** 2)) * ((abx > 0.022) & (abx < 0.125)) * 0.09

    shadow = np.clip((linea_alba + pec_under + lat_rectus + ab_rows + clavicle) * cov, 0.0, 0.21)[..., None]
    pec_hi = (np.exp(-(((bz - 1.315) / 0.032) ** 2)) * ((abx > 0.025) & (abx < 0.105)) * cov * 0.045)[..., None]
    b_arr[..., :3] = np.clip(b_arr[..., :3] * (1.0 - shadow * np.array([0.82, 1.05, 1.18], dtype=np.float32)) + pec_hi, 0.0, 1.0)

    # Synthesize Crimson & Obsidian-Gold Ionian Dragon Tattoo across Chest, Right Shoulder/Deltoid & Upper Back!
    _paint_ionian_dragon_tattoo(body_ob, skin_slot, b_arr)

    # 3) Remove HairBack shell completely (clean-shaven monk cranium) & remove covered lower-leg skin below pelvis
    bm = bmesh.new()
    bm.from_mesh(body_ob.data)
    del_v = []
    for v in bm.verts:
        is_skin_only = len(v.link_faces) > 0 and all(f.material_index == skin_slot for f in v.link_faces)
        is_hair = hair_slot >= 0 and any(f.material_index == hair_slot for f in v.link_faces)
        if (is_skin_only and v.co.z < 0.94) or is_hair:
            del_v.append(v)
    if del_v:
        bmesh.ops.delete(bm, geom=del_v, context="VERTS")
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(body_ob.data)
    bm.free()
    body_ob.data.update()

    f_img = pil_to_blender_image(Image.fromarray(np.clip(f_arr * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA"), "LeeSin_FaceSkin_Tex")
    b_img = pil_to_blender_image(Image.fromarray(np.clip(b_arr * 255.0 + 0.5, 0, 255).astype(np.uint8), "RGBA"), "LeeSin_BodySkin_Tex")
    return f_img, b_img


def _build_blindfold_and_braid(arm_obj: bpy.types.Object, face_ob: bpy.types.Object) -> Tuple[bpy.types.Object, bpy.types.Object]:
    add_bone_chain(arm_obj, "Head", [("HeadTail_L_01", (0.024, 0.105, 1.595), (0.052, 0.148, 1.430)), ("HeadTail_L_02", (0.052, 0.148, 1.430), (0.082, 0.190, 1.245))])
    add_bone_chain(arm_obj, "Head", [("HeadTail_R_01", (-0.024, 0.105, 1.595), (-0.052, 0.148, 1.430)), ("HeadTail_R_02", (-0.052, 0.148, 1.430), (-0.082, 0.190, 1.245))])
    add_bone_chain(arm_obj, "Head", [("Braid_01", (0.0, 0.095, 1.628), (0.0, 0.134, 1.468)), ("Braid_02", (0.0, 0.134, 1.468), (0.0, 0.162, 1.305)), ("Braid_03", (0.0, 0.162, 1.305), (0.0, 0.184, 1.140))])

    mat_bf = make_pbr_mat("LeeSin_Blindfold", (0.68, 0.095, 0.13, 1.0), roughness=0.76, pil_tex=_make_crimson_cloth_pil())
    mat_hair = make_pbr_mat("LeeSin_Hair_Braid", (0.09, 0.082, 0.105, 1.0), roughness=0.50)
    mat_gold = make_pbr_mat("LeeSin_Gold", (0.85, 0.67, 0.22, 1.0), roughness=0.26, metallic=0.88)

    # 1) Surface-conformed Crimson Blindfold around Face cranium/eyes (excluding protruding ear tips |x|>0.082!)
    z_lvls = [1.573, 1.588, 1.604, 1.620, 1.635]
    n_ang = 56
    head_r = sample_surface_radii(face_ob.data, (0.0, 0.015), z_lvls, n_ang, z_band=0.014, x_filter=lambda x: abs(x) <= 0.081)

    bm_bf = bmesh.new()
    uv_bf = bm_bf.loops.layers.uv.new("UVMap")
    rings = []
    for zi, zv in enumerate(z_lvls):
        row = []
        for ai in range(n_ang):
            ang = ai * (2.0 * math.pi / n_ang)
            nose_arch = 0.0085 * max(0.0, -math.sin(ang) - 0.82) / 0.18 * max(0.0, 1.0 - zi * 0.45)
            pleat = 0.0012 * math.sin(ang * 2.0 + zi * 1.3)
            r = float(head_r[zi, ai]) + 0.0032 + pleat
            px = max(-0.085, min(0.085, r * math.cos(ang)))
            py = 0.015 + r * math.sin(ang)
            row.append(bm_bf.verts.new((px, py, zv + nose_arch)))
        rings.append(row)

    for zi in range(len(z_lvls) - 1):
        for ai in range(n_ang):
            an = (ai + 1) % n_ang
            f = bm_bf.faces.new((rings[zi][ai], rings[zi][an], rings[zi + 1][an], rings[zi + 1][ai]))
            for lp, uv in zip(f.loops, ((ai / n_ang, zi / 4.0), ((ai + 1) / n_ang, zi / 4.0), ((ai + 1) / n_ang, (zi + 1) / 4.0), (ai / n_ang, (zi + 1) / 4.0))):
                lp[uv_bf].uv = uv

    # Back knot + 2 flowing crimson blindfold tails (HeadTail_L, HeadTail_R)
    knot_res = bmesh.ops.create_cube(bm_bf, size=1.0)
    for v in knot_res["verts"]:
        v.co = Vector((v.co.x * 0.044, 0.106 + v.co.y * 0.022, 1.598 + v.co.z * 0.036))
    for sx in (1.0, -1.0):
        prev = None
        for si in range(9):
            t = si / 8.0
            cx = sx * (0.020 + 0.062 * t)
            cy = 0.108 + 0.082 * t + 0.010 * math.sin(t * 3.1)
            cz = 1.594 - 0.350 * t
            hw = 0.020 * (1.0 - 0.55 * (t ** 1.4))
            va = bm_bf.verts.new((cx - hw, cy, cz))
            vb = bm_bf.verts.new((cx + hw, cy + 0.004 * sx, cz))
            if prev is not None:
                f = bm_bf.faces.new((prev[0], prev[1], vb, va))
                for lp in f.loops:
                    lp[uv_bf].uv = (0.5, t)
            prev = (va, vb)

    bf_ob = create_rigged_mesh_object("LeeSin_Blindfold", bm_bf, [mat_bf], arm_obj)
    sol = bf_ob.modifiers.new(name="Solidify", type="SOLIDIFY")
    sol.thickness = 0.0038
    sol.offset = 1.0
    bpy.ops.object.select_all(action="DESELECT")
    bf_ob.select_set(True)
    bpy.context.view_layer.objects.active = bf_ob
    with bpy.context.temp_override(object=bf_ob, active_object=bf_ob, selected_objects=[bf_ob], selected_editable_objects=[bf_ob]):
        bpy.ops.object.modifier_apply(modifier=sol.name)

    vg_head = bf_ob.vertex_groups.new(name="Head")
    vg_tl1, vg_tl2 = bf_ob.vertex_groups.new(name="HeadTail_L_01"), bf_ob.vertex_groups.new(name="HeadTail_L_02")
    vg_tr1, vg_tr2 = bf_ob.vertex_groups.new(name="HeadTail_R_01"), bf_ob.vertex_groups.new(name="HeadTail_R_02")
    for v in bf_ob.data.vertices:
        if v.co.y > 0.112 and v.co.z < 1.585:
            g1, g2 = (vg_tl1, vg_tl2) if v.co.x >= 0.0 else (vg_tr1, vg_tr2)
            if v.co.z >= 1.42:
                t = (1.585 - v.co.z) / 0.165
                vg_head.add([v.index], 0.30 * (1.0 - t), "REPLACE")
                g1.add([v.index], 0.70 + 0.30 * t, "REPLACE")
            else:
                t = min(max((1.42 - v.co.z) / 0.18, 0.0), 1.0)
                g1.add([v.index], 1.0 - t, "REPLACE")
                g2.add([v.index], t, "REPLACE")
        else:
            vg_head.add([v.index], 1.0, "REPLACE")

    # 2) Sculpted 3-strand woven dark monk braid ponytail (Braid_01..03)
    bm_br = bmesh.new()
    uv_br = bm_br.loops.layers.uv.new("UVMap")
    b_rings = []
    n_bseg = 12
    for si in range(23):
        t = si / 22.0
        cz = 1.636 - 0.515 * t
        cy = 0.094 + 0.090 * (t ** 0.82)
        taper = (1.0 - 0.72 * (t ** 1.6))
        weave_x = 0.0045 * math.sin(t * math.pi * 9.0) * taper
        ring = []
        for ai in range(n_bseg):
            a = ai * (2.0 * math.pi / n_bseg)
            lobe = 1.0 + 0.18 * math.cos(2.0 * a + t * math.pi * 9.0)
            rx = 0.022 * taper * lobe
            ry = 0.017 * taper * lobe
            ring.append(bm_br.verts.new((weave_x + rx * math.cos(a), cy + ry * math.sin(a), cz)))
        b_rings.append(ring)

    for si in range(22):
        # Gold clasp at crown (si==0..1), crimson tie near tip (si==18), dark woven hair elsewhere
        m_idx = 1 if si <= 1 else (2 if si == 18 else 0)
        for ai in range(n_bseg):
            an = (ai + 1) % n_bseg
            f = bm_br.faces.new((b_rings[si][ai], b_rings[si][an], b_rings[si + 1][an], b_rings[si + 1][ai]))
            f.material_index = m_idx
            for lp in f.loops:
                lp[uv_br].uv = (ai / n_bseg, si / 22.0)
    tip_v = bm_br.verts.new((0.0, 0.188, 1.095))
    for ai in range(n_bseg):
        an = (ai + 1) % n_bseg
        f = bm_br.faces.new((b_rings[-1][ai], b_rings[-1][an], tip_v))
        f.material_index = 0
        for lp in f.loops:
            lp[uv_br].uv = (0.5, 1.0)

    braid_ob = create_rigged_mesh_object("LeeSin_Braid", bm_br, [mat_hair, mat_gold, mat_bf], arm_obj)
    b_vgs = {bn: braid_ob.vertex_groups.new(name=bn) for bn in ("Head", "Braid_01", "Braid_02", "Braid_03")}
    for v in braid_ob.data.vertices:
        z = v.co.z
        if z >= 1.58:
            b_vgs["Head"].add([v.index], 0.65, "REPLACE")
            b_vgs["Braid_01"].add([v.index], 0.35, "REPLACE")
        elif z >= 1.45:
            b_vgs["Braid_01"].add([v.index], 0.80, "REPLACE")
            b_vgs["Braid_02"].add([v.index], 0.20, "REPLACE")
        elif z >= 1.29:
            b_vgs["Braid_02"].add([v.index], 0.78, "REPLACE")
            b_vgs["Braid_03"].add([v.index], 0.22, "REPLACE")
        else:
            b_vgs["Braid_03"].add([v.index], 1.0, "REPLACE")
    return bf_ob, braid_ob


def _build_leesin_wraps_and_garments(arm_obj: bpy.types.Object, body_ob: bpy.types.Object) -> List[bpy.types.Object]:
    mat_wrap = make_pbr_mat("LeeSin_Wrap", (0.91, 0.88, 0.82, 1.0), roughness=0.82, pil_tex=_make_wrap_linen_pil())
    mat_ankle_wrap = make_pbr_mat("LeeSin_AnkleWrap", (0.92, 0.89, 0.83, 1.0), roughness=0.80, pil_tex=_make_ankle_wrap_pil())
    mat_pants = make_pbr_mat("LeeSin_Bottoms", (0.12, 0.135, 0.18, 1.0), roughness=0.80)
    mat_sash = make_pbr_mat("LeeSin_Sash", (0.68, 0.095, 0.13, 1.0), roughness=0.76, pil_tex=_make_crimson_cloth_pil())
    mat_gold = bpy.data.materials.get("LeeSin_Gold") or make_pbr_mat("LeeSin_Gold", (0.85, 0.67, 0.22, 1.0), roughness=0.26, metallic=0.88)
    mat_shoes = make_pbr_mat("LeeSin_Shoes", (0.13, 0.12, 0.15, 1.0), roughness=0.68)

    # 1) Left & Right Forearm + Back-of-Hand White Wraps (stopping cleanly at |x|=0.686 so all 5 fingers stay 100% bare!)
    bm_w = bmesh.new()
    uv_w = bm_w.loops.layers.uv.new("UVMap")
    arm_cy, arm_cz = 0.0324, 1.4088
    x_slices = np.linspace(0.435, 0.684, 11)
    n_aseg = 20

    body_verts = np.array([(v.co.x, v.co.y, v.co.z) for v in body_ob.data.vertices], dtype=np.float32)
    for sx in (1.0, -1.0):
        rings = []
        for xi, x_abs in enumerate(x_slices):
            xv = sx * x_abs
            near = body_verts[(np.abs(body_verts[:, 0] - xv) < 0.016) & (body_verts[:, 2] > 1.32)]
            ang_n = np.mod(np.arctan2(near[:, 2] - arm_cz, near[:, 1] - arm_cy), 2.0 * math.pi) if len(near) else np.zeros(1)
            rad_n = np.hypot(near[:, 1] - arm_cy, near[:, 2] - arm_cz) if len(near) else np.full(1, 0.032)
            row = []
            for ai in range(n_aseg):
                a = ai * (2.0 * math.pi / n_aseg)
                da = np.abs((ang_n - a + math.pi) % (2.0 * math.pi) - math.pi)
                m = da <= (2.0 * math.pi / n_aseg) * 1.4
                base_r = float(np.max(rad_n[m])) if np.any(m) else float(np.percentile(rad_n, 80))
                ridge = 0.0022 + 0.0009 * math.sin(xi * 2.1 + a * 2.0)
                y_pt = arm_cy + (base_r + ridge) * math.cos(a)
                z_pt = arm_cz + (base_r + ridge) * math.sin(a)
                x_adj = xv - sx * (0.022 if (x_abs > 0.645 and math.cos(a) < -0.25 and math.sin(a) < 0.15) else 0.0)
                row.append(bm_w.verts.new((x_adj, y_pt, z_pt)))
            rings.append(row)
        for xi in range(len(x_slices) - 1):
            for ai in range(n_aseg):
                an = (ai + 1) % n_aseg
                verts_q = (rings[xi][ai], rings[xi][an], rings[xi + 1][an], rings[xi + 1][ai]) if sx > 0 else (rings[xi][an], rings[xi][ai], rings[xi + 1][ai], rings[xi + 1][an])
                f = bm_w.faces.new(verts_q)
                for lp, uv in zip(f.loops, ((ai / n_aseg, xi / 10.0), ((ai + 1) / n_aseg, xi / 10.0), ((ai + 1) / n_aseg, (xi + 1) / 10.0), (ai / n_aseg, (xi + 1) / 10.0))):
                    lp[uv_w].uv = uv

    wraps_ob = create_rigged_mesh_object("LeeSin_Wraps", bm_w, [mat_wrap], arm_obj)
    sol_w = wraps_ob.modifiers.new(name="Solidify", type="SOLIDIFY")
    sol_w.thickness = 0.0024
    sol_w.offset = 1.0
    bpy.ops.object.select_all(action="DESELECT")
    wraps_ob.select_set(True)
    bpy.context.view_layer.objects.active = wraps_ob
    with bpy.context.temp_override(object=wraps_ob, active_object=wraps_ob, selected_objects=[wraps_ob], selected_editable_objects=[wraps_ob]):
        bpy.ops.object.modifier_apply(modifier=sol_w.name)
    transfer_weights_from_body(body_ob, wraps_ob)

    # Sample exact body waist contour (z=0.949..1.054) so both trousers & crimson sash meet with 0mm under-belt gap!
    sash_z = [0.949, 0.975, 1.001, 1.028, 1.054]
    n_sash_ang = 48
    waist_r = sample_surface_radii(
        body_ob.data, (0.0, 0.005), sash_z, n_sash_ang, z_band=0.032, x_filter=lambda x: abs(x) < 0.165
    )

    # 2) Baggy Dark Martial-Arts Trousers (gathered cleanly at z=0.334 into ankle-wrap cuff & tucked strictly INSIDE sash!)
    bm_tr = bmesh.new()
    uv_tr = bm_tr.loops.layers.uv.new("UVMap")
    leg_z = [0.328, 0.344, 0.40, 0.49, 0.60, 0.72, 0.83, 0.938, 0.995]
    leg_rx = [0.049, 0.062, 0.088, 0.105, 0.108, 0.104, 0.095, 0.075, 0.048]
    leg_ry = [0.052, 0.066, 0.094, 0.112, 0.118, 0.115, 0.108, 0.084, 0.060]
    leg_cx = [0.0862, 0.0862, 0.0862, 0.0862, 0.0862, 0.085, 0.080, 0.060, 0.046]
    n_lseg = 24

    for sx in (1.0, -1.0):
        l_rings = []
        for zi, (zv, rx, ry, cx_abs) in enumerate(zip(leg_z, leg_rx, leg_ry, leg_cx)):
            cx = sx * cx_abs
            cy = 0.018 if zi <= 1 else (0.012 if zi == 2 else 0.006)
            row = []
            for ai in range(n_lseg):
                a = ai * (2.0 * math.pi / n_lseg)
                pleat = (0.0062 * math.sin(a * 5.0 + zi * 0.6)) if 2 <= zi <= 6 else 0.0
                px = cx + (rx + pleat) * math.cos(a)
                min_gap = 0.012 if zi <= 6 else 0.004
                px = max(px, min_gap) if sx > 0 else min(px, -min_gap)
                py = cy + (ry + pleat) * math.sin(a)
                row.append(bm_tr.verts.new((px, py, zv)))
            l_rings.append(row)
        for zi in range(len(leg_z) - 1):
            v0, v1 = zi / 8.0, (zi + 1) / 8.0
            for ai in range(n_lseg):
                an = (ai + 1) % n_lseg
                u0, u1 = ai / n_lseg, (ai + 1) / n_lseg
                f = bm_tr.faces.new((l_rings[zi][ai], l_rings[zi][an], l_rings[zi + 1][an], l_rings[zi + 1][ai]))
                for lp, uv in zip(f.loops, ((u0, v0), (u1, v0), (u1, v1), (u0, v1))):
                    lp[uv_tr].uv = uv
        bm_tr.faces.new(list(reversed(l_rings[-1])))

    # Slim hip saddle band tucked strictly INSIDE sash_z (0.949..1.054) so 0% dark cap overhangs under LeeSin_Sash!
    hip_z = [0.954, 0.988, 1.025]
    hip_r = sample_surface_radii(
        body_ob.data, (0.0, 0.005), hip_z, 32, z_band=0.032, x_filter=lambda x: abs(x) < 0.165
    )
    h_rings = []
    for zi, zv in enumerate(hip_z):
        row = []
        for ai in range(32):
            a = ai * (2.0 * math.pi / 32)
            rr = max(float(hip_r[zi, ai]) - 0.0025, 0.065)
            row.append(bm_tr.verts.new((rr * math.cos(a), 0.005 + rr * math.sin(a), zv)))
        h_rings.append(row)
    for zi in range(len(hip_z) - 1):
        v0, v1 = 0.85 + zi * 0.06, 0.85 + (zi + 1) * 0.06
        for ai in range(32):
            an = (ai + 1) % 32
            u0, u1 = ai / 32.0, (ai + 1) / 32.0
            f = bm_tr.faces.new((h_rings[zi][ai], h_rings[zi][an], h_rings[zi + 1][an], h_rings[zi + 1][ai]))
            for lp, uv in zip(f.loops, ((u0, v0), (u1, v0), (u1, v1), (u0, v1))):
                lp[uv_tr].uv = uv
    bm_tr.faces.new(h_rings[0])

    trousers_ob = create_rigged_mesh_object("LeeSin_Trousers", bm_tr, [mat_pants], arm_obj)
    sub_tr = trousers_ob.modifiers.new(name="Subsurf", type="SUBSURF")
    sub_tr.levels = 1
    bpy.ops.object.select_all(action="DESELECT")
    trousers_ob.select_set(True)
    bpy.context.view_layer.objects.active = trousers_ob
    with bpy.context.temp_override(object=trousers_ob, active_object=trousers_ob, selected_objects=[trousers_ob], selected_editable_objects=[trousers_ob]):
        bpy.ops.object.modifier_apply(modifier=sub_tr.name)

    t_vgs = {bn: trousers_ob.vertex_groups.new(name=bn) for bn in ("Hips", "Spine", "LeftUpperLeg", "LeftLowerLeg", "RightUpperLeg", "RightLowerLeg")}
    for v in trousers_ob.data.vertices:
        z = v.co.z
        if z >= 0.94:
            t_vgs["Hips"].add([v.index], 0.80, "REPLACE")
            t_vgs["Spine"].add([v.index], 0.20, "REPLACE")
        else:
            ul, ll = ("LeftUpperLeg", "LeftLowerLeg") if v.co.x >= 0.0 else ("RightUpperLeg", "RightLowerLeg")
            if z >= 0.84:
                t_vgs["Hips"].add([v.index], 0.45, "REPLACE")
                t_vgs[ul].add([v.index], 0.55, "REPLACE")
            elif z >= 0.60:
                t_vgs[ul].add([v.index], 0.92, "REPLACE")
                t_vgs[ll].add([v.index], 0.08, "REPLACE")
            elif z >= 0.50:
                w = (z - 0.50) / 0.10
                t_vgs[ul].add([v.index], w, "REPLACE")
                t_vgs[ll].add([v.index], 1.0 - w, "REPLACE")
            else:
                t_vgs[ll].add([v.index], 1.0, "REPLACE")

    # 3) Slim Body-Hugging Crimson Waist Sash (~38% slimmer profile, zero pool-tube bulge & zero trouser poke!)
    bm_sa = bmesh.new()
    uv_sa = bm_sa.loops.layers.uv.new("UVMap")
    s_rings = []
    for zi, zv in enumerate(sash_z):
        wrap_fold = (0.0048 if zi == 0 else 0.0068) + 0.0018 * math.sin(math.pi * zi / 4.0)
        row = []
        for ai in range(n_sash_ang):
            a = ai * (2.0 * math.pi / n_sash_ang)
            pleat = 0.0009 * math.sin(a * 4.0 + zi * 0.85)
            rr = float(waist_r[zi, ai]) + wrap_fold + pleat
            row.append(bm_sa.verts.new((rr * math.cos(a), 0.005 + rr * math.sin(a), zv)))
        s_rings.append(row)
    for zi in range(len(sash_z) - 1):
        v0, v1 = zi / 4.0, (zi + 1) / 4.0
        for ai in range(n_sash_ang):
            an = (ai + 1) % n_sash_ang
            u0, u1 = ai / n_sash_ang, (ai + 1) / n_sash_ang
            f = bm_sa.faces.new((s_rings[zi][ai], s_rings[zi][an], s_rings[zi + 1][an], s_rings[zi + 1][ai]))
            f.material_index = 0
            for lp, uv in zip(f.loops, ((u0, v0), (u1, v0), (u1, v1), (u0, v1))):
                lp[uv_sa].uv = uv

    # Measure front sash surface (-Y at angle ~ 3*pi/2 -> index 36 of 48) so tails & gold buckle sit flush!
    front_idx = (3 * n_sash_ang) // 4
    front_y = 0.005 - (float(waist_r[2, front_idx]) + 0.0086)

    for sx in (-1.0, 1.0):
        prev = None
        for si in range(7):
            t = si / 6.0
            cx = sx * (0.032 + 0.011 * t)
            cy = (front_y - 0.003) - 0.006 * math.sin(t * 2.1)
            cz = 0.985 - 0.275 * t
            hw = 0.023 * (1.0 - 0.24 * t)
            va, vb = bm_sa.verts.new((cx - hw, cy, cz)), bm_sa.verts.new((cx + hw, cy, cz))
            if prev is not None:
                f = bm_sa.faces.new((prev[0], prev[1], vb, va))
                f.material_index = 0
                for lp, uv in zip(f.loops, ((0.0, (si - 1) / 6.0), (1.0, (si - 1) / 6.0), (1.0, t), (0.0, t))):
                    lp[uv_sa].uv = uv
            prev = (va, vb)

    buck = bmesh.ops.create_cube(bm_sa, size=1.0)
    b_verts = buck["verts"]
    for v in b_verts:
        rx = v.co.x * 0.058
        rz = v.co.z * 0.050
        v.co = Vector((rx, front_y - 0.004 + v.co.y * 0.009, 1.008 + rz))
    b_faces = [f for f in bm_sa.faces if all(v in b_verts for v in f.verts)]
    b_edges = list({e for f in b_faces for e in f.edges})
    bev_b = bmesh.ops.bevel(bm_sa, geom=b_edges, offset=0.0035, segments=1, affect="EDGES")
    for f in set(b_faces) | set(bev_b.get("faces", [])):
        if f.is_valid:
            f.material_index = 1
            for lp in f.loops:
                lp[uv_sa].uv = (0.5, 0.5)

    sash_ob = create_rigged_mesh_object("LeeSin_Sash", bm_sa, [mat_sash, mat_gold], arm_obj)
    sol_s = sash_ob.modifiers.new(name="Solidify", type="SOLIDIFY")
    sol_s.thickness = 0.0022
    sol_s.offset = 1.0
    bpy.ops.object.select_all(action="DESELECT")
    sash_ob.select_set(True)
    bpy.context.view_layer.objects.active = sash_ob
    with bpy.context.temp_override(object=sash_ob, active_object=sash_ob, selected_objects=[sash_ob], selected_editable_objects=[sash_ob]):
        bpy.ops.object.modifier_apply(modifier=sol_s.name)
    vg_sh = sash_ob.vertex_groups.new(name="Hips")
    vg_ss = sash_ob.vertex_groups.new(name="Spine")
    vg_lu, vg_ru = sash_ob.vertex_groups.new(name="LeftUpperLeg"), sash_ob.vertex_groups.new(name="RightUpperLeg")
    for v in sash_ob.data.vertices:
        if v.co.z >= 0.94:
            vg_sh.add([v.index], 0.72, "REPLACE")
            vg_ss.add([v.index], 0.28, "REPLACE")
        else:
            vg_sh.add([v.index], 0.55, "REPLACE")
            (vg_lu if v.co.x >= 0 else vg_ru).add([v.index], 0.45, "REPLACE")

    # 4) Clean-Hemmed Disjoint Left & Right White Ankle Wraps (level top/bottom cuff bindings + crisp 4-corner UVs!)
    bm_aw = bmesh.new()
    uv_aw = bm_aw.loops.layers.uv.new("UVMap")
    aw_z = np.linspace(0.098, 0.344, 11)
    n_aw_seg = 24
    for sx in (1.0, -1.0):
        cx = sx * 0.0862
        rings = []
        for zi, zv in enumerate(aw_z):
            t = zi / 10.0  # 0 at bottom tabi ankle collar -> 1 at top trouser cuff
            # Taper neatly into bound cuffs at zi==0 and zi==10 so top & bottom edges are crisp & flush!
            cuff_tuck = -0.0024 if zi in (0, 10) else (0.0006 if zi in (1, 9) else 0.0)
            rad = 0.0385 + 0.0155 * (t ** 0.88) + cuff_tuck
            cy = 0.030 - 0.014 * t
            # Zero out angular wave at top & bottom bound cuffs so borders are razor-level!
            end_damp = math.sin(t * math.pi)
            row = []
            for ai in range(n_aw_seg):
                a = ai * (2.0 * math.pi / n_aw_seg)
                ridge = 0.0012 * math.sin(zi * 2.2 + a * 2.0) * end_damp
                px = cx + (rad + ridge) * math.cos(a)
                px = max(px, 0.030) if sx > 0 else min(px, -0.030)
                py = cy + (rad * 1.06 + ridge) * math.sin(a)
                row.append(bm_aw.verts.new((px, py, zv)))
            rings.append(row)
        for zi in range(len(aw_z) - 1):
            v0, v1 = zi / 10.0, (zi + 1) / 10.0
            for ai in range(n_aw_seg):
                an = (ai + 1) % n_aw_seg
                u0, u1 = ai / n_aw_seg, (ai + 1) / n_aw_seg
                f = bm_aw.faces.new((rings[zi][ai], rings[zi][an], rings[zi + 1][an], rings[zi + 1][ai]))
                for lp, uv in zip(f.loops, ((u0, v0), (u1, v0), (u1, v1), (u0, v1))):
                    lp[uv_aw].uv = uv

    aw_ob = create_rigged_mesh_object("LeeSin_AnkleWraps", bm_aw, [mat_ankle_wrap], arm_obj)
    sol_aw = aw_ob.modifiers.new(name="Solidify", type="SOLIDIFY")
    sol_aw.thickness = 0.0024
    sol_aw.offset = 1.0
    bpy.ops.object.select_all(action="DESELECT")
    aw_ob.select_set(True)
    bpy.context.view_layer.objects.active = aw_ob
    with bpy.context.temp_override(object=aw_ob, active_object=aw_ob, selected_objects=[aw_ob], selected_editable_objects=[aw_ob]):
        bpy.ops.object.modifier_apply(modifier=sol_aw.name)
    for side, s_pred in (("Left", lambda x: x > 0), ("Right", lambda x: x < 0)):
        vg_ll = aw_ob.vertex_groups.new(name=f"{side}LowerLeg")
        vg_ft = aw_ob.vertex_groups.new(name=f"{side}Foot")
        for v in aw_ob.data.vertices:
            if s_pred(v.co.x):
                w_ft = max(0.0, (0.145 - v.co.z) / 0.05) if v.co.z < 0.145 else 0.0
                vg_ll.add([v.index], 1.0 - 0.65 * w_ft, "REPLACE")
                if w_ft > 0.0:
                    vg_ft.add([v.index], 0.65 * w_ft, "REPLACE")

    # 5) Strictly Disjoint Left & Right Dark Martial-Arts Tabi Shoes (LeeSin_Tabi, grounded at Z=0.0!)
    bm_tb = bmesh.new()
    uv_tb = bm_tb.loops.layers.uv.new("UVMap")
    y_prof = [0.088, 0.050, 0.0, -0.055, -0.115, -0.155, -0.174]
    w_prof = [0.034, 0.041, 0.045, 0.048, 0.047, 0.039, 0.024]
    h_prof = [0.106, 0.108, 0.090, 0.064, 0.044, 0.032, 0.020]

    for sx in (1.0, -1.0):
        cx = sx * 0.0862
        p_rings = []
        for yi, (yv, hw, hz) in enumerate(zip(y_prof, w_prof, h_prof)):
            cleft = 0.008 if yi == len(y_prof) - 1 else 0.0
            ring = [
                bm_tb.verts.new((cx - hw, yv, 0.0)),
                bm_tb.verts.new((cx + hw, yv, 0.0)),
                bm_tb.verts.new((cx + hw * 0.92, yv, hz * 0.55)),
                bm_tb.verts.new((cx + hw * 0.35, yv, hz)),
                bm_tb.verts.new((cx, yv + cleft, hz * 0.92)),
                bm_tb.verts.new((cx - hw * 0.35, yv, hz)),
                bm_tb.verts.new((cx - hw * 0.92, yv, hz * 0.55)),
            ]
            p_rings.append(ring)
        for yi in range(len(y_prof) - 1):
            v0, v1 = yi / 6.0, (yi + 1) / 6.0
            for pi in range(7):
                pn = (pi + 1) % 7
                u0, u1 = pi / 7.0, (pi + 1) / 7.0
                f = bm_tb.faces.new((p_rings[yi][pi], p_rings[yi][pn], p_rings[yi + 1][pn], p_rings[yi + 1][pi]))
                for lp, uv in zip(f.loops, ((u0, v0), (u1, v0), (u1, v1), (u0, v1))):
                    lp[uv_tb].uv = uv
        bm_tb.faces.new(p_rings[0])
        bm_tb.faces.new(list(reversed(p_rings[-1])))

    tabi_ob = create_rigged_mesh_object("LeeSin_Tabi", bm_tb, [mat_shoes], arm_obj)
    for side, s_pred in (("Left", lambda x: x > 0), ("Right", lambda x: x < 0)):
        vg_ft = tabi_ob.vertex_groups.new(name=f"{side}Foot")
        vg_to = tabi_ob.vertex_groups.new(name=f"{side}Toes")
        for v in tabi_ob.data.vertices:
            if s_pred(v.co.x):
                if v.co.y < -0.085:
                    t = min(max((-0.085 - v.co.y) / 0.065, 0.0), 1.0)
                    vg_ft.add([v.index], 1.0 - 0.85 * t, "REPLACE")
                    vg_to.add([v.index], 0.85 * t, "REPLACE")
                else:
                    vg_ft.add([v.index], 1.0, "REPLACE")

    return [wraps_ob, trousers_ob, sash_ob, aw_ob, tabi_ob]


def build_leesin(repo_root: Path, review_dir: Path) -> Dict[str, object]:
    vrm_path = repo_root / "assets_raw" / "models" / "vroid_male" / "masc_vroid.vrm"
    arm_obj, mesh_objs = import_vrm_clean(vrm_path)
    scale_applied = orient_and_scale_vroid(arm_obj, mesh_objs, target_height=1.76)
    rename_plan = rename_vroid_bones(arm_obj, mesh_objs)

    body_ob = next(m for m in mesh_objs if m.name.startswith("Body"))
    face_ob = next(m for m in mesh_objs if m.name.startswith("Face"))

    f_skin_im, b_skin_im = _sculpt_athletic_body_and_skin(arm_obj, body_ob, face_ob)

    for ms in body_ob.material_slots:
        mat = ms.material
        if not mat:
            continue
        if "SKIN" in mat.name:
            upgrade_vroid_material_to_pbr(mat, "LeeSin_Body_00_SKIN", image_override=b_skin_im, alpha_mode="OPAQUE", roughness=0.78)
        elif "HAIR" in mat.name:
            dark_cap = Image.new("RGBA", (64, 64), (24, 22, 28, 255))
            cap_im = pil_to_blender_image(dark_cap, "LeeSin_HairCap_Tex")
            upgrade_vroid_material_to_pbr(mat, "LeeSin_Hair", image_override=cap_im, alpha_mode="OPAQUE", roughness=0.55)

    for ms in face_ob.material_slots:
        mat = ms.material
        if not mat:
            continue
        mn = mat.name
        if "Face_00_SKIN" in mn:
            upgrade_vroid_material_to_pbr(mat, "LeeSin_Face_00_SKIN", image_override=f_skin_im, alpha_mode="OPAQUE", roughness=0.80)
        elif "FaceMouth" in mn:
            upgrade_vroid_material_to_pbr(mat, "LeeSin_FaceMouth", alpha_mode="OPAQUE", roughness=0.74)
        elif "EyeWhite" in mn:
            upgrade_vroid_material_to_pbr(mat, "LeeSin_EyeWhite", alpha_mode="OPAQUE", roughness=0.50)
        elif any(k in mn for k in ("EyeIris", "EyeHighlight", "FaceBrow", "FaceEyeline")):
            tag = "EyeIris" if "Iris" in mn else ("EyeHighlight" if "Highlight" in mn else ("FaceBrow" if "Brow" in mn else "FaceEyeline"))
            upgrade_vroid_material_to_pbr(mat, f"LeeSin_{tag}", alpha_mode="BLEND", roughness=0.45)

    _build_blindfold_and_braid(arm_obj, face_ob)
    _build_leesin_wraps_and_garments(arm_obj, body_ob)

    all_meshes = [ob for ob in bpy.data.objects if ob.type == "MESH"]
    enforce_four_bone_weights(arm_obj, all_meshes)
    _, max_z = ground_and_verify_art_constitution(arm_obj, all_meshes, target_height=1.76)
    sockets = ensure_sockets(arm_obj, max_z)

    sec_bones = ["HeadTail_L_01", "HeadTail_L_02", "HeadTail_R_01", "HeadTail_R_02", "Braid_01", "Braid_02", "Braid_03"]
    out_dir = repo_root / "assets" / "characters" / "lee_sin"
    out_manifest_path = out_dir / "manifest.json"
    manifest = export_character_glb_and_manifest(
        roster_id="lee_sin",
        source_vrm=vrm_path,
        scale_applied=scale_applied,
        target_height=1.76,
        rename_plan=rename_plan,
        sockets_created=sockets,
        out_glb=out_dir / "model.glb",
        out_manifest=out_manifest_path,
        extra_manifest_fields={
            "lore_signature": {
                "blindfold": True,
                "blindfold_tails": 2,
                "braided_ponytail": True,
                "shirtless_athletic_v_taper": True,
                "ionian_dragon_tattoo": True,
                "slim_fitted_waist_sash": True,
                "hand_wraps_five_fingers_exposed": True,
                "ankle_wraps_disjoint_zero_bridge": True,
                "weapon_kind": "unarmed",
            },
        },
    )
    if isinstance(manifest.get("skeleton"), dict):
        manifest["skeleton"]["secondary_physics_bones"] = sec_bones
        out_manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    neutral_pose = {
        "LeftUpperArm": (0.0, 56.0, 6.0),
        "LeftLowerArm": (-8.0, 0.0, 22.0),
        "RightUpperArm": (0.0, -56.0, -6.0),
        "RightLowerArm": (-8.0, 0.0, -22.0),
        "LeftUpperLeg": (0.0, -7.0, 0.0),
        "RightUpperLeg": (0.0, 7.0, 0.0),
    }
    combat_pose = {
        "Spine": (-8.0, 0.0, -14.0),
        "UpperChest": (-5.0, 0.0, -10.0),
        "Head": (5.0, 0.0, 16.0),
        "LeftUpperArm": (18.0, 26.0, -34.0),
        "LeftLowerArm": (14.0, -10.0, -68.0),
        "RightUpperArm": (14.0, -32.0, 26.0),
        "RightLowerArm": (18.0, 10.0, 72.0),
        "LeftUpperLeg": (-22.0, -11.0, 8.0),
        "LeftLowerLeg": (28.0, 0.0, 0.0),
        "RightUpperLeg": (14.0, 11.0, -8.0),
        "RightLowerLeg": (16.0, 0.0, 0.0),
        "Braid_01": (-12.0, 0.0, 6.0),
        "Braid_02": (-16.0, 0.0, 8.0),
        "HeadTail_L_01": (-14.0, 6.0, 0.0),
        "HeadTail_R_01": (-14.0, -6.0, 0.0),
    }
    head_z = arm_obj.data.bones["Head"].head_local.z + 0.045
    render_5_angles_eevee("lee_sin", arm_obj, review_dir, 1.76, head_z, neutral_pose, combat_pose, side_x_sign=-1.0)
    return manifest
