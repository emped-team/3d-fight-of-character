"""Blender 5.3 headless character & motion state inspector.

Usage:
  blender -b --factory-startup --python-exit-code 1 -P tools/blender_inspect_character.py -- <input.glb|fbx|vrm> --out <report.json>
"""

from __future__ import annotations

import argparse
import json
import math
import os
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import bpy
from bpy_extras import anim_utils
from mathutils import Vector

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from humanoid_mapping import (  # noqa: E402
    CANONICAL_SOCKET_NAMES,
    CORE_HUMANOID_BONES,
    analyze_five_fingers,
    detect_forbidden_primitive_name,
    resolve_canonical_bone_name,
)


def clear_scene() -> None:
    """Remove factory-startup objects, meshes, armatures, actions, materials, and images."""
    for obj in list(bpy.data.objects):
        bpy.data.objects.remove(obj, do_unlink=True)
    for block_coll in (
        bpy.data.meshes,
        bpy.data.armatures,
        bpy.data.actions,
        bpy.data.materials,
        bpy.data.images,
        bpy.data.cameras,
        bpy.data.lights,
    ):
        for block in list(block_coll):
            block_coll.remove(block)


def import_asset(filepath: Path) -> None:
    if not filepath.is_file():
        raise FileNotFoundError(f"Input asset not found: {filepath}")
    ext = filepath.suffix.lower()
    if ext in (".glb", ".gltf"):
        res = bpy.ops.import_scene.gltf(filepath=str(filepath))
        if "FINISHED" not in res:
            raise RuntimeError(f"glTF import failed for {filepath}: {res}")
    elif ext == ".vrm":
        try:
            res = bpy.ops.import_scene.gltf(filepath=str(filepath))
            if "FINISHED" not in res:
                raise RuntimeError(str(res))
        except Exception:
            with tempfile.TemporaryDirectory(prefix="vrm_inspect_") as tmpd:
                tmp_glb = Path(tmpd) / (filepath.stem + ".glb")
                shutil.copy2(filepath, tmp_glb)
                res = bpy.ops.import_scene.gltf(filepath=str(tmp_glb))
                if "FINISHED" not in res:
                    raise RuntimeError(f"VRM/glTF fallback import failed for {filepath}: {res}")
    elif ext == ".fbx":
        if hasattr(bpy.ops.import_scene, "fbx"):
            res = bpy.ops.import_scene.fbx(filepath=str(filepath))
        else:
            res = bpy.ops.wm.fbx_import(filepath=str(filepath))
        if "FINISHED" not in res:
            raise RuntimeError(f"FBX import failed for {filepath}: {res}")
    else:
        raise ValueError(f"Unsupported 3D asset extension '{ext}' (expected .glb, .gltf, .fbx, .vrm)")


def bl_to_gltf_point(vec_bl: Vector) -> Tuple[float, float, float]:
    """Convert Blender Z-up/-Y-forward world coordinate to glTF Y-up/+Z-forward."""
    return (round(float(vec_bl.x), 6), round(float(vec_bl.z), 6), round(float(-vec_bl.y), 6))


def bl_to_gltf_dir(vec_bl: Vector) -> Vector:
    out = Vector((float(vec_bl.x), float(vec_bl.z), float(-vec_bl.y)))
    if out.length > 1e-8:
        out.normalize()
    return out


def classify_facing_gltf(fwd_gltf: Vector) -> str:
    horiz = Vector((fwd_gltf.x, 0.0, fwd_gltf.z))
    if horiz.length < 1e-5:
        return "UNKNOWN"
    horiz.normalize()
    if abs(horiz.z) >= abs(horiz.x):
        return "+Z" if horiz.z >= 0.0 else "-Z"
    return "+X" if horiz.x >= 0.0 else "-X"


