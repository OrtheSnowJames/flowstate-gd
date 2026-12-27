# Baked water splash

This is the Blender crown and detached spray exported as a reusable Godot 4.6 3D effect. The liquid changes topology, so playback swaps baked meshes instead of using skeletal animation or blend shapes. Droplets use recorded transforms in a MultiMesh.

The clip contains 64 frames at 24 FPS: **2.6666667 seconds** at the default playback speed. Runtime playback does not simulate fluid or rebuild geometry. Meshes and materials are shared between instances; each instance has its own spray transform buffer and animation playback.

## Add the effect

Instantiate `res://water/baked_splash/baked_splash.tscn`, position its origin at the impact point on your water surface, and call `play()`:

```gdscript
const BakedSplash = preload("res://water/baked_splash/baked_splash.tscn")

func spawn_splash(impact_position: Vector3) -> void:
	var splash := BakedSplash.instantiate()
	add_child(splash)
	splash.global_position = impact_position
	splash.finished.connect(splash.queue_free)
	splash.play()
```

The origin is at the original pool's waterline, with Godot's Y axis pointing up. The static pool and floor are removed; the asset includes the animated splash and droplets. Place it over your own water surface. Scaling the root scales the entire effect.

## Playback and inspection

- `autoplay`: plays once on entering the scene tree; defaults to false. The editor never autoplays it.
- `loop`: chooses the looping animation when `play()` is called. The impact resets at the loop boundary; it is not a seamless fluid loop.
- `playback_speed`: 1.0 preserves the Blender clip's timing. A value of 2.0 halves the duration.
- `duration`: an alternative way to set playback speed, in seconds. Its default is 64/24 seconds.
- `hide_on_finish`: hides a completed one-shot effect; defaults to true. `finished` is emitted once on completion. Loops do not emit it.
- `stop()`: stops, rewinds, and hides the effect at runtime without emitting `finished`.
- `play_impact(duration_seconds = 0.8)`: plays the impact and splash as a one-shot in the requested duration, starting at index 9 (Blender frame 10) so a hit does not spawn the pre-impact falling drop. This ignores `loop`.
- `seek_frame(index)`: stops playback and shows a selected frame. Indices are **0-based**: index 0 is Blender frame 1, and index 31 is Blender frame 32.

The `AnimationPlayer` contains `splash` and `splash_loop`. You can also scrub its discrete `frame` track in the editor. Independent playback is supported for multiple instances. The optional `_follow` reference matches the existing project's splash API and follows another Node3D horizontally during playback.

## Appearance and performance

The crown uses Poolk's ocean palette, opacity, foam, caustics, and shimmer. Its shader preserves the baked shape and curved normals instead of adding ocean displacement. Detached droplets use Poolk's pale spray material. Both materials support Godot's Compatibility renderer and Forward Plus.

Assign the root's `material_override` to customize the water. Clearing it restores the scene's default materials. The same override applies to the crown and droplets.

This is a baked visual effect, not interactive fluid or collision geometry. Frames are discrete, and the simulation cannot react to new obstacles. All clip resources must remain in this folder when copying the asset. Performance on standalone Quest hardware has **not been measured**; profile the number of simultaneous effects before enabling it in gameplay.

Poolk's `splash_at()` and the game's ocean bridge now use this animation automatically. They preserve the ripple impulse, scale the effect by impact power and radius, and call `play_impact()` to skip the falling setup drop. Poolk reuses up to `max_baked_splashes` instances (four by default). Its `splash_scene` export can select another compatible effect; without this asset installed, Poolk retains its particle fallback. The separate `res://water/splash.tscn` scene is still available to other callers.
