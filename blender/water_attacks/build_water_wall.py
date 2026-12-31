"""Bake two hand-driven liquid waves using the shared Mantaflow pipeline."""
import argparse
import json
from pathlib import Path
import runpy
import shutil
import struct
import subprocess
import sys

import bpy
import numpy as np

parser = argparse.ArgumentParser()
parser.add_argument('--stage', choices=['build', 'bake', 'particles', 'settle', 'preview', 'export', 'render', 'all'], default='all')
parser.add_argument('--frame', type=int)
args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:])
SOURCE = Path(__file__).resolve().parent
CONFIG = SOURCE / 'water_wall.json'
BLEND = SOURCE / 'water_wall.blend'
EXPORT = Path('/tmp/flowstate-water-attacks/water_wall/export')
config = json.loads(CONFIG.read_text())


def settle_factor(frame):
    phase = (frame - 1 - config['loop_start_frame']) % 48
    t = min(1.0, phase / 6, (48 - phase) / 6)
    return t * t * (3 - 2 * t)


def shared(stage):
    @bpy.app.handlers.persistent
    def configure_loaded_preview(_):
        domain = bpy.data.objects.get('Liquid Domain')
        modifier = domain.modifiers.get('Runtime height preview only') if domain else None
        if modifier:
            modifier.show_viewport = modifier.show_render = stage == 'render'

    sys.argv = [str(SOURCE / 'build_effects.py'), '--', '--effect', 'water_wall', '--stage', stage, '--config', str(CONFIG)]
    if args.frame:
        sys.argv += ['--frame', str(args.frame)]
    if stage == 'render' and not args.frame:
        sys.argv += ['--no-encode']
    bpy.app.handlers.load_post.append(configure_loaded_preview)
    try:
        runpy.run_path(str(SOURCE / 'build_effects.py'), run_name='__main__')
    finally:
        bpy.app.handlers.load_post.remove(configure_loaded_preview)


def configure_hands():
    domain = bpy.data.objects['Liquid Domain']
    settings = domain.modifiers['Liquid simulation'].domain_settings
    settings.flip_ratio = config['flip_ratio']
    settings.mesh_smoothen_pos = 3
    settings.mesh_smoothen_neg = 3
    settings.mesh_particle_radius = 1.6
    polish = domain.modifiers['Surface polish']
    polish.factor, polish.iterations = 0.55, 3
    notes = bpy.data.texts['Rebuild instructions']
    notes.clear()
    notes.write('Real Mantaflow liquid, with PIC damping and two hidden rounded palm collision effectors.\n'
                'The palms move laterally together and then apart through a body of water.\n'
                'Geometry is exported in meters, Godot(x,z,-y); runtime scale comes from water_wall.json.\n'
                'Rebuild: Blender --background --python build_water_wall.py -- --stage all\n'
                'Configuration: water_wall.json. Original standing-blob source preserved separately.\n')
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND))


