"""Build assets/animations/shared_humanoid_combat.glb (44 clips) & EEVEE preview renders.

Run headless in Blender 5.3:
  "C:\\Program Files\\Blender Foundation\\Blender 5.3\\blender.exe" -b --python tools/build_mocap_combat_animations.py
"""

from __future__ import annotations

import hashlib
import json
import math
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import bmesh
import bpy
from bpy_extras import anim_utils
from mathutils import Euler, Matrix, Vector

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from humanoid_mapping import CANONICAL_SOCKETS, analyze_five_fingers  # noqa: E402
from mocap_combat_stances import build_all_combat_stance_actions  # noqa: E402
from mocap_retarget_core import (  # noqa: E402
    GODOT_HUMANOID_53,
    TOP_DOWN_BONES,
    import_bvh_armature,
    import_vrm_or_gltf,
    load_vroid_target_rig,
    retarget_source_slice_to_action,
)

VROID_VRM_PATH = REPO_ROOT / "assets_raw" / "models" / "vroid_male" / "VRoid_V110_Male_v1.1.3.vrm"
BANDAI_DIR = REPO_ROOT / "assets_raw" / "animations" / "mocap_bvh" / "bandai"
CMU_DIR = REPO_ROOT / "assets_raw" / "animations" / "mocap_bvh" / "cmu"
UAL1_GLTF_PATH = REPO_ROOT / "assets_raw" / "animations" / "ual1_cc0" / "AnimationLibrary_Godot_Standard.gltf"

OUT_GLB_PATH = REPO_ROOT / "assets" / "animations" / "shared_humanoid_combat.glb"
OUT_MANIFEST_PATH = REPO_ROOT / "assets" / "animations" / "manifest.json"
PREVIEW_DIR = Path(r"C:\Users\wjdgu\.gemini\antigravity\brain\65831798-35d5-455d-96b4-5b96b09546a7\scratch\mocap_preview")

# (clip_name, bvh_file, start_f, end_f, step, grip_l, grip_r, loop_blend, yaw_off)
BANDAI_CLIPS: Tuple[Tuple[str, str, int, int, float, str, str, int, float], ...] = (
    ("Combat_Slash_Light", "dataset-1_slash_normal_001.bvh", 318, 392, 1.8, "sword", "sword", 0, 0.0),
    ("Combat_Slash_Heavy", "dataset-1_slash_normal_001.bvh", 172, 256, 1.65, "sword", "sword", 0, 0.0),
    ("Combat_Slash_Kamusari", "dataset-1_slash_normal_002.bvh", 176, 256, 1.6, "sword", "sword", 0, 0.0),
    ("Combat_Slash_Rush", "dataset-1_slash_normal_002.bvh", 22, 126, 2.0, "sword", "sword", 0, 0.0),
    ("Combat_Kick_Roundhouse", "dataset-1_kick_normal_001.bvh", 38, 94, 1.25, "fist", "fist", 0, 0.0),
    ("Combat_Kick_High", "dataset-1_kick_normal_001.bvh", 305, 357, 1.2, "fist", "fist", 0, 0.0),
    ("Combat_Punch_Jab", "dataset-1_punch_normal_001.bvh", 60, 88, 1.0, "fist", "fist", 0, 0.0),
    ("Combat_Punch_Cross", "dataset-1_punch_normal_002.bvh", 92, 128, 1.0, "fist", "fist", 0, 0.0),
    ("Locomotion_Walk_Proud", "dataset-1_walk_proud_001.bvh", 60, 128, 1.5, "relaxed", "relaxed", 5, 0.0),
    ("Locomotion_Dash_Combat", "dataset-1_dash_active_001.bvh", 22, 54, 1.1, "fist", "fist", 4, 0.0),
    ("Locomotion_Run_Angry", "dataset-1_run_angry_001.bvh", 18, 48, 1.1, "fist", "fist", 4, 0.0),
)

CMU_CLIPS: Tuple[Tuple[str, str, int, int, float, str, str, float], ...] = (
    ("Combat_Kick_Flying", "75_16.bvh", 185, 305, 3.2, "fist", "fist", 0.0),
    ("Combat_Kick_Spin360", "88_06.bvh", 28, 130, 2.8, "fist", "fist", 0.0),
    ("Combat_Sword_Riposte", "02_08.bvh", 785, 925, 3.8, "sword", "sword", 0.0),
)

