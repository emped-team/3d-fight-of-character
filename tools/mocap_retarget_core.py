"""Core world-space quaternion delta retargeter & anatomy solver for VRoid 53-bone rig.

Targets Godot 4.7 SkeletonProfileHumanoid (53 canonical body + 5-finger bones) on
VRoid_V110_Male_v1.1.3.vrm (rotated Z 180 deg + Apply Rotation -> Blender -Y / glTF +Z).
"""

from __future__ import annotations

import math
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

import addon_utils
import bmesh
import bpy
from bpy_extras import anim_utils
from mathutils import Euler, Matrix, Quaternion, Vector

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from humanoid_mapping import (  # noqa: E402
    CANONICAL_SOCKETS,
    FINGER_FAMILIES,
    GODOT_HUMANOID_BONES,
    resolve_canonical_bone_name,
)

# Alias matching P2-A2 / P2-B2 contract
map_bone_name = resolve_canonical_bone_name

GODOT_HUMANOID_53: Tuple[str, ...] = tuple(
    b for b in GODOT_HUMANOID_BONES if b not in ("LeftEye", "RightEye", "Jaw")
)
HUMANOID_53_SET = frozenset(GODOT_HUMANOID_53)

# Hierarchy-ordered list so parents are always solved before children
TOP_DOWN_BONES: Tuple[str, ...] = GODOT_HUMANOID_53

# Pure BVH joint world-space T-pose bases (C0, C1, C2 columns) for Bandai Namco BVH
def _m3(c0: Tuple[float, float, float], c1: Tuple[float, float, float], c2: Tuple[float, float, float]) -> Matrix:
    v0 = Vector(c0).normalized()
    v2 = Vector(c2).normalized()
    v1 = v2.cross(v0).normalized()
    v2 = v0.cross(v1).normalized()
    m = Matrix((v0, v1, v2)).transposed()
    return m


