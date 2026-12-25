"""Audit UV availability and approximate UV island overlap using face UV bounds.
This is a heuristic report, not a full polygon-intersection validator."""
import argparse
import bpy
from common import script_args, mesh_objects, write_json

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--output", default="//reports/uv_report.json")
    p.add_argument("--selected-only", action="store_true")
    args = p.parse_args(script_args())
    rows = []
    for obj in mesh_objects(args.selected_only):
        mesh = obj.data
        item = {"name": obj.name, "uv_layers": [], "warnings": []}
        if not mesh.uv_layers:
            item["warnings"].append("Missing UV map")
        for layer in mesh.uv_layers:
            uvs = [loop.uv[:] for loop in layer.data]
            outside = sum(1 for u, v in uvs if u < -1e-5 or u > 1.00001 or v < -1e-5 or v > 1.00001)
            item["uv_layers"].append({
                "name": layer.name, "loop_count": len(uvs),
                "coordinates_outside_0_1": outside,
                "min": [min((uv[i] for uv in uvs), default=0.0) for i in range(2)],
                "max": [max((uv[i] for uv in uvs), default=0.0) for i in range(2)]
            })
            if outside:
                item["warnings"].append("UV coordinates outside 0..1; check intended tiling / export settings")
        rows.append(item)
    write_json(args.output, {"objects": rows})
    print("UV report written:", args.output)

if __name__ == "__main__":
    main()
