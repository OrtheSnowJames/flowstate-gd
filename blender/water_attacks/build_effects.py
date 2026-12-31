"""Bake Blender liquid attacks, export Godot frame meshes, and render previews."""
import argparse
import bmesh
import bpy
import json
import math
import numpy as np
from pathlib import Path
import struct
import subprocess
import sys
from mathutils import Vector

parser = argparse.ArgumentParser()
parser.add_argument('--effect', choices=['water_power', 'water_attack', 'water_wall'], required=True)
parser.add_argument('--stage', choices=['build', 'bake', 'particles', 'export', 'render', 'all'], default='all')
parser.add_argument('--config', required=True)
parser.add_argument('--frame', type=int, help='Render one inspection frame instead of the full preview')
parser.add_argument('--no-encode', action='store_true', help='Render frames without encoding or saving the Blender scene')
args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
config = json.loads(Path(args.config).read_text())
source_dir = Path(__file__).resolve().parent
work = Path('/tmp/flowstate-water-attacks') / args.effect
work.mkdir(parents=True, exist_ok=True)
blend = source_dir / (args.effect + '.blend')
frames = int(config.get('frames', 48))
fps = int(config.get('fps', 24))
surface = float(config.get('surface_z', 0.0))


def cube(name, location, size):
    bpy.ops.mesh.primitive_cube_add(size=1, location=location)
    obj = bpy.context.object
    obj.name = name
    obj.dimensions = size
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    return obj


def material(name, color, roughness, transmission=0.0):
    mat = bpy.data.materials.new(name)
    mat.diffuse_color = (*color, 1)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get('Principled BSDF')
    bsdf.inputs['Base Color'].default_value = (*color, 1)
    bsdf.inputs['Roughness'].default_value = roughness
    bsdf.inputs['Transmission Weight'].default_value = transmission
    bsdf.inputs['IOR'].default_value = 1.333
    bsdf.inputs['Coat Weight'].default_value = 0.25 if transmission else 0.0
    mat.use_raytrace_refraction = transmission > 0.0
    return mat


def configure_spray_appearance(domain):
    for system in domain.particle_systems:
        if system.settings.type == 'SPRAY':
            system.settings.particle_size = config.get('spray_size', 0.02)
            system.settings.size_random = 0.55
    for modifier in domain.modifiers:
        if modifier.type == 'PARTICLE_SYSTEM':
            modifier.show_viewport = modifier.particle_system.settings.type == 'SPRAY'
            modifier.show_render = modifier.particle_system.settings.type == 'SPRAY'


