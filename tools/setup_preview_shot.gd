extends Node
## Proof of the setup preview's render (openspec/specs/table-setup/layout-preview/spec.md): renders reference tables through
## TablePreviewRender and saves one PNG each, with the build time in its log line. Needs a real renderer:
##   DISPLAY=:0 godot --path . res://tools/setup_preview_shot.tscn -- <out_dir> [case ...]
## Cases: gf_jungle_6x4, aof_grassland_6x4 (auto-generated layouts), tiefwerk_4x4, aofs_town_4x4 (generated boards).
## Each line also gives the longest frame while the picture was made (the menu must stay responsive).

const CASES := {
	"gf_jungle_6x4": {"system": "gf", "feet": Vector2(6, 4), "biome": "alien_jungle"},
	"aof_grassland_6x4": {"system": "aof", "feet": Vector2(6, 4), "biome": "temperate_grassland"},
	"tiefwerk_4x4": {"system": "gff", "feet": Vector2(4, 4), "biome": "urban_ruins", "board": "tiefwerk"},
	"aofs_town_4x4": {"system": "aofs", "feet": Vector2(4, 4), "biome": "temperate_grassland", "board": "ruined_town"},
}

var _longest_ms := 0.0
var _last_us := 0


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if _last_us > 0:
		_longest_ms = maxf(_longest_ms, (now - _last_us) / 1000.0)
	_last_us = now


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
		var board := GeneratedBoard.random(str(c.board)) if c.has("board") else {}
		var spec := {"way": "board" if c.has("board") else "generated", "board": board, "feet": c.feet, "biome": c.biome, "system": c.system,
			"cells": layout.editor.grid_cells.duplicate(), "walls": layout.editor.wall_segments.duplicate(true),
			"objects": layout.editor.placed_objects.duplicate(true), "rotation": float(layout.editor.grid_rotation_degrees)}
		var started := Time.get_ticks_msec()
		_longest_ms = 0.0
		_last_us = 0
		render.picture(spec)
		var key := TablePreviewRender.key_of(spec)
		while render.picture(spec) == null and Time.get_ticks_msec() - started < 120000:
			await get_tree().process_frame
		var picture := render.picture(spec)
		var path := out.path_join(name + ".png")
		if picture != null:
			picture.get_image().save_png(path)
		print("[SHOT] %s key=%s %s in %d ms, longest frame %d ms, stages alive %d" % [name, key,
			path if picture != null else "NO PICTURE", Time.get_ticks_msec() - started, int(_longest_ms), TablePreviewStage.alive])
		layout.queue_free()
	get_tree().quit()
