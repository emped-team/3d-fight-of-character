"""Mocap-grounded fighting stances & signature combat actions for VRoid 53-bone rig.

Combines real mocap micro-motion (pelvis/spine breathing & strike dynamics) with
world-space anatomical limb aiming (upper-arm u, forearm f, thigh/shin vectors)
and 5-finger grips, strictly obeying game-dev-combat-animation & Art Auditor rules.
"""

from __future__ import annotations

import math
from typing import Dict, List, Optional, Tuple

import bpy
from mathutils import Euler, Matrix, Quaternion, Vector

from mocap_retarget_core import (
    HUMANOID_53_SET,
    TOP_DOWN_BONES,
    compute_source_rest_world,
    enforce_arm_anatomy_deltas,
    finalize_and_write_action,
    solve_local_quats_from_world_deltas,
)


def _aim_delta(rest_primary: Vector, rest_secondary: Vector, tgt_primary: Vector, tgt_secondary: Vector) -> Matrix:
    """World-space rotation matrix mapping (rest_primary, rest_secondary) -> (tgt_primary, tgt_secondary)."""
    r0 = rest_primary.normalized()
    r2 = r0.cross(rest_secondary).normalized()
    r1 = r2.cross(r0).normalized()
    m_rest = Matrix((r0, r1, r2)).transposed()

    t0 = tgt_primary.normalized()
    cross_t = t0.cross(tgt_secondary)
    if cross_t.length < 1e-6:
        fallback = Vector((0.0, 0.0, 1.0)) if abs(t0.z) < 0.9 else Vector((1.0, 0.0, 0.0))
        cross_t = t0.cross(fallback)
    t2 = cross_t.normalized()
    t1 = t2.cross(t0).normalized()
    m_tgt = Matrix((t0, t1, t2)).transposed()
    return (m_tgt @ m_rest.inverted()).normalized()


def _torso_delta(yaw_deg: float, pitch_fwd_deg: float, roll_deg: float = 0.0) -> Matrix:
    """Build world-space torso delta: yaw around +Z, pitch_fwd (>0 leans toward -Y), roll around -Y."""
    rz = Matrix.Rotation(math.radians(yaw_deg), 3, "Z")
    rx = Matrix.Rotation(math.radians(-pitch_fwd_deg), 3, "X")
    ry = Matrix.Rotation(math.radians(roll_deg), 3, "Y")
    return (rz @ rx @ ry).normalized()