def height_preview():
    """Show the runtime height and spray without changing the raw liquid cache/export."""
    domain = bpy.data.objects['Liquid Domain']
    name = 'Runtime height preview only'
    previous = domain.modifiers.get(name)
    if previous:
        domain.modifiers.remove(previous)
    group = bpy.data.node_groups.new(name, 'GeometryNodeTree')
    group.interface.new_socket(name='Geometry', in_out='INPUT', socket_type='NodeSocketGeometry')
    group.interface.new_socket(name='Geometry', in_out='OUTPUT', socket_type='NodeSocketGeometry')
    nodes, links = group.nodes, group.links
    source, output = nodes.new('NodeGroupInput'), nodes.new('NodeGroupOutput')
    transform = nodes.new('GeometryNodeTransform')
    scale = config['runtime_scale'][1]
    waterline = (config['surface_cut'] - domain.location.z) / domain.scale.z
    transform.inputs['Scale'].default_value = (1, 1, scale)
    transform.inputs['Translation'].default_value = (0, 0, (1-scale)*waterline)
    links.new(source.outputs['Geometry'], transform.inputs['Geometry'])
    links.new(transform.outputs['Geometry'], output.inputs['Geometry'])
    modifier = domain.modifiers.new(name, 'NODES')
    modifier.node_group = group
    # Render the already exported sparse spray with the same runtime transform.
    # The actual cached particle system remains available to the raw exporter.
    for system in domain.particle_systems:
        if system.settings.type == 'SPRAY':
            system.settings.render_type = 'NONE'
    for obj in list(bpy.data.objects):
        if obj.name.startswith('Runtime preview spray '):
            bpy.data.objects.remove(obj, do_unlink=True)
    droplets = []
    with (EXPORT / 'frames.bin').open('rb') as stream:
        stream.read(4)
        frames, _ = struct.unpack('<II', stream.read(8))
        for _ in range(frames):
            n, t, d = struct.unpack('<III', stream.read(12))
            stream.seek(n*24 + t*12, 1)
            droplets.append(np.frombuffer(stream.read(d*16), dtype='<f4').reshape((-1, 4)))
    mesh = bpy.data.objects['Tiny spray droplet'].data
    for index in range(max(map(len, droplets))):
        obj = bpy.data.objects.new(f'Runtime preview spray {index:03d}', mesh)
        bpy.context.scene.collection.objects.link(obj)
        obj['preview_only'] = True
        for frame, drops in enumerate(droplets, 1):
            active = index < len(drops)
            x, y, z, radius = drops[index] if active else (0, 0, 0, 0)
            obj.location = (float(x), -float(z), config['surface_cut'] + (float(y)-config['surface_cut'])*scale)
            obj.scale = (float(radius), float(radius), float(radius)*scale)
            obj.hide_render = not active
            obj.keyframe_insert('location', frame=frame)
            obj.keyframe_insert('scale', frame=frame)
            obj.keyframe_insert('hide_render', frame=frame)
    material = bpy.data.materials['Glossy cyan water']
    mix = material.node_tree.nodes.get('Hide submerged simulation boundary')
    if mix:
        mix.inputs[0].links[0].from_node.inputs[1].default_value = config['surface_cut']
    bpy.data.texts['Rebuild instructions'].write('\nRuntime height preview is 5x vertically; the exporter disables that modifier.\n')
    bpy.context.scene.frame_set(config['preview_frame'])
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND))


def settle_transition():
    """Lower the actual cached crests into the pool briefly around the wrap."""
    domain = bpy.data.objects['Liquid Domain']
    previous = domain.modifiers.get('Loop settle transition')
    if previous:
        domain.modifiers.remove(previous)
    group = bpy.data.node_groups.new('Water crest settle transition', 'GeometryNodeTree')
    group.interface.new_socket(name='Geometry', in_out='INPUT', socket_type='NodeSocketGeometry')
    group.interface.new_socket(name='Geometry', in_out='OUTPUT', socket_type='NodeSocketGeometry')
    nodes, links = group.nodes, group.links
    source, output = nodes.new('NodeGroupInput'), nodes.new('NodeGroupOutput')
    position, xyz = nodes.new('GeometryNodeInputPosition'), nodes.new('ShaderNodeSeparateXYZ')
    height = nodes.new('ShaderNodeMath'); height.operation = 'SUBTRACT'
    height.inputs[1].default_value = -domain.location.z / domain.scale.z
    positive = nodes.new('ShaderNodeMath'); positive.operation = 'MAXIMUM'
    positive.inputs[1].default_value = 0
    scale = nodes.new('ShaderNodeMath'); scale.operation = 'MULTIPLY'
    offset = nodes.new('ShaderNodeCombineXYZ')
    deform = nodes.new('GeometryNodeSetPosition')
    links.new(source.outputs['Geometry'], deform.inputs['Geometry'])
    links.new(position.outputs['Position'], xyz.inputs[0])
    links.new(xyz.outputs['Z'], height.inputs[0])
    links.new(height.outputs[0], positive.inputs[0])
    links.new(positive.outputs[0], scale.inputs[0])
    links.new(scale.outputs[0], offset.inputs['Z'])
    links.new(offset.outputs[0], deform.inputs['Offset'])
    links.new(deform.outputs['Geometry'], output.inputs['Geometry'])
    for frame in range(1, config['frames'] + 1):
        scale.inputs[1].default_value = settle_factor(frame) - 1
        scale.inputs[1].keyframe_insert('default_value', frame=frame)
        for system in domain.particle_systems:
            if system.settings.type == 'SPRAY':
                system.settings.particle_size = config['spray_size'] * settle_factor(frame)
                system.settings.keyframe_insert('particle_size', frame=frame)
    modifier = domain.modifiers.new('Loop settle transition', 'NODES')
    modifier.node_group = group
    bpy.data.texts['Rebuild instructions'].write('\nA six-frame post-bake crest/spray settling transition conceals the cycle boundary.\n')
    bpy.context.scene.frame_set(config['preview_frame'])
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND))


