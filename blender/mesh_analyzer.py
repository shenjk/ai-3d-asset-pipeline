"""Analyze mesh complexity and common geometry risks. Read-only."""
import argparse
import bpy
from common import script_args, mesh_objects, mesh_stats, write_json

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--output", default="//reports/mesh_report.json")
    p.add_argument("--selected-only", action="store_true")
    args = p.parse_args(script_args())
    objects = mesh_objects(args.selected_only)
    rows = []
    totals = {"objects": 0, "vertices": 0, "edges": 0, "polygons": 0}
    for obj in objects:
        row = mesh_stats(obj)
        # Blender mesh validation is intentionally not called: this is a read-only audit.
        row["zero_area_polygons"] = sum(1 for poly in obj.data.polygons if poly.area <= 1e-12)
        row["negative_scale_axis_count"] = sum(1 for s in obj.scale if s < 0)
        rows.append(row)
        totals["objects"] += 1
        totals["vertices"] += row["vertices"]
        totals["edges"] += row["edges"]
        totals["polygons"] += row["polygons"]
    write_json(args.output, {"summary": totals, "objects": rows})
    print("Mesh analysis written:", args.output)

if __name__ == "__main__":
    main()