def build():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end = 1, frames
    scene.render.fps = fps
    scene.render.engine = 'BLENDER_EEVEE'
    scene.render.resolution_x, scene.render.resolution_y = 960, 540
    scene.render.resolution_percentage = 100
    scene.render.image_settings.file_format = 'PNG'
    scene.world = bpy.data.worlds.new('Water studio')
    scene.world.use_nodes = True
    scene.world.node_tree.nodes['Background'].inputs['Color'].default_value = (0.16, 0.21, 0.27, 1)
    scene.world.node_tree.nodes['Background'].inputs['Strength'].default_value = 0.55
    water = material('Glossy cyan water', (0.065, 0.39, 0.55), 0.13, 0.55)
    domain = cube('Liquid Domain', **config['domain'])
    for polygon in domain.data.polygons:
        polygon.use_smooth = True
    domain.data.materials.append(water)
    mod = domain.modifiers.new('Liquid simulation', 'FLUID')
    mod.fluid_type = 'DOMAIN'
    ds = mod.domain_settings
    ds.domain_type = 'LIQUID'
    ds.cache_directory = config.get('cache_directory', str(work / 'cache'))
    ds.cache_type = 'MODULAR'
    ds.cache_resumable = True
    ds.cache_frame_start, ds.cache_frame_end = 1, frames
    ds.resolution_max = int(config.get('resolution', 72))
    ds.simulation_method = 'FLIP'
    ds.flip_ratio = 0.95
    ds.time_scale = float(config.get('time_scale', 1.0))
    ds.timesteps_min, ds.timesteps_max = 2, 12
    ds.cfl_condition = 1.0
    ds.use_mesh = True
    ds.mesh_scale = int(config.get('mesh_scale', 2))
    ds.mesh_particle_radius = 1.5
    ds.mesh_smoothen_pos, ds.mesh_smoothen_neg = 1, 1
    for side in ['front', 'back', 'left', 'right', 'bottom']:
        setattr(ds, 'use_collision_border_' + side, True)
    ds.use_collision_border_top = False
    ds.use_spray_particles = True
    ds.use_bubble_particles = False
    ds.use_foam_particles = False
    ds.sndparticle_combined_export = 'OFF'
    ds.sndparticle_potential_min_wavecrest = 0.15
    ds.sndparticle_potential_max_wavecrest = 1.2
    ds.sndparticle_potential_min_trappedair = 5.0
    ds.sndparticle_potential_max_trappedair = 10.0
    ds.sndparticle_sampling_wavecrest = config.get('spray_sampling', 35)
    ds.sndparticle_sampling_trappedair = 0
    ds.sndparticle_potential_min_energy = 0.05
    ds.sndparticle_potential_max_energy = 0.8
    ds.sndparticle_life_min = 0.4
    ds.sndparticle_life_max = 1.2
    ds.sndparticle_boundary = 'DELETE'
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1, radius=1, location=(100, 100, -100))
    droplet = bpy.context.object
    droplet.name = 'Tiny spray droplet'
    droplet.data.materials.append(material('Bright spray water', (0.53, 0.78, 0.88), 0.08, 0.25))
    for polygon in droplet.data.polygons:
        polygon.use_smooth = True
    for system in domain.particle_systems:
        if system.settings.type == 'SPRAY':
            system.settings.render_type = 'OBJECT'
            system.settings.instance_object = droplet
    configure_spray_appearance(domain)
    polish = domain.modifiers.new('Surface polish', 'SMOOTH')
    polish.factor, polish.iterations = 0.4, 2
    pool = cube('Initial water volume', **config['pool'])
    pool.hide_render = True
    pool.display_type = 'WIRE'
    flow = pool.modifiers.new('Initial liquid', 'FLUID')
    flow.fluid_type = 'FLOW'
    flow.flow_settings.flow_type = 'LIQUID'
    flow.flow_settings.flow_behavior = 'GEOMETRY'
    for definition in config['effectors']:
        location = definition['keys'][0]['location']
        if definition.get('shape', 'cube') == 'sphere':
            bpy.ops.mesh.primitive_uv_sphere_add(segments=24, ring_count=12,
                radius=definition.get('radius', 0.5), location=location)
            obj = bpy.context.object
            obj.name = definition['name']
            if 'size' in definition:
                obj.dimensions = definition['size']
                bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
        else:
            obj = cube(definition['name'], location, definition['size'])
        obj.hide_render = True
        obj.display_type = 'WIRE'
        effect = obj.modifiers.new('Invisible solid effector', 'FLUID')
        effect.fluid_type = 'EFFECTOR'
        effect.effector_settings.effector_type = 'COLLISION'
        effect.effector_settings.subframes = definition.get('subframes', 4)
        effect.effector_settings.velocity_factor = definition.get('velocity_factor', 1.0)
        effect.effector_settings.surface_distance = 0.5
        for key in definition['keys']:
            obj.location = key['location']
            obj.keyframe_insert(data_path='location', frame=key['frame'])
            if 'rotation' in key:
                obj.rotation_euler = [math.radians(v) for v in key['rotation']]
                obj.keyframe_insert(data_path='rotation_euler', frame=key['frame'])
        for layer in obj.animation_data.action.layers:
            for strip in layer.strips:
                for bag in strip.channelbags:
                    for curve in bag.fcurves:
                        for key in curve.keyframe_points:
                            key.interpolation = 'LINEAR'
    size = config['domain']['size']
    center = config['domain']['location']
    bottom = center[2] - size[2] / 2
    floor = cube('Pool floor', (center[0], center[1], bottom - 0.15), (size[0] + 8, size[1] + 8, 0.25))
    floor.data.materials.append(material('Pale tiled floor', (0.45, 0.59, 0.65), 0.65))
    camera_data = bpy.data.cameras.new('Preview camera')
    camera = bpy.data.objects.new('Preview camera', camera_data)
    scene.collection.objects.link(camera)
    camera.location = config['camera']['location']
    target = Vector(config['camera']['target'])
    camera.rotation_euler = (target - camera.location).to_track_quat('-Z', 'Y').to_euler()
    camera_data.type = 'ORTHO'
    camera_data.ortho_scale = config['camera']['ortho_scale']
    scene.camera = camera
    for name, offset, energy, light_size in [('Key', (3, -4, 7), 1900, 6), ('Rim', (-4, 3, 5), 2300, 5), ('Fill', (4, 4, 3), 900, 4)]:
        light_data = bpy.data.lights.new(name, 'AREA')
        light_data.energy, light_data.shape, light_data.size = energy, 'DISK', light_size
        light = bpy.data.objects.new(name, light_data)
        scene.collection.objects.link(light)
        light.location = target + Vector(offset)
        light.rotation_euler = (target - light.location).to_track_quat('-Z', 'Y').to_euler()
    notes = bpy.data.texts.new('Rebuild instructions')
    notes.write('Actual Mantaflow FLIP liquid driven by invisible animated solid effectors.\n'
                'Source configuration:\n' + json.dumps(config, indent=2) + '\n'
                'Caches are external in ' + ds.cache_directory + '.\n'
                'Rebuild with build_effects.py --effect ' + args.effect + ' --stage all --config CONFIG.json\n')
    bpy.context.view_layer.objects.active = domain
    for obj in bpy.context.selected_objects:
        obj.select_set(False)
    domain.select_set(True)
    scene.frame_set(1)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(blend))
    print('BUILT', args.effect, flush=True)


