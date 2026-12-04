"""Blender 5.3 headless character normalizer & PC-native glTF 2.0 (.glb) exporter.

Normalizes external .glb / .fbx / .vrm characters (and optional Mixamo clips) to:
- Canonical height (default 1.75m), feet grounded at Y=0 (glTF Y-up), facing +Z
- Applied scale & rotation (zero negative scales, preserved action root translations)
- Godot 4.7 SkeletonProfileHumanoid canonical bone names (Mixamo / VRoid / standard)
- <= 4 normalized bone weights per vertex (zero unweighted vertices on skinned meshes)
- 7 canonical sockets: Hand_R_Weapon, Hand_L_Weapon, Back_Weapon, Foot_R_VFX, Foot_L_VFX, Chest_VFX, Head_Top
- PC-native glTF 2.0 (.glb) + manifest.json (status = AWAITING_ART_AUDIT)
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import bmesh
import bpy
from bpy_extras import anim_utils
from mathutils import Matrix, Vector

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from blender_inspect_character import (  # noqa: E402
    clear_scene,
    collect_helper_objects,
    estimate_forward_blender,
    import_asset,
    inspect_scene,
    iter_action_fcurves,
)
from humanoid_mapping import (  # noqa: E402
    CANONICAL_SOCKET_NAMES,
    CANONICAL_SOCKETS,
    analyze_five_fingers,
    detect_forbidden_primitive_name,
    resolve_canonical_bone_name,
)


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def check_art_constitution() -> None:
    hits: List[str] = []
    for kind, coll in (
        ("object", bpy.data.objects),
        ("mesh", bpy.data.meshes),
        ("material", bpy.data.materials),
        ("image", bpy.data.images),
    ):
        for item in coll:
            tok = detect_forbidden_primitive_name(item.name)
            if tok is not None:
                hits.append(f"{kind}:{item.name}({tok})")
    if hits:
        raise RuntimeError(
            "REJECTED by Art Auditor Constitution (forbidden primitive/2D face names): " + ", ".join(hits)
        )


def ensure_objects_visible_and_linked() -> None:
    scene_coll = bpy.context.scene.collection
    all_scene_objs = set(bpy.context.scene.objects)
    for ob in list(bpy.data.objects):
        if ob not in all_scene_objs:
            scene_coll.objects.link(ob)
        ob.hide_set(False)
        ob.hide_viewport = False
        ob.hide_render = False


def compute_world_mesh_bounds(mesh_objs: List[bpy.types.Object]) -> Tuple[Vector, Vector]:
    bpy.context.view_layer.update()
    depsgraph = bpy.context.evaluated_depsgraph_get()
    min_v = Vector((float("inf"), float("inf"), float("inf")))
    max_v = Vector((float("-inf"), float("-inf"), float("-inf")))
    found = False
    for ob in mesh_objs:
        eval_ob = ob.evaluated_get(depsgraph)
        me = eval_ob.to_mesh()
        try:
            mw = eval_ob.matrix_world
            for v in me.vertices:
                wp = mw @ v.co
                min_v.x = min(min_v.x, wp.x)
                min_v.y = min(min_v.y, wp.y)
                min_v.z = min(min_v.z, wp.z)
                max_v.x = max(max_v.x, wp.x)
                max_v.y = max(max_v.y, wp.y)
                max_v.z = max(max_v.z, wp.z)
                found = True
        finally:
            eval_ob.to_mesh_clear()
    if not found:
        return Vector((0.0, 0.0, 0.0)), Vector((0.0, 0.0, 0.0))
    return min_v, max_v


def apply_object_transforms(objs: List[bpy.types.Object]) -> None:
    if bpy.context.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    for ob in objs:
        neg_det = ob.matrix_world.determinant() < 0.0
        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob
        with bpy.context.temp_override(
            object=ob,
            active_object=ob,
            selected_objects=[ob],
            selected_editable_objects=[ob],
        ):
            res = bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
            if "FINISHED" not in res:
                raise RuntimeError(f"transform_apply failed on {ob.name}: {res}")
        if neg_det and ob.type == "MESH":
            bm = bmesh.new()
            bm.from_mesh(ob.data)
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
            bm.to_mesh(ob.data)
            bm.free()
            ob.data.update()


def scale_action_bone_locations(scale_factor: float) -> None:
    if abs(scale_factor - 1.0) < 1e-6:
        return
    for act in bpy.data.actions:
        for fc in iter_action_fcurves(act):
            if fc.data_path.endswith(".location") and "pose.bones[" in fc.data_path:
                for kp in fc.keyframe_points:
                    kp.co.y *= scale_factor
                    kp.handle_left.y *= scale_factor
                    kp.handle_right.y *= scale_factor
                fc.update()


def build_bone_rename_plan(arm_obj: bpy.types.Object) -> Dict[str, str]:
    """Build collision-free source_bone -> SkeletonProfileHumanoid rename map."""
    bones = list(arm_obj.data.bones)
    # Prioritize deform bones and shallower hierarchy depth first
    def bone_priority(b: bpy.types.Bone) -> Tuple[int, int]:
        depth = 0
        cur = b.parent
        while cur is not None:
            depth += 1
            cur = cur.parent
        return (0 if b.use_deform else 1, depth)

    claimed_targets: set[str] = set()
    plan: Dict[str, str] = {}
    for b in sorted(bones, key=bone_priority):
        canon = resolve_canonical_bone_name(b.name)
        if canon and canon not in claimed_targets:
            claimed_targets.add(canon)
            if b.name != canon:
                plan[b.name] = canon
    return plan


def rename_bones_and_tracks(
    arm_obj: bpy.types.Object,
    mesh_objs: List[bpy.types.Object],
    rename_plan: Dict[str, str],
) -> None:
    if not rename_plan:
        return
    if bpy.context.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")

    target_set = set(rename_plan.values())
    # Move any unmapped bone currently occupying a target canonical name out of the way
    for b in list(arm_obj.data.bones):
        if b.name in target_set and b.name not in rename_plan:
            # Check whether this bone was already mapped to itself
            self_canon = resolve_canonical_bone_name(b.name)
            if self_canon != b.name:
                old_collide = b.name
                safe_aux = f"{old_collide}_aux"
                b.name = safe_aux
                for mob in mesh_objs:
                    vg = mob.vertex_groups.get(old_collide)
                    if vg is not None and vg.name == old_collide:
                        vg.name = safe_aux

    # Pass 1: temporary names to prevent A<->B swap collisions
    tmp_map: Dict[str, str] = {}
    for idx, (old_name, new_name) in enumerate(rename_plan.items()):
        tmp_name = f"__TMP_HUM_{idx}_{new_name}"
        tmp_map[tmp_name] = new_name
        if old_name in arm_obj.data.bones:
            arm_obj.data.bones[old_name].name = tmp_name
        for mob in mesh_objs:
            vg = mob.vertex_groups.get(old_name)
            if vg is not None:
                vg.name = tmp_name
        old_token_dq = f'pose.bones["{old_name}"]'
        old_token_sq = f"pose.bones['{old_name}']"
        tmp_token = f'pose.bones["{tmp_name}"]'
        for act in bpy.data.actions:
            for fc in iter_action_fcurves(act):
                if old_token_dq in fc.data_path:
                    fc.data_path = fc.data_path.replace(old_token_dq, tmp_token)
                elif old_token_sq in fc.data_path:
                    fc.data_path = fc.data_path.replace(old_token_sq, tmp_token)

    # Pass 2: finalize canonical names
    for tmp_name, new_name in tmp_map.items():
        if tmp_name in arm_obj.data.bones:
            arm_obj.data.bones[tmp_name].name = new_name
        for mob in mesh_objs:
            vg = mob.vertex_groups.get(tmp_name)
            if vg is not None:
                vg.name = new_name
        tmp_token = f'pose.bones["{tmp_name}"]'
        new_token = f'pose.bones["{new_name}"]'
        for act in bpy.data.actions:
            for fc in iter_action_fcurves(act):
                if tmp_token in fc.data_path:
                    fc.data_path = fc.data_path.replace(tmp_token, new_token)


def enforce_four_bone_weights(arm_obj: bpy.types.Object, mesh_objs: List[bpy.types.Object]) -> int:
    """Cap vertex influences at <= 4, prune < 0.001, normalize to 1.0, and bind unweighted vertices."""
    deform_bones = [b for b in arm_obj.data.bones if b.use_deform and b.name not in CANONICAL_SOCKET_NAMES]
    if not deform_bones:
        deform_bones = [b for b in arm_obj.data.bones if b.name not in CANONICAL_SOCKET_NAMES]
    if not deform_bones:
        return 0

    bone_centers: Dict[str, Vector] = {
        b.name: (arm_obj.matrix_world @ ((b.head_local + b.tail_local) * 0.5)) for b in deform_bones
    }
    fallback_bone_name = "Hips" if "Hips" in bone_centers else deform_bones[0].name

    global_max_inf = 0
    for mob in mesh_objs:
        has_arm_mod = any(m.type == "ARMATURE" and m.object == arm_obj for m in mob.modifiers)
        if not has_arm_mod and len(mob.vertex_groups) == 0:
            continue

        # Ensure fallback group exists if needed
        if mob.vertex_groups.get(fallback_bone_name) is None:
            mob.vertex_groups.new(name=fallback_bone_name)

        vg_by_idx = {vg.index: vg for vg in mob.vertex_groups}
        deform_vg_indices = {
            vg.index for vg in mob.vertex_groups if vg.name in bone_centers
        }
        mw = mob.matrix_world
        me = mob.data

        for v in me.vertices:
            raw_pairs = [
                (g.group, float(g.weight))
                for g in v.groups
                if g.group in deform_vg_indices and g.weight >= 0.001
            ]
            raw_pairs.sort(key=lambda item: item[1], reverse=True)
            kept = raw_pairs[:4]

            if not kept:
                # Assign nearest deform bone so skinned mesh has 0 unweighted vertices
                vw = mw @ v.co
                nearest_bname = min(bone_centers.keys(), key=lambda bn: (bone_centers[bn] - vw).length_squared)
                vg = mob.vertex_groups.get(nearest_bname) or mob.vertex_groups.new(name=nearest_bname)
                vg_by_idx[vg.index] = vg
                deform_vg_indices.add(vg.index)
                kept = [(vg.index, 1.0)]

            total_w = sum(w for _, w in kept)
            norm_kept = [(g_idx, w / total_w) for g_idx, w in kept] if total_w > 1e-8 else [(kept[0][0], 1.0)]

            # Remove stale groups on this vertex
            existing_groups = [g.group for g in v.groups]
            kept_indices = {g_idx for g_idx, _ in norm_kept}
            for old_idx in existing_groups:
                if old_idx not in kept_indices and old_idx in vg_by_idx:
                    vg_by_idx[old_idx].remove([v.index])

            for g_idx, norm_w in norm_kept:
                vg_by_idx[g_idx].add([v.index], norm_w, "REPLACE")

            global_max_inf = max(global_max_inf, len(norm_kept))

        me.update()
    return global_max_inf


def ensure_canonical_sockets(arm_obj: bpy.types.Object, max_mesh_z: float) -> List[str]:
    """Create or update the 7 non-deforming canonical socket bones inside primary armature."""
    if bpy.context.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")

    # Remove any external Empty objects sharing socket names to avoid glTF node name suffix .001
    for ob in list(bpy.data.objects):
        if ob != arm_obj and ob.type == "EMPTY" and ob.name in CANONICAL_SOCKET_NAMES:
            bpy.data.objects.remove(ob, do_unlink=True)

    bpy.ops.object.select_all(action="DESELECT")
    arm_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj

    created: List[str] = []
    with bpy.context.temp_override(
        object=arm_obj,
        active_object=arm_obj,
        selected_objects=[arm_obj],
        selected_editable_objects=[arm_obj],
    ):
        bpy.ops.object.mode_set(mode="EDIT")
        try:
            ebones = arm_obj.data.edit_bones
            for sock_name, parent_candidates, bl_offset in CANONICAL_SOCKETS:
                parent_eb = None
                for cand in parent_candidates:
                    if cand in ebones:
                        parent_eb = ebones[cand]
                        break
                if parent_eb is None and "Hips" in ebones:
                    parent_eb = ebones["Hips"]
                if parent_eb is None and len(ebones) > 0:
                    parent_eb = ebones[0]

                sb = ebones.get(sock_name) or ebones.new(sock_name)
                sb.use_connect = False
                sb.use_deform = False
                sb.parent = parent_eb

                if parent_eb is not None:
                    if sock_name in ("Hand_R_Weapon", "Hand_L_Weapon"):
                        grip = parent_eb.head + (parent_eb.tail - parent_eb.head) * 0.55
                        sb.head = grip
                        sb.tail = grip + Vector((0.0, -0.08, 0.0))
                    elif sock_name in ("Foot_R_VFX", "Foot_L_VFX"):
                        sb.head = Vector((parent_eb.head.x, parent_eb.head.y, 0.0))
                        sb.tail = sb.head + Vector((0.0, -0.08, 0.0))
                    elif sock_name == "Head_Top":
                        top_z = max(max_mesh_z, parent_eb.tail.z)
                        sb.head = Vector((parent_eb.head.x, parent_eb.head.y, top_z))
                        sb.tail = sb.head + Vector((0.0, 0.0, 0.08))
                    else:
                        sb.head = parent_eb.head + Vector(bl_offset)
                        sb.tail = sb.head + Vector((0.0, -0.08, 0.0))
                else:
                    sb.head = Vector(bl_offset)
                    sb.tail = sb.head + Vector((0.0, -0.08, 0.0))

                sb.roll = 0.0
                created.append(sock_name)
        finally:
            bpy.ops.object.mode_set(mode="OBJECT")

    return created


def import_external_animation_clips(
    target_arm: bpy.types.Object,
    anims_dir: Path,
    target_height: float,
) -> List[str]:
    """Optional: import Mixamo/mocap .fbx/.glb clips from anims_dir, normalize bone names & root scale."""
    if not anims_dir.is_dir():
        return []
    clip_files = sorted(
        p for p in anims_dir.iterdir() if p.is_file() and p.suffix.lower() in (".fbx", ".glb", ".gltf")
    )
    imported_names: List[str] = []

    target_hips_z = (
        target_arm.data.bones["Hips"].head_local.z
        if "Hips" in target_arm.data.bones
        else target_height * 0.53
    )

    for clip_file in clip_files:
        before_objs = set(bpy.data.objects)
        before_acts = set(bpy.data.actions)
        import_asset(clip_file)
        bpy.context.view_layer.update()

        new_objs = [ob for ob in bpy.data.objects if ob not in before_objs]
        new_acts = [act for act in bpy.data.actions if act not in before_acts]
        temp_arms = [ob for ob in new_objs if ob.type == "ARMATURE"]

        clip_scale = 1.0
        temp_plan: Dict[str, str] = {}
        if temp_arms:
            t_arm = max(temp_arms, key=lambda a: len(a.data.bones))
            temp_plan = build_bone_rename_plan(t_arm)
            hips_src = next((k for k, v in temp_plan.items() if v == "Hips"), "Hips" if "Hips" in t_arm.data.bones else None)
            if hips_src and hips_src in t_arm.data.bones:
                src_hips_world_z = (t_arm.matrix_world @ t_arm.data.bones[hips_src].head_local).z
                if src_hips_world_z > 1e-3:
                    clip_scale = target_hips_z / src_hips_world_z

        clean_stem = re.sub(r"[^a-zA-Z0-9_]+", "_", clip_file.stem).strip("_").lower()
        for idx, act in enumerate(new_acts):
            act.name = clean_stem if idx == 0 else f"{clean_stem}_{idx}"
            for fc in iter_action_fcurves(act):
                for old_b, new_b in temp_plan.items():
                    old_dq = f'pose.bones["{old_b}"]'
                    old_sq = f"pose.bones['{old_b}']"
                    new_dq = f'pose.bones["{new_b}"]'
                    if old_dq in fc.data_path:
                        fc.data_path = fc.data_path.replace(old_dq, new_dq)
                    elif old_sq in fc.data_path:
                        fc.data_path = fc.data_path.replace(old_sq, new_dq)
                if fc.data_path.endswith(".location") and "pose.bones[" in fc.data_path and abs(clip_scale - 1.0) > 1e-5:
                    for kp in fc.keyframe_points:
                        kp.co.y *= clip_scale
                        kp.handle_left.y *= clip_scale
                        kp.handle_right.y *= clip_scale
                    fc.update()
            act.use_fake_user = True
            imported_names.append(act.name)

        for ob in new_objs:
            bpy.data.objects.remove(ob, do_unlink=True)
        strip_importer_helpers()

    return imported_names


def push_actions_to_nla(arm_obj: bpy.types.Object) -> List[Dict[str, object]]:
    """Register all actions on NLA tracks so Blender's glTF 2.0 exporter exports every clip cleanly."""
    actions = [act for act in bpy.data.actions if len(iter_action_fcurves(act)) > 0]
    if not actions:
        return []

    arm_obj.animation_data_create()
    # Clear existing NLA tracks to avoid duplicates
    for tr in list(arm_obj.animation_data.nla_tracks):
        arm_obj.animation_data.nla_tracks.remove(tr)

    scene = bpy.context.scene
    fps = float(scene.render.fps) / max(float(scene.render.fps_base), 1e-6)
    exported_clips: List[Dict[str, object]] = []

    for act in actions:
        slot = anim_utils.action_get_first_suitable_slot(act, "OBJECT")
        track = arm_obj.animation_data.nla_tracks.new()
        track.name = act.name
        start_frame = max(1, int(round(act.frame_range[0])))
        strip = track.strips.new(act.name, start_frame, act)
        strip.name = act.name
        if slot is not None and hasattr(strip, "action_slot"):
            strip.action_slot = slot
        track.mute = False

        span = max(0.0, float(act.frame_range[1] - act.frame_range[0]))
        exported_clips.append(
            {
                "name": act.name,
                "frame_range": [float(act.frame_range[0]), float(act.frame_range[1])],
                "duration_sec": round(span / max(fps, 1.0), 4),
            }
        )

    arm_obj.animation_data.action = None
    return exported_clips