def estimate_forward_blender(arm_obj: Optional[bpy.types.Object], bone_map_rev: Dict[str, str]) -> Vector:
    """Estimate character horizontal forward vector in Blender XY using shoulders, hips, and feet."""
    if arm_obj is None or arm_obj.type != "ARMATURE":
        return Vector((0.0, -1.0, 0.0))

    mw = arm_obj.matrix_world
    bones = arm_obj.data.bones
    lateral_accum = Vector((0.0, 0.0, 0.0))
    for l_canon, r_canon in (
        ("LeftShoulder", "RightShoulder"),
        ("LeftUpperArm", "RightUpperArm"),
        ("LeftUpperLeg", "RightUpperLeg"),
    ):
        lb_name = bone_map_rev.get(l_canon)
        rb_name = bone_map_rev.get(r_canon)
        if lb_name and rb_name and lb_name in bones and rb_name in bones:
            lw = mw @ bones[lb_name].head_local
            rw = mw @ bones[rb_name].head_local
            diff = Vector((lw.x - rw.x, lw.y - rw.y, 0.0))
            if diff.length > 1e-5:
                lateral_accum += diff.normalized()

    toe_accum = Vector((0.0, 0.0, 0.0))
    for f_canon, t_canon in (("LeftFoot", "LeftToes"), ("RightFoot", "RightToes")):
        fb_name = bone_map_rev.get(f_canon)
        tb_name = bone_map_rev.get(t_canon)
        if fb_name and tb_name and fb_name in bones and tb_name in bones:
            fw = mw @ bones[fb_name].head_local
            tw = mw @ bones[tb_name].head_local
            diff = Vector((tw.x - fw.x, tw.y - fw.y, 0.0))
            if diff.length > 1e-5:
                toe_accum += diff.normalized()

    if lateral_accum.length > 1e-5:
        # In Blender Z-up: Left(+X) x Up(+Z) = (0, -1, 0) (-Y = glTF +Z forward)
        fwd = lateral_accum.normalized().cross(Vector((0.0, 0.0, 1.0)))
        if toe_accum.length > 1e-5 and fwd.dot(toe_accum.normalized()) < -0.35:
            # Cross-check if left/right names were mirrored relative to toes
            fwd = (fwd + toe_accum.normalized())
        if fwd.length > 1e-5:
            return Vector((fwd.x, fwd.y, 0.0)).normalized()

    if toe_accum.length > 1e-5:
        return toe_accum.normalized()

    return Vector((0.0, -1.0, 0.0))


def swing_twist_y_deg(pb: bpy.types.PoseBone) -> float:
    """Extract local bone Y-axis twist angle in degrees from pose_bone.matrix_basis."""
    q = pb.matrix_basis.to_quaternion()
    if q.w < 0.0:
        q = -q
    twist_rad = 2.0 * math.atan2(q.y, q.w)
    deg = math.degrees(twist_rad)
    while deg > 180.0:
        deg -= 360.0
    while deg < -180.0:
        deg += 360.0
    return deg


def iter_action_fcurves(action: bpy.types.Action) -> List[bpy.types.FCurve]:
    fcurves: List[bpy.types.FCurve] = []
    for slot in action.slots:
        cb = anim_utils.action_get_channelbag_for_slot(action, slot)
        if cb is not None:
            fcurves.extend(list(cb.fcurves))
    return fcurves


