# Water attack animations

All three effects use Mantaflow liquid driven by hidden animated solid collision effectors. Water wall has two rounded, partly submerged palms: one creates the left wave and the other creates the right wave. The effectors and initial water volumes are hidden from renders.

- `water_power.blend`: staggered fast effectors cross a seven-meter water path, leaving a chain of crests.
- `water_attack.blend`: an angled paddle throws a broad splash forward and upward.
- `water_wall.blend`: two palms clap together through the water, then spread farther apart, producing two small moving crests and fine spray. The crests settle into the pool briefly at full spread before the next stroke.

The JSON files contain simulation dimensions, effector keyframes, camera, and export settings. `build_effects.py` builds and bakes the scenes. `build_water_wall.py` adds the wall's fluid damping, loop transition, and two moving collision bounds per frame. Silent previews are in `renders/water_attacks/` at the project root.

Flowstate plays compressed mesh sequences and small spray droplets from `water/attack_effects/`. Droplets share one small mesh and use baked transform buffers. The game does not run Blender's fluid simulation during gameplay. The water bridge sweeps the visible crest forward and applies damage and knockback at the first collision. Power, attack, counter, and pelt disappear immediately on a player, solid wall, or enemy water shield hit; the server synchronizes removal in multiplayer.

Wall playback follows its caster and keeps its 90-degree orientation. The approved hand-wave bake is stretched 5× vertically, anchored at its trimmed base; horizontal size and motion stay unchanged. Attack strength scales all three axes. Two collision shapes follow the taller visible crests each frame; clear gaps and space above the crests stay passable. Colliders disable as the crests settle, and releasing the wall disables blocking immediately before fading the visual.

## Rebuild

For the Mantaflow effects, run from the Flowstate project directory, replacing `water_power` with `water_attack` as needed:

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --threads 3 --python-exit-code 1 --python blender/water_attacks/build_effects.py -- --effect water_power --stage all --config blender/water_attacks/water_power.json

/Applications/Godot_mono.app/Contents/MacOS/Godot --headless --path . --script blender/water_attacks/import_clip.gd -- water_power /tmp/flowstate-water-attacks/water_power/export/frames.bin blender/water_attacks/water_power.json
```

Stages can be run separately: `build`, `bake`, `particles`, `export`, and `render`. `spray_sampling` and `spray_size` control the tiny droplets; the `particles` stage rebakes only spray using the existing liquid cache. Use `--stage render --frame 12` to check one frame without rendering the whole movie.

For the two hand-driven waves:

```sh
/Applications/Blender.app/Contents/MacOS/Blender --background --threads 3 --python-exit-code 1 --python blender/water_attacks/build_water_wall.py -- --stage all

/Applications/Godot_mono.app/Contents/MacOS/Godot --headless --path . --script blender/water_attacks/import_clip.gd -- water_wall /tmp/flowstate-water-attacks/water_wall/export/frames.bin blender/water_attacks/water_wall.json
```

Wall stages are `build`, `bake`, `particles`, `settle`, `export`, `preview`, and `render`, or `all`. The `settle` stage adds a brief post-bake height taper around the fully spread pause, so the real fluid shapes return to the pool without a visible loop jump. The `preview` stage shows the runtime height in Blender; export disables that preview-only stretch so the height is applied just once in Godot. To keep manual Blender edits, omit `build`; rebake if the simulation changed. The game skips simulation warm-up and plays the final 48-frame clap-and-spread cycle at 24 FPS. Collision bounds are stored in the export manifest and imported with the meshes.

All exports use Godot coordinates (+Y up, −Z forward) with the water surface at Y=0. Render staging and hidden effectors are excluded from game assets.

Completed Blender caches are kept locally in `cache/`, excluded from Git and Godot imports. Rebuilding creates temporary working caches under `/tmp/flowstate-water-attacks/`.

The current wall's completed cache is `cache/water_wall_hands/`. Earlier wall versions are preserved as `water_wall_mantaflow_*` and `water_wall_standing_blobs_*` files; the original Godot clip is `water_wall_before_two_blobs_clip.res`.
