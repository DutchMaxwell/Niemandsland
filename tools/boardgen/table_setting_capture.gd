extends SceneTree
## The table and its setting, side by side (openspec/specs/boardgen/table-surroundings/spec.md): a battle table (6 x 4 ft, a biome) and the two
## generated small-system boards (Tiefwerk on 4 x 4 ft, the ruin town on 4 x 4 ft), each from the same three cameras, with a frame-time sample.
##   timeout -k 10 1000 godot --path . -s <abs>/table_setting_capture.gd -- <out> [cases=gf,deepworks,ruintown] [presets=high,medium] [biome=urban_ruins] [seed=7] [perf=1] [setting=off]
## The script quits itself after 900 s; the outer timeout covers a script that does not compile (Godot then idles forever). REAL display only. Cameras: `start` (pitch -45, the table diagonal x 0.95), `low` (pitch -12, the horizon in view), `far` (pitch -25, max
## zoom-out the start view x 2.5). Writes <case>_<cam>_<preset>.png and, LAST, <out>/manifest.json (the result artefact): per case and preset
## the median and p90 frame ms, GPU ms and draw calls over 300 frames at the start and the low camera; `others` > 0 = other Godot processes ran (dirty).

const PRESETS := {"low": 1, "medium": 2, "high": 3, "ultra": 4}
var _out := ""
var _main: Node
var _pivot: Node3D
var _manifest := {"stills": [], "perf": []}
var _setting_off := false   # setting=off: the boards' TableSetting hidden (the same-run A/B of the setting's cost)


func _initialize() -> void:
	create_timer(900.0).timeout.connect(func() -> void: printerr("TSCAP_FAIL time cap 900 s"); quit(2))   # hard cap: a stuck run never hangs on
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or DisplayServer.get_name() == "headless":
		printerr("TSCAP_FAIL needs a real display (no --headless) and an output directory after --")
		quit(1)
		return
	_out = args[0]
	var opt := {"cases": "gf,deepworks,ruintown", "presets": "high,medium", "biome": "urban_ruins", "seed": "7", "perf": "0"}
	for a: String in args.slice(1):
		opt[a.get_slice("=", 0)] = a.get_slice("=", 1)
	var cases := Array(str(opt["cases"]).split(",", false))
	var presets := Array(str(opt["presets"]).split(",", false))
	var perf: bool = opt["perf"] == "1"
	_setting_off = opt.get("setting", "on") == "off"
	DirAccess.make_dir_recursive_absolute(_out)
	change_scene_to_file("res://scenes/main.tscn")
	await process_frame
	await process_frame
	_main = current_scene
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_main.atmosphere_controller.set_fires_enabled(false)
	_main.atmosphere_controller.set_war_sounds_enabled(false)
	if await _main.save_manager.load_game("res://assets/tutorial/tutorial_board.nml") != OK:
		printerr("TSCAP_FAIL board load failed")
		quit(1)
		return
	await _wait_s(6.0)
	_main.get_node("UI").visible = false
	for id in _main.opr_army_manager.game_units:
		for mi in _main.opr_army_manager.game_units[id].models:
			if mi.node != null:
				mi.node.visible = false
	for tray in _main.find_children("ArmyTray_Player*", "Node3D", true, false):
		(tray as Node3D).visible = false
	_pivot = _main.get_node("CameraPivot")
	_pivot.set_tilt_shift_enabled(false)
	_manifest.merge({"godot": Engine.get_version_info()["string"], "gpu": RenderingServer.get_video_adapter_name()})
	for preset_name: String in presets:
		root.get_node("GraphicsSettings").apply_preset(PRESETS[preset_name])
		_pivot.set_tilt_shift_enabled(false)
		for case: String in cases:
			await _stage(case, str(opt["biome"]), int(opt["seed"]))
			for cam: Array in [["start", -45.0, 0.95], ["low", -12.0, 0.55], ["far", -25.0, 2.4]]:
				_aim(cam[1], cam[2])
				await _wait_s(1.0)
				var file := "%s_%s_%s.png" % [case, cam[0], preset_name]
				root.get_texture().get_image().save_png(_out.path_join(file))
				_manifest["stills"].append(file)
			if perf:
				for cam: Array in [["start", -45.0, 0.95], ["low", -12.0, 0.55]]:
					_aim(cam[1], cam[2])
					await _perf(case, preset_name, cam[0])
	var f := FileAccess.open(_out.path_join("manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(_manifest, "\t"))
	f.close()
	print("TSCAP_DONE ", _out)
	quit()


func _stage(case: String, biome: String, board_seed: int) -> void:
	var board = _main.get("_board_look")
	if board != null and is_instance_valid(board):
		board.queue_free()
		_main.set("_board_look", null)
	await process_frame
	if case == "gf":
		_main.table.setup_table(Vector2(6, 4))
		_main.table.set_biome(biome)
	else:
		_main.table.setup_table(Vector2(4, 4))
		_main.call("_lay_generated_board", {"seed": board_seed, "theme": "Deepworks" if case == "deepworks" else "RuinTown"})
	await _wait_s(10.0)   # the presenter's debounced rebuild, the tree pass, the board's kit from the cache
	for s: Node in _main.table.find_children("TableSetting", "", true, false) if _setting_off else []:
		(s as Node3D).visible = false
		if s.get_parent().has_node("Surround"):   # today's look: the town's planks back
			(s.get_parent().get_node("Surround") as Node3D).visible = true


func _aim(pitch: float, diag_share: float) -> void:
	for w: Node in root.find_children("*", "Window", true, false):   # the table setup sheet opens over the table after a load
		if w.get_script() != null and str(w.get_script().resource_path).ends_with("table_size_dialog.gd"):   # (by path: an -s script compiles before the autoloads)
			(w as Window).hide()
	var feet: Vector2 = _main.table.table_size
	_pivot.position = Vector3.ZERO
	_pivot.set("_yaw", 20.0)
	_pivot.set("_pitch", pitch)
	_pivot.call("set_zoom", feet.length() * 0.3048 * diag_share)
	_pivot.call("_apply_camera_transform")


func _perf(case: String, preset_name: String, cam: String) -> void:
	var vp := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)
	await _wait_s(1.0)
	var frame: Array[float] = []
	var gpu: Array[float] = []
	var last := Time.get_ticks_usec()
	for _i in 300:
		await process_frame
		var now := Time.get_ticks_usec()
		frame.append(float(now - last) / 1000.0)
		last = now
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
	frame.sort(); gpu.sort()
	RenderingServer.viewport_set_measure_render_time(vp, false)
	var out := []
	OS.execute("pgrep", ["-xc", "godot"], out)
	var row := {"case": case, "preset": preset_name, "cam": cam,
		"others": maxi(int(str(out[0] if not out.is_empty() else "1").strip_edges()) - 1, 0),
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
		"frame_ms": snappedf(frame[150], 0.001), "frame_ms_p90": snappedf(frame[270], 0.001),
		"gpu_ms": snappedf(gpu[150], 0.001), "gpu_ms_p90": snappedf(gpu[270], 0.001)}
	_manifest["perf"].append(row)
	print("PERF ", row)


func _wait_s(seconds: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(seconds * 1000.0):
		await process_frame