def inspect_animations(
    arm_obj: Optional[bpy.types.Object],
    bone_map_rev: Dict[str, str],
    rest_ground_y: float,
) -> Dict[str, object]:
    actions = list(bpy.data.actions)
    if arm_obj is None or not actions:
        return {
            "clip_count": len(actions),
            "clips": [
                {
                    "name": act.name,
                    "frame_range": [float(act.frame_range[0]), float(act.frame_range[1])],
                    "fcurve_count": len(iter_action_fcurves(act)),
                }
                for act in actions
            ],
            "any_foot_sliding": False,
            "any_bone_twist": False,
        }

    scene = bpy.context.scene
    fps = float(scene.render.fps) / max(float(scene.render.fps_base), 1e-6)
    orig_frame = scene.frame_current
    arm_data = arm_obj.data
    orig_pose_pos = arm_data.pose_position
    arm_data.pose_position = "POSE"
    arm_obj.animation_data_create()
    orig_action = arm_obj.animation_data.action
    orig_slot = getattr(arm_obj.animation_data, "action_slot", None)

    limb_twist_targets = [
        bone_map_rev[c]
        for c in (
            "LeftUpperArm",
            "LeftLowerArm",
            "RightUpperArm",
            "RightLowerArm",
            "LeftUpperLeg",
            "LeftLowerLeg",
            "RightUpperLeg",
            "RightLowerLeg",
        )
        if c in bone_map_rev and bone_map_rev[c] in arm_obj.pose.bones
    ]
    hips_bname = bone_map_rev.get("Hips")
    lfoot_bname = bone_map_rev.get("LeftFoot")
    rfoot_bname = bone_map_rev.get("RightFoot")

    clips_report: List[Dict[str, object]] = []
    any_slide = False
    any_twist = False

    try:
        for act in actions:
            fcurves = iter_action_fcurves(act)
            f_start, f_end = float(act.frame_range[0]), float(act.frame_range[1])
            span = max(0.0, f_end - f_start)
            duration_sec = round(span / max(fps, 1.0), 4)

            arm_obj.animation_data.action = act
            slot = anim_utils.action_get_first_suitable_slot(act, "OBJECT")
            if slot is not None:
                arm_obj.animation_data.action_slot = slot
            for pb in arm_obj.pose.bones:
                pb.matrix_basis.identity()

            sample_count = min(20, max(2, int(round(span)) + 1))
            if span < 1e-3:
                sample_frames = [int(round(f_start))]
            else:
                sample_frames = sorted(
                    {int(round(f_start + (span * i) / (sample_count - 1))) for i in range(sample_count)}
                )

            max_twist_deg = 0.0
            twisted_bones: List[str] = []
            prev_l_planted: Optional[Vector] = None
            prev_r_planted: Optional[Vector] = None
            prev_hips_xz: Optional[Vector] = None
            max_foot_slide_m = 0.0
            ankle_crossover = False

            plant_threshold_y = rest_ground_y + 0.045

            for fr in sample_frames:
                scene.frame_set(fr)
                bpy.context.view_layer.update()
                mw = arm_obj.matrix_world

                for bname in limb_twist_targets:
                    pb = arm_obj.pose.bones[bname]
                    tw = abs(swing_twist_y_deg(pb))
                    if tw > max_twist_deg:
                        max_twist_deg = tw
                    if tw > 110.0 and bname not in twisted_bones:
                        twisted_bones.append(bname)

                hips_xz: Optional[Vector] = None
                if hips_bname and hips_bname in arm_obj.pose.bones:
                    hw = mw @ arm_obj.pose.bones[hips_bname].head
                    hips_xz = Vector((hw.x, -hw.y))

                pelvis_moved = (
                    prev_hips_xz is not None
                    and hips_xz is not None
                    and (hips_xz - prev_hips_xz).length > 0.015
                )

                l_gltf: Optional[Tuple[float, float, float]] = None
                r_gltf: Optional[Tuple[float, float, float]] = None

                if lfoot_bname and lfoot_bname in arm_obj.pose.bones:
                    lw = mw @ arm_obj.pose.bones[lfoot_bname].head
                    l_gltf = bl_to_gltf_point(lw)
                    l_xz = Vector((l_gltf[0], l_gltf[2]))
                    if l_gltf[1] <= plant_threshold_y:
                        if prev_l_planted is not None and pelvis_moved:
                            max_foot_slide_m = max(max_foot_slide_m, (l_xz - prev_l_planted).length)
                        prev_l_planted = l_xz
                    else:
                        prev_l_planted = None

                if rfoot_bname and rfoot_bname in arm_obj.pose.bones:
                    rw = mw @ arm_obj.pose.bones[rfoot_bname].head
                    r_gltf = bl_to_gltf_point(rw)
                    r_xz = Vector((r_gltf[0], r_gltf[2]))
                    if r_gltf[1] <= plant_threshold_y:
                        if prev_r_planted is not None and pelvis_moved:
                            max_foot_slide_m = max(max_foot_slide_m, (r_xz - prev_r_planted).length)
                        prev_r_planted = r_xz
                    else:
                        prev_r_planted = None

                if l_gltf is not None and r_gltf is not None:
                    # Facing +Z: Left foot normally has X >= Right foot X
                    if (l_gltf[0] - r_gltf[0]) < -0.18:
                        ankle_crossover = True

                prev_hips_xz = hips_xz

            clip_slide = max_foot_slide_m > 0.08
            clip_twist = len(twisted_bones) > 0
            any_slide = any_slide or clip_slide
            any_twist = any_twist or clip_twist

            clips_report.append(
                {
                    "name": act.name,
                    "frame_range": [f_start, f_end],
                    "duration_sec": duration_sec,
                    "fcurve_count": len(fcurves),
                    "sampled_frames": len(sample_frames),
                    "max_foot_slide_m": round(max_foot_slide_m, 5),
                    "has_foot_sliding": clip_slide,
                    "max_bone_twist_deg": round(max_twist_deg, 2),
                    "twisted_bones": twisted_bones,
                    "has_bone_twist": clip_twist,
                    "ankle_crossover_risk": ankle_crossover,
                }
            )
    finally:
        for pb in arm_obj.pose.bones:
            pb.matrix_basis.identity()
        arm_obj.animation_data.action = orig_action
        if orig_slot is not None:
            arm_obj.animation_data.action_slot = orig_slot
        arm_data.pose_position = orig_pose_pos
        scene.frame_set(orig_frame)
        bpy.context.view_layer.update()

    return {
        "clip_count": len(clips_report),
        "clips": clips_report,
        "any_foot_sliding": any_slide,
        "any_bone_twist": any_twist,
    }


