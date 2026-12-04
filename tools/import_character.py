"""1-line CLI wrapper: inspect -> normalize -> verify external 3D character or animation pack.

Examples:
  py tools/import_character.py --roster lee_sin --input assets_raw/characters/lee_sin/raw.glb
  py tools/import_character.py --roster shanks --input assets_raw/characters/shanks/raw.fbx
  py tools/import_character.py --pack-animations assets_raw/animations
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import List, Optional

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from humanoid_mapping import CANONICAL_SOCKET_NAMES  # noqa: E402

DEFAULT_BLENDER_PATHS = (
    r"C:\Program Files\Blender Foundation\Blender 5.3\blender.exe",
    r"C:\Program Files\Blender Foundation\Blender 5.2\blender.exe",
)
VALID_ROSTERS = ("lee_sin", "shanks")


def find_blender_executable(explicit_path: Optional[str] = None) -> Path:
    candidates: List[str] = []
    if explicit_path:
        candidates.append(explicit_path)
    env_bin = os.environ.get("BLENDER_BIN")
    if env_bin:
        candidates.append(env_bin)
    candidates.extend(DEFAULT_BLENDER_PATHS)
    which_bin = shutil.which("blender")
    if which_bin:
        candidates.append(which_bin)

    for cand in candidates:
        p = Path(cand)
        if p.is_file():
            return p
    raise FileNotFoundError(
        "Blender 5.3 executable not found. Pass --blender or set BLENDER_BIN environment variable."
    )


def run_blender_script(blender_bin: Path, script_path: Path, script_args: List[str]) -> None:
    cmd = [
        str(blender_bin),
        "-b",
        "--factory-startup",
        "--python-exit-code",
        "1",
        "-P",
        str(script_path),
        "--",
        *script_args,
    ]
    proc = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    if proc.stdout:
        for line in proc.stdout.splitlines():
            if line.startswith(("[INSPECT]", "[NORMALIZE]", "[BLOCKING]")):
                print(line)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout or "")
        sys.stderr.write(proc.stderr or "")
        raise RuntimeError(f"Blender script {script_path.name} failed with exit code {proc.returncode}")


def validate_character_outputs(
    out_glb: Path,
    out_manifest: Path,
    post_report: dict,
    target_height: float,
) -> List[str]:
    errors: List[str] = []
    if not out_glb.is_file() or out_glb.stat().st_size < 128:
        errors.append(f"Normalized GLB missing or empty: {out_glb}")
    if not out_manifest.is_file():
        errors.append(f"Manifest JSON missing: {out_manifest}")
        return errors

    manifest = json.loads(out_manifest.read_text(encoding="utf-8"))
    if manifest.get("art_audit", {}).get("status") != "AWAITING_ART_AUDIT":
        errors.append("Manifest art_audit.status must be 'AWAITING_ART_AUDIT' (Zero Self-PASS).")
    if manifest.get("art_audit", {}).get("has_forbidden_primitives") or post_report["art_compliance"]["has_forbidden_primitives"]:
        errors.append("Forbidden primitive/2D face names present in normalized asset.")

    h = float(post_report["metrics"]["height_m"])
    if abs(h - target_height) > 0.025:
        errors.append(f"Normalized height {h}m deviates from target {target_height}m (> 0.025m).")

    gy = float(post_report["metrics"]["ground_offset_y_m"])
    if abs(gy) > 0.01:
        errors.append(f"Feet ground offset {gy}m exceeds 0.01m tolerance.")

    if post_report["orientation"]["has_negative_scale"]:
        errors.append(f"Negative scale remained on objects: {post_report['orientation']['negative_scale_objects']}")

    max_inf = int(post_report["geometry"]["max_influences_per_vertex"])
    if max_inf > 4:
        errors.append(f"Max bone influences per vertex {max_inf} exceeds 4-bone cap.")

    sockets_present = set(post_report["skeleton"]["sockets_present"])
    missing_sockets = [s for s in CANONICAL_SOCKET_NAMES if s not in sockets_present]
    if missing_sockets:
        errors.append(f"Missing canonical sockets in normalized GLB: {missing_sockets}")

    return errors


def run_character_pipeline(
    blender_bin: Path,
    roster_id: str,
    input_path: Path,
    out_root: Path,
    target_height: float,
    pack_anims_dir: Optional[Path] = None,
) -> int:
    inspect_script = SCRIPT_DIR / "blender_inspect_character.py"
    normalize_script = SCRIPT_DIR / "blender_normalize_character.py"

    char_dir = out_root / roster_id
    out_glb = char_dir / "model.glb"
    out_manifest = char_dir / "manifest.json"

    with tempfile.TemporaryDirectory(prefix=f"char_pipe_{roster_id}_") as tmp_dir_str:
        tmp_dir = Path(tmp_dir_str)
        raw_report_path = tmp_dir / "raw_inspect.json"
        post_report_path = tmp_dir / "post_inspect.json"

        print(f"[1/3] Inspecting raw source asset: {input_path}")
        run_blender_script(
            blender_bin,
            inspect_script,
            [str(input_path), "--out", str(raw_report_path), "--fail-on-blocking"],
        )

        print(f"[2/3] Normalizing '{roster_id}' -> {out_glb}")
        norm_args = [
            str(input_path),
            "--out-glb",
            str(out_glb),
            "--out-manifest",
            str(out_manifest),
            "--roster-id",
            roster_id,
            "--target-height",
            str(target_height),
        ]
        if pack_anims_dir is not None:
            norm_args.extend(["--pack-anims-dir", str(pack_anims_dir)])
        run_blender_script(blender_bin, normalize_script, norm_args)

        print(f"[3/3] Auditing normalized runtime GLB & manifest: {out_manifest}")
        run_blender_script(
            blender_bin,
            inspect_script,
            [str(out_glb), "--out", str(post_report_path), "--fail-on-blocking"],
        )
        post_report = json.loads(post_report_path.read_text(encoding="utf-8"))
        errors = validate_character_outputs(out_glb, out_manifest, post_report, target_height)
        if errors:
            for err in errors:
                print(f"[VERIFY-FAIL] {err}", file=sys.stderr)
            return 1

    print(
        f"[READY FOR ART AUDIT] roster={roster_id} glb={out_glb} manifest={out_manifest} "
        f"(status=AWAITING_ART_AUDIT)"
    )
    return 0


def run_shared_animation_pack(blender_bin: Path, anims_dir: Path, out_glb: Path) -> int:
    if not anims_dir.is_dir():
        print(f"[ERROR] Animation directory not found: {anims_dir}", file=sys.stderr)
        return 1
    clip_files = sorted(
        p for p in anims_dir.iterdir() if p.is_file() and p.suffix.lower() in (".fbx", ".glb", ".gltf")
    )
    if not clip_files:
        print(f"[ERROR] No .fbx/.glb animation clips found in: {anims_dir}", file=sys.stderr)
        return 1

    normalize_script = SCRIPT_DIR / "blender_normalize_character.py"
    with tempfile.TemporaryDirectory(prefix="anim_pack_") as tmp_dir_str:
        tmp_manifest = Path(tmp_dir_str) / "anim_manifest.json"
        run_blender_script(
            blender_bin,
            normalize_script,
            [
                str(clip_files[0]),
                "--out-glb",
                str(out_glb),
                "--out-manifest",
                str(tmp_manifest),
                "--roster-id",
                "shared_humanoid_combat",
                "--pack-anims-dir",
                str(anims_dir),
                "--animation-only",
            ],
        )
        manifest = json.loads(tmp_manifest.read_text(encoding="utf-8"))
        print(
            f"[ANIM-PACK] Exported {len(manifest.get('animations', []))} normalized clips -> {out_glb}"
        )
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(
        description="1-line external 3D character & Mixamo animation import pipeline."
    )
    parser.add_argument("--roster", help="Target roster ID (lee_sin | shanks)")
    parser.add_argument("--input", help="Path to raw source .glb / .fbx / .vrm model")
    parser.add_argument(
        "--out-dir",
        default=str(REPO_ROOT / "assets" / "characters"),
        help="Target characters root directory (default: assets/characters)",
    )
    parser.add_argument("--target-height", type=float, default=1.75, help="Normalized height in meters")
    parser.add_argument("--allow-custom-roster", action="store_true", help="Allow roster IDs outside lee_sin/shanks")
    parser.add_argument(
        "--pack-animations",
        help="Directory of raw Mixamo .fbx/.glb clips to pack into shared_humanoid_combat.glb",
    )
    parser.add_argument(
        "--out-anim-glb",
        default=str(REPO_ROOT / "assets" / "animations" / "shared_humanoid_combat.glb"),
        help="Output shared animation library GLB path",
    )
    parser.add_argument("--blender", help="Explicit path to Blender 5.3 executable")
    args = parser.parse_args()

    blender_bin = find_blender_executable(args.blender)

    if args.pack_animations and not args.input:
        return run_shared_animation_pack(
            blender_bin=blender_bin,
            anims_dir=Path(args.pack_animations).resolve(),
            out_glb=Path(args.out_anim_glb).resolve(),
        )

    if not args.roster or not args.input:
        parser.error("--roster <lee_sin|shanks> and --input <path> are required (or use --pack-animations).")

    if not args.allow_custom_roster and args.roster not in VALID_ROSTERS:
        parser.error(
            f"Unknown --roster '{args.roster}'. Expected one of {VALID_ROSTERS} (or pass --allow-custom-roster)."
        )

    in_path = Path(args.input).resolve()
    if not in_path.is_file():
        print(f"[ERROR] Input model file does not exist: {in_path}", file=sys.stderr)
        return 1

    anims_dir = Path(args.pack_animations).resolve() if args.pack_animations else None
    return run_character_pipeline(
        blender_bin=blender_bin,
        roster_id=args.roster,
        input_path=in_path,
        out_root=Path(args.out_dir).resolve(),
        target_height=args.target_height,
        pack_anims_dir=anims_dir,
    )


if __name__ == "__main__":
    raise SystemExit(main())