BANDAI_TPOSE_RW: Dict[str, Matrix] = {
    "Hips": _m3((0.0, 0.0, 1.0), (0.0, 1.0, 0.0), (-1.0, 0.0, 0.0)),
    "Spine": _m3((0.0, 0.0, 1.0), (-1.0, 0.0, 0.0), (0.0, -1.0, 0.0)),
    "Chest": _m3((0.0, 0.0, 1.0), (-1.0, 0.0, 0.0), (0.0, -1.0, 0.0)),
    "Neck": _m3((0.0, 0.0, 1.0), (-1.0, 0.0, 0.0), (0.0, -1.0, 0.0)),
    "Head": _m3((0.0, 0.0, 1.0), (-1.0, 0.0, 0.0), (0.0, -1.0, 0.0)),
    "Shoulder_L": _m3((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
    "UpperArm_L": _m3((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
    "LowerArm_L": _m3((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
    "Hand_L": _m3((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
    "Shoulder_R": _m3((1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0)),
    "UpperArm_R": _m3((1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0)),
    "LowerArm_R": _m3((1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0)),
    "Hand_R": _m3((1.0, 0.0, 0.0), (0.0, -1.0, 0.0), (0.0, 0.0, -1.0)),
    "UpperLeg_L": _m3((0.0, 0.0, -1.0), (0.0, 1.0, 0.0), (1.0, 0.0, 0.0)),
    "LowerLeg_L": _m3((0.0, 0.0, -1.0), (0.0, 1.0, 0.0), (1.0, 0.0, 0.0)),
    "Foot_L": _m3((0.0, -0.77, -0.64), (0.0, 0.64, -0.77), (1.0, 0.0, 0.0)),
    "Toes_L": _m3((0.0, -0.92, -0.39), (0.0, 0.39, -0.92), (1.0, 0.0, 0.0)),
    "UpperLeg_R": _m3((0.0, 0.0, 1.0), (0.0, -1.0, 0.0), (1.0, 0.0, 0.0)),
    "LowerLeg_R": _m3((0.0, 0.0, 1.0), (0.0, -1.0, 0.0), (1.0, 0.0, 0.0)),
    "Foot_R": _m3((0.0, 0.77, 0.64), (0.0, -0.64, 0.77), (1.0, 0.0, 0.0)),
    "Toes_R": _m3((0.0, 0.92, 0.39), (0.0, -0.39, 0.92), (1.0, 0.0, 0.0)),
}

FINGER_GRIP_PRESETS: Dict[str, Tuple[float, float, float, float, float]] = {
    # (prox_deg, inter_deg, dist_deg, thumb_drop_deg, thumb_wrap_deg)
    "fist": (82.0, 92.0, 68.0, 32.0, 48.0),
    "sword": (72.0, 84.0, 62.0, 28.0, 42.0),
    "monk_open": (28.0, 38.0, 26.0, 16.0, 22.0),
    "relaxed": (16.0, 22.0, 16.0, 10.0, 14.0),
}


def clear_all_blender_data() -> None:
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for coll in (
        bpy.data.actions,
        bpy.data.meshes,
        bpy.data.armatures,
        bpy.data.materials,
        bpy.data.images,
        bpy.data.cameras,
        bpy.data.lights,
    ):
        for blk in list(coll):
            coll.remove(blk)


def import_vrm_or_gltf(filepath: Path) -> None:
    ext = filepath.suffix.lower()
    if ext == ".vrm":
        try:
            res = bpy.ops.import_scene.gltf(filepath=str(filepath))
            if "FINISHED" in res:
                return
        except Exception:
            pass
        with tempfile.TemporaryDirectory(prefix="vroid_vrm_") as tmpd:
            tmp_glb = Path(tmpd) / (filepath.stem + ".glb")
            shutil.copy2(filepath, tmp_glb)
            bpy.ops.import_scene.gltf(filepath=str(tmp_glb))
    else:
        bpy.ops.import_scene.gltf(filepath=str(filepath))


def load_vroid_target_rig(vrm_path: Path, keep_meshes: bool = False) -> Tuple[bpy.types.Object, Dict[str, float]]:
    """Import VRoid_V110_Male, rotate Z 180 deg + Apply Rotation, map 53 humanoid bones."""
    clear_all_blender_data()
    import_vrm_or_gltf(vrm_path)
    bpy.context.view_layer.update()

    # Strip glTF helper Icospheres before measuring bounds
    for ob in list(bpy.data.objects):
        if ob.type == "ARMATURE" and ob.pose:
            for pb in ob.pose.bones:
                pb.custom_shape = None
    for coll in list(bpy.data.collections):
        if coll.name == "glTF_not_exported":
            for ob in list(coll.objects):
                bpy.data.objects.remove(ob, do_unlink=True)
            bpy.data.collections.remove(coll)
    for ob in list(bpy.data.objects):
        if ob.type == "MESH" and ("icosphere" in ob.name.lower() or ob.name.startswith("glTF_not_exported")):
            bpy.data.objects.remove(ob, do_unlink=True)

    arm = max((o for o in bpy.data.objects if o.type == "ARMATURE"), key=lambda a: len(a.data.bones))
    meshes = [o for o in bpy.data.objects if o.type == "MESH"]

    for ob in [arm] + meshes:
        mw = ob.matrix_world.copy()
        ob.parent = None
        ob.matrix_parent_inverse.identity()
        ob.matrix_world = mw
    for ob in list(bpy.data.objects):
        if ob not in ([arm] + meshes):
            bpy.data.objects.remove(ob, do_unlink=True)

    rot_z180 = Matrix.Rotation(math.pi, 4, "Z")
    for ob in [arm] + meshes:
        ob.matrix_world = rot_z180 @ ob.matrix_world
    bpy.context.view_layer.update()

    for ob in [arm] + meshes:
        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob
        with bpy.context.temp_override(object=ob, active_object=ob, selected_objects=[ob], selected_editable_objects=[ob]):
            bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    arm.name = "GeneralSkeleton"
    arm.data.name = "GeneralSkeletonData"

    # Measure exact mesh floor Z before stripping meshes
    deps = bpy.context.evaluated_depsgraph_get()
    min_mesh_z, max_mesh_z = 0.0, 1.78
    verts_z: List[float] = []
    for mob in meshes:
        ev = mob.evaluated_get(deps)
        me = ev.to_mesh()
        verts_z.extend((ev.matrix_world @ v.co).z for v in me.vertices)
        ev.to_mesh_clear()
    if verts_z:
        min_mesh_z, max_mesh_z = min(verts_z), max(verts_z)

    # Rename 53 humanoid bones cleanly (preserving original VRoid rest axes & rolls)
    rename_map: Dict[str, str] = {}
    claimed: set[str] = set()
    for b in arm.data.bones:
        canon = map_bone_name(b.name)
        if canon in HUMANOID_53_SET and canon not in claimed:
            claimed.add(canon)
            rename_map[b.name] = canon

    for idx, (old_n, new_n) in enumerate(rename_map.items()):
        tmp_n = f"__VR53_{idx}"
        arm.data.bones[old_n].name = tmp_n
        for mob in meshes:
            vg = mob.vertex_groups.get(old_n)
            if vg:
                vg.name = tmp_n
    for idx, (_, new_n) in enumerate(rename_map.items()):
        tmp_n = f"__VR53_{idx}"
        arm.data.bones[tmp_n].name = new_n
        for mob in meshes:
            vg = mob.vertex_groups.get(tmp_n)
            if vg:
                vg.name = new_n

    rig_metrics = {
        "hips_rest_z": float(arm.data.bones["Hips"].head_local.z),
        "foot_sole_z": float(arm.data.bones["LeftFoot"].head_local.z - min_mesh_z),
        "toe_sole_z": float(arm.data.bones["LeftToes"].head_local.z - min_mesh_z),
        "height_m": float(max_mesh_z - min_mesh_z),
    }

    if not keep_meshes:
        for mob in meshes:
            me_data = mob.data
            bpy.data.objects.remove(mob, do_unlink=True)
            if me_data and me_data.users == 0:
                bpy.data.meshes.remove(me_data)
        # Remove non-53 hair/bust/eye bones while keeping 53 humanoid rest matrices untouched
        bpy.ops.object.select_all(action="DESELECT")
        arm.select_set(True)
        bpy.context.view_layer.objects.active = arm
        with bpy.context.temp_override(object=arm, active_object=arm, selected_objects=[arm], selected_editable_objects=[arm]):
            bpy.ops.object.mode_set(mode="EDIT")
            ebones = arm.data.edit_bones
            for eb in list(ebones):
                if eb.name not in HUMANOID_53_SET:
                    ebones.remove(eb)
            for sock_name, parent_cands, bl_off in CANONICAL_SOCKETS:
                peb = next((ebones[c] for c in parent_cands if c in ebones), ebones["Hips"])
                sb = ebones.new(sock_name)
                sb.use_connect = False
                sb.use_deform = False
                sb.parent = peb
                sb.head = peb.head + Vector(bl_off)
                sb.tail = sb.head + Vector((0.0, -0.06, 0.0))
                sb.roll = 0.0
            bpy.ops.object.mode_set(mode="OBJECT")

        # Tiny 1-tri carrier mesh so glTF 2.0 writes skins[0] -> Godot imports Skeleton3D:BoneName tracks
        carrier_me = bpy.data.meshes.new("AnimRigCarrierData")
        bm = bmesh.new()
        v0 = bm.verts.new((0.0, 0.0, 0.0))
        v1 = bm.verts.new((0.0001, 0.0, 0.0))
        v2 = bm.verts.new((0.0, 0.0001, 0.0))
        bm.faces.new((v0, v1, v2))
        bm.to_mesh(carrier_me)
        bm.free()
        carrier_ob = bpy.data.objects.new("AnimRigCarrier", carrier_me)
        bpy.context.scene.collection.objects.link(carrier_ob)
        carrier_ob.parent = arm
        mod = carrier_ob.modifiers.new(name="Armature", type="ARMATURE")
        mod.object = arm
        vg = carrier_ob.vertex_groups.new(name="Root")
        vg.add([0, 1, 2], 1.0, "REPLACE")
    else:
        for mob in meshes:
            mob.parent = arm
            mob.matrix_parent_inverse.identity()
            for m in mob.modifiers:
                if m.type == "ARMATURE":
                    m.object = arm

    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
    bpy.context.view_layer.update()
    return arm, rig_metrics


def import_bvh_armature(bvh_path: Path, scale: float) -> bpy.types.Object:
    addon_utils.enable("io_anim_bvh")
    before = set(bpy.data.objects)
    bpy.ops.import_anim.bvh(filepath=str(bvh_path), global_scale=scale, use_fps_scale=False, update_scene_fps=False)
    new_arms = [o for o in bpy.data.objects if o not in before and o.type == "ARMATURE"]
    return new_arms[0]


def compute_source_rest_world(src_arm: bpy.types.Object, source_kind: str) -> Tuple[Dict[str, Matrix], Dict[str, str], float, float]:
    """Return (canon -> src_rest_w_3x3, canon -> raw_bone_name, src_hips_z, src_floor_z)."""
    canon_to_raw: Dict[str, str] = {}
    for b in src_arm.data.bones:
        c = map_bone_name(b.name)
        if c in HUMANOID_53_SET and c not in canon_to_raw:
            canon_to_raw[c] = b.name

    src_rest_w: Dict[str, Matrix] = {}
    mw3 = src_arm.matrix_world.to_3x3()

    if source_kind == "ual1":
        src_arm.data.pose_position = "REST"
        bpy.context.view_layer.update()
        for c, raw in canon_to_raw.items():
            src_rest_w[c] = (mw3 @ src_arm.data.bones[raw].matrix_local.to_3x3()).normalized()
        src_arm.data.pose_position = "POSE"
        hips_z = float((src_arm.matrix_world @ src_arm.data.bones[canon_to_raw["Hips"]].head_local).z)
        floor_z = float((src_arm.matrix_world @ src_arm.data.bones[canon_to_raw["LeftFoot"]].head_local).z)
        return src_rest_w, canon_to_raw, hips_z, floor_z

    if source_kind == "bandai":
        bpy.context.scene.frame_set(1)
        bpy.context.view_layer.update()
        for c, raw in canon_to_raw.items():
            rb = (mw3 @ src_arm.data.bones[raw].matrix_local.to_3x3()).normalized()
            src_rest_w[c] = (BANDAI_TPOSE_RW[raw] @ rb).normalized()
        hips_z = float((src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["Hips"]].head).z)
        lf_z = float((src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["LeftFoot"]].head).z)
        rf_z = float((src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["RightFoot"]].head).z)
        return src_rest_w, canon_to_raw, max(hips_z, 0.85), min(lf_z, rf_z)

    # source_kind == "cmu": Frame 1 is explicit actor T-pose calibration
    bpy.context.scene.frame_set(1)
    bpy.context.view_layer.update()
    tpose_dir_fix = {
        "LeftUpperArm": Vector((1.0, 0.0, 0.0)),
        "LeftLowerArm": Vector((1.0, 0.0, 0.0)),
        "LeftHand": Vector((0.0, 0.0, 1.0)),  # zero-len bone PY in CMU_F1
        "RightUpperArm": Vector((-1.0, 0.0, 0.0)),
        "RightLowerArm": Vector((-1.0, 0.0, 0.0)),
        "RightHand": Vector((0.0, 0.0, 1.0)),
        "Head": Vector((0.0, 0.0, 1.0)),
    }
    for c, raw in canon_to_raw.items():
        pm = (mw3 @ src_arm.pose.bones[raw].matrix.to_3x3()).normalized()
        if c in tpose_dir_fix:
            cur_y = pm.col[1].normalized()
            tgt_y = tpose_dir_fix[c]
            swing = cur_y.rotation_difference(tgt_y).to_matrix()
            pm = (swing @ pm).normalized()
        src_rest_w[c] = pm
    hips_z = float((src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["Hips"]].head).z)
    lf_z = float((src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["LeftFoot"]].head).z)
    rf_z = float((src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["RightFoot"]].head).z)
    return src_rest_w, canon_to_raw, max(hips_z, 0.90), min(lf_z, rf_z)


def clamp_swing_twist(
    parent_delta_w: Matrix,
    child_delta_w: Matrix,
    limb_axis_w: Vector,
    max_twist_deg: float,
    max_swing_deg: Optional[float] = None,
) -> Matrix:
    """Clamp relative twist (and optional swing) around limb_axis_w in world T-pose space."""
    rel_q = (parent_delta_w.inverted() @ child_delta_w).to_quaternion()
    if rel_q.w < 0.0:
        rel_q.negate()
    v = Vector((rel_q.x, rel_q.y, rel_q.z))
    proj = limb_axis_w * v.dot(limb_axis_w)
    tw_norm = math.hypot(rel_q.w, proj.length)
    if tw_norm > 1e-8:
        q_twist = Quaternion((rel_q.w / tw_norm, proj.x / tw_norm, proj.y / tw_norm, proj.z / tw_norm))
    else:
        q_twist = Quaternion((1.0, 0.0, 0.0, 0.0))
    q_swing = rel_q @ q_twist.inverted()
    if q_swing.w < 0.0:
        q_swing.negate()

    # Clamp twist
    sign = 1.0 if v.dot(limb_axis_w) >= 0.0 else -1.0
    tw_ang = 2.0 * math.atan2(proj.length * sign, max(rel_q.w, 1e-8))
    lim_tw = math.radians(max_twist_deg)
    tw_ang = max(-lim_tw, min(lim_tw, tw_ang))
    q_twist_c = Quaternion(limb_axis_w, tw_ang)

    # Optional swing clamp (e.g. wrist bend <= 48 deg)
    if max_swing_deg is not None:
        sw_axis, sw_ang = q_swing.to_axis_angle()
        lim_sw = math.radians(max_swing_deg)
        if sw_ang > lim_sw:
            q_swing = Quaternion(sw_axis, lim_sw)

    return parent_delta_w @ (q_swing @ q_twist_c).to_matrix()


def enforce_arm_anatomy_deltas(deltas: Dict[str, Matrix]) -> None:
    """Enforce game-dev-combat-animation limits: raise<=105, elbow 10..152, twist<=52, wrist<=45."""
    thorax_d = deltas.get("UpperChest", Matrix.Identity(3))
    thorax_down = thorax_d @ Vector((0.0, 0.0, -1.0))

    for side, sx in (("Left", 1.0), ("Right", -1.0)):
        rest_arm_dir = Vector((sx, 0.0, 0.0))
        sh_d = deltas.get(f"{side}Shoulder", thorax_d)
        ua_d = deltas.get(f"{side}UpperArm", sh_d)
        la_d = deltas.get(f"{side}LowerArm", ua_d)
        hd_d = deltas.get(f"{side}Hand", la_d)

        # 1) Shoulder raise <= 104 deg from thorax hanging down
        u_dir = (ua_d @ rest_arm_dir).normalized()
        raise_ang = u_dir.angle(thorax_down)
        max_raise = math.radians(104.0)
        if raise_ang > max_raise:
            pull_axis = u_dir.cross(thorax_down)
            if pull_axis.length > 1e-6:
                ua_d = Quaternion(pull_axis.normalized(), raise_ang - max_raise).to_matrix() @ ua_d
        ua_d = clamp_swing_twist(sh_d, ua_d, rest_arm_dir, max_twist_deg=50.0)
        u_dir = (ua_d @ rest_arm_dir).normalized()
        anterior_w = (ua_d @ Vector((0.0, -1.0, 0.0))).normalized()

        # 2) Prevent backward hyperextension & clamp elbow flexion to [11.5, 150.5] deg
        f_dir = (la_d @ rest_arm_dir).normalized()
        perp = f_dir - u_dir * u_dir.dot(f_dir)
        if perp.length > 1e-5 and perp.dot(anterior_w) < -0.08:
            # Flip reverse hyperextension onto anterior side
            f_fixed = (u_dir * u_dir.dot(f_dir) + anterior_w * abs(perp.dot(anterior_w)) * 0.5).normalized()
            la_d = f_dir.rotation_difference(f_fixed).to_matrix() @ la_d
            f_dir = (la_d @ rest_arm_dir).normalized()

        flex_ang = u_dir.angle(f_dir)
        min_flex, max_flex = math.radians(11.5), math.radians(150.5)
        if flex_ang < min_flex:
            bend_axis = u_dir.cross(anterior_w)
            if bend_axis.length < 1e-6:
                bend_axis = Vector((0.0, 0.0, sx))
            la_d = Quaternion(bend_axis.normalized(), min_flex - flex_ang).to_matrix() @ la_d
        elif flex_ang > max_flex:
            unbend_axis = f_dir.cross(u_dir)
            if unbend_axis.length > 1e-6:
                la_d = Quaternion(unbend_axis.normalized(), flex_ang - max_flex).to_matrix() @ la_d

        la_d = clamp_swing_twist(ua_d, la_d, rest_arm_dir, max_twist_deg=50.0)
        hd_d = clamp_swing_twist(la_d, hd_d, rest_arm_dir, max_twist_deg=41.0, max_swing_deg=38.0)

        deltas[f"{side}UpperArm"] = ua_d
        deltas[f"{side}LowerArm"] = la_d
        deltas[f"{side}Hand"] = hd_d


def build_finger_grip_local_quats(side: str, preset_name: str) -> Dict[str, Quaternion]:
    """Build anatomical VRoid finger local quaternions (+Z curls Left into palm, -Z curls Right)."""
    prox, inter, dist, th_drop, th_wrap = FINGER_GRIP_PRESETS.get(preset_name, FINGER_GRIP_PRESETS["relaxed"])
    sgn = 1.0 if side == "Left" else -1.0
    out: Dict[str, Quaternion] = {}
    for fi, fam in enumerate(("Index", "Middle", "Ring", "Little")):
        cascade = fi * 2.5
        out[f"{side}{fam}Proximal"] = Euler((0.0, 0.0, math.radians((prox + cascade) * sgn)), "XYZ").to_quaternion()
        out[f"{side}{fam}Intermediate"] = Euler((0.0, 0.0, math.radians((inter + cascade) * sgn)), "XYZ").to_quaternion()
        out[f"{side}{fam}Distal"] = Euler((0.0, 0.0, math.radians((dist + cascade * 0.5) * sgn)), "XYZ").to_quaternion()

    # Exact world T-pose swing chain for thumb opposition (zero thumbs-up / splay)
    r_vroid = _m3((-1.0, 0.0, 0.0), (0.0, 0.0, 1.0), (0.0, 1.0, 0.0))
    r_inv = r_vroid.inverted()
    k = min(1.0, th_wrap / 48.0)
    v0 = Vector((0.707 * sgn, -0.707, -0.05)).normalized()
    v1 = v0.lerp(Vector((0.84 * sgn, -0.42, -0.34)).normalized(), k).normalized()
    v2 = v0.lerp(Vector((0.45 * sgn, 0.82, -0.35)).normalized(), k).normalized()
    v3 = v0.lerp(Vector((-0.35 * sgn, 0.91, -0.20)).normalized(), k).normalized()
    m1 = v0.rotation_difference(v1).to_matrix()
    m2 = v1.rotation_difference(v2).to_matrix() @ m1
    m3 = v2.rotation_difference(v3).to_matrix() @ m2
    out[f"{side}ThumbMetacarpal"] = (r_inv @ m1 @ r_vroid).to_quaternion()
    out[f"{side}ThumbProximal"] = (r_inv @ m1.inverted() @ m2 @ r_vroid).to_quaternion()
    out[f"{side}ThumbDistal"] = (r_inv @ m2.inverted() @ m3 @ r_vroid).to_quaternion()
    return out


def solve_local_quats_from_world_deltas(
    dst_rest_w: Dict[str, Matrix],
    parent_of: Dict[str, Optional[str]],
    deltas: Dict[str, Matrix],
    grip_left: Optional[str],
    grip_right: Optional[str],
) -> Dict[str, Quaternion]:
    """Convert world-space rotation deltas into VRoid bone-local quaternions top-down."""
    pose_w: Dict[str, Matrix] = {}
    local_q: Dict[str, Quaternion] = {}
    for bname in TOP_DOWN_BONES:
        r_rest = dst_rest_w[bname]
        d_mat = deltas.get(bname)
        p_name = parent_of[bname]
        p_pose = pose_w[p_name] if p_name else Matrix.Identity(3)
        p_rest = dst_rest_w[p_name] if p_name else Matrix.Identity(3)
        if d_mat is None:
            # Inherit parent's delta if unmapped (e.g. fingers before grip override)
            p_delta = (p_pose @ p_rest.inverted()) if p_name else Matrix.Identity(3)
            r_pose = p_delta @ r_rest
        else:
            r_pose = d_mat @ r_rest
        pose_w[bname] = r_pose
        q_loc = (r_rest.inverted() @ p_rest @ p_pose.inverted() @ r_pose).to_quaternion().normalized()
        local_q[bname] = q_loc

    if grip_left:
        local_q.update(build_finger_grip_local_quats("Left", grip_left))
    if grip_right:
        local_q.update(build_finger_grip_local_quats("Right", grip_right))
    return local_q


def retarget_source_slice_to_action(
    dst_arm: bpy.types.Object,
    rig_metrics: Dict[str, float],
    src_arm: bpy.types.Object,
    source_kind: str,
    clip_name: str,
    src_frames: Sequence[float],
    grip_left: Optional[str] = "fist",
    grip_right: Optional[str] = "fist",
    loop_blend_frames: int = 0,
    yaw_offset_deg: float = 0.0,
) -> bpy.types.Action:
    """Retarget sampled source frames onto VRoid 53-bone rig with In-Place & Z>=-0.02m stabilization."""
    src_rest_w, canon_to_raw, src_hips_ref_z, src_floor_z = compute_source_rest_world(src_arm, source_kind)
    dst_rest_w = {b: dst_arm.data.bones[b].matrix_local.to_3x3().normalized() for b in TOP_DOWN_BONES}
    parent_of = {
        b: (dst_arm.data.bones[b].parent.name if dst_arm.data.bones[b].parent and dst_arm.data.bones[b].parent.name in HUMANOID_53_SET else None)
        for b in TOP_DOWN_BONES
    }
    hips_rest_mat4 = dst_arm.data.bones["Hips"].matrix_local.copy()
    hips_rest_head = hips_rest_mat4.to_translation()
    scale_z = rig_metrics["hips_rest_z"] / max(src_hips_ref_z, 0.5)
    yaw_rot = Matrix.Rotation(math.radians(yaw_offset_deg), 3, "Z") if abs(yaw_offset_deg) > 1e-4 else Matrix.Identity(3)
    mw3 = src_arm.matrix_world.to_3x3()

    frame_quats: List[Dict[str, Quaternion]] = []
    raw_hips_z: List[float] = []
    planted_flags: List[bool] = []

    for sf in src_frames:
        bpy.context.scene.frame_set(int(sf), subframe=float(sf) - int(sf))
        bpy.context.view_layer.update()

        deltas: Dict[str, Matrix] = {"Root": Matrix.Identity(3)}
        for canon, raw in canon_to_raw.items():
            if canon == "Root":
                continue
            sp_w = (mw3 @ src_arm.pose.bones[raw].matrix.to_3x3()).normalized()
            deltas[canon] = yaw_rot @ (sp_w @ src_rest_w[canon].inverted()) @ yaw_rot.inverted()

        # Smoothly split Chest twist across Chest & UpperChest when BVH lacks UpperChest
        if "UpperChest" not in deltas and "Chest" in deltas:
            sp_d = deltas.get("Spine", deltas["Hips"])
            ch_d = deltas["Chest"]
            q_sp = sp_d.to_quaternion()
            q_ch = ch_d.to_quaternion()
            if q_sp.dot(q_ch) < 0.0:
                q_ch.negate()
            deltas["Chest"] = q_sp.slerp(q_ch, 0.5).to_matrix()
            deltas["UpperChest"] = ch_d

        enforce_arm_anatomy_deltas(deltas)
        lq = solve_local_quats_from_world_deltas(dst_rest_w, parent_of, deltas, grip_left, grip_right)
        frame_quats.append(lq)

        sh_w = src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["Hips"]].head
        lf_w = (src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["LeftFoot"]].head).z
        rf_w = (src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["RightFoot"]].head).z
        raw_hips_z.append(float(sh_w.z) * scale_z)
        planted_flags.append(min(lf_w, rf_w) <= src_floor_z + 0.045)

    # Optional seamless loop cross-fade on last K frames
    n_f = len(frame_quats)
    if loop_blend_frames > 0 and n_f > loop_blend_frames * 2:
        k = loop_blend_frames
        for i in range(k):
            alpha = float(i + 1) / float(k)
            idx = n_f - k + i
            raw_hips_z[idx] = raw_hips_z[idx] * (1.0 - alpha) + raw_hips_z[0] * alpha
            for bname in TOP_DOWN_BONES:
                qa = frame_quats[idx][bname]
                qb = frame_quats[0][bname].copy()
                if qa.dot(qb) < 0.0:
                    qb.negate()
                frame_quats[idx][bname] = qa.slerp(qb, alpha).normalized()

    return finalize_and_write_action(
        dst_arm, rig_metrics, clip_name, frame_quats, raw_hips_z, planted_flags, hips_rest_mat4, hips_rest_head
    )