def collect_helper_objects() -> set[bpy.types.Object]:
    """Identify glTF importer bone-shape helpers (glTF_not_exported / pose_bone.custom_shape)."""
    helpers: set[bpy.types.Object] = set()
    for ob in bpy.data.objects:
        if ob.type == "ARMATURE" and ob.pose is not None:
            for pb in ob.pose.bones:
                if pb.custom_shape is not None:
                    helpers.add(pb.custom_shape)
    for coll in bpy.data.collections:
        if coll.name == "glTF_not_exported":
            for ob in coll.objects:
                helpers.add(ob)
    return helpers


def inspect_scene(input_path: Path) -> Dict[str, object]:
    clear_scene()
    import_asset(input_path)
    bpy.context.view_layer.update()

    helper_objs = collect_helper_objects()
    helper_meshes = {ob.data for ob in helper_objs if ob.type == "MESH" and ob.data is not None}

    armatures = [ob for ob in bpy.data.objects if ob.type == "ARMATURE" and ob not in helper_objs]
    primary_arm = max(armatures, key=lambda a: len(a.data.bones)) if armatures else None

    saved_pose_modes: Dict[str, str] = {}
    for arm in armatures:
        saved_pose_modes[arm.name] = arm.data.pose_position
        arm.data.pose_position = "REST"
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()

    mesh_objs = [ob for ob in bpy.data.objects if ob.type == "MESH" and ob not in helper_objs]
    mesh_reports: List[Dict[str, object]] = []
    all_materials: List[str] = []
    neg_scale_objects: List[str] = []

    for ob in bpy.data.objects:
        if ob in helper_objs:
            continue
        sx, sy, sz = ob.scale
        if sx < 0.0 or sy < 0.0 or sz < 0.0 or ob.matrix_world.determinant() < 0.0:
            neg_scale_objects.append(ob.name)

    total_verts = 0
    total_tris = 0
    global_max_influences = 0
    total_unweighted = 0
    all_have_uv = bool(mesh_objs)

    min_gltf = [float("inf"), float("inf"), float("inf")]
    max_gltf = [float("-inf"), float("-inf"), float("-inf")]

    for ob in mesh_objs:
        eval_ob = ob.evaluated_get(depsgraph)
        me = eval_ob.to_mesh()
        try:
            me.calc_loop_triangles()
            v_count = len(me.vertices)
            t_count = len(me.loop_triangles)
            uv_names = [uv.name for uv in me.uv_layers]
            has_uv = len(uv_names) > 0
            if not has_uv:
                all_have_uv = False

            mats = [slot.material.name for slot in ob.material_slots if slot.material is not None]
            for mname in mats:
                if mname not in all_materials:
                    all_materials.append(mname)

            mw = eval_ob.matrix_world
            for v in me.vertices:
                wp = mw @ v.co
                gx, gy, gz = wp.x, wp.z, -wp.y
                if gx < min_gltf[0]:
                    min_gltf[0] = gx
                if gy < min_gltf[1]:
                    min_gltf[1] = gy
                if gz < min_gltf[2]:
                    min_gltf[2] = gz
                if gx > max_gltf[0]:
                    max_gltf[0] = gx
                if gy > max_gltf[1]:
                    max_gltf[1] = gy
                if gz > max_gltf[2]:
                    max_gltf[2] = gz

            # Skinning influence count from original mesh vertices
            src_me = ob.data
            has_skin = len(ob.vertex_groups) > 0
            max_inf = 0
            unweighted = 0
            if has_skin:
                for sv in src_me.vertices:
                    nonzero = [g for g in sv.groups if g.weight > 1e-4]
                    if len(nonzero) > max_inf:
                        max_inf = len(nonzero)
                    if len(nonzero) == 0:
                        unweighted += 1
                global_max_influences = max(global_max_influences, max_inf)
                total_unweighted += unweighted

            total_verts += v_count
            total_tris += t_count
            mesh_reports.append(
                {
                    "name": ob.name,
                    "data_name": ob.data.name,
                    "vertices": v_count,
                    "triangles": t_count,
                    "has_uv": has_uv,
                    "uv_layers": uv_names,
                    "material_slots": mats,
                    "negative_scale": ob.name in neg_scale_objects,
                    "max_influences_per_vertex": max_inf,
                    "unweighted_vertices": unweighted,
                }
            )
        finally:
            eval_ob.to_mesh_clear()

    if not mesh_objs:
        min_gltf = [0.0, 0.0, 0.0]
        max_gltf = [0.0, 0.0, 0.0]

    height_m = round(max(0.0, max_gltf[1] - min_gltf[1]), 5)
    ground_offset_y_m = round(min_gltf[1], 5)

    # Skeleton & bone hierarchy
    bone_hierarchy: List[Dict[str, object]] = []
    mapped_humanoid: Dict[str, str] = {}
    bone_map_rev: Dict[str, str] = {}
    sockets_found: List[str] = []

    for ob in bpy.data.objects:
        if ob.name in CANONICAL_SOCKET_NAMES and ob.name not in sockets_found:
            sockets_found.append(ob.name)

    if primary_arm is not None:
        mw = primary_arm.matrix_world
        for b in primary_arm.data.bones:
            canon = resolve_canonical_bone_name(b.name)
            if canon and canon not in bone_map_rev:
                mapped_humanoid[b.name] = canon
                bone_map_rev[canon] = b.name
            if b.name in CANONICAL_SOCKET_NAMES and b.name not in sockets_found:
                sockets_found.append(b.name)

            head_w = mw @ b.head_local
            tail_w = mw @ b.tail_local
            bone_hierarchy.append(
                {
                    "name": b.name,
                    "canonical_name": canon,
                    "parent": b.parent.name if b.parent else None,
                    "deform": bool(b.use_deform),
                    "head_gltf": list(bl_to_gltf_point(head_w)),
                    "tail_gltf": list(bl_to_gltf_point(tail_w)),
                }
            )

    missing_core = [c for c in CORE_HUMANOID_BONES if c not in bone_map_rev]
    five_finger_info = analyze_five_fingers(list(bone_map_rev.keys()))

    fwd_bl = estimate_forward_blender(primary_arm, bone_map_rev)
    fwd_gltf = bl_to_gltf_dir(fwd_bl)
    facing_label = classify_facing_gltf(fwd_gltf)

    # Forbidden primitive / PIL face check across character objects, meshes, materials, images
    forbidden_hits: List[Dict[str, str]] = []
    for kind, coll in (
        ("object", [ob for ob in bpy.data.objects if ob not in helper_objs]),
        ("mesh", [me for me in bpy.data.meshes if me not in helper_meshes]),
        ("material", list(bpy.data.materials)),
        ("image", list(bpy.data.images)),
    ):
        for item in coll:
            tok = detect_forbidden_primitive_name(item.name)
            if tok is not None:
                forbidden_hits.append({"type": kind, "name": item.name, "matched_token": tok})

    for arm in armatures:
        arm.data.pose_position = saved_pose_modes[arm.name]
    bpy.context.view_layer.update()

    anim_report = inspect_animations(primary_arm, bone_map_rev, ground_offset_y_m)

    warnings: List[str] = []
    blocking_errors: List[str] = []

    if total_verts == 0 or not mesh_objs:
        blocking_errors.append("No mesh geometry found in asset.")
    if forbidden_hits:
        blocking_errors.append(
            "Forbidden primitive/2D face names detected: "
            + ", ".join(f"{h['type']}:{h['name']}({h['matched_token']})" for h in forbidden_hits)
        )
    if neg_scale_objects:
        warnings.append(f"Negative scale on objects: {neg_scale_objects}")
    if not all_have_uv:
        warnings.append("One or more meshes lack UV maps.")
    if abs(ground_offset_y_m) > 0.01:
        warnings.append(f"Feet not grounded at Y=0 (ground_offset_y_m={ground_offset_y_m}).")
    if facing_label != "+Z":
        warnings.append(f"Character facing is {facing_label} (canonical target is +Z).")
    if global_max_influences > 4:
        warnings.append(f"Max bone influences per vertex is {global_max_influences} (> 4 cap).")
    if missing_core:
        warnings.append(f"Missing core humanoid bones: {missing_core}")
    if not five_finger_info["has_5_fingers_both"]:
        warnings.append("Model does not have all 5 finger chains on both hands.")
    if anim_report["any_foot_sliding"]:
        warnings.append("Foot sliding detected in one or more animation clips.")
    if anim_report["any_bone_twist"]:
        warnings.append("Abnormal limb twist (>110 deg) detected in one or more animation clips.")

    ready_for_godot = (
        len(blocking_errors) == 0
        and len(neg_scale_objects) == 0
        and abs(ground_offset_y_m) <= 0.01
        and facing_label == "+Z"
        and global_max_influences <= 4
        and len(missing_core) == 0
        and all(s in sockets_found for s in CANONICAL_SOCKET_NAMES)
    )

    return {
        "schema_version": "1.0",
        "input_path": str(input_path.resolve()),
        "file_ext": input_path.suffix.lower(),
        "file_size_bytes": input_path.stat().st_size,
        "blender_version": bpy.app.version_string,
        "geometry": {
            "mesh_count": len(mesh_objs),
            "vertex_count": total_verts,
            "triangle_count": total_tris,
            "has_uv": all_have_uv,
            "material_slots": all_materials,
            "material_count": len(all_materials),
            "max_influences_per_vertex": global_max_influences,
            "unweighted_vertices": total_unweighted,
            "meshes": mesh_reports,
        },
        "metrics": {
            "height_m": height_m,
            "ground_offset_y_m": ground_offset_y_m,
            "bbox_min_gltf": [round(v, 5) for v in min_gltf],
            "bbox_max_gltf": [round(v, 5) for v in max_gltf],
        },
        "orientation": {
            "facing_gltf": [round(float(fwd_gltf.x), 5), round(float(fwd_gltf.y), 5), round(float(fwd_gltf.z), 5)],
            "facing_label": facing_label,
            "has_negative_scale": len(neg_scale_objects) > 0,
            "negative_scale_objects": neg_scale_objects,
        },
        "skeleton": {
            "armature_count": len(armatures),
            "armature_names": [a.name for a in armatures],
            "primary_armature": primary_arm.name if primary_arm else None,
            "total_bones": len(bone_hierarchy),
            "mapped_humanoid_bones": mapped_humanoid,
            "missing_core_humanoid_bones": missing_core,
            "five_finger_check": five_finger_info,
            "sockets_present": sockets_found,
            "missing_sockets": [s for s in CANONICAL_SOCKET_NAMES if s not in sockets_found],
            "bone_hierarchy": bone_hierarchy,
        },
        "art_compliance": {
            "has_forbidden_primitives": len(forbidden_hits) > 0,
            "forbidden_primitive_names": forbidden_hits,
        },
        "animations": anim_report,
        "qa_verdict": {
            "ready_for_normalization": len(blocking_errors) == 0,
            "ready_for_godot": ready_for_godot,
            "blocking_errors": blocking_errors,
            "warnings": warnings,
        },
    }


