"""Entry point for Blender 5.3 VRoid Anime Character Pipeline (Shanks & Lee Sin).

Usage:
  "C:\\Program Files\\Blender Foundation\\Blender 5.3\\blender.exe" -b --python tools/build_vroid_anime_characters.py
"""

from __future__ import annotations

import json
import sys
import time
from pathlib import Path

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from blender_inspect_character import import_asset, inspect_scene  # noqa: E402
from vroid_build_leesin import build_leesin  # noqa: E402
from vroid_build_shanks import build_shanks  # noqa: E402
from vroid_common import clear_scene  # noqa: E402

DEFAULT_REVIEW_DIR = Path(
    r"C:\Users\wjdgu\.gemini\antigravity\brain\65831798-35d5-455d-96b4-5b96b09546a7\scratch\vroid_characters_5angle"
)


def _verify_exported_glb(glb_path: Path, expected_height: float, is_shanks: bool) -> dict:
    clear_scene()
    import_asset(glb_path)
    res = inspect_scene(glb_path)
    h = res["metrics"]["height_m"]
    gy = res["metrics"]["ground_offset_y_m"]
    facing = res["orientation"]["facing_label"]
    max_inf = res["geometry"]["max_influences_per_vertex"]
    forb = res["art_compliance"]["has_forbidden_primitives"]

    if abs(h - expected_height) > 0.025:
        raise AssertionError(f"{glb_path.name} height {h}m != target {expected_height}m")
    if abs(gy) > 0.008:
        raise AssertionError(f"{glb_path.name} ground_offset_y_m {gy}m != 0.0m")
    if facing != "+Z":
        raise AssertionError(f"{glb_path.name} facing {facing} != +Z")
    if max_inf > 4:
        raise AssertionError(f"{glb_path.name} max_influences {max_inf} > 4")
    if forb:
        raise AssertionError(f"{glb_path.name} flagged forbidden primitives: {res['art_compliance']}")
    if is_shanks and "Hand_L_Weapon" in res["skeleton"]["sockets_present"]:
        raise AssertionError("Shanks must NOT contain Hand_L_Weapon socket!")
    return res


def main() -> int:
    t0 = time.perf_counter()
    review_dir = DEFAULT_REVIEW_DIR
    review_dir.mkdir(parents=True, exist_ok=True)

    print("[P2-A2] Building Shanks (1.86m) from VRoid_V110_Male_v1.1.3.vrm ...")
    shanks_manifest = build_shanks(REPO_ROOT, review_dir)

    print("[P2-A2] Building Lee Sin (1.76m) from masc_vroid.vrm ...")
    leesin_manifest = build_leesin(REPO_ROOT, review_dir)

    shanks_glb = REPO_ROOT / "assets" / "characters" / "shanks" / "model.glb"
    leesin_glb = REPO_ROOT / "assets" / "characters" / "lee_sin" / "model.glb"

    shanks_qa = _verify_exported_glb(shanks_glb, 1.86, is_shanks=True)
    leesin_qa = _verify_exported_glb(leesin_glb, 1.76, is_shanks=False)

    summary = {
        "elapsed_sec": round(time.perf_counter() - t0, 2),
        "review_dir": str(review_dir),
        "shanks": {
            "glb_mb": shanks_manifest["runtime_glb"]["file_size_mb"],
            "height_m": shanks_qa["metrics"]["height_m"],
            "ground_y": shanks_qa["metrics"]["ground_offset_y_m"],
            "facing": shanks_qa["orientation"]["facing_label"],
            "verts": shanks_qa["geometry"]["vertex_count"],
            "tris": shanks_qa["geometry"]["triangle_count"],
            "materials": shanks_qa["geometry"]["material_count"],
            "shape_keys": shanks_manifest["metrics"]["shape_key_count"],
            "total_bones": shanks_qa["skeleton"]["total_bones"],
            "humanoid_mapped": len(set(shanks_qa["skeleton"]["mapped_humanoid_bones"].values())),
            "sockets": shanks_qa["skeleton"]["sockets_present"],
        },
        "lee_sin": {
            "glb_mb": leesin_manifest["runtime_glb"]["file_size_mb"],
            "height_m": leesin_qa["metrics"]["height_m"],
            "ground_y": leesin_qa["metrics"]["ground_offset_y_m"],
            "facing": leesin_qa["orientation"]["facing_label"],
            "verts": leesin_qa["geometry"]["vertex_count"],
            "tris": leesin_qa["geometry"]["triangle_count"],
            "materials": leesin_qa["geometry"]["material_count"],
            "shape_keys": leesin_manifest["metrics"]["shape_key_count"],
            "total_bones": leesin_qa["skeleton"]["total_bones"],
            "humanoid_mapped": len(set(leesin_qa["skeleton"]["mapped_humanoid_bones"].values())),
            "sockets": leesin_qa["skeleton"]["sockets_present"],
        },
    }
    print("[P2-A2 SUMMARY]\n" + json.dumps(summary, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