def finalize_and_write_action(
    dst_arm: bpy.types.Object,
    rig_metrics: Dict[str, float],
    clip_name: str,
    frame_quats: List[Dict[str, Quaternion]],
    raw_hips_z: List[float],
    planted_flags: List[bool],
    hips_rest_mat4: Matrix,
    hips_rest_head: Vector,
) -> bpy.types.Action:
    """Evaluate exact foot/body ground clearance on VRoid, enforce make_compatible, write FCurves."""
    hips_inv = hips_rest_mat4.inverted()
    foot_sole = rig_metrics["foot_sole_z"]
    toe_sole = rig_metrics["toe_sole_z"]
    n_f = len(frame_quats)
    dz_corr = [0.0] * n_f

    # Pass 1: measure ground clearance at each frame
    for idx in range(n_f):
        for bname, q in frame_quats[idx].items():
            dst_arm.pose.bones[bname].rotation_quaternion = q
        r_hips_pose = (hips_rest_mat4.to_3x3() @ frame_quats[idx]["Hips"].to_matrix()).normalized()
        m_hips_w = Matrix.Translation(Vector((hips_rest_head.x, hips_rest_head.y, raw_hips_z[idx]))) @ r_hips_pose.to_4x4()
        dst_arm.pose.bones["Hips"].location = (hips_inv @ m_hips_w).to_translation()
        bpy.context.view_layer.update()

        lf_z = dst_arm.pose.bones["LeftFoot"].head.z - foot_sole * 0.72
        lt_z = dst_arm.pose.bones["LeftToes"].head.z - toe_sole
        rf_z = dst_arm.pose.bones["RightFoot"].head.z - foot_sole * 0.72
        rt_z = dst_arm.pose.bones["RightToes"].head.z - toe_sole
        knees_z = min(dst_arm.pose.bones["LeftLowerLeg"].head.z, dst_arm.pose.bones["RightLowerLeg"].head.z) - 0.045
        min_sole = min(lf_z, lt_z, rf_z, rt_z, knees_z)

        if min_sole < 0.0:
            dz_corr[idx] = -min_sole
        elif planted_flags[idx] and 0.0 < min_sole < 0.14:
            dz_corr[idx] = -min_sole

    # Smooth dz_corr while strictly preserving hard floor Z >= 0.0
    smoothed_z: List[float] = []
    for idx in range(n_f):
        c_prev = dz_corr[max(0, idx - 1)]
        c_cur = dz_corr[idx]
        c_next = dz_corr[min(n_f - 1, idx + 1)]
        dz = 0.25 * c_prev + 0.50 * c_cur + 0.25 * c_next
        if dz_corr[idx] > 0.0:
            dz = max(dz, dz_corr[idx])
        smoothed_z.append(raw_hips_z[idx] + dz)

    # Enforce make_compatible across consecutive frames + compute exact Hips local translation
    hips_locs: List[Vector] = []
    for idx in range(n_f):
        if idx > 0:
            for bname in TOP_DOWN_BONES:
                q_cur = frame_quats[idx][bname].copy()
                q_cur.make_compatible(frame_quats[idx - 1][bname])
                frame_quats[idx][bname] = q_cur
        r_hips_pose = (hips_rest_mat4.to_3x3() @ frame_quats[idx]["Hips"].to_matrix()).normalized()
        m_hips_w = Matrix.Translation(Vector((hips_rest_head.x, hips_rest_head.y, smoothed_z[idx]))) @ r_hips_pose.to_4x4()
        hips_locs.append((hips_inv @ m_hips_w).to_translation())

    # Reset live pose bones
    for pb in dst_arm.pose.bones:
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)

    # Write Blender 5.3 slotted Action Channelbag FCurves via fast foreach_set
    act = bpy.data.actions.new(name=clip_name)
    act.use_fake_user = True
    slot = act.slots.new(id_type="OBJECT", name=dst_arm.name)
    cb = anim_utils.action_ensure_channelbag_for_slot(act, slot)
    frames_f = [float(i) for i in range(n_f)]

    for ch_i in range(3):
        fc = cb.fcurves.new('pose.bones["Hips"].location', index=ch_i)
        fc.keyframe_points.add(n_f)
        flat = [val for i in range(n_f) for val in (frames_f[i], float(hips_locs[i][ch_i]))]
        fc.keyframe_points.foreach_set("co", flat)
        fc.update()

    for bname in TOP_DOWN_BONES:
        dpath = f'pose.bones["{bname}"].rotation_quaternion'
        for ch_i in range(4):
            fc = cb.fcurves.new(dpath, index=ch_i)
            fc.keyframe_points.add(n_f)
            flat = [val for i in range(n_f) for val in (frames_f[i], float(frame_quats[i][bname][ch_i]))]
            fc.keyframe_points.foreach_set("co", flat)
            fc.update()

    return act