def parse_cli_args(argv: List[str]) -> argparse.Namespace:
    if "--" in argv:
        user_args = argv[argv.index("--") + 1 :]
    else:
        user_args = argv[1:]

    parser = argparse.ArgumentParser(description="Inspect 3D character & motion state in Blender 5.3.")
    parser.add_argument("input_pos", nargs="?", help="Input 3D asset (.glb, .gltf, .fbx, .vrm)")
    parser.add_argument("--input", dest="input_opt", help="Input 3D asset path")
    parser.add_argument("--out", required=True, help="Output JSON report path")
    parser.add_argument(
        "--fail-on-blocking",
        action="store_true",
        help="Exit with code 2 if blocking art/geometry errors are detected.",
    )
    args = parser.parse_args(user_args)
    args.input_path = args.input_opt or args.input_pos
    if not args.input_path:
        parser.error("Input asset path is required (positional or --input).")
    return args


def main() -> int:
    args = parse_cli_args(sys.argv)
    in_path = Path(args.input_path).resolve()
    out_path = Path(args.out).resolve()

    report = inspect_scene(in_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    print(
        f"[INSPECT] {in_path.name} -> verts={report['geometry']['vertex_count']} "
        f"tris={report['geometry']['triangle_count']} height={report['metrics']['height_m']}m "
        f"ground_y={report['metrics']['ground_offset_y_m']}m facing={report['orientation']['facing_label']} "
        f"5fingers={report['skeleton']['five_finger_check']['has_5_fingers_both']} "
        f"clips={report['animations']['clip_count']}"
    )
    if args.fail_on_blocking and report["qa_verdict"]["blocking_errors"]:
        for err in report["qa_verdict"]["blocking_errors"]:
            print(f"[BLOCKING] {err}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
