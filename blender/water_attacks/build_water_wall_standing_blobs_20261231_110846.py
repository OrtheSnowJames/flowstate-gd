"""Two art-directed water lobes, driven by hidden solid controls; no fluid solve."""
import argparse
import json
import math
from pathlib import Path
import struct
import subprocess
import sys

import bpy
import numpy as np
from mathutils import Vector

parser = argparse.ArgumentParser()
parser.add_argument('--stage', choices=['build', 'export', 'render', 'all'], default='all')
parser.add_argument('--frame', type=int)
args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
SOURCE = Path(__file__).resolve().parent
BLEND = SOURCE / 'water_wall.blend'
WORK = Path('/tmp/flowstate-water-attacks/water_wall')
FPS, FRAMES = 24, 48
RINGS, SEGMENTS = 20, 64
LOBE_NAMES = ['Left continuous water lobe', 'Right continuous water lobe']
DROP_NAMES = [f'Edge droplet {side} {i:02d}' for side in [-1, 1] for i in range(12)]
CONFIG = {
    'method': 'Art-directed continuous water surfaces driven by two hidden solid effectors',
    'frames': FRAMES, 'fps': FPS, 'reference_range': 0,
    'loop_start_frame': 0, 'loop_end_frame': FRAMES - 1,
    'runtime_scale': [0.45, 1.4, 0.45], 'runtime_yaw_degrees': 90,
    'preview_frame': 1, 'preview_end_frame': FRAMES,
    'generator': 'build_water_wall.py', 'components': 2,
}


def phase(frame):
    return 2 * math.pi * (frame - 1) / FRAMES


def center(side, angle):
    return Vector((0, side * (1.17 + 0.12 * math.cos(angle)), 0))


def surface(theta, phi, angle, side):
    s, c = math.sin(theta), max(0, math.cos(theta))
    width = 1.18 * s ** 0.72
    depth = 0.48 * s ** 0.78
    x = depth * math.cos(phi)
    y = width * math.sin(phi)
    x += 0.035 * math.sin(angle + theta * 2 + side * 0.4) * s
    x += 0.015 * math.sin(phi * 3 - angle) * s * c
    y += 0.035 * math.sin(angle + phi * 2 + side) * s * c
    height = 0.96 + 0.018 * math.sin(angle + side * 0.45)
    z = height * c ** 0.82 - 0.015 * (1 - c)
    z += 0.018 * math.sin(phi * 3 + angle + side * 0.8) * s * c
    return (x, y, z)


def vertices(angle, side):
    points = [surface(0, 0, angle, side)]
    for ring in range(1, RINGS + 1):
        theta = math.pi * 0.5 * ring / RINGS
        points.extend(surface(theta, 2 * math.pi * j / SEGMENTS, angle, side) for j in range(SEGMENTS))
    points.append((0, 0, -0.035))
    return points


def faces():
    result = []
    for j in range(SEGMENTS):
        result.append((0, 1 + j, 1 + (j + 1) % SEGMENTS))
    for ring in range(RINGS - 1):
        a, b = 1 + ring * SEGMENTS, 1 + (ring + 1) * SEGMENTS
        for j in range(SEGMENTS):
            n = (j + 1) % SEGMENTS
            result.append((a + j, b + j, b + n, a + n))
    bottom, start = 1 + RINGS * SEGMENTS, 1 + (RINGS - 1) * SEGMENTS
    for j in range(SEGMENTS):
        result.append((bottom, start + (j + 1) % SEGMENTS, start + j))
    return result


def material(name, color, roughness, transmission):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*color, 1)
    mat.use_nodes = True
    mat.use_raytrace_refraction = transmission > 0
    bsdf = mat.node_tree.nodes['Principled BSDF']
    bsdf.inputs['Base Color'].default_value = (*color, 1)
    bsdf.inputs['Roughness'].default_value = roughness
    bsdf.inputs['Transmission Weight'].default_value = transmission
    bsdf.inputs['IOR'].default_value = 1.333
    bsdf.inputs['Coat Weight'].default_value = 0.2
    return mat