def strip_importer_helpers() -> None:
    """Remove glTF importer bone-shape helper objects (Icosphere / glTF_not_exported) before normalization."""
    helpers = collect_helper_objects()
    for ob in bpy.data.objects:
        if ob.type == "ARMATURE" and ob.pose is not None:
            for pb in ob.pose.bones:
                if pb.custom_shape is not None:
                    pb.custom_shape = None
    helper_meshes = {ob.data for ob in helpers if ob.type == "MESH" and ob.data is not None}
    for ob in list(helpers):
        bpy.data.objects.remove(ob, do_unlink=True)
    for me in list(helper_meshes):
        if me.users == 0:
            bpy.data.meshes.remove(me)
    for coll in list(bpy.data.collections):
        if coll.name == "glTF_not_exported":
            bpy.data.collections.remove(coll)


def normalize_character(
    input_path: Path,
    out_glb_path: Path,
    out_manifest_path: Optional[Path],
    roster_id: str,
    target_height: float = 1.75,
    pack_anims_dir: Optional[Path] = None,
    animation_only: bool = False,
) -> Dict[str, object]:
    clear_scene()
    import_asset(input_path)
    strip_importer_helpers()
    ensure_objects_visible_and_linked()
    bpy.context.view_layer.update()

    check_art_constitution()

    # Remove cameras and lights imported from raw FBX/GLB
    for ob in list(bpy.data.objects):
        if ob.type in ("CAMERA", "LIGHT"):
            bpy.data.objects.remove(ob, do_unlink=True)

    armatures = [ob for ob in bpy.data.objects if ob.type == "ARMATURE"]
    mesh_objs = [ob for ob in bpy.data.objects if ob.type == "MESH"]

    if not armatures:
        # Create minimal single-root armature if static mesh was supplied
        arm_data = bpy.data.armatures.new("Armature")
        primary_arm = bpy.data.objects.new("Armature", arm_data)
        bpy.context.scene.collection.objects.link(primary_arm)
        bpy.context.view_layer.objects.active = primary_arm
        with bpy.context.temp_override(
            object=primary_arm,
            active_object=primary_arm,
            selected_objects=[primary_arm],
            selected_editable_objects=[primary_arm],
        ):
            bpy.ops.object.mode_set(mode="EDIT")
            hb = arm_data.edit_bones.new("Hips")
            hb.head = Vector((0.0, 0.0, 0.9))
            hb.tail = Vector((0.0, 0.0, 1.1))
            bpy.ops.object.mode_set(mode="OBJECT")
        armatures = [primary_arm]
    else:
        primary_arm = max(armatures, key=lambda a: len(a.data.bones))

    primary_arm.name = "GeneralSkeleton"
    primary_arm.data.pose_position = "REST"
    bpy.context.view_layer.update()

    # Unparent primary_arm & mesh_objs into world space while keeping world transforms
    for ob in [primary_arm] + mesh_objs:
        mw = ob.matrix_world.copy()
        ob.parent = None
        ob.matrix_parent_inverse.identity()
        ob.matrix_world = mw

    # Remove wrapper Empty objects
    for ob in list(bpy.data.objects):
        if ob.type == "EMPTY":
            bpy.data.objects.remove(ob, do_unlink=True)

    bpy.context.view_layer.update()

    # Build bone rename plan early so we can detect forward axis accurately
    rename_plan = build_bone_rename_plan(primary_arm)
    bone_map_rev: Dict[str, str] = {}
    for b in primary_arm.data.bones:
        canon = rename_plan.get(b.name) or resolve_canonical_bone_name(b.name)
        if canon and canon not in bone_map_rev:
            bone_map_rev[canon] = b.name

    # Step 1: Rotate around world Z so character faces Blender -Y (== glTF +Z)
    fwd_bl = estimate_forward_blender(primary_arm, bone_map_rev)
    cur_angle = math.atan2(fwd_bl.y, fwd_bl.x)
    target_angle = -math.pi * 0.5  # (0, -1) in Blender XY
    delta_yaw = target_angle - cur_angle
    while delta_yaw > math.pi:
        delta_yaw -= 2.0 * math.pi
    while delta_yaw < -math.pi:
        delta_yaw += 2.0 * math.pi

    if abs(delta_yaw) > 1e-4:
        rot_z = Matrix.Rotation(delta_yaw, 4, "Z")
        for ob in [primary_arm] + mesh_objs:
            ob.matrix_world = rot_z @ ob.matrix_world
        bpy.context.view_layer.update()

    # Step 2: Uniform scale to target_height & ground feet at Z=0 (== glTF Y=0)
    if mesh_objs:
        min_v, max_v = compute_world_mesh_bounds(mesh_objs)
        cur_height = max_v.z - min_v.z
    else:
        bone_zs = [(primary_arm.matrix_world @ b.head_local).z for b in primary_arm.data.bones] + [
            (primary_arm.matrix_world @ b.tail_local).z for b in primary_arm.data.bones
        ]
        min_v = Vector((0.0, 0.0, min(bone_zs) if bone_zs else 0.0))
        max_v = Vector((0.0, 0.0, max(bone_zs) if bone_zs else target_height))
        cur_height = max_v.z - min_v.z

    scale_factor = (target_height / cur_height) if cur_height > 1e-4 else 1.0
    if abs(scale_factor - 1.0) > 1e-5:
        s_mat = Matrix.Scale(scale_factor, 4)
        for ob in [primary_arm] + mesh_objs:
            ob.matrix_world = s_mat @ ob.matrix_world
        bpy.context.view_layer.update()

    if mesh_objs:
        min_v, max_v = compute_world_mesh_bounds(mesh_objs)
    else:
        bone_zs = [(primary_arm.matrix_world @ b.head_local).z for b in primary_arm.data.bones]
        min_v = Vector((0.0, 0.0, min(bone_zs) if bone_zs else 0.0))
        max_v = Vector((0.0, 0.0, max(bone_zs) if bone_zs else target_height))

    hips_src_name = bone_map_rev.get("Hips")
    if hips_src_name and hips_src_name in primary_arm.data.bones:
        hips_w = primary_arm.matrix_world @ primary_arm.data.bones[hips_src_name].head_local
        center_x, center_y = hips_w.x, hips_w.y
    else:
        center_x = (min_v.x + max_v.x) * 0.5
        center_y = (min_v.y + max_v.y) * 0.5

    shift = Vector((-center_x, -center_y, -min_v.z))
    if shift.length > 1e-6:
        t_mat = Matrix.Translation(shift)
        for ob in [primary_arm] + mesh_objs:
            ob.matrix_world = t_mat @ ob.matrix_world
        bpy.context.view_layer.update()

    # Step 3: Apply location, rotation, and scale cleanly + scale bone location keyframes
    apply_object_transforms([primary_arm] + mesh_objs)
    scale_action_bone_locations(scale_factor)

    # Re-parent meshes to primary_arm with identity inverse and ensure Armature modifier
    for mob in mesh_objs:
        mob.parent = primary_arm
        mob.matrix_parent_inverse.identity()
        arm_mods = [m for m in mob.modifiers if m.type == "ARMATURE"]
        if arm_mods:
            arm_mods[0].object = primary_arm
        elif len(mob.vertex_groups) > 0:
            mod = mob.modifiers.new(name="Armature", type="ARMATURE")
            mod.object = primary_arm

    # Step 4: Rename bones, vertex groups, and action fcurves to Godot SkeletonProfileHumanoid
    rename_bones_and_tracks(primary_arm, mesh_objs, rename_plan)

    # Step 5: Enforce <= 4 bone weights per vertex and normalize
    max_inf_after = enforce_four_bone_weights(primary_arm, mesh_objs)

    # Step 6: Create the 7 canonical non-deforming socket bones
    _, post_max_v = compute_world_mesh_bounds(mesh_objs) if mesh_objs else (Vector(), Vector((0, 0, target_height)))
    sockets_created = ensure_canonical_sockets(primary_arm, post_max_v.z)

    # Step 7: Optional external Mixamo animation library packing
    if pack_anims_dir is not None:
        import_external_animation_clips(primary_arm, pack_anims_dir, target_height)

    if animation_only:
        for mob in list(mesh_objs):
            bpy.data.objects.remove(mob, do_unlink=True)
        mesh_objs = []

    primary_arm.data.pose_position = "POSE"
    exported_clips = push_actions_to_nla(primary_arm)
    bpy.context.view_layer.update()

    # Step 8: Export PC-native glTF 2.0 (.glb)
    out_glb_path.parent.mkdir(parents=True, exist_ok=True)
    export_res = bpy.ops.export_scene.gltf(
        filepath=str(out_glb_path),
        check_existing=False,
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_texcoords=True,
        export_normals=True,
        export_tangents=True,
        export_materials="NONE" if animation_only else "EXPORT",
        export_skins=not animation_only,
        export_all_influences=False,
        export_influence_nb=4,
        export_def_bones=False,
        export_animations=True,
        export_animation_mode="NLA_TRACKS" if exported_clips else "ACTIONS",
        export_reset_pose_bones=True,
    )
    if "FINISHED" not in export_res or not out_glb_path.is_file():
        raise RuntimeError(f"glTF 2.0 export failed for {out_glb_path}: {export_res}")

    # Verify normalized output directly via inspect_scene for truthful manifest metrics
    post_report = inspect_scene(out_glb_path)
    present_humanoid = sorted(set(post_report["skeleton"]["mapped_humanoid_bones"].values()))
    five_fingers = analyze_five_fingers(present_humanoid)

    manifest = {
        "schema_version": "1.0",
        "roster_id": roster_id,
        "asset_role": "shared_animation_library" if animation_only else "character",
        "source": {
            "input_filename": input_path.name,
            "input_sha256": sha256_file(input_path),
            "scale_factor_applied": round(scale_factor, 6),
            "yaw_deg_applied": round(math.degrees(delta_yaw), 3),
        },
        "runtime_glb": {
            "filename": out_glb_path.name,
            "file_size_bytes": out_glb_path.stat().st_size,
            "file_size_mb": round(out_glb_path.stat().st_size / (1024.0 * 1024.0), 4),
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
            "max_influences_per_vertex": max(
                max_inf_after, post_report["geometry"]["max_influences_per_vertex"]
            ),
            "has_negative_scale": post_report["orientation"]["has_negative_scale"],
        },
        "skeleton": {
            "profile": "SkeletonProfileHumanoid",
            "armature_name": post_report["skeleton"]["primary_armature"],
            "total_bones": post_report["skeleton"]["total_bones"],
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

    if out_manifest_path is not None:
        out_manifest_path.parent.mkdir(parents=True, exist_ok=True)
        out_manifest_path.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    print(
        f"[NORMALIZE] {out_glb_path.name} -> height={manifest['metrics']['height_m']}m "
        f"ground_y={manifest['metrics']['ground_offset_y_m']}m facing={manifest['metrics']['facing']} "
        f"max_inf={manifest['metrics']['max_influences_per_vertex']} "
        f"sockets={len(sockets_created)} clips={len(exported_clips)} status=AWAITING_ART_AUDIT"
    )
    return manifest


def parse_cli_args(argv: List[str]) -> argparse.Namespace:
    user_args = argv[argv.index("--") + 1 :] if "--" in argv else argv[1:]
    parser = argparse.ArgumentParser(description="Normalize 3D character asset for Godot 4.7 PC Native.")
    parser.add_argument("input_pos", nargs="?", help="Input 3D asset (.glb, .gltf, .fbx, .vrm)")
    parser.add_argument("--input", dest="input_opt", help="Input 3D asset path")
    parser.add_argument("--out", "--out-glb", dest="out_glb", required=True, help="Output .glb path")
    parser.add_argument("--manifest", "--out-manifest", dest="out_manifest", help="Output manifest.json path")
    parser.add_argument("--roster", "--roster-id", dest="roster_id", default="character", help="Roster ID")
    parser.add_argument("--target-height", type=float, default=1.75, help="Target character height in meters")
    parser.add_argument("--pack-anims-dir", help="Optional directory of Mixamo .fbx/.glb clips to bundle")
    parser.add_argument(
        "--animation-only",
        action="store_true",
        help="Strip meshes and export skeleton + normalized animation library only.",
    )
    args = parser.parse_args(user_args)
    args.input_path = args.input_opt or args.input_pos
    if not args.input_path:
        parser.error("Input asset path is required (positional or --input).")
    return args


def main() -> int:
    args = parse_cli_args(sys.argv)
    in_path = Path(args.input_path).resolve()
    out_glb = Path(args.out_glb).resolve()
    out_manifest = Path(args.out_manifest).resolve() if args.out_manifest else out_glb.with_name("manifest.json")
    anims_dir = Path(args.pack_anims_dir).resolve() if args.pack_anims_dir else None

    normalize_character(
        input_path=in_path,
        out_glb_path=out_glb,
        out_manifest_path=out_manifest,
        roster_id=args.roster_id,
        target_height=args.target_height,
        pack_anims_dir=anims_dir,
        animation_only=args.animation_only,
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
