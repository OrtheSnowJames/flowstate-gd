"""Keep a completed Blender bake beside its editable scene instead of in /tmp."""
import bpy
import json
from pathlib import Path
import shutil
import sys

effect = sys.argv[sys.argv.index('--') + 1]
source_dir = Path(__file__).resolve().parent
blend = source_dir / (effect + '.blend')
config = json.loads((source_dir / (effect + '.json')).read_text())
cache = source_dir / 'cache' / effect
temporary_cache = Path('/tmp/flowstate-water-attacks') / effect / 'cache'
shutil.copytree(temporary_cache, cache, dirs_exist_ok=True)
bpy.ops.wm.open_mainfile(filepath=str(blend))
domain = bpy.data.objects['Liquid Domain']
settings = domain.modifiers['Liquid simulation'].domain_settings
settings.cache_directory = '//cache/' + effect
scene = bpy.context.scene
scene.frame_set(1)
scene.frame_set(config.get('preview_frame', 14))
evaluated = domain.evaluated_get(bpy.context.evaluated_depsgraph_get())
assert len(evaluated.data.vertices) > 8, 'The relocated fluid mesh cache did not load'
notes = bpy.data.texts.get('Rebuild instructions') or bpy.data.texts.new('Rebuild instructions')
notes.clear()
notes.write('Baked Mantaflow liquid with invisible animated solid effectors and fine spray.\n'
            'The completed cache is beside this file in cache/' + effect + '.\n'
            'Rebuild with build_effects.py and the adjacent JSON configuration.\n'
            'Godot assets use baked meshes and droplet transforms, not a live fluid solve.\n\n'
            + json.dumps(config, indent=2) + '\n')
bpy.context.preferences.filepaths.save_version = 0
bpy.ops.wm.save_as_mainfile(filepath=str(blend), relative_remap=False)
print('PERSISTED_CACHE', effect, str(cache), 'vertices', len(evaluated.data.vertices))