def bake():
    domain = bpy.data.objects['Liquid Domain']
    bpy.context.view_layer.objects.active = domain
    for obj in bpy.context.selected_objects:
        obj.select_set(False)
    domain.select_set(True)
    bpy.context.scene.frame_set(1)
    print('BAKING', args.effect, flush=True)
    for operation in [bpy.ops.fluid.bake_data, bpy.ops.fluid.bake_mesh, bpy.ops.fluid.bake_particles]:
        result = operation()
        print('BAKE_STAGE', operation.idname(), result, flush=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(blend))
    print('BAKED', args.effect, result, flush=True)


def rebake_particles():
    domain = bpy.data.objects['Liquid Domain']
    bpy.context.view_layer.objects.active = domain
    domain.select_set(True)
    ds = domain.modifiers['Liquid simulation'].domain_settings
    bpy.ops.fluid.free_particles()
    ds.sndparticle_sampling_wavecrest = config.get('spray_sampling', 35)
    configure_spray_appearance(domain)
    bpy.context.scene.frame_set(1)
    result = bpy.ops.fluid.bake_particles()
    bpy.ops.wm.save_as_mainfile(filepath=str(blend))
    print('PARTICLES_REBAKED', result, flush=True)


def export():
    directory = work / 'export'
    directory.mkdir(exist_ok=True)
    scene = bpy.context.scene
    domain = bpy.data.objects['Liquid Domain']
    configure_spray_appearance(domain)
    target = int(config.get('target_triangles', 10000))
    cutoff = surface + float(config.get('surface_cut', -0.03))
    report = {'effect': args.effect, 'fps': fps, 'frames': frames, 'coordinates': '(x,z-surface,-y)', 'frames_data': []}
    with (directory / 'frames.bin').open('wb') as out:
        out.write(b'WSP1' + struct.pack('<II', frames, fps))
        for frame in range(1, frames + 1):
            scene.frame_set(frame)
            evaluated = domain.evaluated_get(bpy.context.evaluated_depsgraph_get())
            bm = bmesh.new()
            bm.from_mesh(evaluated.data)
            bm.transform(domain.matrix_world)
            bmesh.ops.bisect_plane(bm, geom=list(bm.verts) + list(bm.edges) + list(bm.faces),
                dist=0.000001, plane_co=(0, 0, cutoff), plane_no=(0, 0, 1), clear_inner=True, clear_outer=False)
            if 'forward_range' in config:
                for y, normal_y in [(0, 1), (config['forward_range'], -1)]:
                    bmesh.ops.bisect_plane(bm, geom=list(bm.verts) + list(bm.edges) + list(bm.faces),
                        dist=0.000001, plane_co=(0, y, 0), plane_no=(0, normal_y, 0), clear_inner=True, clear_outer=False)
            bm.normal_update()
            mesh = bpy.data.meshes.new('Export frame')
            bm.to_mesh(mesh)
            bm.free()
            mesh.update()
            mesh.calc_loop_triangles()
            obj = bpy.data.objects.new('Export frame', mesh)
            scene.collection.objects.link(obj)
            if len(mesh.loop_triangles) > target:
                decimate = obj.modifiers.new('Game mesh budget', 'DECIMATE')
                decimate.ratio = target / len(mesh.loop_triangles)
                decimate.use_collapse_triangulate = True
            bpy.context.view_layer.update()
            obj_eval = obj.evaluated_get(bpy.context.evaluated_depsgraph_get())
            result = obj_eval.to_mesh()
            result.calc_loop_triangles()
            n, t = len(result.vertices), len(result.loop_triangles)
            co, normal = np.empty(n * 3, dtype=np.float32), np.empty(n * 3, dtype=np.float32)
            indices = np.empty(t * 3, dtype=np.int32)
            result.vertices.foreach_get('co', co)
            result.vertices.foreach_get('normal', normal)
            result.loop_triangles.foreach_get('vertices', indices)
            co, normal, indices = co.reshape((-1, 3)), normal.reshape((-1, 3)), indices.reshape((-1, 3))
            positions = np.column_stack((co[:, 0], co[:, 2] - surface, -co[:, 1])).astype('<f4')
            normals = np.column_stack((normal[:, 0], normal[:, 2], -normal[:, 1])).astype('<f4')
            spray = []
            for system in evaluated.particle_systems:
                if system.settings.type != 'SPRAY':
                    continue
                for particle in system.particles:
                    if particle.alive_state != 'ALIVE' or particle.location.z <= surface + 0.03:
                        continue
                    if 'forward_range' in config and not 0 <= particle.location.y <= config['forward_range']:
                        continue
                    radius = min(0.05, max(0.005, particle.size))
                    spray.append((particle.location.x, particle.location.z - surface, -particle.location.y, radius))
            limit = int(config.get('max_spray_count', 1000))
            if len(spray) > limit:
                spray = [spray[i] for i in np.linspace(0, len(spray) - 1, limit, dtype=int)]
            droplets = np.array(spray, dtype='<f4').reshape((-1, 4))
            out.write(struct.pack('<III', n, t, len(droplets)))
            out.write(positions.tobytes())
            out.write(normals.tobytes())
            out.write(indices[:, [0, 2, 1]].astype('<i4').tobytes())
            out.write(droplets.tobytes())
            row = {'frame': frame, 'vertices': n, 'triangles': t, 'spray_count': len(droplets)}
            if n:
                row.update(minimum=positions.min(axis=0).tolist(), maximum=positions.max(axis=0).tolist())
            report['frames_data'].append(row)
            obj_eval.to_mesh_clear()
            bpy.data.objects.remove(obj, do_unlink=True)
            bpy.data.meshes.remove(mesh)
            print('EXPORTED', frame, n, t, 'spray', len(droplets), flush=True)
    report['max_spray_count'] = max(row['spray_count'] for row in report['frames_data'])
    (directory / 'manifest.json').write_text(json.dumps(report, indent=2))


