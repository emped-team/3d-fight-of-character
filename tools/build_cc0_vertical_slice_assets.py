"""Build Wave 3 CC0 Vertical Slice 3D Assets in Blender 5.3 Headless.

Generates from `assets_raw/animations/ual1_cc0/AnimationLibrary_Godot_Standard.gltf`:
  (A) `assets/animations/shared_humanoid_combat.glb` (46 normalized SkeletonProfileHumanoid clips)
  (B) `assets/characters/lee_sin/model.glb` + `manifest.json`
      - 1.76m grounded Y=0, +Z facing, 53/53 mapped bones, 5-finger hands, <=4 weights, 7 sockets
      - Clean island-aligned Ionian monk materials + BVH-contoured 3D crimson blindfold (with knot &
        2 tapered trailing tails) & 9-segment braided ponytail weighted 100% to Head + BVH-contoured
        martial waist sash & tabard (strictly zero primitive anatomy / 2D face!)
  (C) `assets/characters/shanks/model.glb` + `manifest.json`
      - 1.86m Yonko stature, grounded Y=0, +Z facing, 53/53 mapped bones, <=4 weights, 7 sockets
        (`Hand_L_Weapon` flagged permanently disabled)
      - Authentic One-Armed BMesh amputation (zero LeftLowerArm / LeftHand / left 5-finger geometry)
        + natural folded empty left shirt sleeve
      - Full-crown layered tapered crimson hair (parted bangs + nape locks, zero bald patches!)
        + obsidian Yonko captain's long cloak + RightHand beveled hard-surface saber 'Gryphon'
        (curved cutlass blade + gold knuckle-bow guard + sea-green grip) + tucked hip scabbard.

Usage:
  py tools/build_cc0_vertical_slice_assets.py
"""

from __future__ import annotations

import json
import math
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, List, Optional, Set, Tuple

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

RAW_CC0_GLTF = REPO_ROOT / "assets_raw" / "animations" / "ual1_cc0" / "AnimationLibrary_Godot_Standard.gltf"
OUT_SHARED_ANIM_GLB = REPO_ROOT / "assets" / "animations" / "shared_humanoid_combat.glb"
OUT_SHARED_ANIM_MANIFEST = REPO_ROOT / "assets" / "animations" / "manifest.json"
OUT_LEESIN_DIR = REPO_ROOT / "assets" / "characters" / "lee_sin"
OUT_SHANKS_DIR = REPO_ROOT / "assets" / "characters" / "shanks"


def _run_via_host_python() -> int:
    from import_character import find_blender_executable

    blender_bin = find_blender_executable()
    if not RAW_CC0_GLTF.is_file():
        sys.stderr.write(f"[ERROR] Missing CC0 source asset: {RAW_CC0_GLTF}\n")
        return 1

    cmd = [
        str(blender_bin),
        "-b",
        "--factory-startup",
        "--python-exit-code",
        "1",
        "-P",
        str(Path(__file__).resolve()),
    ]
    print(f"[BUILD-CC0] Launching Blender 5.3 headless: {blender_bin}")
    proc = subprocess.run(cmd, text=True, encoding="utf-8", errors="replace")
    return proc.returncode