def _extract_mocap_micro_motion(
    src_arm: bpy.types.Object,
    source_kind: str,
    start_f: int,
    count: int,
    gain: float = 0.45,
) -> List[Tuple[Quaternion, Quaternion, float]]:
    """Sample real mocap pelvis/chest micro-rotations & vertical bounce relative to start_f."""
    src_rest_w, canon_to_raw, _, _ = compute_source_rest_world(src_arm, source_kind)
    mw3 = src_arm.matrix_world.to_3x3()

    bpy.context.scene.frame_set(start_f)
    bpy.context.view_layer.update()
    h0_m = (mw3 @ src_arm.pose.bones[canon_to_raw["Hips"]].matrix.to_3x3()) @ src_rest_w["Hips"].inverted()
    c0_m = (mw3 @ src_arm.pose.bones[canon_to_raw["Chest"]].matrix.to_3x3()) @ src_rest_w["Chest"].inverted()
    z0 = float((src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["Hips"]].head).z)
    id_q = Quaternion((1.0, 0.0, 0.0, 0.0))

    samples: List[Tuple[Quaternion, Quaternion, float]] = []
    for i in range(count):
        # Ping-pong sample over real mocap idle window so loop endpoints match smoothly
        half = max(1, count // 2)
        t_off = i if i <= half else (count - i)
        bpy.context.scene.frame_set(start_f + min(t_off, 28))
        bpy.context.view_layer.update()

        hm = (mw3 @ src_arm.pose.bones[canon_to_raw["Hips"]].matrix.to_3x3()) @ src_rest_w["Hips"].inverted()
        cm = (mw3 @ src_arm.pose.bones[canon_to_raw["Chest"]].matrix.to_3x3()) @ src_rest_w["Chest"].inverted()
        hz = float((src_arm.matrix_world @ src_arm.pose.bones[canon_to_raw["Hips"]].head).z)

        qh = id_q.slerp((hm @ h0_m.inverted()).to_quaternion(), gain)
        qc = id_q.slerp((cm @ c0_m.inverted()).to_quaternion(), gain)
        samples.append((qh, qc, (hz - z0) * gain))
    return samples


def _lerp_vec(a: Tuple[float, float, float], b: Tuple[float, float, float], t: float) -> Vector:
    s = t * t * (3.0 - 2.0 * t)
    return Vector((a[0] + (b[0] - a[0]) * s, a[1] + (b[1] - a[1]) * s, a[2] + (b[2] - a[2]) * s))


def _eval_keyed_vec(keys: List[Tuple[float, Tuple[float, float, float]]], u: float) -> Vector:
    if u <= keys[0][0]:
        return Vector(keys[0][1])
    if u >= keys[-1][0]:
        return Vector(keys[-1][1])
    for i in range(len(keys) - 1):
        t0, v0 = keys[i]
        t1, v1 = keys[i + 1]
        if t0 <= u <= t1:
            return _lerp_vec(v0, v1, (u - t0) / max(t1 - t0, 1e-6))
    return Vector(keys[-1][1])


def _eval_keyed_float(keys: List[Tuple[float, float]], u: float) -> float:
    if u <= keys[0][0]:
        return keys[0][1]
    if u >= keys[-1][0]:
        return keys[-1][1]
    for i in range(len(keys) - 1):
        t0, v0 = keys[i]
        t1, v1 = keys[i + 1]
        if t0 <= u <= t1:
            t = (u - t0) / max(t1 - t0, 1e-6)
            s = t * t * (3.0 - 2.0 * t)
            return v0 + (v1 - v0) * s
    return keys[-1][1]


def _pose_deltas_from_spec(
    hips_yaw: float,
    spine_yaw: float,
    torso_lean_fwd: float,
    head_yaw: float,
    head_pitch_fwd: float,
    u_arm_l: Vector,
    f_arm_l: Vector,
    u_arm_r: Vector,
    f_arm_r: Vector,
    u_leg_l: Vector,
    l_leg_l: Vector,
    foot_fwd_l: Vector,
    u_leg_r: Vector,
    l_leg_r: Vector,
    foot_fwd_r: Vector,
    mocap_qh: Optional[Quaternion] = None,
    mocap_qc: Optional[Quaternion] = None,
) -> Dict[str, Matrix]:
    """Assemble full 53-bone world rotation delta dictionary from anatomical world vectors."""
    d_hips = _torso_delta(hips_yaw, torso_lean_fwd * 0.35)
    d_spine = _torso_delta((hips_yaw + spine_yaw) * 0.5, torso_lean_fwd * 0.65)
    d_chest = _torso_delta(spine_yaw, torso_lean_fwd * 0.88)
    d_uchest = _torso_delta(spine_yaw, torso_lean_fwd)
    if mocap_qh is not None:
        d_hips = (mocap_qh.to_matrix() @ d_hips).normalized()
    if mocap_qc is not None:
        d_chest = (mocap_qc.to_matrix() @ d_chest).normalized()
        d_uchest = (mocap_qc.to_matrix() @ d_uchest).normalized()

    d_neck = _torso_delta((spine_yaw + head_yaw) * 0.5, (torso_lean_fwd + head_pitch_fwd) * 0.5)
    d_head = _torso_delta(head_yaw, head_pitch_fwd)

    # Arms: rest primary=(+1,0,0) Left / (-1,0,0) Right, rest anterior=(0,-1,0)
    ant_l = Vector((-0.35, -0.90, 0.25)).normalized()
    ant_r = Vector((0.35, -0.90, 0.25)).normalized()
    d_ua_l = _aim_delta(Vector((1.0, 0.0, 0.0)), Vector((0.0, -1.0, 0.0)), u_arm_l, ant_l)
    d_la_l = _aim_delta(Vector((1.0, 0.0, 0.0)), Vector((0.0, -1.0, 0.0)), f_arm_l, Vector((-0.6, -0.6, -0.5)))
    d_ua_r = _aim_delta(Vector((-1.0, 0.0, 0.0)), Vector((0.0, -1.0, 0.0)), u_arm_r, ant_r)
    d_la_r = _aim_delta(Vector((-1.0, 0.0, 0.0)), Vector((0.0, -1.0, 0.0)), f_arm_r, Vector((0.6, -0.6, -0.5)))

    # Legs: rest primary=(0,0,-1), rest knee-forward=(0,-1,0)
    knee_fwd_l = Vector((foot_fwd_l.x, foot_fwd_l.y, 0.0)).normalized()
    knee_fwd_r = Vector((foot_fwd_r.x, foot_fwd_r.y, 0.0)).normalized()
    d_ul_l = _aim_delta(Vector((0.0, 0.0, -1.0)), Vector((0.0, -1.0, 0.0)), u_leg_l, knee_fwd_l)
    d_ll_l = _aim_delta(Vector((0.0, 0.0, -1.0)), Vector((0.0, -1.0, 0.0)), l_leg_l, knee_fwd_l)
    d_ft_l = _aim_delta(Vector((0.0, -1.0, 0.0)), Vector((0.0, 0.0, 1.0)), knee_fwd_l, Vector((0.0, 0.0, 1.0)))

    d_ul_r = _aim_delta(Vector((0.0, 0.0, -1.0)), Vector((0.0, -1.0, 0.0)), u_leg_r, knee_fwd_r)
    d_ll_r = _aim_delta(Vector((0.0, 0.0, -1.0)), Vector((0.0, -1.0, 0.0)), l_leg_r, knee_fwd_r)
    d_ft_r = _aim_delta(Vector((0.0, -1.0, 0.0)), Vector((0.0, 0.0, 1.0)), knee_fwd_r, Vector((0.0, 0.0, 1.0)))

    deltas: Dict[str, Matrix] = {
        "Root": Matrix.Identity(3),
        "Hips": d_hips,
        "Spine": d_spine,
        "Chest": d_chest,
        "UpperChest": d_uchest,
        "Neck": d_neck,
        "Head": d_head,
        "LeftShoulder": d_uchest,
        "LeftUpperArm": d_ua_l,
        "LeftLowerArm": d_la_l,
        "LeftHand": d_la_l,
        "RightShoulder": d_uchest,
        "RightUpperArm": d_ua_r,
        "RightLowerArm": d_la_r,
        "RightHand": d_la_r,
        "LeftUpperLeg": d_ul_l,
        "LeftLowerLeg": d_ll_l,
        "LeftFoot": d_ft_l,
        "LeftToes": d_ft_l,
        "RightUpperLeg": d_ul_r,
        "RightLowerLeg": d_ll_r,
        "RightFoot": d_ft_r,
        "RightToes": d_ft_r,
    }
    enforce_arm_anatomy_deltas(deltas)
    return deltas


def build_all_combat_stance_actions(
    dst_arm: bpy.types.Object,
    rig_metrics: Dict[str, float],
    kick_bvh_arm: bpy.types.Object,
    slash_bvh_arm: bpy.types.Object,
) -> List[bpy.types.Action]:
    """Build the 6 required Stance & Signature clips on VRoid 53-bone rig."""
    dst_rest_w = {b: dst_arm.data.bones[b].matrix_local.to_3x3().normalized() for b in TOP_DOWN_BONES}
    parent_of = {
        b: (dst_arm.data.bones[b].parent.name if dst_arm.data.bones[b].parent and dst_arm.data.bones[b].parent.name in HUMANOID_53_SET else None)
        for b in TOP_DOWN_BONES
    }
    hips_rest_mat4 = dst_arm.data.bones["Hips"].matrix_local.copy()
    hips_rest_head = hips_rest_mat4.to_translation()
    h_base = rig_metrics["hips_rest_z"]

    monk_micro_60 = _extract_mocap_micro_motion(kick_bvh_arm, "bandai", 1, 60, gain=0.55)
    yonko_micro_60 = _extract_mocap_micro_motion(slash_bvh_arm, "bandai", 1, 60, gain=0.40)
    monk_micro_40 = _extract_mocap_micro_motion(kick_bvh_arm, "bandai", 5, 40, gain=0.35)
    yonko_micro_40 = _extract_mocap_micro_motion(slash_bvh_arm, "bandai", 5, 40, gain=0.30)

    built: List[bpy.types.Action] = []

    def _bake(
        name: str,
        n_f: int,
        eval_fn,
        grip_l: str,
        grip_r: str,
        planted: Optional[List[bool]] = None,
    ) -> None:
        f_quats: List[Dict[str, Quaternion]] = []
        h_zs: List[float] = []
        for i in range(n_f):
            u = float(i) / float(max(n_f - 1, 1))
            deltas, hz = eval_fn(i, u)
            f_quats.append(solve_local_quats_from_world_deltas(dst_rest_w, parent_of, deltas, grip_l, grip_r))
            h_zs.append(hz)
        p_flags = planted if planted is not None else [True] * n_f
        built.append(
            finalize_and_write_action(dst_arm, rig_metrics, name, f_quats, h_zs, p_flags, hips_rest_mat4, hips_rest_head)
        )

    # 1) Combat_Idle_Monk: Coiled Kung-Fu / Muay-Thai stance (Lead Left ward, Rear Right cocked fist)
    def _eval_idle_monk(i: int, _u: float) -> Tuple[Dict[str, Matrix], float]:
        ph = 2.0 * math.pi * float(i) / 60.0
        bob = math.sin(ph) * 0.020
        sway = math.sin(ph - 0.5) * 3.2
        qh, qc, mz = monk_micro_60[i]
        d = _pose_deltas_from_spec(
            hips_yaw=-34.0 + sway,
            spine_yaw=-26.0 + sway * 0.8,
            torso_lean_fwd=15.0 + math.cos(ph) * 2.0,
            head_yaw=-3.0,
            head_pitch_fwd=6.0,
            u_arm_l=Vector((0.44, -0.56, -0.70 + bob * 1.4)),
            f_arm_l=Vector((-0.08, -0.88, 0.46 + math.sin(ph + 0.4) * 0.05)),
            u_arm_r=Vector((-0.48, 0.24, -0.84)),
            f_arm_r=Vector((-0.06, -0.82, 0.56 + math.cos(ph) * 0.04)),
            u_leg_l=Vector((0.22, -0.56, -0.80)),
            l_leg_l=Vector((0.06, 0.24, -0.97)),
            foot_fwd_l=Vector((0.08, -0.99, 0.0)),
            u_leg_r=Vector((-0.28, 0.34, -0.90)),
            l_leg_r=Vector((-0.10, 0.56, -0.82)),
            foot_fwd_r=Vector((-0.55, -0.83, 0.0)),
            mocap_qh=qh,
            mocap_qc=qc,
        )
        return d, h_base - 0.125 + bob + mz

    _bake("Combat_Idle_Monk", 60, _eval_idle_monk, "monk_open", "fist")

    # 2) Combat_Idle_Yonko: Composed One-Handed Emperor Sword Stance (Right saber ready, proud chest)
    def _eval_idle_yonk(i: int, _u: float) -> Tuple[Dict[str, Matrix], float]:
        ph = 2.0 * math.pi * float(i) / 60.0
        breath = math.sin(ph) * 0.010
        qh, qc, mz = yonko_micro_60[i]
        d = _pose_deltas_from_spec(
            hips_yaw=22.0 + math.sin(ph) * 1.5,
            spine_yaw=17.0 + math.sin(ph - 0.4) * 1.5,
            torso_lean_fwd=-2.0 + math.cos(ph) * 1.2,
            head_yaw=2.0,
            head_pitch_fwd=3.5,
            u_arm_l=Vector((0.28, 0.08, -0.95)),
            f_arm_l=Vector((0.18, -0.34, -0.92)),
            u_arm_r=Vector((-0.52, -0.26, -0.81)),
            f_arm_r=Vector((-0.34, -0.82, -0.46 + breath * 2.2)),
            u_leg_l=Vector((0.24, 0.22, -0.94)),
            l_leg_l=Vector((0.08, 0.34, -0.93)),
            foot_fwd_l=Vector((0.36, -0.93, 0.0)),
            u_leg_r=Vector((-0.22, -0.28, -0.93)),
            l_leg_r=Vector((-0.06, 0.10, -0.99)),
            foot_fwd_r=Vector((-0.14, -0.99, 0.0)),
            mocap_qh=qh,
            mocap_qc=qc,
        )
        return d, h_base - 0.055 + breath + mz

    _bake("Combat_Idle_Yonko", 60, _eval_idle_yonk, "relaxed", "sword")

    # 3) Combat_Guard_Monk: High twin-forearm Muay-Thai shell guard
    def _eval_guard_monk(i: int, _u: float) -> Tuple[Dict[str, Matrix], float]:
        ph = 2.0 * math.pi * float(i) / 40.0
        qh, qc, mz = monk_micro_40[i]
        d = _pose_deltas_from_spec(
            hips_yaw=-24.0,
            spine_yaw=-18.0,
            torso_lean_fwd=16.0 + math.sin(ph) * 1.5,
            head_yaw=-3.0,
            head_pitch_fwd=12.0,
            u_arm_l=Vector((0.24, -0.62, -0.75)),
            f_arm_l=Vector((-0.20, -0.45, 0.87)),
            u_arm_r=Vector((-0.24, -0.56, -0.79)),
            f_arm_r=Vector((0.20, -0.45, 0.87)),
            u_leg_l=Vector((0.18, -0.46, -0.87)),
            l_leg_l=Vector((0.05, 0.16, -0.98)),
            foot_fwd_l=Vector((0.08, -0.99, 0.0)),
            u_leg_r=Vector((-0.24, 0.28, -0.93)),
            l_leg_r=Vector((-0.08, 0.46, -0.88)),
            foot_fwd_r=Vector((-0.50, -0.86, 0.0)),
            mocap_qh=qh,
            mocap_qc=qc,
        )
        return d, h_base - 0.095 + math.sin(ph) * 0.008 + mz

    _bake("Combat_Guard_Monk", 40, _eval_guard_monk, "fist", "fist")

    # 4) Combat_Guard_Yonko: Diagonal across-body Emperor saber parry guard
    def _eval_guard_yonko(i: int, _u: float) -> Tuple[Dict[str, Matrix], float]:
        ph = 2.0 * math.pi * float(i) / 40.0
        qh, qc, mz = yonko_micro_40[i]
        d = _pose_deltas_from_spec(
            hips_yaw=24.0,
            spine_yaw=20.0,
            torso_lean_fwd=7.0 + math.sin(ph) * 1.2,
            head_yaw=3.0,
            head_pitch_fwd=6.0,
            u_arm_l=Vector((0.24, 0.08, -0.96)),
            f_arm_l=Vector((0.14, -0.32, -0.94)),
            u_arm_r=Vector((-0.22, -0.76, -0.61)),
            f_arm_r=Vector((0.62, -0.52, 0.58)),
            u_leg_l=Vector((0.22, 0.20, -0.95)),
            l_leg_l=Vector((0.08, 0.34, -0.94)),
            foot_fwd_l=Vector((0.36, -0.93, 0.0)),
            u_leg_r=Vector((-0.18, -0.34, -0.92)),
            l_leg_r=Vector((-0.05, 0.12, -0.99)),
            foot_fwd_r=Vector((-0.12, -0.99, 0.0)),
            mocap_qh=qh,
            mocap_qc=qc,
        )
        return d, h_base - 0.062 + math.sin(ph) * 0.007 + mz

    _bake("Combat_Guard_Yonko", 40, _eval_guard_yonko, "relaxed", "sword")

    # 5) Combat_Haki_Glare: 3-phase Conqueror's Haki coil -> explosive Emperor glare -> poise
    def _eval_haki_glare(_i: int, u: float) -> Tuple[Dict[str, Matrix], float]:
        lean = _eval_keyed_float([(0.0, -2.0), (0.28, 16.0), (0.48, -9.0), (0.76, -6.0), (1.0, -2.5)], u)
        hyaw = _eval_keyed_float([(0.0, 18.0), (0.28, 28.0), (0.48, 8.0), (0.76, 10.0), (1.0, 18.0)], u)
        hpitch = _eval_keyed_float([(0.0, 4.0), (0.28, 20.0), (0.48, -4.0), (0.76, -2.0), (1.0, 3.5)], u)
        hz_off = _eval_keyed_float([(0.0, -0.032), (0.28, -0.095), (0.48, -0.045), (0.76, -0.045), (1.0, -0.032)], u)
        ua_r = _eval_keyed_vec(
            [(0.0, (-0.36, -0.24, -0.90)), (0.28, (-0.18, -0.58, -0.79)), (0.48, (-0.72, -0.36, -0.59)), (0.78, (-0.65, -0.32, -0.68)), (1.0, (-0.36, -0.24, -0.90))],
            u,
        )
        fa_r = _eval_keyed_vec(
            [(0.0, (-0.16, -0.85, -0.50)), (0.28, (0.45, -0.68, 0.56)), (0.48, (-0.52, -0.78, -0.34)), (0.78, (-0.42, -0.82, -0.38)), (1.0, (-0.16, -0.85, -0.50))],
            u,
        )
        d = _pose_deltas_from_spec(
            hips_yaw=hyaw,
            spine_yaw=hyaw * 0.85,
            torso_lean_fwd=lean,
            head_yaw=0.0,
            head_pitch_fwd=hpitch,
            u_arm_l=Vector((0.25, 0.06, -0.96)),
            f_arm_l=Vector((0.14, -0.34, -0.93)),
            u_arm_r=ua_r,
            f_arm_r=fa_r,
            u_leg_l=Vector((0.20, 0.16, -0.96)),
            l_leg_l=Vector((0.07, 0.28, -0.95)),
            foot_fwd_l=Vector((0.32, -0.95, 0.0)),
            u_leg_r=Vector((-0.18, -0.28, -0.94)),
            l_leg_r=Vector((-0.05, 0.09, -0.99)),
            foot_fwd_r=Vector((-0.12, -0.99, 0.0)),
        )
        return d, h_base + hz_off

    _bake("Combat_Haki_Glare", 45, _eval_haki_glare, "relaxed", "sword")

    # 6) Combat_Ground_Slam: 4-phase Tempest hop-coil -> deep lunge smash -> hitstop -> recovery
    slam_planted = [not (0.14 <= (i / 41.0) <= 0.34) for i in range(42)]

    def _eval_ground_slam(_i: int, u: float) -> Tuple[Dict[str, Matrix], float]:
        lean = _eval_keyed_float([(0.0, 12.0), (0.26, -8.0), (0.46, 44.0), (0.64, 42.0), (1.0, 12.0)], u)
        syaw = _eval_keyed_float([(0.0, -24.0), (0.26, -38.0), (0.46, 26.0), (0.64, 22.0), (1.0, -24.0)], u)
        hz_off = _eval_keyed_float([(0.0, -0.075), (0.26, 0.11), (0.46, -0.30), (0.64, -0.28), (1.0, -0.075)], u)
        ua_r = _eval_keyed_vec(
            [(0.0, (-0.32, 0.12, -0.94)), (0.26, (-0.52, -0.58, 0.16)), (0.46, (-0.12, -0.62, -0.77)), (0.64, (-0.14, -0.60, -0.78)), (1.0, (-0.32, 0.12, -0.94))],
            u,
        )
        fa_r = _eval_keyed_vec(
            [(0.0, (0.24, -0.76, 0.60)), (0.26, (0.18, -0.52, 0.82)), (0.46, (0.08, -0.38, -0.92)), (0.64, (0.10, -0.42, -0.90)), (1.0, (0.24, -0.76, 0.60))],
            u,
        )
        ua_l = _eval_keyed_vec(
            [(0.0, (0.30, -0.50, -0.81)), (0.26, (0.55, -0.35, -0.45)), (0.46, (0.52, 0.36, -0.77)), (0.64, (0.48, 0.30, -0.82)), (1.0, (0.30, -0.50, -0.81))],
            u,
        )
        fa_l = _eval_keyed_vec(
            [(0.0, (-0.16, -0.84, 0.52)), (0.26, (-0.25, -0.75, 0.60)), (0.46, (0.22, -0.42, -0.88)), (0.64, (0.18, -0.48, -0.86)), (1.0, (-0.16, -0.84, 0.52))],
            u,
        )
        ul_l = _eval_keyed_vec(
            [(0.0, (0.18, -0.44, -0.88)), (0.26, (0.18, -0.62, -0.76)), (0.46, (0.22, -0.82, -0.52)), (0.64, (0.22, -0.80, -0.55)), (1.0, (0.18, -0.44, -0.88))],
            u,
        )
        ll_l = _eval_keyed_vec(
            [(0.0, (0.05, 0.14, -0.99)), (0.26, (0.05, 0.38, -0.92)), (0.46, (0.06, 0.28, -0.96)), (0.64, (0.06, 0.26, -0.96)), (1.0, (0.05, 0.14, -0.99))],
            u,
        )
        ul_r = _eval_keyed_vec(
            [(0.0, (-0.24, 0.26, -0.93)), (0.26, (-0.22, -0.32, -0.92)), (0.46, (-0.24, 0.44, -0.86)), (0.64, (-0.24, 0.42, -0.87)), (1.0, (-0.24, 0.26, -0.93))],
            u,
        )
        ll_r = _eval_keyed_vec(
            [(0.0, (-0.08, 0.44, -0.89)), (0.26, (-0.08, 0.65, -0.75)), (0.46, (-0.08, 0.82, -0.56)), (0.64, (-0.08, 0.80, -0.59)), (1.0, (-0.08, 0.44, -0.89))],
            u,
        )
        d = _pose_deltas_from_spec(
            hips_yaw=syaw * 0.75,
            spine_yaw=syaw,
            torso_lean_fwd=lean,
            head_yaw=0.0,
            head_pitch_fwd=max(4.0, lean * 0.55),
            u_arm_l=ua_l,
            f_arm_l=fa_l,
            u_arm_r=ua_r,
            f_arm_r=fa_r,
            u_leg_l=ul_l,
            l_leg_l=ll_l,
            foot_fwd_l=Vector((0.08, -0.99, 0.0)),
            u_leg_r=ul_r,
            l_leg_r=ll_r,
            foot_fwd_r=Vector((-0.42, -0.91, 0.0)),
        )
        return d, h_base + hz_off

    _bake("Combat_Ground_Slam", 42, _eval_ground_slam, "fist", "fist", planted=slam_planted)
    return built