def render():
    scene = bpy.context.scene
    configure_spray_appearance(bpy.data.objects['Liquid Domain'])
    scene.camera.location = config['camera']['location']
    scene.camera.rotation_euler = (Vector(config['camera']['target']) - scene.camera.location).to_track_quat('-Z', 'Y').to_euler()
    scene.camera.data.ortho_scale = config['camera']['ortho_scale']
    scene.render.engine = 'BLENDER_EEVEE'
    scene.eevee.taa_render_samples = int(config.get('render_samples', 32))
    scene.eevee.use_raytracing = True
    water_material = bpy.data.materials['Glossy cyan water']
    water_material.use_raytrace_refraction = True
    if 'Preview water surface' not in bpy.data.objects:
        plane_material = water_material.copy()
        plane_material.name = 'Continuous preview water'
        plane_material.node_tree.links.new(plane_material.node_tree.nodes['Principled BSDF'].outputs['BSDF'],
            plane_material.node_tree.nodes['Material Output'].inputs['Surface'])
        bpy.ops.mesh.primitive_plane_add(size=1, location=(config['domain']['location'][0], config['domain']['location'][1], surface - 0.015))
        plane = bpy.context.object
        plane.name = 'Preview water surface'
        plane.scale = (config['domain']['size'][0] + 8, config['domain']['size'][1] + 8, 1)
        plane.data.materials.append(plane_material)
    # Hide the simulation tank's submerged sides; only the disturbed water rises
    # through the continuous preview surface. This never changes the baked fluid.
    nodes, links = water_material.node_tree.nodes, water_material.node_tree.links
    if 'Hide submerged simulation boundary' not in nodes:
        geometry = nodes.new('ShaderNodeNewGeometry')
        separate = nodes.new('ShaderNodeSeparateXYZ')
        below = nodes.new('ShaderNodeMath')
        below.operation = 'LESS_THAN'
        below.inputs[1].default_value = surface + float(config.get('surface_cut', -0.03))
        transparent = nodes.new('ShaderNodeBsdfTransparent')
        mix = nodes.new('ShaderNodeMixShader')
        mix.name = 'Hide submerged simulation boundary'
        links.new(geometry.outputs['Position'], separate.inputs[0])
        links.new(separate.outputs['Z'], below.inputs[0])
        links.new(below.outputs[0], mix.inputs[0])
        links.new(nodes['Principled BSDF'].outputs['BSDF'], mix.inputs[1])
        links.new(transparent.outputs[0], mix.inputs[2])
        links.new(mix.outputs[0], nodes['Material Output'].inputs['Surface'])
    for polygon in bpy.data.objects['Liquid Domain'].data.polygons:
        polygon.use_smooth = True
    scene.render.film_transparent = False
    directory = work / 'preview_frames'
    directory.mkdir(exist_ok=True)
    preview_end = min(frames, int(config.get('preview_end_frame', frames)))
    preview_start = int(config.get('preview_start_frame', 1))
    render_frames = [args.frame] if args.frame else range(preview_start, preview_end + 1)
    for frame in render_frames:
        scene.frame_set(frame)
        scene.render.filepath = str(directory / ('frame_%04d.png' % frame))
        bpy.ops.render.render(write_still=True)
        print('RENDERED', frame, flush=True)
    if args.frame or args.no_encode:
        return
    output = source_dir.parents[1] / 'renders' / 'water_attacks'
    output.mkdir(parents=True, exist_ok=True)
    movie = output / (args.effect + '.mp4')
    subprocess.run(['/opt/homebrew/bin/ffmpeg', '-y', '-hide_banner', '-loglevel', 'error',
        '-framerate', str(fps), '-start_number', str(preview_start),
        '-i', str(directory / 'frame_%04d.png'), '-frames:v', str(preview_end - preview_start + 1), '-an',
        '-vf', 'hqdn3d=2:2:4:4',
        '-c:v', 'libx264', '-crf', '19', '-pix_fmt', 'yuv420p', '-movflags', '+faststart', str(movie)], check=True)
    scene.frame_set(config.get('preview_frame', min(14, frames)))
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=str(blend))
    print('MOVIE', str(movie), flush=True)


if args.stage in ['build', 'all']:
    build()
else:
    bpy.ops.wm.open_mainfile(filepath=str(blend))
if args.stage in ['bake', 'all']:
    bake()
if args.stage == 'particles':
    rebake_particles()
if args.stage in ['export', 'all']:
    export()
if args.stage in ['render', 'all']:
    render()