def _blender_main() -> int:
    import bmesh
    import bpy
    from bpy_extras import anim_utils
    from mathutils import Euler, Matrix, Vector
    from mathutils.bvhtree import BVHTree

    from blender_inspect_character import (
        clear_scene,
        estimate_forward_blender,
        import_asset,
        inspect_scene,
    )
    from blender_normalize_character import (
        apply_object_transforms,
        build_bone_rename_plan,
        check_art_constitution,
        compute_world_mesh_bounds,
        enforce_four_bone_weights,
        ensure_canonical_sockets,
        ensure_objects_visible_and_linked,
        normalize_character,
        push_actions_to_nla,
        rename_bones_and_tracks,
        scale_action_bone_locations,
        sha256_file,
        strip_importer_helpers,
    )
    from humanoid_mapping import analyze_five_fingers, resolve_canonical_bone_name

    def srgb_to_linear(c: float) -> float:
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    def hex_rgba(hex_str: str, alpha: float = 1.0) -> Tuple[float, float, float, float]:
        h = hex_str.lstrip("#")
        r = srgb_to_linear(int(h[0:2], 16) / 255.0)
        g = srgb_to_linear(int(h[2:4], 16) / 255.0)
        b = srgb_to_linear(int(h[4:6], 16) / 255.0)
        return (r, g, b, alpha)

    def make_pbr_material(
        name: str,
        hex_color: str,
        roughness: float = 0.72,
        metallic: float = 0.0,
    ) -> bpy.types.Material:
        mat = bpy.data.materials.get(name) or bpy.data.materials.new(name=name)
        if mat.node_tree is not None:
            for node in mat.node_tree.nodes:
                if node.type == "BSDF_PRINCIPLED":
                    node.inputs["Base Color"].default_value = hex_rgba(hex_color)
                    node.inputs["Roughness"].default_value = roughness
                    node.inputs["Metallic"].default_value = metallic
                    break
        mat.diffuse_color = hex_rgba(hex_color)
        mat.roughness = roughness
        mat.metallic = metallic
        return mat

    def ensure_uv_and_smooth(me: bpy.types.Mesh, smooth: bool = True) -> None:
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        uv_layer = bm.loops.layers.uv.verify()
        has_nonzero_uv = any(
            abs(loop[uv_layer].uv.x) > 1e-5 or abs(loop[uv_layer].uv.y) > 1e-5
            for f in bm.faces
            for loop in f.loops
        )
        if not has_nonzero_uv and bm.verts:
            zs = [v.co.z for v in bm.verts]
            z0, z1 = min(zs), max(zs)
            span_z = max(z1 - z0, 1e-4)
            for f in bm.faces:
                for loop in f.loops:
                    u = 0.5 + math.atan2(loop.vert.co.x, -loop.vert.co.y) / (2.0 * math.pi)
                    v = (loop.vert.co.z - z0) / span_z
                    loop[uv_layer].uv = (u, v)
        for f in bm.faces:
            f.smooth = smooth
        bm.to_mesh(me)
        bm.free()
        me.update()

    def create_skinned_mesh_object(
        obj_name: str,
        bm: bmesh.types.BMesh,
        materials: List[bpy.types.Material],
        arm_obj: bpy.types.Object,
        vertex_weights: List[Dict[str, float]],
        smooth: bool = True,
        auto_smooth_deg: Optional[float] = None,
    ) -> bpy.types.Object:
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        for f in bm.faces:
            f.smooth = smooth
        me = bpy.data.meshes.new(f"{obj_name}_Data")
        bm.to_mesh(me)
        bm.free()

        for mat in materials:
            me.materials.append(mat)
        ensure_uv_and_smooth(me, smooth=smooth)

        ob = bpy.data.objects.new(obj_name, me)
        bpy.context.scene.collection.objects.link(ob)
        ob.parent = arm_obj
        ob.matrix_parent_inverse.identity()
        mod = ob.modifiers.new(name="Armature", type="ARMATURE")
        mod.object = arm_obj

        vgs: Dict[str, bpy.types.VertexGroup] = {}
        for v_idx, w_map in enumerate(vertex_weights):
            tot = sum(w for w in w_map.values() if w > 0.0005)
            if tot <= 1e-6:
                w_map = {"Hips": 1.0}
                tot = 1.0
            for bname, w in sorted(w_map.items(), key=lambda kv: -kv[1])[:4]:
                if w <= 0.0005:
                    continue
                vg = vgs.get(bname)
                if vg is None:
                    vg = ob.vertex_groups.get(bname) or ob.vertex_groups.new(name=bname)
                    vgs[bname] = vg
                vg.add([v_idx], float(w / tot), "REPLACE")

        if auto_smooth_deg is not None:
            bpy.ops.object.select_all(action="DESELECT")
            ob.select_set(True)
            bpy.context.view_layer.objects.active = ob
            with bpy.context.temp_override(
                object=ob,
                active_object=ob,
                selected_objects=[ob],
                selected_editable_objects=[ob],
            ):
                bpy.ops.object.shade_smooth_by_angle(angle=math.radians(auto_smooth_deg))

        me.update()
        return ob

    def load_and_base_normalize(target_height: float) -> Tuple[bpy.types.Object, bpy.types.Object, float, Dict[str, str]]:
        clear_scene()
        import_asset(RAW_CC0_GLTF)
        strip_importer_helpers()
        ensure_objects_visible_and_linked()
        bpy.context.view_layer.update()

        for ob in list(bpy.data.objects):
            if ob.type in ("CAMERA", "LIGHT"):
                bpy.data.objects.remove(ob, do_unlink=True)

        arm_obj = max((ob for ob in bpy.data.objects if ob.type == "ARMATURE"), key=lambda a: len(a.data.bones))
        mesh_objs = [ob for ob in bpy.data.objects if ob.type == "MESH"]
        arm_obj.name = "GeneralSkeleton"
        arm_obj.data.pose_position = "REST"
        bpy.context.view_layer.update()

        for ob in [arm_obj] + mesh_objs:
            mw = ob.matrix_world.copy()
            ob.parent = None
            ob.matrix_parent_inverse.identity()
            ob.matrix_world = mw

        for ob in list(bpy.data.objects):
            if ob.type == "EMPTY":
                bpy.data.objects.remove(ob, do_unlink=True)
        bpy.context.view_layer.update()

        rename_plan = build_bone_rename_plan(arm_obj)
        bone_map_rev: Dict[str, str] = {}
        for b in arm_obj.data.bones:
            canon = rename_plan.get(b.name) or resolve_canonical_bone_name(b.name)
            if canon and canon not in bone_map_rev:
                bone_map_rev[canon] = b.name

        fwd_bl = estimate_forward_blender(arm_obj, bone_map_rev)
        cur_angle = math.atan2(fwd_bl.y, fwd_bl.x)
        delta_yaw = (-math.pi * 0.5) - cur_angle
        while delta_yaw > math.pi:
            delta_yaw -= 2.0 * math.pi
        while delta_yaw < -math.pi:
            delta_yaw += 2.0 * math.pi
        if abs(delta_yaw) > 1e-4:
            rot_z = Matrix.Rotation(delta_yaw, 4, "Z")
            for ob in [arm_obj] + mesh_objs:
                ob.matrix_world = rot_z @ ob.matrix_world
            bpy.context.view_layer.update()

        min_v, max_v = compute_world_mesh_bounds(mesh_objs)
        cur_height = max_v.z - min_v.z
        scale_factor = target_height / cur_height
        s_mat = Matrix.Scale(scale_factor, 4)
        for ob in [arm_obj] + mesh_objs:
            ob.matrix_world = s_mat @ ob.matrix_world
        bpy.context.view_layer.update()

        min_v, max_v = compute_world_mesh_bounds(mesh_objs)
        hips_src = bone_map_rev["Hips"]
        hips_w = arm_obj.matrix_world @ arm_obj.data.bones[hips_src].head_local
        shift = Vector((-hips_w.x, -hips_w.y, -min_v.z))
        t_mat = Matrix.Translation(shift)
        for ob in [arm_obj] + mesh_objs:
            ob.matrix_world = t_mat @ ob.matrix_world
        bpy.context.view_layer.update()

        apply_object_transforms([arm_obj] + mesh_objs)
        scale_action_bone_locations(scale_factor)

        for mob in mesh_objs:
            mob.parent = arm_obj
            mob.matrix_parent_inverse.identity()
            arm_mods = [m for m in mob.modifiers if m.type == "ARMATURE"]
            if arm_mods:
                arm_mods[0].object = arm_obj
            else:
                mod = mob.modifiers.new(name="Armature", type="ARMATURE")
                mod.object = arm_obj

        rename_bones_and_tracks(arm_obj, mesh_objs, rename_plan)
        return arm_obj, mesh_objs[0], scale_factor, rename_plan

    def sample_horizontal_radius(
        bvh: BVHTree,
        center_xy: Vector,
        z: float,
        theta: float,
        fallback_r: float = 0.095,
    ) -> float:
        """Cast horizontal ray inward toward (center_xy, z) to measure outer surface radius."""
        dir_2d = Vector((math.cos(theta), math.sin(theta), 0.0))
        origin_out = Vector((center_xy.x, center_xy.y, z)) + dir_2d * 0.40
        hit_loc, _, _, _ = bvh.ray_cast(origin_out, -dir_2d, 0.42)
        if hit_loc is not None:
            return max(0.025, Vector((hit_loc.x - center_xy.x, hit_loc.y - center_xy.y, 0.0)).length)
        return fallback_r

    def sample_spherical_radius(
        bvh: BVHTree,
        center_3d: Vector,
        dir_3d: Vector,
        fallback_r: float = 0.10,
    ) -> float:
        """Cast 3D spherical ray inward toward cranial center so top-of-skull domes never get bald spots."""
        d = dir_3d.normalized()
        origin_out = center_3d + d * 0.42
        hit_loc, _, _, _ = bvh.ray_cast(origin_out, -d, 0.44)
        if hit_loc is not None:
            return max(0.03, (hit_loc - center_3d).length)
        return fallback_r

    def compute_mesh_islands_dominant_bone(
        me: bpy.types.Mesh,
        vg_lookup: Dict[int, str],
    ) -> List[Tuple[Set[int], str, Vector, Vector]]:
        """Group connected mesh islands so material boundaries align cleanly with modular seams (zero sawtooth!)."""
        bm = bmesh.new()
        bm.from_mesh(me)
        bm.verts.ensure_lookup_table()
        visited: Set[int] = set()
        islands: List[Tuple[Set[int], str, Vector, Vector]] = []
        for v in bm.verts:
            if v.index in visited:
                continue
            comp: Set[int] = set()
            stack = [v]
            visited.add(v.index)
            while stack:
                cur = stack.pop()
                comp.add(cur.index)
                for e in cur.link_edges:
                    ov = e.other_vert(cur)
                    if ov.index not in visited:
                        visited.add(ov.index)
                        stack.append(ov)
            bone_scores: Dict[str, float] = {}
            min_c = Vector((1e9, 1e9, 1e9))
            max_c = Vector((-1e9, -1e9, -1e9))
            for vi in comp:
                mv = me.vertices[vi]
                min_c.x = min(min_c.x, mv.co.x)
                min_c.y = min(min_c.y, mv.co.y)
                min_c.z = min(min_c.z, mv.co.z)
                max_c.x = max(max_c.x, mv.co.x)
                max_c.y = max(max_c.y, mv.co.y)
                max_c.z = max(max_c.z, mv.co.z)
                for g in mv.groups:
                    if g.group in vg_lookup:
                        bn = vg_lookup[g.group]
                        bone_scores[bn] = bone_scores.get(bn, 0.0) + g.weight
            dom_b = max(bone_scores.items(), key=lambda kv: kv[1])[0] if bone_scores else "Hips"
            islands.append((comp, dom_b, min_c, max_c))
        bm.free()
        return islands

    def add_solidified_ribbon_strip(
        bm: bmesh.types.BMesh,
        uv_layer,
        spine_pts: List[Vector],
        widths: List[float],
        normals: List[Vector],
        thicknesses: List[float],
        mat_outer: int,
        mat_inner: Optional[int] = None,
    ) -> None:
        if mat_inner is None:
            mat_inner = mat_outer
        n = len(spine_pts)
        rings_top: List[Tuple[bmesh.types.BMVert, bmesh.types.BMVert]] = []
        rings_bot: List[Tuple[bmesh.types.BMVert, bmesh.types.BMVert]] = []

        for i in range(n):
            p = spine_pts[i]
            tang = ((spine_pts[i + 1] - p) if i < n - 1 else (p - spine_pts[i - 1])).normalized()
            nrm = normals[i].normalized()
            side = tang.cross(nrm)
            side = Vector((1.0, 0.0, 0.0)) if side.length < 1e-5 else side.normalize() or side
            nrm = side.cross(tang).normalized()

            hw = widths[i] * 0.5
            ht = thicknesses[i] * 0.5
            rings_top.append((bm.verts.new(p - side * hw + nrm * ht), bm.verts.new(p + side * hw + nrm * ht)))
            rings_bot.append((bm.verts.new(p - side * hw - nrm * ht), bm.verts.new(p + side * hw - nrm * ht)))

        def add_quad(va, vb, vc, vd, m_idx, uvs):
            try:
                f = bm.faces.new((va, vb, vc, vd))
                f.material_index = m_idx
                for lp, uv in zip(f.loops, uvs):
                    lp[uv_layer].uv = uv
            except ValueError:
                pass

        for i in range(n - 1):
            v0 = i / max(n - 1, 1)
            v1 = (i + 1) / max(n - 1, 1)
            tl0, tr0 = rings_top[i]
            tl1, tr1 = rings_top[i + 1]
            bl0, br0 = rings_bot[i]
            bl1, br1 = rings_bot[i + 1]
            add_quad(tl0, tr0, tr1, tl1, mat_outer, [(0.0, v0), (1.0, v0), (1.0, v1), (0.0, v1)])
            add_quad(br0, bl0, bl1, br1, mat_inner, [(0.0, v0), (1.0, v0), (1.0, v1), (0.0, v1)])
            add_quad(bl0, tl0, tl1, bl1, mat_outer, [(0.0, v0), (0.2, v0), (0.2, v1), (0.0, v1)])
            add_quad(tr0, br0, br1, tr1, mat_outer, [(0.8, v0), (1.0, v0), (1.0, v1), (0.8, v1)])

        tl0, tr0 = rings_top[0]
        bl0, br0 = rings_bot[0]
        add_quad(bl0, br0, tr0, tl0, mat_outer, [(0, 0), (1, 0), (1, 0.05), (0, 0.05)])
        tln, trn = rings_top[-1]
        bln, brn = rings_bot[-1]
        add_quad(tln, trn, brn, bln, mat_outer, [(0, 0.95), (1, 0.95), (1, 1), (0, 1)])

    def build_wrapped_band_bmesh(
        bm: bmesh.types.BMesh,
        uv_layer,
        bvh: BVHTree,
        center_xy: Vector,
        z_bot: float,
        z_top: float,
        inner_pad: float,
        thickness: float,
        seg_u: int = 32,
        seg_v: int = 4,
        mat_idx: int = 0,
        front_dip: float = 0.0,
    ) -> None:
        in_grid = []
        out_grid = []
        for iv in range(seg_v):
            tv = iv / max(seg_v - 1, 1)
            rin = []
            rout = []
            for iu in range(seg_u):
                th = (2.0 * math.pi * iu) / seg_u
                front_fac = max(0.0, -math.sin(th))
                zc = z_bot + (z_top - z_bot) * tv - front_dip * front_fac * (1.0 - tv * 0.4)
                rs = sample_horizontal_radius(bvh, center_xy, zc, th, 0.09)
                fold = 0.0012 * math.sin(tv * math.pi) * (1.0 + 0.35 * math.cos(3.0 * th))
                ri = rs + inner_pad
                ro = rs + inner_pad + thickness + fold
                dx, dy = math.cos(th), math.sin(th)
                rin.append(bm.verts.new((center_xy.x + dx * ri, center_xy.y + dy * ri, zc)))
                rout.append(bm.verts.new((center_xy.x + dx * ro, center_xy.y + dy * ro, zc)))
            in_grid.append(rin)
            out_grid.append(rout)

        for iv in range(seg_v - 1):
            for iu in range(seg_u):
                iun = (iu + 1) % seg_u
                fo = bm.faces.new((out_grid[iv][iu], out_grid[iv][iun], out_grid[iv + 1][iun], out_grid[iv + 1][iu]))
                fi = bm.faces.new((in_grid[iv][iun], in_grid[iv][iu], in_grid[iv + 1][iu], in_grid[iv + 1][iun]))
                for f in (fo, fi):
                    f.material_index = mat_idx
                    for lp in f.loops:
                        lp[uv_layer].uv = (iu / seg_u, iv / max(seg_v - 1, 1))
        for iu in range(seg_u):
            iun = (iu + 1) % seg_u
            fb = bm.faces.new((in_grid[0][iu], in_grid[0][iun], out_grid[0][iun], out_grid[0][iu]))
            ft = bm.faces.new((out_grid[-1][iu], out_grid[-1][iun], in_grid[-1][iun], in_grid[-1][iu]))
            for f in (fb, ft):
                f.material_index = mat_idx
                for lp in f.loops:
                    lp[uv_layer].uv = (iu / seg_u, 0.5)

    def finalize_and_export_character(
        roster_id: str,
        target_height: float,
        arm_obj: bpy.types.Object,
        scale_factor: float,
        rename_plan: Dict[str, str],
        out_dir: Path,
        extra_manifest_fields: Optional[Dict[str, object]] = None,
    ) -> Dict[str, object]:
        mesh_objs = [ob for ob in bpy.data.objects if ob.type == "MESH"]

        min_v, max_v = compute_world_mesh_bounds(mesh_objs)
        actual_h = max_v.z - min_v.z
        fine_scale = target_height / actual_h if actual_h > 1e-4 else 1.0
        if abs(fine_scale - 1.0) > 0.0015 or abs(min_v.z) > 0.0005:
            for ob in [arm_obj] + mesh_objs:
                mw = ob.matrix_world.copy()
                ob.parent = None
                ob.matrix_parent_inverse.identity()
                ob.matrix_world = mw
            if abs(fine_scale - 1.0) > 0.0015:
                sm = Matrix.Scale(fine_scale, 4)
                for ob in [arm_obj] + mesh_objs:
                    ob.matrix_world = sm @ ob.matrix_world
                bpy.context.view_layer.update()
                scale_action_bone_locations(fine_scale)
                scale_factor *= fine_scale
            min_v, max_v = compute_world_mesh_bounds(mesh_objs)
            if abs(min_v.z) > 1e-6:
                tm = Matrix.Translation(Vector((0.0, 0.0, -min_v.z)))
                for ob in [arm_obj] + mesh_objs:
                    ob.matrix_world = tm @ ob.matrix_world
                bpy.context.view_layer.update()
            apply_object_transforms([arm_obj] + mesh_objs)
            for mob in mesh_objs:
                mob.parent = arm_obj
                mob.matrix_parent_inverse.identity()
                for m in mob.modifiers:
                    if m.type == "ARMATURE":
                        m.object = arm_obj

        check_art_constitution()
        max_inf = enforce_four_bone_weights(arm_obj, mesh_objs)
        _, post_max_v = compute_world_mesh_bounds(mesh_objs)
        sockets_created = ensure_canonical_sockets(arm_obj, post_max_v.z)

        arm_obj.data.pose_position = "POSE"
        exported_clips = push_actions_to_nla(arm_obj)
        bpy.context.view_layer.update()

        out_glb = out_dir / "model.glb"
        out_manifest = out_dir / "manifest.json"
        out_dir.mkdir(parents=True, exist_ok=True)

        res = bpy.ops.export_scene.gltf(
            filepath=str(out_glb),
            check_existing=False,
            export_format="GLB",
            export_yup=True,
            export_apply=False,
            export_texcoords=True,
            export_normals=True,
            export_tangents=True,
            export_materials="EXPORT",
            export_skins=True,
            export_all_influences=False,
            export_influence_nb=4,
            export_def_bones=False,
            export_animations=True,
            export_animation_mode="NLA_TRACKS",
            export_reset_pose_bones=True,
        )
        if "FINISHED" not in res or not out_glb.is_file():
            raise RuntimeError(f"Export failed for {out_glb}: {res}")

        post_report = inspect_scene(out_glb)
        if not post_report["qa_verdict"]["ready_for_godot"]:
            raise RuntimeError(
                f"QA gate failed for {roster_id}: blocking={post_report['qa_verdict']['blocking_errors']} "
                f"warnings={post_report['qa_verdict']['warnings']}"
            )

        present_humanoid = sorted(set(post_report["skeleton"]["mapped_humanoid_bones"].values()))
        five_fingers = analyze_five_fingers(present_humanoid)

        manifest: Dict[str, object] = {
            "schema_version": "1.0",
            "roster_id": roster_id,
            "asset_role": "character",
            "source": {
                "input_filename": RAW_CC0_GLTF.name,
                "input_sha256": sha256_file(RAW_CC0_GLTF),
                "license": "CC0 1.0 Universal (Quaternius Universal Animation Library)",
                "scale_factor_applied": round(scale_factor, 6),
            },
            "runtime_glb": {
                "filename": out_glb.name,
                "file_size_bytes": out_glb.stat().st_size,
                "file_size_mb": round(out_glb.stat().st_size / (1024.0 * 1024.0), 4),
            },
            "normalized_at_utc": datetime.now(timezone.utc).isoformat(),
            "blender_version": bpy.app.version_string,
            "metrics": {
                "target_height_m": target_height,
                "height_m": post_report["metrics"]["height_m"],
                "ground_offset_y_m": post_report["metrics"]["ground_offset_y_m"],
                "facing": post_report["orientation"]["facing_label"],
                "vertex_count": post_report["geometry"]["vertex_count"],
                "triangle_count": post_report["geometry"]["triangle_count"],
                "mesh_count": post_report["geometry"]["mesh_count"],
                "material_count": post_report["geometry"]["material_count"],
                "material_names": post_report["geometry"]["material_slots"],
                "has_uv": post_report["geometry"]["has_uv"],
                "max_influences_per_vertex": max(max_inf, post_report["geometry"]["max_influences_per_vertex"]),
                "has_negative_scale": post_report["orientation"]["has_negative_scale"],
            },
            "skeleton": {
                "profile": "SkeletonProfileHumanoid",
                "armature_name": post_report["skeleton"]["primary_armature"],
                "total_bones": post_report["skeleton"]["total_bones"],
                "humanoid_bones_mapped": len(present_humanoid),
                "humanoid_bones": present_humanoid,
                "five_finger_rig": five_fingers["has_5_fingers_both"],
                "bone_rename_map": rename_plan,
                "sockets": sockets_created,
            },
            "animations": exported_clips,
            "art_audit": {
                "status": "AWAITING_ART_AUDIT",
                "has_forbidden_primitives": post_report["art_compliance"]["has_forbidden_primitives"],
                "required_angles": ["front", "side", "back", "face_closeup", "in_game_pose"],
            },
        }
        if extra_manifest_fields:
            manifest.update(extra_manifest_fields)

        out_manifest.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        print(
            f"[CC0-CHARACTER-OK] {roster_id} -> {out_glb} | "
            f"verts={manifest['metrics']['vertex_count']} tris={manifest['metrics']['triangle_count']} "
            f"height={manifest['metrics']['height_m']}m ground_y={manifest['metrics']['ground_offset_y_m']}m "
            f"bones={len(present_humanoid)}/53 clips={len(exported_clips)} mats={manifest['metrics']['material_count']} "
            f"status=AWAITING_ART_AUDIT"
        )
        return manifest

    # -----------------------------------------------------------------------
    # (A) Export Shared 46-Clip Normalized Humanoid Animation Library
    # -----------------------------------------------------------------------
    print("[1/3] Building shared 46-clip animation library ->", OUT_SHARED_ANIM_GLB)
    shared_manifest = normalize_character(
        input_path=RAW_CC0_GLTF,
        out_glb_path=OUT_SHARED_ANIM_GLB,
        out_manifest_path=OUT_SHARED_ANIM_MANIFEST,
        roster_id="shared_humanoid_combat",
        target_height=1.76,
        pack_anims_dir=None,
        animation_only=True,
    )
    if len(shared_manifest.get("animations", [])) < 46:
        raise RuntimeError("Shared animation library failed to pack all 46 clips.")

    # -----------------------------------------------------------------------
    # (B) Build Lee Sin (1.76m Blind Ionian Martial Monk)
    # -----------------------------------------------------------------------
    print("[2/3] Building Lee Sin (1.76m Ionian Monk + Crimson Blindfold + Braided Ponytail)...")
    arm_lee, body_lee, scale_lee, rename_lee = load_and_base_normalize(1.76)
    body_lee.name = "LeeSin_Body"
    body_lee.data.name = "LeeSin_Body_Data"

    lee_mats = [
        make_pbr_material("Lee_FaceSkin", "#D4956E", roughness=0.66),
        make_pbr_material("Lee_BodySkin", "#CA8962", roughness=0.64),
        make_pbr_material("Lee_HandWrapCloth", "#E6DEC8", roughness=0.82),
        make_pbr_material("Lee_CrimsonSashCloth", "#8E111B", roughness=0.76),
        make_pbr_material("Lee_MonkTrousersCloth", "#332118", roughness=0.85),
        make_pbr_material("Lee_BootCloth", "#1E1614", roughness=0.86),
    ]
    body_lee.data.materials.clear()
    for m in lee_mats:
        body_lee.data.materials.append(m)

    vg_lee = {vg.index: vg.name for vg in body_lee.vertex_groups}
    finger_tokens = ("Thumb", "Index", "Middle", "Ring", "Little")

    # Assign materials cleanly per modular island (zero jagged diagonal triangle sawtooths!)
    islands_lee = compute_mesh_islands_dominant_bone(body_lee.data, vg_lee)
    vert_mat_lee: Dict[int, int] = {}
    for comp, dom, min_c, max_c in islands_lee:
        if len(comp) > 300:
            # Connected head+neck+chest shell: split smoothly at neck base (z >= 1.44m)
            for vi in comp:
                vert_mat_lee[vi] = 0 if body_lee.data.vertices[vi].co.z >= 1.44 else 1
        elif dom in ("Head", "Neck"):
            for vi in comp:
                vert_mat_lee[vi] = 0
        elif any(ft in dom for ft in finger_tokens):
            for vi in comp:
                vert_mat_lee[vi] = 1  # Skin-toned 5 fingers for crisp readability!
        elif dom in ("LeftLowerArm", "RightLowerArm", "LeftHand", "RightHand"):
            for vi in comp:
                vert_mat_lee[vi] = 2  # Clean modular forearm/wrist martial wraps
        elif dom in ("LeftFoot", "RightFoot", "LeftToes", "RightToes"):
            for vi in comp:
                vert_mat_lee[vi] = 5  # Martial foot slippers
        elif dom in ("Hips", "LeftUpperLeg", "RightUpperLeg", "LeftLowerLeg", "RightLowerLeg"):
            for vi in comp:
                vert_mat_lee[vi] = 4  # Deep umber-brown Ionian monk trousers
        else:
            for vi in comp:
                vert_mat_lee[vi] = 1  # Bare Ionian martial torso & upper arms

    for poly in body_lee.data.polygons:
        mats_p = [vert_mat_lee.get(vi, 1) for vi in poly.vertices]
        poly.material_index = max(set(mats_p), key=mats_p.count)
        poly.use_smooth = True
    body_lee.data.update()

    bpy.context.view_layer.update()
    deps_lee = bpy.context.evaluated_depsgraph_get()
    bvh_lee = BVHTree.FromObject(body_lee, deps_lee)
    head_bone_lee = arm_lee.data.bones["Head"]
    head_cx = head_bone_lee.head_local.x
    head_cy = -0.008
    head_min_z = head_bone_lee.head_local.z
    _, lee_body_max = compute_world_mesh_bounds([body_lee])
    head_top_z = lee_body_max.z

    # 1) Lee Sin Crimson Blindfold + Back Knot + 2 Tapered Trailing Cloth Tails (100% Head weight)
    mat_lee_crimson = lee_mats[3]
    bm_bf = bmesh.new()
    uv_bf = bm_bf.loops.layers.uv.new("UVMap")

    band_z_bot = head_min_z + (head_top_z - head_min_z) * 0.39
    band_z_top = head_min_z + (head_top_z - head_min_z) * 0.67
    build_wrapped_band_bmesh(
        bm_bf,
        uv_bf,
        bvh_lee,
        Vector((head_cx, head_cy, 0.0)),
        band_z_bot,
        band_z_top,
        inner_pad=0.0008,
        thickness=0.0055,
        seg_u=36,
        seg_v=5,
        mat_idx=0,
        front_dip=0.005,
    )

    r_back = sample_horizontal_radius(bvh_lee, Vector((head_cx, head_cy, 0.0)), (band_z_bot + band_z_top) * 0.5, math.pi * 0.5, 0.095)
    knot_pos = Vector((head_cx + 0.012, head_cy + r_back + 0.010, (band_z_bot + band_z_top) * 0.5))

    for side_sign, len_tail, drop_z, flare_x in ((1.0, 0.35, 0.25, 0.072), (-1.0, 0.29, 0.28, -0.052)):
        pts, wids, nrms, thks = [], [], [], []
        for k in range(9):
            s = k / 8.0
            px = knot_pos.x + flare_x * (s ** 1.25) + 0.010 * side_sign * math.sin(s * math.pi)
            py = knot_pos.y + len_tail * (s ** 0.92) * 0.58
            pz = knot_pos.z - drop_z * (s ** 1.15) + 0.015 * math.sin(s * math.pi)
            pts.append(Vector((px, py, pz)))
            w = 0.025 + 0.022 * math.sin(s * math.pi * 0.82)
            if s > 0.72:
                w *= max(0.09, 1.0 - ((s - 0.72) / 0.28) * 0.90)
            wids.append(w)
            nrms.append(Vector((0.18 * side_sign, 0.65, 0.74)))
            thks.append(0.0046 * (1.0 - 0.55 * s))
        add_solidified_ribbon_strip(bm_bf, uv_bf, pts, wids, nrms, thks, 0)

    bf_weights = [{"Head": 1.0} for _ in range(len(bm_bf.verts))]
    create_skinned_mesh_object("LeeSin_Blindfold", bm_bf, [mat_lee_crimson], arm_lee, bf_weights, smooth=True)

    # 2) Lee Sin Clean Shaven Monk Scalp + Topknot Base + 9-Segment Braided Ponytail (100% Head weight)
    mat_lee_hair = make_pbr_material("Lee_HairMat", "#161218", roughness=0.46)
    bm_hair = bmesh.new()
    uv_hair = bm_hair.loops.layers.uv.new("UVMap")

    # Neat occipital topknot ring + long interwoven braided queue down upper back
    braid_start = Vector((head_cx, head_cy + r_back - 0.002, band_z_top - 0.012))
    braid_nodes = 15
    braid_rings = []
    ring_sides = 8
    for ib in range(braid_nodes):
        sb = ib / (braid_nodes - 1)
        bx = braid_start.x
        by = braid_start.y + 0.105 * math.sin(sb * math.pi * 0.72) + 0.042 * sb
        bz = braid_start.z - 0.54 * sb
        plait_pulse = 1.0 + 0.17 * abs(math.sin(sb * math.pi * 7.5))
        base_r = (0.032 if ib == 0 else 0.026) * (1.0 - 0.50 * sb) * plait_pulse
        if sb > 0.84:
            base_r = 0.022 * max(0.06, 1.0 - ((sb - 0.84) / 0.16) * 0.94)
        twist = sb * math.pi * 5.0
        ring = []
        for k in range(ring_sides):
            ang = (2.0 * math.pi * k) / ring_sides + twist * 0.15
            rx = base_r * 1.08
            ry = base_r * 0.86
            ring.append(bm_hair.verts.new((
                bx + math.cos(ang) * rx,
                by + math.sin(ang) * ry * 0.85,
                bz + math.sin(ang) * ry * 0.35,
            )))
        braid_rings.append((sb, ring))

    for ib in range(braid_nodes - 1):
        sb0, r0 = braid_rings[ib]
        _, r1 = braid_rings[ib + 1]
        is_tie = (ib == 0) or (0.76 <= sb0 <= 0.84)
        m_idx = 1 if is_tie else 0
        for k in range(ring_sides):
            kn = (k + 1) % ring_sides
            f = bm_hair.faces.new((r0[k], r0[kn], r1[kn], r1[k]))
            f.material_index = m_idx
            for lp in f.loops:
                lp[uv_hair].uv = (k / ring_sides, sb0)

    _, r_first = braid_rings[0]
    root_c = bm_hair.verts.new(braid_start - Vector((0.0, 0.010, 0.0)))
    for k in range(ring_sides):
        kn = (k + 1) % ring_sides
        f = bm_hair.faces.new((r_first[kn], r_first[k], root_c))
        f.material_index = 1
        for lp in f.loops:
            lp[uv_hair].uv = (0.5, 0.0)
    _, r_last = braid_rings[-1]
    tip_c = bm_hair.verts.new((braid_start.x, braid_start.y + 0.075, braid_start.z - 0.565))
    for k in range(ring_sides):
        kn = (k + 1) % ring_sides
        f = bm_hair.faces.new((r_last[k], r_last[kn], tip_c))
        f.material_index = 0
        for lp in f.loops:
            lp[uv_hair].uv = (0.5, 1.0)

    hair_weights = [{"Head": 1.0} for _ in range(len(bm_hair.verts))]
    create_skinned_mesh_object("LeeSin_HairBraid", bm_hair, [mat_lee_hair, mat_lee_crimson], arm_lee, hair_weights, smooth=True)

    # 3) Lee Sin BVH-Contoured Martial Waist Sash + Clean Quad Ankle Wraps + Gold Buckle
    mat_lee_gold = make_pbr_material("Lee_GoldMetal", "#E2B03B", roughness=0.25, metallic=0.85)
    mat_lee_legwrap = make_pbr_material("Lee_LegWrapCloth", "#E6DEC8", roughness=0.82)
    bm_sash = bmesh.new()
    uv_sash = bm_sash.loops.layers.uv.new("UVMap")

    hips_z = arm_lee.data.bones["Hips"].head_local.z
    sash_z0 = hips_z + 0.025
    sash_z1 = hips_z + 0.125
    # BVH-contoured waist sash hugs front, sides, AND lower back with zero shelf protrusion!
    build_wrapped_band_bmesh(
        bm_sash,
        uv_sash,
        bvh_lee,
        Vector((0.0, 0.01, 0.0)),
        sash_z0,
        sash_z1,
        inner_pad=0.0015,
        thickness=0.011,
        seg_u=32,
        seg_v=4,
        mat_idx=0,
        front_dip=0.008,
    )

    r_waist_front = sample_horizontal_radius(bvh_lee, Vector((0.0, 0.01, 0.0)), sash_z0, -math.pi * 0.5, 0.11)
    front_y = 0.01 - (r_waist_front + 0.013)
    tab_pts = [
        Vector((0.0, front_y, sash_z0 + 0.02)),
        Vector((0.0, front_y - 0.008, sash_z0 - 0.09)),
        Vector((0.0, front_y - 0.010, sash_z0 - 0.20)),
        Vector((0.0, front_y - 0.006, sash_z0 - 0.30)),
    ]
    add_solidified_ribbon_strip(
        bm_sash,
        uv_sash,
        tab_pts,
        [0.098, 0.116, 0.128, 0.088],
        [Vector((0.0, -1.0, 0.06))] * 4,
        [0.007, 0.006, 0.005, 0.004],
        0,
    )

    bm_buckle = bmesh.new()
    bmesh.ops.create_cube(bm_buckle, size=1.0)
    for v in bm_buckle.verts:
        v.co.x *= 0.078
        v.co.y = front_y - 0.004 + v.co.y * 0.020
        v.co.z = (sash_z0 + sash_z1) * 0.5 + v.co.z * 0.066
    bmesh.ops.bevel(bm_buckle, geom=list(bm_buckle.edges), offset=0.005, segments=2, affect="EDGES")
    uv_bk = bm_buckle.loops.layers.uv.new("UVMap")
    for f in bm_buckle.faces:
        f.material_index = 1
        for lp in f.loops:
            lp[uv_bk].uv = (0.5 + lp.vert.co.x * 4.0, 0.5 + (lp.vert.co.z - sash_z0) * 4.0)
    me_tmp = bpy.data.meshes.new("_tmp_buckle")
    bm_buckle.to_mesh(me_tmp)
    bm_buckle.free()
    bm_sash.from_mesh(me_tmp)
    bpy.data.meshes.remove(me_tmp)

    # Clean tapered quad-ring ankle wraps around each shin bone (never raycast across opposite leg!)
    for leg_bname in ("LeftLowerLeg", "RightLowerLeg"):
        foot_b = arm_lee.data.bones["LeftFoot" if "Left" in leg_bname else "RightFoot"]
        shin_b = arm_lee.data.bones[leg_bname]
        z_a0 = foot_b.head_local.z + 0.018
        z_a1 = foot_b.head_local.z + 0.165
        aw_u = 18
        aw_v = 4
        aw_in, aw_out = [], []
        for iv in range(aw_v):
            tv = iv / (aw_v - 1)
            zc = z_a0 + (z_a1 - z_a0) * tv
            t_shin = max(0.0, min(1.0, (zc - foot_b.head_local.z) / max(shin_b.head_local.z - foot_b.head_local.z, 0.1)))
            cx_l = foot_b.head_local.x * (1.0 - t_shin) + shin_b.head_local.x * t_shin
            cy_l = (foot_b.head_local.y * (1.0 - t_shin) + shin_b.head_local.y * t_shin) - 0.008
            r_base = 0.044 + 0.013 * tv
            rin, rout = [], []
            for iu in range(aw_u):
                th = (2.0 * math.pi * iu) / aw_u
                dx, dy = math.cos(th), math.sin(th)
                rin.append(bm_sash.verts.new((cx_l + dx * r_base, cy_l + dy * (r_base * 1.10), zc)))
                rout.append(bm_sash.verts.new((cx_l + dx * (r_base + 0.005), cy_l + dy * (r_base * 1.10 + 0.005), zc)))
            aw_in.append(rin)
            aw_out.append(rout)
        for iv in range(aw_v - 1):
            for iu in range(aw_u):
                iun = (iu + 1) % aw_u
                fo = bm_sash.faces.new((aw_out[iv][iu], aw_out[iv][iun], aw_out[iv + 1][iun], aw_out[iv + 1][iu]))
                fi = bm_sash.faces.new((aw_in[iv][iun], aw_in[iv][iu], aw_in[iv + 1][iu], aw_in[iv + 1][iun]))
                for f in (fo, fi):
                    f.material_index = 2
                    for lp in f.loops:
                        lp[uv_sash].uv = (iu / aw_u, tv)
        for iu in range(aw_u):
            iun = (iu + 1) % aw_u
            fb = bm_sash.faces.new((aw_in[0][iu], aw_in[0][iun], aw_out[0][iun], aw_out[0][iu]))
            ft = bm_sash.faces.new((aw_out[-1][iu], aw_out[-1][iun], aw_in[-1][iun], aw_in[-1][iu]))
            for f in (fb, ft):
                f.material_index = 2
                for lp in f.loops:
                    lp[uv_sash].uv = (iu / aw_u, 0.5)

    bm_sash.verts.ensure_lookup_table()
    sash_weights: List[Dict[str, float]] = []
    for v in bm_sash.verts:
        if v.co.z < 0.40:
            sash_weights.append({"LeftLowerLeg": 1.0} if v.co.x > 0.0 else {"RightLowerLeg": 1.0})
        elif v.co.z >= hips_z:
            sash_weights.append({"Hips": 0.72, "Spine": 0.28})
        else:
            sash_weights.append({"Hips": 0.86, "LeftUpperLeg": 0.07, "RightUpperLeg": 0.07})
    create_skinned_mesh_object(
        "LeeSin_WaistSash",
        bm_sash,
        [mat_lee_crimson, mat_lee_gold, mat_lee_legwrap],
        arm_lee,
        sash_weights,
        smooth=True,
    )

    finalize_and_export_character(
        roster_id="lee_sin",
        target_height=1.76,
        arm_obj=arm_lee,
        scale_factor=scale_lee,
        rename_plan=rename_lee,
        out_dir=OUT_LEESIN_DIR,
        extra_manifest_fields={
            "lore_signature": {
                "blindfold": True,
                "braided_ponytail": True,
                "weapon_kind": "unarmed",
            }
        },
    )

    # -----------------------------------------------------------------------
    # (C) Build Shanks (1.86m One-Armed Red-Haired Yonko + Cloak + Gryphon)
    # -----------------------------------------------------------------------
    print("[3/3] Building Shanks (1.86m One-Armed Yonko + Obsidian Cloak + Beveled Saber Gryphon)...")
    arm_sh, body_sh, scale_sh, rename_sh = load_and_base_normalize(1.86)
    body_sh.name = "Shanks_Body"
    body_sh.data.name = "Shanks_Body_Data"

    # 1) Authentic One-Armed BMesh Amputation
    left_amputate_bones: Set[str] = {
        "LeftLowerArm",
        "LeftHand",
        "LeftThumbMetacarpal", "LeftThumbProximal", "LeftThumbDistal",
        "LeftIndexProximal", "LeftIndexIntermediate", "LeftIndexDistal",
        "LeftMiddleProximal", "LeftMiddleIntermediate", "LeftMiddleDistal",
        "LeftRingProximal", "LeftRingIntermediate", "LeftRingDistal",
        "LeftLittleProximal", "LeftLittleIntermediate", "LeftLittleDistal",
    }
    vg_sh = {vg.index: vg.name for vg in body_sh.vertex_groups}

    def dom_bone_sh(me_v: bpy.types.MeshVertex) -> str:
        best_b = "Hips"
        best_w = -1.0
        for g in me_v.groups:
            if g.weight > best_w and g.group in vg_sh:
                best_w = g.weight
                best_b = vg_sh[g.group]
        return best_b

    amputate_v_indices: Set[int] = set()
    for v in body_sh.data.vertices:
        db = dom_bone_sh(v)
        w_left_distal = sum(g.weight for g in v.groups if vg_sh.get(g.group) in left_amputate_bones)
        if db in left_amputate_bones or w_left_distal >= 0.25 or (v.co.x > 0.285 and v.co.z > 1.25):
            amputate_v_indices.add(v.index)

    bm_amp = bmesh.new()
    bm_amp.from_mesh(body_sh.data)
    bm_amp.verts.ensure_lookup_table()
    bmesh.ops.delete(bm_amp, geom=[bm_amp.verts[idx] for idx in sorted(amputate_v_indices)], context="VERTS")

    boundary_edges = [e for e in bm_amp.edges if e.is_boundary and e.verts[0].co.x > 0.14 and e.verts[0].co.z > 1.25]
    if boundary_edges:
        fill_res = bmesh.ops.holes_fill(bm_amp, edges=boundary_edges, sides=64)
        new_faces = fill_res.get("faces", [])
        if new_faces:
            bmesh.ops.poke(bm_amp, faces=new_faces, offset=0.010)
    bmesh.ops.recalc_face_normals(bm_amp, faces=bm_amp.faces)
    for f in bm_amp.faces:
        f.smooth = True
    bm_amp.to_mesh(body_sh.data)
    bm_amp.free()
    body_sh.data.update()

    vg_by_name_sh = {vg.name: vg for vg in body_sh.vertex_groups}
    vg_sh_idx = {vg.index: vg.name for vg in body_sh.vertex_groups}
    vg_l_sh = vg_by_name_sh.get("LeftShoulder") or body_sh.vertex_groups.new(name="LeftShoulder")
    vg_u_ch = vg_by_name_sh.get("UpperChest") or body_sh.vertex_groups.new(name="UpperChest")
    for v in body_sh.data.vertices:
        removed_w = 0.0
        to_strip: List[int] = []
        for g in v.groups:
            bname = vg_sh_idx.get(g.group, "")
            if bname in left_amputate_bones or bname == "LeftUpperArm":
                removed_w += g.weight
                to_strip.append(g.group)
        if removed_w > 0.0:
            for gi in to_strip:
                body_sh.vertex_groups[gi].remove([v.index])
            vg_l_sh.add([v.index], removed_w * 0.50, "ADD")
            vg_u_ch.add([v.index], removed_w * 0.50, "ADD")

    sh_strip_bone_tokens = tuple(f'pose.bones["{bn}"]' for bn in (left_amputate_bones | {"LeftUpperArm"}))
    for act in bpy.data.actions:
        for slot in act.slots:
            cb = anim_utils.action_get_channelbag_for_slot(act, slot)
            if cb is None:
                continue
            for fc in list(cb.fcurves):
                if any(tok in fc.data_path for tok in sh_strip_bone_tokens):
                    cb.fcurves.remove(fc)

    # 2) Clean Island-Aligned Yonko Materials on Shanks's Body (zero sawtooth collar/shin edges!)
    sh_mats = [
        make_pbr_material("Shanks_FaceSkin", "#D89D7A", roughness=0.66),
        make_pbr_material("Shanks_BodySkin", "#D09370", roughness=0.64),
        make_pbr_material("Shanks_ShirtCloth", "#ECEAE2", roughness=0.80),
        make_pbr_material("Shanks_CrimsonSashCloth", "#8E121C", roughness=0.76),
        make_pbr_material("Shanks_TrousersCloth", "#1E1D26", roughness=0.85),
        make_pbr_material("Shanks_SandalsCloth", "#181316", roughness=0.86),
    ]
    body_sh.data.materials.clear()
    for m in sh_mats:
        body_sh.data.materials.append(m)

    vg_sh = {vg.index: vg.name for vg in body_sh.vertex_groups}
    islands_sh = compute_mesh_islands_dominant_bone(body_sh.data, vg_sh)
    vert_mat_sh: Dict[int, int] = {}
    for comp, dom, min_c, max_c in islands_sh:
        if len(comp) > 300:
            # Connected head+neck+upper-chest shell: keep head/neck/collar V-zone skin, lower chest shirt
            for vi in comp:
                co = body_sh.data.vertices[vi].co
                is_neck_or_head = co.z >= 1.53
                is_v_placket = (co.z >= 1.38 and co.y < -0.06 and abs(co.x) < 0.062)
                vert_mat_sh[vi] = 0 if (is_neck_or_head or is_v_placket) else 2
        elif dom in ("Head", "Neck"):
            for vi in comp:
                vert_mat_sh[vi] = 0
        elif any(ft in dom for ft in finger_tokens) or dom in ("RightHand", "RightLowerArm"):
            for vi in comp:
                vert_mat_sh[vi] = 1  # Exposed right forearm & 5 right fingers!
        elif dom in ("LeftFoot", "RightFoot", "LeftToes", "RightToes"):
            for vi in comp:
                vert_mat_sh[vi] = 5  # Dark pirate sandals
        elif dom in ("Hips", "LeftUpperLeg", "RightUpperLeg", "LeftLowerLeg", "RightLowerLeg"):
            for vi in comp:
                vert_mat_sh[vi] = 4  # Dark Yonko trousers
        else:
            for vi in comp:
                vert_mat_sh[vi] = 2  # White billowy pirate shirt

    for poly in body_sh.data.polygons:
        mats_p = [vert_mat_sh.get(vi, 2) for vi in poly.vertices]
        poly.material_index = max(set(mats_p), key=mats_p.count)
        poly.use_smooth = True
    body_sh.data.update()

    bpy.context.view_layer.update()
    deps_sh = bpy.context.evaluated_depsgraph_get()
    bvh_sh = BVHTree.FromObject(body_sh, deps_sh)

    # 3) Folded Empty Left Shirt Sleeve + BVH-Contoured Crimson Waist Sash
    bm_sleeve = bmesh.new()
    uv_slv = bm_sleeve.loops.layers.uv.new("UVMap")
    l_sh_tail = arm_sh.data.bones["LeftShoulder"].tail_local
    slv_pts = [
        Vector((l_sh_tail.x - 0.005, l_sh_tail.y + 0.012, l_sh_tail.z + 0.015)),
        Vector((l_sh_tail.x + 0.032, l_sh_tail.y + 0.008, l_sh_tail.z - 0.11)),
        Vector((l_sh_tail.x + 0.042, l_sh_tail.y + 0.005, l_sh_tail.z - 0.24)),
        Vector((l_sh_tail.x + 0.036, l_sh_tail.y + 0.008, l_sh_tail.z - 0.36)),
    ]
    add_solidified_ribbon_strip(
        bm_sleeve,
        uv_slv,
        slv_pts,
        [0.105, 0.115, 0.105, 0.086],
        [Vector((1.0, -0.08, 0.08))] * 4,
        [0.042, 0.028, 0.018, 0.010],
        0,
    )
    sh_hips_z = arm_sh.data.bones["Hips"].head_local.z
    build_wrapped_band_bmesh(
        bm_sleeve,
        uv_slv,
        bvh_sh,
        Vector((0.0, 0.01, 0.0)),
        sh_hips_z + 0.02,
        sh_hips_z + 0.135,
        inner_pad=0.0015,
        thickness=0.011,
        seg_u=32,
        seg_v=4,
        mat_idx=1,
        front_dip=0.006,
    )
    bm_sleeve.verts.ensure_lookup_table()
    slv_weights: List[Dict[str, float]] = []
    for v in bm_sleeve.verts:
        if v.co.z < (sh_hips_z + 0.22):
            slv_weights.append({"Hips": 0.68, "Spine": 0.32})
        elif v.co.z > (l_sh_tail.z - 0.14):
            slv_weights.append({"LeftShoulder": 0.45, "UpperChest": 0.55})
        else:
            slv_weights.append({"UpperChest": 0.65, "Chest": 0.35})
    create_skinned_mesh_object(
        "Shanks_EmptySleeve",
        bm_sleeve,
        [sh_mats[2], sh_mats[3]],
        arm_sh,
        slv_weights,
        smooth=True,
    )

    # 4) Shanks Full-Crown Layered Tapered Crimson Hair (Head-Only 3D BVH + Parted Curtain Bangs, ZERO Bald Spot!)
    head_sh = arm_sh.data.bones["Head"]
    sh_hmin = head_sh.head_local.z
    head_pts = [v.co.copy() for v in body_sh.data.vertices if v.co.z >= sh_hmin]
    hx_mid = 0.5 * (min(p.x for p in head_pts) + max(p.x for p in head_pts))
    hy_mid = 0.5 * (min(p.y for p in head_pts) + max(p.y for p in head_pts))
    sh_htop = max(p.z for p in head_pts)
    head_h = sh_htop - sh_hmin
    cranial_center = Vector((hx_mid, hy_mid, sh_hmin + head_h * 0.58))

    # Build a Head-and-Neck-only BVH so hair rays never hit shoulders and never need radius clamping!
    bm_head_ref = bmesh.new()
    bm_head_ref.from_mesh(body_sh.data)
    bm_head_ref.verts.ensure_lookup_table()
    low_verts = [v for v in bm_head_ref.verts if v.co.z < (sh_hmin - 0.045)]
    if low_verts:
        bmesh.ops.delete(bm_head_ref, geom=low_verts, context="VERTS")
    bvh_sh_head = BVHTree.FromBMesh(bm_head_ref)
    bm_head_ref.free()

    mat_sh_hair = make_pbr_material("Shanks_CrimsonHair", "#96141E", roughness=0.45)
    bm_sh_hair = bmesh.new()
    uv_sh_hair = bm_sh_hair.loops.layers.uv.new("UVMap")

    # Spherical cranial dome using Head-Only 3D BVH -> 100% outside skull on forehead, crown, temples, and nape!
    lat_rings = 7
    lon_segs = 30
    dome_grid = []
    for ilat in range(lat_rings):
        t_lat = ilat / (lat_rings - 1)  # 0 = hairline/nape rim, 1 = near crown apex
        ring = []
        for ilon in range(lon_segs):
            az = (2.0 * math.pi * ilon) / lon_segs
            # Front (-Y, sin(az)=-1) sits cleanly at upper forehead (+12 deg) with subtle center V-part (+6 deg)
            front_fac = max(0.0, -math.sin(az))
            back_fac = max(0.0, math.sin(az))
            elev_start_deg = (12.0 + 6.0 * (front_fac ** 6.0)) * (front_fac ** 1.2) - 42.0 * (back_fac ** 1.3)
            elev_deg = elev_start_deg + (86.0 - elev_start_deg) * t_lat
            elev = math.radians(elev_deg)
            dir_3d = Vector((math.cos(elev) * math.cos(az), math.cos(elev) * math.sin(az), math.sin(elev)))
            r_skull = sample_spherical_radius(bvh_sh_head, cranial_center, dir_3d, 0.095)
            loft = 0.009 + 0.006 * math.sin(t_lat * math.pi * 0.85) + 0.002 * math.cos(az * 7.0) * (1.0 - t_lat)
            ring.append(bm_sh_hair.verts.new(cranial_center + dir_3d * (r_skull + loft)))
        dome_grid.append(ring)

    top_r = sample_spherical_radius(bvh_sh_head, cranial_center, Vector((0.0, 0.0, 1.0)), 0.105)
    apex_sh = bm_sh_hair.verts.new(cranial_center + Vector((0.0, 0.0, top_r + 0.014)))

    # Inner rim tuck along hairline/nape so hair cap has genuine 3D thickness
    inner_rim = []
    for ilon in range(lon_segs):
        az = (2.0 * math.pi * ilon) / lon_segs
        front_fac = max(0.0, -math.sin(az))
        back_fac = max(0.0, math.sin(az))
        elev = math.radians((12.0 + 6.0 * (front_fac ** 6.0)) * (front_fac ** 1.2) - 42.0 * (back_fac ** 1.3))
        dir_3d = Vector((math.cos(elev) * math.cos(az), math.cos(elev) * math.sin(az), math.sin(elev)))
        r_skull = sample_spherical_radius(bvh_sh_head, cranial_center, dir_3d, 0.095)
        inner_rim.append(bm_sh_hair.verts.new(cranial_center + dir_3d * (r_skull + 0.001)))

    for ilon in range(lon_segs):
        ilon_n = (ilon + 1) % lon_segs
        f_rim = bm_sh_hair.faces.new((inner_rim[ilon], inner_rim[ilon_n], dome_grid[0][ilon_n], dome_grid[0][ilon]))
        f_rim.material_index = 0
        for lp in f_rim.loops:
            lp[uv_sh_hair].uv = (ilon / lon_segs, 0.0)

    for ilat in range(lat_rings - 1):
        for ilon in range(lon_segs):
            ilon_n = (ilon + 1) % lon_segs
            f = bm_sh_hair.faces.new((
                dome_grid[ilat][ilon],
                dome_grid[ilat][ilon_n],
                dome_grid[ilat + 1][ilon_n],
                dome_grid[ilat + 1][ilon],
            ))
            f.material_index = 0
            for lp in f.loops:
                lp[uv_sh_hair].uv = (ilon / lon_segs, ilat / lat_rings)
    for ilon in range(lon_segs):
        ilon_n = (ilon + 1) % lon_segs
        f = bm_sh_hair.faces.new((dome_grid[-1][ilon], dome_grid[-1][ilon_n], apex_sh))
        f.material_index = 0
        for lp in f.loops:
            lp[uv_sh_hair].uv = (ilon / lon_segs, 0.98)

    # 17 Sculpted Tapered 3D Crimson Hair Locks (iconic Shanks center-parted curtain bangs + temple & nape locks!)
    lock_specs = [
        (-95.0,  0.105, 0.016, 0.044, -0.024),
        (-108.0, 0.115, 0.018, 0.043, -0.022),
        (-125.0, 0.124, 0.020, 0.044, -0.016),
        (-145.0, 0.130, 0.021, 0.044, -0.010),
        (-165.0, 0.135, 0.022, 0.045, -0.006),
        (-85.0,  0.105, 0.016, 0.044,  0.024),
        (-72.0,  0.115, 0.018, 0.043,  0.022),
        (-55.0,  0.124, 0.020, 0.044,  0.016),
        (-35.0,  0.130, 0.021, 0.044,  0.010),
        (-15.0,  0.135, 0.022, 0.045,  0.006),
        (14.0,   0.138, 0.024, 0.046,  0.005),
        (42.0,   0.146, 0.026, 0.050,  0.003),
        (70.0,   0.152, 0.028, 0.052,  0.000),
        (90.0,   0.154, 0.028, 0.052,  0.000),
        (110.0,  0.152, 0.028, 0.052,  0.000),
        (138.0,  0.146, 0.026, 0.050, -0.003),
        (166.0,  0.138, 0.024, 0.046, -0.005),
    ]
    for th_deg, d_len, flare, w_base, c_side in lock_specs:
        th = math.radians(th_deg)
        rad_2d = Vector((math.cos(th), math.sin(th), 0.0))
        tan_2d = Vector((-math.sin(th), math.cos(th), 0.0))
        pts, wids, nrms, thks = [], [], [], []
        for k in range(8):
            s = k / 7.0
            elev = math.radians(72.0 - (68.0 + d_len * 225.0) * s)
            dir_3d = Vector((rad_2d.x * math.cos(elev), rad_2d.y * math.cos(elev), math.sin(elev)))
            r_sk = sample_spherical_radius(bvh_sh_head, cranial_center, dir_3d, 0.092)
            r_use = r_sk + 0.013 + flare * (s ** 1.4)
            p = cranial_center + dir_3d * r_use + tan_2d * (c_side * (s ** 1.1))
            pts.append(p)
            w = w_base * (0.50 + 0.65 * math.sin(s * math.pi * 0.72))
            if s > 0.65:
                w *= max(0.07, 1.0 - ((s - 0.65) / 0.35) * 0.93)
            wids.append(w)
            nrms.append((dir_3d + Vector((0.0, 0.0, 0.25 * (1.0 - s)))).normalized())
            thks.append(0.010 * (1.0 - 0.68 * s))
        add_solidified_ribbon_strip(bm_sh_hair, uv_sh_hair, pts, wids, nrms, thks, 0)

    sh_hair_weights = [{"Head": 1.0} for _ in range(len(bm_sh_hair.verts))]
    create_skinned_mesh_object("Shanks_HairLocks", bm_sh_hair, [mat_sh_hair], arm_sh, sh_hair_weights, smooth=True)

    # 5) Obsidian Yonko Captain's Long Cloak (wider shoulder mantle clearing left sleeve + tucked scabbard clearance)
    mat_cloak_out = make_pbr_material("Shanks_CloakCloth", "#0A090F", roughness=0.80)
    mat_cloak_in = make_pbr_material("Shanks_CloakLiningCloth", "#4E0B14", roughness=0.78)

    bm_cloak = bmesh.new()
    uv_cloak = bm_cloak.loops.layers.uv.new("UVMap")

    sh_shoulder_z = arm_sh.data.bones["UpperChest"].tail_local.z + 0.032
    sh_hem_z = 0.28
    cloak_rows = 12
    cloak_cols = 30
    ang_start = math.radians(-20.0)
    ang_end = math.radians(208.0)

    c_outer: List[List[bmesh.types.BMVert]] = []
    c_inner: List[List[bmesh.types.BMVert]] = []

    for ir in range(cloak_rows):
        tv = ir / (cloak_rows - 1)
        zc = sh_shoulder_z - (sh_shoulder_z - sh_hem_z) * tv
        row_o, row_i = [], []
        for ic in range(cloak_cols):
            tu = ic / (cloak_cols - 1)
            th = ang_start + (ang_end - ang_start) * tu
            dx, dy = math.cos(th), math.sin(th)
            back_bias = max(0.0, dy)
            pleat = (0.004 + 0.018 * (tv ** 1.2)) * math.sin(tu * math.pi * 6.5)
            # Wider shoulder clearance (rx=0.295) so empty left sleeve stays cleanly inside the cloak wing!
            rx = 0.295 + 0.155 * (tv ** 1.05) + pleat
            ry = 0.175 + 0.195 * (tv ** 1.12) + pleat
            center_y = 0.025 + 0.125 * (tv ** 1.15) * (0.45 + 0.55 * back_bias)
            center_x = 0.032
            arch_z = 0.032 * (1.0 - tv) * math.sin(tu * math.pi)
            thick = 0.0058 * (1.0 - 0.25 * tv)
            row_o.append(bm_cloak.verts.new((center_x + dx * (rx + thick), center_y + dy * (ry + thick), zc + arch_z)))
            row_i.append(bm_cloak.verts.new((center_x + dx * rx, center_y + dy * ry, zc + arch_z)))
        c_outer.append(row_o)
        c_inner.append(row_i)

    col_cols = 16
    col_rows = 3
    col_o, col_i = [], []
    for ir in range(col_rows):
        tc = ir / (col_rows - 1)
        zc = sh_shoulder_z + 0.008 + 0.105 * tc
        ro, ri = [], []
        for ic in range(col_cols):
            tu = ic / (col_cols - 1)
            th = math.radians(14.0 + 152.0 * tu)
            flare_c = 1.0 + 0.14 * tc
            rx = 0.148 * flare_c
            ry = 0.128 * flare_c
            dx, dy = math.cos(th), math.sin(th)
            ro.append(bm_cloak.verts.new((dx * (rx + 0.006), 0.012 + dy * (ry + 0.006), zc)))
            ri.append(bm_cloak.verts.new((dx * rx, 0.012 + dy * ry, zc)))
        col_o.append(ro)
        col_i.append(ri)

    def build_solid_grid_faces(grid_o, grid_i, rows_n, cols_n, mat_o_idx, mat_i_idx):
        for r in range(rows_n - 1):
            for c in range(cols_n - 1):
                fo = bm_cloak.faces.new((grid_o[r][c], grid_o[r][c + 1], grid_o[r + 1][c + 1], grid_o[r + 1][c]))
                fi = bm_cloak.faces.new((grid_i[r][c + 1], grid_i[r][c], grid_i[r + 1][c], grid_i[r + 1][c + 1]))
                fo.material_index = mat_o_idx
                fi.material_index = mat_i_idx
                for lp in fo.loops:
                    lp[uv_cloak].uv = (c / cols_n, r / rows_n)
                for lp in fi.loops:
                    lp[uv_cloak].uv = (c / cols_n, r / rows_n)
        for c in range(cols_n - 1):
            ft = bm_cloak.faces.new((grid_i[0][c], grid_i[0][c + 1], grid_o[0][c + 1], grid_o[0][c]))
            fb = bm_cloak.faces.new((grid_o[-1][c], grid_o[-1][c + 1], grid_i[-1][c + 1], grid_i[-1][c]))
            ft.material_index = mat_i_idx
            fb.material_index = mat_o_idx
            for lp in ft.loops:
                lp[uv_cloak].uv = (c / cols_n, 0.0)
            for lp in fb.loops:
                lp[uv_cloak].uv = (c / cols_n, 1.0)
        for r in range(rows_n - 1):
            fl = bm_cloak.faces.new((grid_o[r][0], grid_i[r][0], grid_i[r + 1][0], grid_o[r + 1][0]))
            fr = bm_cloak.faces.new((grid_i[r][-1], grid_o[r][-1], grid_o[r + 1][-1], grid_i[r + 1][-1]))
            fl.material_index = mat_i_idx
            fr.material_index = mat_i_idx
            for lp in fl.loops:
                lp[uv_cloak].uv = (0.0, r / rows_n)
            for lp in fr.loops:
                lp[uv_cloak].uv = (1.0, r / rows_n)

    build_solid_grid_faces(c_outer, c_inner, cloak_rows, cloak_cols, 0, 1)
    build_solid_grid_faces(col_o, col_i, col_rows, col_cols, 0, 1)

    bm_cloak.verts.ensure_lookup_table()
    cloak_weights: List[Dict[str, float]] = []
    for v in bm_cloak.verts:
        z_norm = max(0.0, min(1.0, (sh_shoulder_z - v.co.z) / max(sh_shoulder_z - sh_hem_z, 0.1)))
        if z_norm < 0.22:
            cloak_weights.append({"UpperChest": 0.78, "Chest": 0.22})
        elif z_norm < 0.52:
            cloak_weights.append({"UpperChest": 0.45, "Chest": 0.40, "Spine": 0.15})
        else:
            cloak_weights.append({"Chest": 0.35, "Spine": 0.35, "Hips": 0.30})
    create_skinned_mesh_object("Shanks_YonkoCloak", bm_cloak, [mat_cloak_out, mat_cloak_in], arm_sh, cloak_weights, smooth=True)

    # 6) Beveled Hard-Surface Saber 'Gryphon' (100% RightHand weight at exact curled-finger grip!)
    mat_gry_grip = make_pbr_material("Gryphon_GripCloth", "#1B4832", roughness=0.68)
    mat_gry_gold = make_pbr_material("Gryphon_GoldMetal", "#E6B83A", roughness=0.24, metallic=0.88)
    mat_gry_blade = make_pbr_material("Gryphon_BladeMetal", "#DDE5F0", roughness=0.20, metallic=0.86)

    rh_bone = arm_sh.data.bones["RightHand"]
    rh_mat = rh_bone.matrix_local.copy()
    grip_s = scale_sh
    gx = -0.026 * grip_s
    gy = +0.096 * grip_s

    def build_gryphon_bmesh(hilt_only: bool = False) -> bmesh.types.BMesh:
        bm_g = bmesh.new()
        uv_g = bm_g.loops.layers.uv.new("UVMap")

        def add_lofted_tube(rings_pts: List[List[Vector]], mat_idx: int, cap_ends: bool = True):
            r_cnt = len(rings_pts)
            s_cnt = len(rings_pts[0])
            v_grid = [[bm_g.verts.new(pt) for pt in r] for r in rings_pts]
            for ir in range(r_cnt - 1):
                for ic in range(s_cnt):
                    icn = (ic + 1) % s_cnt
                    f = bm_g.faces.new((v_grid[ir][ic], v_grid[ir][icn], v_grid[ir + 1][icn], v_grid[ir + 1][ic]))
                    f.material_index = mat_idx
                    for lp in f.loops:
                        lp[uv_g].uv = (ic / s_cnt, ir / max(r_cnt - 1, 1))
            if cap_ends:
                c0 = sum(rings_pts[0], Vector((0.0, 0.0, 0.0))) / s_cnt
                c1 = sum(rings_pts[-1], Vector((0.0, 0.0, 0.0))) / s_cnt
                vc0 = bm_g.verts.new(c0)
                vc1 = bm_g.verts.new(c1)
                for ic in range(s_cnt):
                    icn = (ic + 1) % s_cnt
                    f0 = bm_g.faces.new((v_grid[0][icn], v_grid[0][ic], vc0))
                    f1 = bm_g.faces.new((v_grid[-1][ic], v_grid[-1][icn], vc1))
                    f0.material_index = mat_idx
                    f1.material_index = mat_idx
                    for lp in f0.loops:
                        lp[uv_g].uv = (0.5, 0.0)
                    for lp in f1.loops:
                        lp[uv_g].uv = (0.5, 1.0)

        grip_rings = []
        for k in range(7):
            tz = -0.066 * grip_s + (0.132 * grip_s) * (k / 6.0)
            swell = 1.0 + 0.10 * math.sin((k / 6.0) * math.pi)
            grip_rings.append([
                Vector((
                    gx + math.cos(2.0 * math.pi * i / 12) * 0.0125 * grip_s * swell,
                    gy + math.sin(2.0 * math.pi * i / 12) * 0.0155 * grip_s * swell,
                    tz,
                ))
                for i in range(12)
            ])
        add_lofted_tube(grip_rings, 0, cap_ends=True)

        pom_rings = [
            [
                Vector((
                    gx + math.cos(2.0 * math.pi * i / 12) * r_xy * grip_s,
                    gy + math.sin(2.0 * math.pi * i / 12) * r_xy * grip_s * 1.12,
                    z_off * grip_s,
                ))
                for i in range(12)
            ]
            for z_off, r_xy in ((-0.098, 0.008), (-0.090, 0.021), (-0.074, 0.023), (-0.064, 0.016))
        ]
        add_lofted_tube(pom_rings, 1, cap_ends=True)

        grd_rings = [
            [
                Vector((
                    gx + math.cos(2.0 * math.pi * i / 14) * rx_g * grip_s,
                    gy + math.sin(2.0 * math.pi * i / 14) * ry_g * grip_s,
                    z_off * grip_s,
                ))
                for i in range(14)
            ]
            for z_off, rx_g, ry_g in ((0.065, 0.036, 0.056), (0.071, 0.044, 0.068), (0.078, 0.044, 0.068), (0.083, 0.034, 0.052))
        ]
        add_lofted_tube(grd_rings, 1, cap_ends=True)

        bow_rings = []
        for ib in range(10):
            sb = ib / 9.0
            bz = (0.072 - 0.150 * sb) * grip_s
            by = gy + (0.048 + 0.020 * math.sin(sb * math.pi)) * grip_s
            tang = Vector((0.0, 0.020 * math.pi * math.cos(sb * math.pi), -0.150)).normalized()
            n1 = Vector((1.0, 0.0, 0.0))
            n2 = tang.cross(n1).normalized()
            bow_rings.append([
                Vector((gx, by, bz)) + (n1 * math.cos(2.0 * math.pi * i / 8) * 0.0085 + n2 * math.sin(2.0 * math.pi * i / 8) * 0.011) * grip_s
                for i in range(8)
            ])
        add_lofted_tube(bow_rings, 1, cap_ends=True)

        if not hilt_only:
            blade_len = 1.02 * grip_s
            blade_rings = []
            for ib in range(14):
                tb = ib / 13.0
                bz = 0.080 * grip_s + blade_len * tb
                curve_y = -0.095 * grip_s * (tb ** 2.05)
                width_taper = 1.0 - 0.68 * (tb ** 2.4)
                thick_taper = 1.0 - 0.72 * (tb ** 1.6)
                half_t = 0.0085 * grip_s * thick_taper
                ridge_t = 0.0115 * grip_s * thick_taper
                edge_y = gy + curve_y + 0.032 * grip_s * width_taper
                mid_y = gy + curve_y + 0.004 * grip_s * width_taper
                spine_y = gy + curve_y - 0.022 * grip_s * width_taper
                blade_rings.append([
                    Vector((gx, edge_y, bz)),
                    Vector((gx + ridge_t, mid_y, bz)),
                    Vector((gx + half_t, spine_y, bz)),
                    Vector((gx - half_t, spine_y, bz)),
                    Vector((gx - ridge_t, mid_y, bz)),
                ])
            add_lofted_tube(blade_rings, 2, cap_ends=False)
            bm_g.verts.ensure_lookup_table()
            last_ring_verts = list(bm_g.verts)[-5:]
            tip_v = bm_g.verts.new(Vector((gx, gy - 0.112 * grip_s, 0.080 * grip_s + blade_len + 0.055 * grip_s)))
            for k in range(5):
                kn = (k + 1) % 5
                ft = bm_g.faces.new((last_ring_verts[k], last_ring_verts[kn], tip_v))
                ft.material_index = 2
                for lp in ft.loops:
                    lp[uv_g].uv = (0.5, 1.0)
        return bm_g

    bm_gry = build_gryphon_bmesh(hilt_only=False)
    for v in bm_gry.verts:
        v.co = rh_mat @ v.co
    create_skinned_mesh_object(
        "Gryphon_Saber",
        bm_gry,
        [mat_gry_grip, mat_gry_gold, mat_gry_blade],
        arm_sh,
        [{"RightHand": 1.0} for _ in range(len(bm_gry.verts))],
        smooth=True,
        auto_smooth_deg=42.0,
    )

    # 7) Tucked Left-Hip Scabbard + Toggleable Sheathed Hilt (steep downward angle inside cloak -> 0% cloak poke-through!)
    hips_pos_sh = arm_sh.data.bones["Hips"].head_local
    scab_mat = (
        Matrix.Translation(Vector((0.185, -0.055, hips_pos_sh.z + 0.03)))
        @ Euler((math.radians(-162.0), math.radians(-6.0), math.radians(8.0)), "XYZ").to_matrix().to_4x4()
        @ Matrix.Translation(Vector((-gx, -gy, 0.0)))
    )

    bm_scab = bmesh.new()
    uv_sc = bm_scab.loops.layers.uv.new("UVMap")
    scab_segs = 10
    scab_grid = []
    for isc in range(scab_segs):
        ts = isc / (scab_segs - 1)
        bz = 0.078 * grip_s + (0.66 * grip_s) * ts
        cy = gy - 0.055 * grip_s * (ts ** 2.0)
        taper_s = 1.0 - 0.36 * (ts ** 2.0)
        ring = [
            scab_mat @ Vector((
                gx + math.cos(2.0 * math.pi * k / 10) * 0.016 * grip_s * taper_s,
                cy + math.sin(2.0 * math.pi * k / 10) * 0.031 * grip_s * taper_s,
                bz,
            ))
            for k in range(10)
        ]
        scab_grid.append((ts, [bm_scab.verts.new(p) for p in ring]))

    for isc in range(scab_segs - 1):
        ts0, r0 = scab_grid[isc]
        _, r1 = scab_grid[isc + 1]
        m_idx = 1 if (ts0 < 0.14 or ts0 > 0.84) else 0
        for k in range(10):
            kn = (k + 1) % 10
            f = bm_scab.faces.new((r0[k], r0[kn], r1[kn], r1[k]))
            f.material_index = m_idx
            for lp in f.loops:
                lp[uv_sc].uv = (k / 10.0, ts0)
    for end_idx, m_idx, flip in ((0, 1, True), (-1, 1, False)):
        _, r_end = scab_grid[end_idx]
        vc = bm_scab.verts.new(sum((v.co for v in r_end), Vector((0.0, 0.0, 0.0))) / len(r_end))
        for k in range(10):
            kn = (k + 1) % 10
            f = bm_scab.faces.new((r_end[kn], r_end[k], vc) if flip else (r_end[k], r_end[kn], vc))
            f.material_index = m_idx
            for lp in f.loops:
                lp[uv_sc].uv = (0.5, 0.5)

    create_skinned_mesh_object(
        "Gryphon_Scabbard",
        bm_scab,
        [mat_cloak_out, mat_gry_gold],
        arm_sh,
        [{"Hips": 0.80, "Spine": 0.20} for _ in range(len(bm_scab.verts))],
        smooth=True,
        auto_smooth_deg=45.0,
    )

    bm_sheathed = build_gryphon_bmesh(hilt_only=True)
    for v in bm_sheathed.verts:
        v.co = scab_mat @ v.co
    create_skinned_mesh_object(
        "Gryphon_Sheathed_Hilt",
        bm_sheathed,
        [mat_gry_grip, mat_gry_gold, mat_gry_blade],
        arm_sh,
        [{"Hips": 0.80, "Spine": 0.20} for _ in range(len(bm_sheathed.verts))],
        smooth=True,
        auto_smooth_deg=42.0,
    )

    finalize_and_export_character(
        roster_id="shanks",
        target_height=1.86,
        arm_obj=arm_sh,
        scale_factor=scale_sh,
        rename_plan=rename_sh,
        out_dir=OUT_SHANKS_DIR,
        extra_manifest_fields={
            "disabled_sockets": ["Hand_L_Weapon"],
            "lore_signature": {
                "one_armed_left_amputated": True,
                "left_forearm_and_hand_vertices": 0,
                "obsidian_yonko_cloak": True,
                "weapon_name": "Gryphon",
                "weapon_socket": "Hand_R_Weapon",
                "hand_l_weapon_enabled": False,
            },
        },
    )

    print("[BUILD-CC0] ALL 3 ASSETS BUILT & QA-VERIFIED SUCCESSFULLY (status=AWAITING_ART_AUDIT).")
    return 0


if __name__ == "__main__":
    try:
        import bpy as _bpy_check  # noqa: F401
        _in_blender = True
    except ImportError:
        _in_blender = False

    raise SystemExit(_blender_main() if _in_blender else _run_via_host_python())
