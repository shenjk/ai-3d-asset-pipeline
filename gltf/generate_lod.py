#!/usr/bin/env python3
"""Generate approximate LOD GLBs from an existing GLB without Blender.

Uses gltfpack's meshoptimizer simplifier (-si) to write one simplified copy per
ratio. This is a file-wide simplification, not a per-object LOD system and not a
replacement for blender/lod_generator.py on hero assets: inspect silhouettes,
thin parts (barrels, antennas, tracks) and shading before shipping.

Reads ratios from config/lod_profiles.json (same file as the Blender LOD tool).

Usage:
  python gltf/generate_lod.py tank.glb --category hero
  python gltf/generate_lod.py tank.glb --ratios 0.5,0.25
  python gltf/generate_lod.py tank.glb --category building --output-dir lod --force
  python gltf/generate_lod.py tank.glb --category building --output-dir lod --meshopt --allow-extensions
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.dirname(SCRIPT_DIR)
if SCRIPT_DIR not in sys.path:
    sys.path.insert(0, SCRIPT_DIR)
import inspect_glb  # noqa: E402


def load_ratios(profile_path, category):
    try:
        with open(profile_path, encoding="utf-8") as f:
            data = json.load(f)
    except OSError as exc:
        raise SystemExit("ERROR: cannot read LOD profile %s: %s" % (profile_path, exc))
    ratios = data.get(category)
    if isinstance(ratios, dict):
        ratio_keys = [k for k, v in data.items() if isinstance(v, list)]
        raise SystemExit("ERROR: '%s' in %s is a metadata block, not a ratio list. Ratio categories: %s"
                         % (category, profile_path, ", ".join(ratio_keys)))
    if not isinstance(ratios, list) or not ratios:
        raise SystemExit("ERROR: category '%s' not found in %s" % (category, profile_path))
    return [float(r) for r in ratios]


def main(argv=None):
    p = argparse.ArgumentParser(description="Generate approximate LOD GLBs with gltfpack (no Blender).")
    p.add_argument("input", help="input .glb")
    p.add_argument("--category", default="environment", help="category in lod_profiles.json (default: environment)")
    p.add_argument("--profile", default=os.path.join(REPO_ROOT, "config", "lod_profiles.json"),
                   help="LOD ratio profile JSON (default: config/lod_profiles.json)")
    p.add_argument("--ratios", default="", help="comma-separated ratios, overrides --profile/--category")
    p.add_argument("--output-dir", default="", help="output directory (default: same directory as input)")
    p.add_argument("--max-error", type=float, default=0.01, help="simplification error limit, fraction of mesh extent (default 0.01)")
    p.add_argument("--lock-border", action="store_true", help="lock topological borders (gltfpack -slb)")
    p.add_argument("--quantize", action="store_true", help="allow KHR_mesh_quantization (blocked by the default cocos-3.8.8 profile without --allow-extensions)")
    p.add_argument("--meshopt", action="store_true", help="compress with EXT_meshopt_compression (implies quantization; blocked by the default profile)")
    p.add_argument("--allow-extensions", action="store_true",
                   help="permit --quantize/--meshopt and skip the cocos-3.8.8 input/output profile checks")
    p.add_argument("--report", default="", help="JSON report path (default: reports/<stem>_glb_lod_report.json)")
    p.add_argument("--force", action="store_true", help="overwrite existing LOD files")
    p.add_argument("--quiet", action="store_true", help="suppress per-LOD progress and summary")
    args = p.parse_args(argv)
    allow_ext = bool(args.allow_extensions)
    if (args.quantize or args.meshopt) and not allow_ext:
        flag = "--meshopt" if args.meshopt else "--quantize"
        exts = ("KHR_mesh_quantization + EXT_meshopt_compression" if args.meshopt
                else "KHR_mesh_quantization")
        print("ERROR: %s adds %s, which Cocos Creator 3.8.8 does not support (verified 2026-12-25)." % (flag, exts), file=sys.stderr)
        print("       Drop %s for an extension-free LOD, or re-run with --allow-extensions only if the target runtime supports it." % flag, file=sys.stderr)
        return 2

    if not os.path.isfile(args.input):
        print("ERROR: input not found: %s" % args.input, file=sys.stderr)
        return 1
    gltfpack = shutil.which("gltfpack")
    if not gltfpack:
        print("ERROR: gltfpack not found. Install meshoptimizer gltfpack (native build).", file=sys.stderr)
        return 1

    if args.ratios:
        try:
            ratios = [float(x) for x in args.ratios.split(",") if x.strip()]
        except ValueError:
            print("ERROR: --ratios must be comma-separated numbers", file=sys.stderr)
            return 2
        category_label = "custom"
    else:
        try:
            ratios = load_ratios(args.profile, args.category)
        except SystemExit as exc:
            print(str(exc), file=sys.stderr)
            return 2
        category_label = args.category
    if not ratios or any(not (0.0 < r < 1.0) for r in ratios):
        print("ERROR: all ratios must be in (0,1); got %s" % ratios, file=sys.stderr)
        return 2

    in_abs = os.path.abspath(args.input)
    stem = os.path.splitext(os.path.basename(in_abs))[0]
    out_dir = os.path.abspath(args.output_dir) if args.output_dir else os.path.dirname(in_abs)
    os.makedirs(out_dir, exist_ok=True)

    try:
        baseline = inspect_glb.analyze(in_abs, profile=None if allow_ext else "cocos-3.8.8")
    except Exception as exc:
        print("ERROR: cannot inspect input GLB: %s" % exc, file=sys.stderr)
        return 2
    compat = baseline.get("compatibility")
    if compat and not compat["ok"]:
        print("ERROR: input GLB is not Cocos Creator 3.8.8 compatible: %s" % "; ".join(compat["issues"]), file=sys.stderr)
        print("       Run ./gltf/normalize_glb.sh on the input first, or pass --allow-extensions.", file=sys.stderr)
        return 2
    base_tris = baseline["geometry"]["instancedTriangles"]
    base_vertices = baseline["geometry"]["instancedVertices"]
    base_bytes = baseline["fileBytes"]

    lods = []
    failed = False
    for i, ratio in enumerate(ratios, start=1):
        out_path = os.path.join(out_dir, "%s_lod%d.glb" % (stem, i))
        if os.path.exists(out_path) and not args.force:
            print("ERROR: output exists: %s (use --force to overwrite)" % out_path, file=sys.stderr)
            return 1
        cmd = [gltfpack, "-i", in_abs, "-o", out_path + ".tmp.glb", "-si", repr(ratio),
               "-se", repr(args.max_error), "-kn", "-km", "-ke"]
        if args.lock_border:
            cmd.append("-slb")
        if args.meshopt:
            cmd.append("-cc")
        elif not args.quantize:
            cmd.append("-noq")  # keep output a plain compatible GLB (no quantization extension)
        if not args.quiet:
            print("> %s" % " ".join(cmd))
        proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        tmp_path = out_path + ".tmp.glb"
        if proc.returncode != 0 or not os.path.isfile(tmp_path):
            failed = True
            lods.append({"lod": i, "ratio": ratio, "output": out_path, "error": (proc.stdout or "").strip()[-2000:]})
            print("ERROR: gltfpack failed for ratio %s:\n%s" % (ratio, proc.stdout), file=sys.stderr)
            if os.path.isfile(tmp_path):
                os.remove(tmp_path)
            continue
        os.replace(tmp_path, out_path)
        rep = inspect_glb.analyze(out_path, profile=None if allow_ext else "cocos-3.8.8")
        out_compat = rep.get("compatibility")
        if out_compat and not out_compat["ok"]:
            failed = True
            msg = "; ".join(out_compat["issues"])
            lods.append({"lod": i, "ratio": ratio, "output": out_path, "error": "fails cocos-3.8.8 profile: " + msg})
            print("ERROR: %s fails the cocos-3.8.8 profile check: %s" % (out_path, msg), file=sys.stderr)
            try:
                os.remove(out_path)
            except OSError:
                pass
            continue
        tris = rep["geometry"]["instancedTriangles"]
        verts = rep["geometry"]["instancedVertices"]
        entry = {
            "lod": i,
            "ratio": ratio,
            "output": out_path,
            "fileBytes": rep["fileBytes"],
            "fileBytesRatio": round(rep["fileBytes"] / base_bytes, 4) if base_bytes else None,
            "triangles": tris,
            "triangleRatio": round(tris / base_tris, 4) if base_tris else None,
            "vertices": verts,
            "vertexRatio": round(verts / base_vertices, 4) if base_vertices else None,
            "drawCallsEstimate": rep["geometry"]["drawCallsEstimate"],
            "extensionsRequired": rep["extensions"]["required"],
        }
        lods.append(entry)
        if not args.quiet:
            print("  -> %s: %d tris (%.1f%%), %.1f KB (%.1f%%)" % (
                os.path.basename(out_path), tris,
                (entry["triangleRatio"] or 0) * 100,
                entry["fileBytes"] / 1024.0,
                (entry["fileBytesRatio"] or 0) * 100))

    report_path = args.report or os.path.join(REPO_ROOT, "reports", "%s_glb_lod_report.json" % stem)
    os.makedirs(os.path.dirname(os.path.abspath(report_path)), exist_ok=True)
    report = {
        "tool": "generate_lod.py (gltfpack -si)",
        "source": in_abs,
        "category": category_label,
        "method": "file-wide meshoptimizer simplification; no Blender",
        "settings": {
            "ratios": ratios,
            "maxError": args.max_error,
            "lockBorder": bool(args.lock_border),
            "compatibilityProfile": "open" if allow_ext else "cocos-3.8.8",
            "allowExtensions": allow_ext,
            "quantize": bool(args.quantize or args.meshopt),
            "meshopt": bool(args.meshopt),
            "preserve": ["named nodes (-kn)", "named materials (-km)", "extras (-ke)"],
        },
        "baseline": {
            "fileBytes": base_bytes,
            "triangles": base_tris,
            "vertices": base_vertices,
            "drawCallsEstimate": baseline["geometry"]["drawCallsEstimate"],
        },
        "lods": lods,
        "warning": "File-wide simplification applies one ratio to every mesh. It does not create per-object LOD groups "
                   "(e.g. Tank_LOD1) or encoder-side LOD switching. For hero assets and per-category control use "
                   "blender/lod_generator.py on the source .blend, and inspect silhouettes/thin parts before shipping.",
    }
    with open(report_path, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    if not args.quiet:
        print("Report written: %s" % report_path)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
