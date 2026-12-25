"""Export scene or selected objects to glTF Binary (.glb)."""
import argparse
import os
import bpy
from common import script_args, resolve_path, ensure_parent, write_json

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--output", default="//exports/scene.glb")
    p.add_argument("--selected-only", action="store_true")
    p.add_argument("--apply-modifiers", action=argparse.BooleanOptionalAction, default=True,
                   help="Apply modifiers on export (default; use --no-apply-modifiers to keep them live, e.g. with shape keys)")
    p.add_argument("--export-animations", action="store_true")
    p.add_argument("--export-cameras-lights", action="store_true")
    args = p.parse_args(script_args())
    output = resolve_path(args.output)
    ensure_parent(output)
    bpy.ops.export_scene.gltf(
        filepath=output, export_format="GLB",
        use_selection=args.selected_only,
        export_apply=args.apply_modifiers,
        export_animations=args.export_animations,
        export_cameras=args.export_cameras_lights,
        export_lights=args.export_cameras_lights,
        export_materials="EXPORT",
        export_image_format="AUTO"
    )
    write_json("//reports/glb_export_report.json", {
        "output": output, "exists": os.path.exists(output),
        "bytes": os.path.getsize(output) if os.path.exists(output) else None,
        "selected_only": args.selected_only,
        "apply_modifiers": args.apply_modifiers
    })
    print("GLB exported:", output)

if __name__ == "__main__":
    main()