def linear_keys(action):
    for layer in action.layers:
        for strip in layer.strips:
            for bag in strip.channelbags:
                for curve in bag.fcurves:
                    for key in curve.keyframe_points:
                        key.interpolation = 'LINEAR'


def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end, scene.render.fps = 1, FRAMES, FPS
    scene.render.engine = 'BLENDER_EEVEE'
    scene.eevee.taa_render_samples = 64
    scene.eevee.use_raytracing = True
    scene.render.resolution_x, scene.render.resolution_y = 960, 540
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = 'PNG'
    scene.world = bpy.data.worlds.new('Water studio')
    scene.world.use_nodes = True
    scene.world.node_tree.nodes['Background'].inputs['Color'].default_value = (0.13, 0.18, 0.23, 1)
    scene.world.node_tree.nodes['Background'].inputs['Strength'].default_value = 0.45

    root = bpy.data.objects.new('Runtime preview transform', None)
    scene.collection.objects.link(root)
    root.scale = (0.45, 0.45, 1.4)
    root.rotation_euler.z = math.pi / 2
    root['export_note'] = 'Preview-only Godot scale/yaw; removed when exporting raw clip.'
    water = material('Flowing water', (0.055, 0.37, 0.50), 0.11, 0.55)
    nodes, links = water.node_tree.nodes, water.node_tree.links
    texcoord = nodes.new('ShaderNodeTexCoord')
    mapping = nodes.new('ShaderNodeMapping')
    noise = nodes.new('ShaderNodeTexNoise')
    noise.inputs['Scale'].default_value = 5.0
    noise.inputs['Detail'].default_value = 2.0
    bump = nodes.new('ShaderNodeBump')
    bump.inputs['Strength'].default_value = 0.12
    bump.inputs['Distance'].default_value = 0.035
    links.new(texcoord.outputs['Generated'], mapping.inputs['Vector'])
    links.new(mapping.outputs['Vector'], noise.inputs['Vector'])
    links.new(noise.outputs['Fac'], bump.inputs['Height'])
    links.new(bump.outputs['Normal'], nodes['Principled BSDF'].inputs['Normal'])
    for frame in range(1, FRAMES + 2):
        angle = phase(frame)
        mapping.inputs['Location'].default_value = (0.14 * math.sin(angle), 0.14 * math.cos(angle), 0)
        mapping.inputs['Location'].keyframe_insert('default_value', frame=frame)

    for side, name in zip([-1, 1], LOBE_NAMES):
        bpy.ops.mesh.primitive_cube_add(size=1)
        driver = bpy.context.object
        driver.name = 'Hidden solid effector ' + ('left' if side < 0 else 'right')
        driver.dimensions = (0.9, 2.2, 0.65)
        bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        driver.parent = root
        driver.hide_render = True
        driver.display_type = 'WIRE'
        effect = driver.modifiers.new('Solid collision effector', 'FLUID')
        effect.fluid_type = 'EFFECTOR'
        effect.effector_settings.effector_type = 'COLLISION'
        driver['role'] = 'Drives its child water surface; surface shape is art-directed, not a new Mantaflow bake.'
        for frame in range(1, FRAMES + 2):
            driver.location = center(side, phase(frame))
            driver.keyframe_insert('location', frame=frame)
        linear_keys(driver.animation_data.action)
        mesh = bpy.data.meshes.new(name)
        mesh.from_pydata(vertices(0, side), [], faces())
        mesh.update()
        obj = bpy.data.objects.new(name, mesh)
        scene.collection.objects.link(obj)
        obj.parent = driver
        mesh.materials.append(water)
        for polygon in mesh.polygons:
            polygon.use_smooth = True
        obj.shape_key_add(name='Basis')
        for index in range(1, FRAMES):
            key = obj.shape_key_add(name=f'Flow phase {index:02d}')
            for vertex, co in zip(key.data, vertices(phase(index + 1), side)):
                vertex.co = co
            for frame, value in [(index, 0.0), (index + 1, 1.0), (index + 2, 0.0)]:
                key.value = value
                key.keyframe_insert('value', frame=frame)
        linear_keys(mesh.shape_keys.animation_data.action)

    drop_mat = material('Small clear edge droplets', (0.60, 0.83, 0.92), 0.09, 0.35)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1)
    prototype = bpy.context.object
    drop_mesh = prototype.data
    drop_mesh.materials.append(drop_mat)
    for polygon in drop_mesh.polygons:
        polygon.use_smooth = True
    bpy.data.objects.remove(prototype, do_unlink=True)
    for side in [-1, 1]:
        for index in range(12):
            obj = bpy.data.objects.new(f'Edge droplet {side} {index:02d}', drop_mesh)
            scene.collection.objects.link(obj)
            obj.parent = root
            radius = 0.014 + 0.004 * ((index * 7) % 5) / 4
            obj['source_radius'] = radius
            birth = index * 4 + (1 if side > 0 else 0)
            for frame in range(1, FRAMES + 2):
                age = ((frame - 1 - birth) % FRAMES)
                active = age < 10
                u = age / 10
                launch_angle = phase(frame - age)
                phi = index * 2.39996
                point = Vector(surface(0.82, phi, launch_angle, side)) + center(side, launch_angle)
                point += Vector((0.10 * math.cos(phi) * u, 0.10 * math.sin(phi) * u, 0.085 * math.sin(math.pi * u)))
                obj.location = point
                size = radius * math.sin(math.pi * u) ** 0.35 if active else 0.0
                obj.scale = (size, size, size)
                obj.hide_render = not active or size < 0.001
                obj.keyframe_insert('location', frame=frame)
                obj.keyframe_insert('scale', frame=frame)
                obj.keyframe_insert('hide_render', frame=frame)
            linear_keys(obj.animation_data.action)

    bpy.ops.mesh.primitive_plane_add(size=16, location=(0, 0, -0.022))
    pool = bpy.context.object
    pool.name = 'Preview body of water'
    pool.data.materials.append(material('Pool water', (0.06, 0.28, 0.36), 0.19, 0.25))
    bpy.ops.mesh.primitive_plane_add(size=20, location=(0, 0, -0.65))
    bpy.context.object.name = 'Pool floor'
    bpy.context.object.data.materials.append(material('Pool floor material', (0.38, 0.50, 0.57), 0.65, 0))
    camera_data = bpy.data.cameras.new('Preview camera')
    camera = bpy.data.objects.new('Preview camera', camera_data)
    scene.collection.objects.link(camera)
    camera.location = (3.0, -5.5, 2.6)
    camera.rotation_euler = (Vector((0, 0, 0.65)) - camera.location).to_track_quat('-Z', 'Y').to_euler()
    camera.data.type, camera.data.ortho_scale = 'ORTHO', 4.3
    scene.camera = camera
    for name, location, energy, size in [('Key', (2, -3, 5), 950, 4), ('Rim', (-3, 2, 4), 1200, 3), ('Fill', (3, 3, 2), 500, 4)]:
        data = bpy.data.lights.new(name, 'AREA')
        data.energy, data.shape, data.size = energy, 'DISK', size
        light = bpy.data.objects.new(name, data)
        scene.collection.objects.link(light)
        light.location = location
        light.rotation_euler = (Vector((0, 0, 0.6)) - light.location).to_track_quat('-Z', 'Y').to_euler()
    notes = bpy.data.texts.new('Water wall - surface workflow')
    notes.write('Two continuous, stable-topology water lobes with broad low-frequency flowing bulges.\n'
                'Two hidden solid effectors animate the lobe centers together and apart.\n'
                'This is an art-directed shaped surface, not a new Mantaflow simulation.\n'
                'Original Mantaflow source/config were preserved as water_wall_mantaflow_* siblings.\n'
                'The runtime preview root applies Godot scale(.45,1.4,.45) and yaw90; export removes it.\n'
                'Held loop:48frames at24fps, always fully raised, with sparse small edge droplets.\n'
                'Rebuild/export/render with build_water_wall.py.\n')
    scene.frame_set(1)
    bpy.context.preferences.filepaths.save_version = 0
    (SOURCE / 'water_wall.json').write_text(json.dumps(CONFIG, indent=2) + '\n')
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND))
    print('BUILT_TWO_LOBE_WALL', flush=True)