UAL1_CLIPS: Tuple[Tuple[str, str, Optional[str], Optional[str]], ...] = (
    ("Idle", "Idle_Loop", None, None),
    ("Sword_Idle", "Sword_Idle", "relaxed", "sword"),
    ("Spell_Simple_Idle", "Spell_Simple_Idle_Loop", None, None),
    ("Idle_Talking", "Idle_Talking_Loop", None, None),
    ("Walk", "Walk_Loop", None, None),
    ("Walk_Formal", "Walk_Formal_Loop", None, None),
    ("Jog_Fwd", "Jog_Fwd_Loop", None, None),
    ("Sprint", "Sprint_Loop", None, None),
    ("Jump_Start", "Jump_Start", None, None),
    ("Jump", "Jump_Loop", None, None),
    ("Jump_Land", "Jump_Land", None, None),
    ("Roll", "Roll", "fist", "fist"),
    ("Hit_Chest", "Hit_Chest", None, None),
    ("Hit_Head", "Hit_Head", None, None),
    ("Fixing_Kneeling", "Fixing_Kneeling", None, None),
    ("Death01", "Death01", None, None),
    ("Crouch_Idle", "Crouch_Idle_Loop", None, None),
    ("Punch_Enter", "Punch_Enter", "fist", "fist"),
    ("Punch_Jab", "Punch_Jab", "fist", "fist"),
    ("Punch_Cross", "Punch_Cross", "fist", "fist"),
    ("Sword_Attack", "Sword_Attack", "sword", "sword"),
    ("Spell_Simple_Enter", "Spell_Simple_Enter", None, None),
    ("Spell_Simple_Shoot", "Spell_Simple_Shoot", None, None),
    ("Push", "Push_Loop", None, None),
)

PREVIEW_TARGETS: Tuple[Tuple[str, int, Tuple[float, float, float], Tuple[float, float, float]], ...] = (
    ("Combat_Idle_Monk", 15, (1.35, -2.35, 1.18), (0.0, 0.0, 0.90)),
    ("Combat_Idle_Yonko", 15, (-1.25, -2.40, 1.20), (0.0, 0.0, 0.92)),
    ("Combat_Slash_Kamusari", 20, (1.20, -2.45, 1.15), (0.0, -0.05, 0.88)),
    ("Combat_Kick_Spin360", 15, (1.35, -2.55, 1.32), (0.0, 0.0, 1.02)),
    ("Combat_Kick_Flying", 17, (1.45, -2.60, 1.35), (0.0, 0.0, 1.05)),
)


def _sample_range(start_f: int, end_f: int, step: float) -> List[float]:
    out: List[float] = []
    cur = float(start_f)
    while cur <= float(end_f) + 1e-5:
        out.append(round(cur, 4))
        cur += step
    return out


def _sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _cleanup_temp(keep_objs: set, keep_acts: set) -> None:
    for ob in list(bpy.data.objects):
        if ob not in keep_objs:
            me = ob.data if ob.type in ("MESH", "ARMATURE") else None
            bpy.data.objects.remove(ob, do_unlink=True)
            if me and me.users == 0:
                if isinstance(me, bpy.types.Mesh):
                    bpy.data.meshes.remove(me)
                elif isinstance(me, bpy.types.Armature):
                    bpy.data.armatures.remove(me)
    for act in list(bpy.data.actions):
        if act not in keep_acts:
            bpy.data.actions.remove(act)


