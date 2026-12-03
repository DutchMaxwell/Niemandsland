extends Node
## Proof of the setup preview's render (docs/specs/setup-preview-render.md): renders reference tables through
## TablePreviewRender and saves one PNG each, with the build time in its log line. Needs a real renderer:
##   DISPLAY=:0 godot --path . res://tools/setup_preview_shot.tscn -- <out_dir> [case ...]
## Cases: gf_jungle_6x4 (an auto-generated layout), aof_grassland_6x4.

const CASES := {
	"gf_jungle_6x4": {"system": "gf", "feet": Vector2(6, 4), "biome": "alien_jungle"},
	"aof_grassland_6x4": {"system": "aof", "feet": Vector2(6, 4), "biome": "temperate_grassland"},
}


func _ready() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[0] if args.size() > 0 else OS.get_environment("HOME").path_join("setup_preview_shot")
	DirAccess.make_dir_recursive_absolute(out)
	var names: Array = args.slice(1) if args.size() > 1 else CASES.keys()
	var render := TablePreviewRender.new()
	render.debounce_s = 0.0
	add_child(render)
	for name: String in names:
		var c: Dictionary = CASES[name]
		var layout := SetupLayout.new()
		add_child(layout)
		layout.set_table(c.feet, str(c.system))
		layout.choose("generated")
		var spec := {"way": "generated", "feet": c.feet, "biome": c.biome, "system": c.system,
			"cells": layout.editor.grid_cells.duplicate(), "walls": layout.editor.wall_segments.duplicate(true),
			"objects": layout.editor.placed_objects.duplicate(true), "rotation": float(layout.editor.grid_rotation_degrees)}
		var started := Time.get_ticks_msec()
		render.picture(spec)
		var key := TablePreviewRender.key_of(spec)
		while render.picture(spec) == null and Time.get_ticks_msec() - started < 120000:
			await get_tree().process_frame
		var picture := render.picture(spec)
		var path := out.path_join(name + ".png")
		if picture != null:
			picture.get_image().save_png(path)
		print("[SHOT] %s key=%s %s in %d ms, stages alive %d" % [name, key, path if picture != null else "NO PICTURE",
			Time.get_ticks_msec() - started, TablePreviewStage.alive])
		layout.queue_free()
	get_tree().quit()