def export():
    directory = WORK / 'export'
    directory.mkdir(parents=True, exist_ok=True)
    scene = bpy.context.scene
    root = bpy.data.objects['Runtime preview transform']
    report = {'effect': 'water_wall', 'fps': FPS, 'frames': FRAMES, 'coordinates': '(x,z,-y)', 'method': CONFIG['method'], 'frames_data': []}
    with (directory / 'frames.bin').open('wb') as stream:
        stream.write(b'WSP1' + struct.pack('<II', FRAMES, FPS))
        for frame in range(1, FRAMES + 1):
            scene.frame_set(frame)
            depsgraph = bpy.context.evaluated_depsgraph_get()
            inverse = root.matrix_world.inverted()
            positions, normals, triangles = [], [], []
            for name in LOBE_NAMES:
                obj = bpy.data.objects[name]
                evaluated = obj.evaluated_get(depsgraph)
                mesh = evaluated.to_mesh()
                mesh.calc_loop_triangles()
                matrix = inverse @ obj.matrix_world
                normal_matrix = matrix.to_3x3().inverted().transposed()
                offset = len(positions)
                for vertex in mesh.vertices:
                    co = matrix @ vertex.co
                    normal = (normal_matrix @ vertex.normal).normalized()
                    positions.append((co.x, co.z, -co.y))
                    normals.append((normal.x, normal.z, -normal.y))
                triangles.extend((offset + t.vertices[0], offset + t.vertices[2], offset + t.vertices[1]) for t in mesh.loop_triangles)
                evaluated.to_mesh_clear()
            drops = []
            for name in DROP_NAMES:
                obj = bpy.data.objects[name]
                if obj.hide_render:
                    continue
                point = inverse @ obj.matrix_world.translation
                drops.append((point.x, point.z, -point.y, obj.scale.x))
            co = np.array(positions, dtype='<f4')
            no = np.array(normals, dtype='<f4')
            ix = np.array(triangles, dtype='<i4')
            stream.write(struct.pack('<III', len(co), len(ix), len(drops)))
            stream.write(co.tobytes()); stream.write(no.tobytes()); stream.write(ix.tobytes())
            stream.write(np.array(drops, dtype='<f4').reshape((-1, 4)).tobytes())
            report['frames_data'].append({'frame': frame, 'vertices': len(co), 'triangles': len(ix), 'spray_count': len(drops), 'minimum': co.min(axis=0).tolist(), 'maximum': co.max(axis=0).tolist()})
    report['max_spray_count'] = max(row['spray_count'] for row in report['frames_data'])
    (directory / 'manifest.json').write_text(json.dumps(report, indent=2))
    print('EXPORTED_TWO_LOBE_WALL', len(positions), len(triangles), 'max_spray', report['max_spray_count'], flush=True)


def render():
    scene = bpy.context.scene
    directory = WORK / 'two_lobe_preview_frames'
    directory.mkdir(parents=True, exist_ok=True)
    for frame in [args.frame] if args.frame else range(1, FRAMES + 1):
        scene.frame_set(frame)
        scene.render.filepath = str(directory / f'frame_{frame:04d}.png')
        bpy.ops.render.render(write_still=True)
        print('RENDERED', frame, flush=True)
    if args.frame:
        return
    movie = SOURCE.parents[1] / 'renders/water_attacks/water_wall.mp4'
    subprocess.run(['/opt/homebrew/bin/ffmpeg', '-y', '-hide_banner', '-loglevel', 'error', '-framerate', str(FPS), '-i', str(directory / 'frame_%04d.png'), '-an', '-c:v', 'libx264', '-crf', '19', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', str(movie)], check=True)
    scene.frame_set(1)
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND))
    print('MOVIE', movie, flush=True)


if args.stage in ['build', 'all']:
    build()
else:
    bpy.ops.wm.open_mainfile(filepath=str(BLEND))
if args.stage in ['export', 'all']:
    export()
if args.stage in ['render', 'all']:
    render()