def collision_bounds():
    """Two bounds per frame: negative then positive local Godot Z; liquid only."""
    manifest_path = EXPORT / 'manifest.json'
    manifest = json.loads(manifest_path.read_text())
    bounds = []
    output = bytearray(b'WSP1' + struct.pack('<II', config['frames'], config['fps']))
    with (EXPORT / 'frames.bin').open('rb') as stream:
        if stream.read(4) != b'WSP1':
            raise ValueError('Unexpected clip format')
        frames, fps = struct.unpack('<II', stream.read(8))
        for frame in range(frames):
            n, t, d = struct.unpack('<III', stream.read(12))
            position_bytes = stream.read(n * 12)
            positions = np.frombuffer(position_bytes, dtype='<f4').reshape((-1, 3))
            mesh_bytes = stream.read(n * 12 + t * 12)
            drops = np.frombuffer(stream.read(d * 16), dtype='<f4').reshape((-1, 4)).copy()
            factor = settle_factor(frame + 1)
            drops[:, 3] = np.minimum(drops[:, 3], config['spray_size'] * factor)
            drops = drops[drops[:, 3] >= 0.001]
            output += struct.pack('<III', n, t, len(drops)) + position_bytes + mesh_bytes + drops.tobytes()
            manifest['frames_data'][frame]['spray_count'] = len(drops)
            for sign in [-1, 1]:
                hand = config['effectors'][1 if sign < 0 else 0]['keys'][frame]['location']
                near_hand = ((positions[:, 2] * sign >= 0)
                             & (np.abs(positions[:, 2] + hand[1]) < 0.42)
                             & (np.abs(positions[:, 0] - hand[0]) < 0.42))
                points = positions[near_hand]
                if len(points):
                    points = points[points[:, 1] >= max(0.03, float(points[:, 1].max()) * 0.5)]
                if len(points) and points[:, 1].max() >= 0.04:
                    low, high = points.min(axis=0), points.max(axis=0)
                    low[1] = 0
                    bounds.append([*low.tolist(), *high.tolist()])
                else:
                    bounds.append([0.0] * 6)
    manifest['collision_bounds'] = bounds
    manifest['collision_bounds_order'] = 'frame-major: negative Godot Z, positive Godot Z; minxyz,maxxyz; zero means inactive'
    manifest['method'] = config['method']
    manifest['loop_transition'] = 'Six-frame crest-height and spray-size taper at the fully spread pause'
    manifest['max_spray_count'] = max(row['spray_count'] for row in manifest['frames_data'])
    (EXPORT / 'frames.bin').write_bytes(output)
    manifest_path.write_text(json.dumps(manifest, indent=2) + '\n')
    print('EXPORTED_TWO_HAND_COLLISION_BOUNDS', len(bounds), flush=True)


def encode_preview():
    start = config.get('preview_start_frame', 1)
    end = config.get('preview_end_frame', config['frames'])
    movie = SOURCE.parents[1] / 'renders/water_attacks/water_wall.mp4'
    subprocess.run(['/opt/homebrew/bin/ffmpeg', '-y', '-hide_banner', '-loglevel', 'error',
                    '-framerate', str(config['fps']), '-start_number', str(start), '-i',
                    str(EXPORT.parent / 'preview_frames/frame_%04d.png'), '-frames:v', str(end-start+1),
                    '-an', '-vf', 'hqdn3d=2:2:4:4', '-c:v', 'libx264', '-crf', '19',
                    '-pix_fmt', 'yuv420p', '-movflags', '+faststart', str(movie)], check=True)
    bpy.context.scene.frame_set(config['preview_frame'])
    bpy.context.preferences.filepaths.save_version = 0
    cache = Path(config['cache_directory'])
    target = SOURCE / 'cache/water_wall_hands'
    if cache.is_absolute() and cache.exists():
        shutil.move(str(cache), str(target))
    config['cache_directory'] = '//cache/water_wall_hands'
    CONFIG.write_text(json.dumps(config, indent=2) + '\n')
    bpy.data.objects['Liquid Domain'].modifiers['Liquid simulation'].domain_settings.cache_directory = config['cache_directory']
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND))
    print('MOVIE', movie, flush=True)


for stage in ['build', 'bake', 'settle', 'export', 'preview', 'render'] if args.stage == 'all' else [args.stage]:
    if stage == 'settle':
        bpy.ops.wm.open_mainfile(filepath=str(BLEND))
        settle_transition()
        continue
    if stage == 'preview':
        bpy.ops.wm.open_mainfile(filepath=str(BLEND))
        height_preview()
        continue
    shared(stage)
    if stage == 'build':
        configure_hands()
    if stage == 'export':
        collision_bounds()
    if stage == 'render' and not args.frame:
        encode_preview()
