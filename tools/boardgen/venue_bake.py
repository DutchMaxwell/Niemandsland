"""venue_bake.py: step 2 of the venue bake (openspec/changes/small-tables-in-venues task 6.1; tools/boardgen/venue_bake.sh runs it).

    blender -b --factory-startup -P tools/boardgen/venue_bake.py -- <kind>_room.glb <kind>_lights.json <out dir> [samples] [size]

Imports the venue exported by venue_bake_export.gd, places the room's lights (point lights at the venue-local positions, Godot y-up
mapped to Blender z-up by the glTF importer), gives every part a second UV map "lightmap" packed into ONE atlas, bakes the diffuse
light (direct + indirect, no albedo: the game multiplies its own textures) with Cycles at a fixed seed and sample count, and writes
<out>/<kind>_lightmap.exr (float) and <out>/<kind>_baked.glb (the parts with both UV maps, names kept). Pinned to Blender 5.1.2: a
different version aborts (a re-bake must give the same pixels). The pierced vault screens bake as whole quads (the game cuts their
piercings and fills them dark), so their iron takes the same light as the pilasters beside it. Writes <out>/<kind>_bake.json LAST.
"""
import json
import math
import os
import sys

import bpy

PINNED = (5, 1, 2)
SEED = 7
MARGIN_PX = 8   # padding between islands in the atlas; the bake margin (4) fills half of it


def main(argv):
    glb, lights_json, out = argv[0], argv[1], argv[2]
    samples = int(argv[3]) if len(argv) > 3 else 256
    size = int(argv[4]) if len(argv) > 4 else 2048
    if tuple(bpy.app.version) != PINNED:
        print("VBAKE_FAIL blender %s, pinned %s" % (bpy.app.version, PINNED))
        return 1
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=glb)
    spec = json.load(open(lights_json))
    kind = spec["kind"]
    parts = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    for i, light in enumerate(spec["lights"]):
        x, y, z = light["pos"]
        data = bpy.data.lights.new("venue_light_%d" % i, "POINT")
        data.color = light["colour"]
        data.energy = light["energy"] * light["radius"] ** 2 * 40.0   # the game's falloff reaches zero at the radius; watts to match its pool
        data.shadow_soft_size = 0.08
        obj = bpy.data.objects.new(data.name, data)
        obj.location = (x, -z, y)
        bpy.context.scene.collection.objects.link(obj)
    world = bpy.data.worlds.new("venue_ambient")
    world.use_nodes = True
    bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
    bg.inputs[0].default_value = (*[c * 0.15 for c in spec["ambient"]], 1.0)   # a dim room fill: the far walls stay legible from the door (S3)
    bpy.context.scene.world = world
    image = bpy.data.images.new(kind + "_lightmap", size, size, float_buffer=True)
    for obj in parts:
        if "lightmap" not in obj.data.uv_layers:
            obj.data.uv_layers.new(name="lightmap")
        obj.data.uv_layers.active = obj.data.uv_layers["lightmap"]
        for slot in obj.material_slots:
            if slot.material is None:
                continue
            slot.material = slot.material.copy()
            nodes = slot.material.node_tree.nodes
            node = nodes.new("ShaderNodeTexImage")
            node.image = image
            nodes.active = node
    bpy.ops.object.select_all(action="DESELECT")
    for obj in parts:
        obj.select_set(True)
    bpy.context.view_layer.objects.active = parts[0]
    # ONE atlas for all parts: unwrap and pack in a shared multi-object edit mode (lightmap_pack in object mode packed every part
    # into its own 0..1 square, so all parts overlapped and each wall showed the others' light as blocky patches). Smart project keeps
    # flat faces together (no seam inside a wall), average_islands_scale gives every part the same texel density.
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(60), island_margin=0.0, area_weight=0.0, correct_aspect=True, scale_to_bounds=False)
    bpy.ops.uv.average_islands_scale()
    bpy.ops.uv.pack_islands(rotate=True, margin_method="FRACTION", margin=MARGIN_PX / size)
    bpy.ops.object.mode_set(mode="OBJECT")
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.samples = samples
    scene.cycles.seed = SEED
    scene.cycles.use_denoising = False
    scene.cycles.device = "CPU"
    cycles = bpy.context.preferences.addons.get("cycles")
    for backend in ("OPTIX", "CUDA", "HIP"):   # the first GPU backend that has a device; CPU otherwise (slower, same result)
        try:
            cycles.preferences.compute_device_type = backend
            cycles.preferences.get_devices()
            gpus = [d for d in cycles.preferences.devices if d.type == backend]
        except (TypeError, AttributeError):
            gpus = []
        if gpus:
            for d in cycles.preferences.devices:
                d.use = d.type == backend
            scene.cycles.device = "GPU"
            break
    scene.render.bake.use_pass_color = False
    scene.render.bake.use_pass_direct = True
    scene.render.bake.use_pass_indirect = True
    scene.render.bake.margin = 4
    bpy.ops.object.bake(type="DIFFUSE", pass_filter={"DIRECT", "INDIRECT"}, use_clear=True)
    image.filepath_raw = os.path.join(out, kind + "_lightmap.exr")   # light above 1.0 survives (a PNG would clip the pools)
    image.file_format = "OPEN_EXR"
    image.save()
    bpy.ops.export_scene.gltf(filepath=os.path.join(out, kind + "_baked.glb"), export_format="GLB", use_selection=True, export_texcoords=True, export_materials="NONE")
    json.dump({"kind": kind, "blender": list(bpy.app.version), "samples": samples, "size": size, "seed": SEED, "parts": len(parts), "lights": len(spec["lights"])},
              open(os.path.join(out, kind + "_bake.json"), "w"), indent=1)
    print("VBAKE_DONE", kind, len(parts))
    return 0


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    sys.exit(main(args))