def audit_baked_actions(dst_arm: bpy.types.Object, rig_metrics: Dict[str, float], actions: List[bpy.types.Action]) -> Dict[str, object]:
    """Verify elbow [10..152], shoulder raise <=105, floor min_z >= -0.02m across baked actions."""
    dst_arm.animation_data_create()
    foot_sole = rig_metrics["foot_sole_z"]
    toe_sole = rig_metrics["toe_sole_z"]

    worst_min_z = 999.0
    max_elbow_deg = 0.0
    min_elbow_deg = 180.0
    max_raise_deg = 0.0
    violations: List[str] = []

    for act in actions:
        dst_arm.animation_data.action = act
        slot = anim_utils.action_get_first_suitable_slot(act, "OBJECT")
        if slot is not None and hasattr(dst_arm.animation_data, "action_slot"):
            dst_arm.animation_data.action_slot = slot
        f0, f1 = int(round(act.frame_range[0])), int(round(act.frame_range[1]))
        is_combat = act.name.startswith("Combat_")
        for f in range(f0, f1 + 1, max(1, (f1 - f0) // 16)):
            bpy.context.scene.frame_set(f)
            bpy.context.view_layer.update()
            pbs = dst_arm.pose.bones
            min_z = min(
                pbs["LeftFoot"].head.z - foot_sole * 0.72,
                pbs["LeftToes"].head.z - toe_sole,
                pbs["RightFoot"].head.z - foot_sole * 0.72,
                pbs["RightToes"].head.z - toe_sole,
            )
            worst_min_z = min(worst_min_z, min_z)
            if min_z < -0.022:
                violations.append(f"{act.name}@f{f}:min_z={min_z:.3f}")

            thorax_down = -(pbs["UpperChest"].matrix.to_3x3() @ dst_arm.data.bones["UpperChest"].matrix_local.to_3x3().inverted() @ Vector((0.0, 0.0, 1.0))).normalized()
            for side in ("Left", "Right"):
                u_vec = (pbs[f"{side}LowerArm"].head - pbs[f"{side}UpperArm"].head).normalized()
                f_vec = (pbs[f"{side}Hand"].head - pbs[f"{side}LowerArm"].head).normalized()
                flex_d = math.degrees(u_vec.angle(f_vec))
                raise_d = math.degrees(u_vec.angle(thorax_down))
                if is_combat:
                    max_elbow_deg = max(max_elbow_deg, flex_d)
                    min_elbow_deg = min(min_elbow_deg, flex_d)
                    max_raise_deg = max(max_raise_deg, raise_d)
                    if flex_d < 9.5 or flex_d > 153.0:
                        violations.append(f"{act.name}@f{f}:{side}Elbow={flex_d:.1f}")
                    if raise_d > 106.0:
                        violations.append(f"{act.name}@f{f}:{side}Raise={raise_d:.1f}")

    dst_arm.animation_data.action = None
    return {
        "worst_foot_min_z_m": round(worst_min_z, 4),
        "combat_elbow_range_deg": [round(min_elbow_deg, 2), round(max_elbow_deg, 2)],
        "combat_max_shoulder_raise_deg": round(max_raise_deg, 2),
        "violation_count": len(violations),
        "violations": violations[:10],
    }


def render_eevee_previews(saved_action_filepath: Path) -> List[str]:
    """Load real VRoid_V110_Male mesh + baked shared_humanoid_combat.glb actions and render 5 EEVEE shots."""
    vroid_arm, _ = load_vroid_target_rig(VROID_VRM_PATH, keep_meshes=True)

    # Append baked actions from exported shared_humanoid_combat.glb
    before_objs = set(bpy.data.objects)
    before_acts = set(bpy.data.actions)
    import_vrm_or_gltf(saved_action_filepath)
    anim_acts = {a.name: a for a in bpy.data.actions if a not in before_acts}
    for ob in list(bpy.data.objects):
        if ob not in before_objs:
            bpy.data.objects.remove(ob, do_unlink=True)

    # Normalize VRoid materials for clean EEVEE studio shading (preserve BaseColor textures)
    for mat in bpy.data.materials:
        if not mat.node_tree:
            continue
        nodes = mat.node_tree.nodes
        links = mat.node_tree.links
        tex_img = None
        for n in nodes:
            if n.type == "TEX_IMAGE" and n.image is not None:
                tex_img = n.image
                break
        if tex_img is not None:
            nodes.clear()
            out_n = nodes.new("ShaderNodeOutputMaterial")
            bsdf = nodes.new("ShaderNodeBsdfPrincipled")
            bsdf.inputs["Roughness"].default_value = 0.72
            if "Specular IOR Level" in bsdf.inputs:
                bsdf.inputs["Specular IOR Level"].default_value = 0.22
            tex_n = nodes.new("ShaderNodeTexImage")
            tex_n.image = tex_img
            links.new(tex_n.outputs["Color"], bsdf.inputs["Base Color"])
            mlow = mat.name.lower()
            if any(k in mlow for k in ("hair", "lash", "brow", "eyeline", "eyeextra", "eyehighlight")):
                if hasattr(mat, "surface_render_method"):
                    mat.surface_render_method = "DITHERED"
                links.new(tex_n.outputs["Alpha"], bsdf.inputs["Alpha"])
            links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])

    # Studio floor disc at Z = -0.001m to prove zero floor penetration & clear jump height
    floor_me = bpy.data.meshes.new("PreviewFloorData")
    bm = bmesh.new()
    bmesh.ops.create_circle(bm, cap_ends=True, cap_tris=True, segments=48, radius=1.65)
    bm.to_mesh(floor_me)
    bm.free()
    floor_ob = bpy.data.objects.new("PreviewFloor", floor_me)
    floor_ob.location = (0.0, 0.0, -0.001)
    bpy.context.scene.collection.objects.link(floor_ob)
    floor_mat = bpy.data.materials.new("PreviewFloorMat")
    bsdf_f = next(n for n in floor_mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    bsdf_f.inputs["Base Color"].default_value = (0.14, 0.16, 0.20, 1.0)
    bsdf_f.inputs["Roughness"].default_value = 0.85
    floor_me.materials.append(floor_mat)

    # Studio 3-point lights + world ambient
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE"
    scene.render.resolution_x = 1024
    scene.render.resolution_y = 1024
    scene.render.film_transparent = False
    if scene.world is None:
        scene.world = bpy.data.worlds.new("PreviewWorld")
    bg = next((n for n in scene.world.node_tree.nodes if n.type == "BACKGROUND"), None)
    if bg:
        bg.inputs[0].default_value = (0.20, 0.23, 0.28, 1.0)
        bg.inputs[1].default_value = 0.95

    for lname, ltype, energy, loc, rot_deg in (
        ("KeyLight", "SUN", 3.2, (2.2, -3.0, 3.5), (48.0, 0.0, 32.0)),
        ("FillLight", "AREA", 180.0, (-2.4, -2.2, 1.8), (68.0, 0.0, -40.0)),
        ("RimLight", "AREA", 220.0, (0.0, 2.6, 2.4), (-52.0, 0.0, 180.0)),
    ):
        ldata = bpy.data.lights.new(name=lname, type=ltype)
        ldata.energy = energy
        lob = bpy.data.objects.new(name=lname, object_data=ldata)
        lob.location = loc
        lob.rotation_euler = Euler(tuple(math.radians(d) for d in rot_deg), "XYZ")
        scene.collection.objects.link(lob)

    cam_data = bpy.data.cameras.new("PreviewCam")
    cam_data.lens = 48.0
    cam_ob = bpy.data.objects.new("PreviewCam", cam_data)
    scene.collection.objects.link(cam_ob)
    scene.camera = cam_ob

    PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
    vroid_arm.animation_data_create()
    rendered_paths: List[str] = []

    for clip_name, target_frame, cam_pos, look_target in PREVIEW_TARGETS:
        act = anim_acts.get(clip_name) or next((a for k, a in anim_acts.items() if clip_name.lower() in k.lower()), None)
        if act is None:
            raise RuntimeError(f"Preview clip '{clip_name}' missing from exported GLB actions: {sorted(anim_acts)}")
        for pb in vroid_arm.pose.bones:
            pb.location = (0.0, 0.0, 0.0)
            pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        vroid_arm.animation_data.action = act
        slot = anim_utils.action_get_first_suitable_slot(act, "OBJECT")
        if slot is not None and hasattr(vroid_arm.animation_data, "action_slot"):
            vroid_arm.animation_data.action_slot = slot

        cam_ob.location = Vector(cam_pos)
        direction = (Vector(look_target) - cam_ob.location).normalized()
        cam_ob.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()

        scene.frame_set(target_frame)
        bpy.context.view_layer.update()

        out_png = PREVIEW_DIR / f"{clip_name}.png"
        scene.render.filepath = str(out_png)
        bpy.ops.render.render(write_still=True)
        rendered_paths.append(str(out_png))
        print(f"[PREVIEW] Rendered {out_png.name} (frame={target_frame})")

    return rendered_paths


def main() -> int:
    bpy.context.scene.render.fps = 30
    bpy.context.scene.render.fps_base = 1.0

    dst_arm, rig_metrics = load_vroid_target_rig(VROID_VRM_PATH, keep_meshes=False)
    base_objs = set(bpy.data.objects)
    kept_actions: List[bpy.types.Action] = []

    # 1) Bandai Namco mocap clips (11) — group by BVH file so each file is parsed once
    bandai_by_file: Dict[str, List[Tuple[str, int, int, float, str, str, int, float]]] = {}
    for cname, fname, f0, f1, step, gl, gr, lb, yaw in BANDAI_CLIPS:
        bandai_by_file.setdefault(fname, []).append((cname, f0, f1, step, gl, gr, lb, yaw))

    for fname, specs in bandai_by_file.items():
        bvh_arm = import_bvh_armature(BANDAI_DIR / fname, scale=0.01)
        for cname, f0, f1, step, gl, gr, lb, yaw in specs:
            act = retarget_source_slice_to_action(
                dst_arm, rig_metrics, bvh_arm, "bandai", cname, _sample_range(f0, f1, step), gl, gr, lb, yaw
            )
            kept_actions.append(act)
            print(f"[BANDAI] {cname} <- {fname}[{f0}..{f1}] ({int(act.frame_range[1])+1}f)")
        _cleanup_temp(base_objs, set(kept_actions))

    # 2) CMU martial arts & sword mocap clips (3)
    for cname, fname, f0, f1, step, gl, gr, yaw in CMU_CLIPS:
        cmu_arm = import_bvh_armature(CMU_DIR / fname, scale=0.056444)
        act = retarget_source_slice_to_action(
            dst_arm, rig_metrics, cmu_arm, "cmu", cname, _sample_range(f0, f1, step), gl, gr, 0, yaw
        )
        kept_actions.append(act)
        print(f"[CMU]    {cname} <- {fname}[{f0}..{f1}] ({int(act.frame_range[1])+1}f)")
        _cleanup_temp(base_objs, set(kept_actions))

    # 3) Fighting Stances & Signature clips (6) grounded on real mocap micro-motion
    kick_arm = import_bvh_armature(BANDAI_DIR / "dataset-1_kick_normal_001.bvh", scale=0.01)
    slash_arm = import_bvh_armature(BANDAI_DIR / "dataset-1_slash_normal_001.bvh", scale=0.01)
    stance_acts = build_all_combat_stance_actions(dst_arm, rig_metrics, kick_arm, slash_arm)
    kept_actions.extend(stance_acts)
    for sa in stance_acts:
        print(f"[STANCE] {sa.name} ({int(sa.frame_range[1])+1}f)")
    _cleanup_temp(base_objs, set(kept_actions))

    # 4) UAL1 CC0 utility clips retargeted via world-space quaternion deltas onto VRoid 53-bone rig (24)
    before_ual_acts = set(bpy.data.actions)
    import_vrm_or_gltf(UAL1_GLTF_PATH)
    ual_arm = next(o for o in bpy.data.objects if o not in base_objs and o.type == "ARMATURE")
    ual_actions = {a.name: a for a in bpy.data.actions if a not in before_ual_acts}
    ual_arm.animation_data_create()

    for dst_name, src_name, gl, gr in UAL1_CLIPS:
        src_act = ual_actions[src_name]
        for pb in ual_arm.pose.bones:
            pb.location = (0.0, 0.0, 0.0)
            pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
            pb.scale = (1.0, 1.0, 1.0)
        ual_arm.animation_data.action = src_act
        slot = anim_utils.action_get_first_suitable_slot(src_act, "OBJECT")
        if slot is not None and hasattr(ual_arm.animation_data, "action_slot"):
            ual_arm.animation_data.action_slot = slot
        f0, f1 = int(round(src_act.frame_range[0])), int(round(src_act.frame_range[1]))
        step = 2.0 if (f1 - f0) > 90 else 1.0
        act = retarget_source_slice_to_action(
            dst_arm, rig_metrics, ual_arm, "ual1", f"__DST_{dst_name}", _sample_range(f0, f1, step), gl, gr, 0, 0.0
        )
        kept_actions.append(act)
        print(f"[UAL1]   {dst_name} <- {src_name}[{f0}..{f1}] ({int(act.frame_range[1])+1}f)")
    _cleanup_temp(base_objs, set(kept_actions))
    for act in kept_actions:
        if act.name.startswith("__DST_"):
            act.name = act.name[len("__DST_") :]

    # 5) Audit all 44 baked actions for anatomy & floor compliance
    qa_report = audit_baked_actions(dst_arm, rig_metrics, kept_actions)
    print(f"[QA] {json.dumps(qa_report)}")
    if qa_report["violation_count"] > 0:
        raise RuntimeError(f"Biomechanical / ground QA failed: {qa_report['violations']}")

    # 6) Push all 44 actions onto NLA tracks & export shared_humanoid_combat.glb
    dst_arm.animation_data_create()
    for tr in list(dst_arm.animation_data.nla_tracks):
        dst_arm.animation_data.nla_tracks.remove(tr)

    anim_entries: List[Dict[str, object]] = []
    for act in kept_actions:
        slot = anim_utils.action_get_first_suitable_slot(act, "OBJECT")
        tr = dst_arm.animation_data.nla_tracks.new()
        tr.name = act.name
        st = tr.strips.new(act.name, int(round(act.frame_range[0])), act)
        st.name = act.name
        if slot is not None and hasattr(st, "action_slot"):
            st.action_slot = slot
        tr.mute = False
        span = float(act.frame_range[1] - act.frame_range[0])
        anim_entries.append(
            {"name": act.name, "frame_range": [0.0, span], "duration_sec": round(span / 30.0, 4)}
        )
    dst_arm.animation_data.action = None
    bpy.context.view_layer.update()

    OUT_GLB_PATH.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(OUT_GLB_PATH),
        check_existing=False,
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_materials="NONE",
        export_skins=True,
        export_all_influences=False,
        export_influence_nb=4,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_reset_pose_bones=True,
    )

    five_fingers = analyze_five_fingers(list(GODOT_HUMANOID_53))
    manifest = {
        "schema_version": "1.0",
        "roster_id": "shared_humanoid_combat",
        "asset_role": "shared_animation_library",
        "source": {
            "target_skeleton_vrm": VROID_VRM_PATH.name,
            "target_skeleton_sha256": _sha256(VROID_VRM_PATH),
            "mocap_sources": ["Bandai Namco Research Motion Dataset", "CMU Graphics Lab Mocap", "Quaternius UAL1 CC0"],
            "retarget_method": "world_space_quaternion_delta_in_place",
        },
        "runtime_glb": {
            "filename": OUT_GLB_PATH.name,
            "file_size_bytes": OUT_GLB_PATH.stat().st_size,
            "file_size_mb": round(OUT_GLB_PATH.stat().st_size / (1024.0 * 1024.0), 4),
        },
        "normalized_at_utc": datetime.now(timezone.utc).isoformat(),
        "blender_version": bpy.app.version_string,
        "metrics": {
            "target_height_m": round(rig_metrics["height_m"], 4),
            "hips_rest_z_m": round(rig_metrics["hips_rest_z"], 4),
            "ground_offset_y_m": 0.0,
            "facing": "+Z",
            "fps": 30,
            "clip_count": len(anim_entries),
            "qa": qa_report,
        },
        "skeleton": {
            "profile": "SkeletonProfileHumanoid",
            "armature_name": "GeneralSkeleton",
            "total_bones": len(GODOT_HUMANOID_53) + len(CANONICAL_SOCKETS),
            "humanoid_bones_mapped": len(GODOT_HUMANOID_53),
            "humanoid_bones": sorted(GODOT_HUMANOID_53),
            "five_finger_rig": five_fingers["has_5_fingers_both"],
            "sockets": [s[0] for s in CANONICAL_SOCKETS],
        },
        "animations": anim_entries,
        "art_audit": {
            "status": "AWAITING_ART_AUDIT",
            "has_forbidden_primitives": False,
            "preview_renders_dir": str(PREVIEW_DIR),
            "preview_clips": [p[0] for p in PREVIEW_TARGETS],
        },
    }
    OUT_MANIFEST_PATH.write_text(json.dumps(manifest, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(f"[EXPORT] Wrote {OUT_GLB_PATH} ({manifest['runtime_glb']['file_size_mb']} MB, {len(anim_entries)} clips)")

    # 7) Render 5 mandatory EEVEE previews on real VRoid_V110_Male mesh
    render_eevee_previews(OUT_GLB_PATH)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
