import bpy
import json
import math
import os
import sys

def args():
    tail = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if len(tail) != 2:
        raise SystemExit("Usage: blender -b --python build_scene.py -- scene.json output.blend")
    return tail

def vec(value, fallback):
    if not isinstance(value, list) or len(value) != 3:
        return fallback
    return tuple(float(max(-10000, min(10000, x))) for x in value)

def rgba(value):
    if not isinstance(value, list) or len(value) != 4:
        return (0.35, 0.55, 0.85, 1.0)
    return tuple(float(max(0, min(1, x))) for x in value)

def main():
    source, output = args()
    with open(source, "r", encoding="utf-8") as f:
        spec = json.load(f)
    bpy.ops.object.select_all(action="SELECT")
    bpy.ops.object.delete(use_global=False)
    for datablocks in (bpy.data.meshes, bpy.data.curves, bpy.data.materials, bpy.data.cameras, bpy.data.lights):
        pass
    scene = bpy.context.scene
    collection = bpy.context.collection
    primitives = {
        "cube": bpy.ops.mesh.primitive_cube_add,
        "uv_sphere": bpy.ops.mesh.primitive_uv_sphere_add,
        "cylinder": bpy.ops.mesh.primitive_cylinder_add,
        "cone": bpy.ops.mesh.primitive_cone_add,
        "torus": bpy.ops.mesh.primitive_torus_add,
    }
    for index, item in enumerate(spec["objects"][:40]):
        kind = item.get("primitive")
        if kind not in primitives:
            continue
        location = vec(item.get("location"), (0, 0, 0))
        scale = vec(item.get("scale"), (1, 1, 1))
        rotation = vec(item.get("rotation"), (0, 0, 0))
        primitives[kind](location=location)
        obj = bpy.context.object
        obj.name = str(item.get("name") or f"Part_{index+1}")[:64]
        obj.scale = tuple(max(0.02, min(100, abs(v))) for v in scale)
        obj.rotation_euler = rotation
        mat = bpy.data.materials.new(name=f"Material_{index+1}")
        mat.diffuse_color = rgba(item.get("color"))
        mat.use_nodes = True
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if bsdf:
            bsdf.inputs["Base Color"].default_value = mat.diffuse_color
            bsdf.inputs["Metallic"].default_value = float(max(0, min(1, item.get("metallic", 0))))
            bsdf.inputs["Roughness"].default_value = float(max(0.05, min(1, item.get("roughness", 0.45))))
        obj.data.materials.append(mat)
        bevel = float(max(0, min(0.2, item.get("bevel", 0))))
        if bevel and kind in ("cube", "cylinder"):
            mod = obj.modifiers.new("Soft edges", "BEVEL")
            mod.width = bevel
            mod.segments = 3
            obj.modifiers.new("Weighted normals", "WEIGHTED_NORMAL")
    # Ground plane
    bpy.ops.mesh.primitive_plane_add(size=30, location=(0, 0, -0.08))
    ground = bpy.context.object
    ground.name = "Studio_Ground"
    ground_mat = bpy.data.materials.new("Ground_Matte")
    ground_mat.diffuse_color = (0.035, 0.055, 0.09, 1)
    ground.data.materials.append(ground_mat)
    # Camera and lighting
    bpy.ops.object.camera_add(location=(10, -14, 10))
    camera = bpy.context.object
    camera.name = "Varnix_Camera"
    direction = -camera.location
    camera.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()
    camera.data.lens = 50
    scene.camera = camera
    bpy.ops.object.light_add(type="AREA", location=(2, -6, 10))
    key = bpy.context.object
    key.name = "Key_Light"
    key.data.energy = 1800
    key.data.shape = "DISK"
    key.data.size = 8
    bpy.ops.object.light_add(type="AREA", location=(-7, 3, 6))
    fill = bpy.context.object
    fill.name = "Fill_Light"
    fill.data.energy = 900
    fill.data.size = 7
    scene.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items.keys() else "BLENDER_EEVEE"
    scene.render.resolution_x = 1200
    scene.render.resolution_y = 900
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = "PNG"
    scene.world.color = (0.08, 0.08, 0.08)
    scene.render.filepath = os.path.abspath("preview.png")
    bpy.ops.wm.save_as_mainfile(filepath=os.path.abspath(output))
    bpy.ops.render.render(write_still=True)

if __name__ == "__main__":
    main()
