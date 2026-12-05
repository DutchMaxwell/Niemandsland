extends SceneTree
## The table and its setting, side by side (openspec/specs/boardgen/table-surroundings/spec.md): a battle table (6 x 4 ft, a biome) and the two
## generated small-system boards (Tiefwerk on 4 x 4 ft, the ruin town on 4 x 4 ft), each from the same three cameras, with a frame-time sample.
##   timeout -k 10 1000 godot --path . -s <abs>/table_setting_capture.gd -- <out> [cases=gf,deepworks,ruintown] [presets=high,medium] [biome=urban_ruins] [seed=7] [perf=1] [setting=off]
##     [cams=setting|venue] [fresh=1] [mask=1] [venues=1] [trays=1]
## cams=venue: G1 (the board's own start view, untouched) first, then S1 start, S2 low, S3 wide (from the door), G3 top and G7 low at yaw 0
## (openspec/changes/small-tables-in-venues). fresh=1: the boards on a fresh table, not over the tutorial save. mask=1: each still also
## with the setting hidden over a black and a white background (<still>_maskK / _maskW: equal pixels are the board's). Every aim resets
## the pivot (a tilted start view moves it otherwise) and checks the camera within 1 mm; the frame must be 1920 x 1080.
## The script quits itself after 900 s; the outer timeout covers a script that does not compile (Godot then idles forever). REAL display only. Cameras: `start` (pitch -45, the table diagonal x 0.95), `low` (pitch -12, the horizon in view), `far` (pitch -25, max
## zoom-out the start view x 2.5). Writes <case>_<cam>_<preset>.png and, LAST, <out>/manifest.json (the result artefact): per case and preset
## the median and p90 frame ms, GPU ms and draw calls over 300 frames at the start and the low camera; `others` > 0 = other Godot processes ran (dirty).

const PRESETS := {"low": 1, "medium": 2, "high": 3, "ultra": 4}
## [name, pitch, share of the table diagonal, yaw]; the setting cameras keep their stills comparable with the earlier runs.
const CAMS := {"setting": [["start", -45.0, 0.95, 20.0], ["low", -12.0, 0.55, 20.0], ["far", -25.0, 2.4, 20.0]],
	"venue": [["S1", -45.0, 0.95, 20.0], ["S2", -12.0, 0.55, 20.0], ["S3", -15.0, 1.827, 20.0], ["G3", -80.0, 0.899, 0.0], ["G7", -12.0, 0.55, 0.0]]}
## The wide view's framing per case (the acceptance set's S3): matches target framing. The inn's target sees the hearth beside the table
## (yaw 20 put the table in front of it), the vault's sees the hero wall and the table square on. Capture only: players turn freely.
## [yaw, share of the table diagonal]; the vault's square-on view stands a little closer so it stays inside the room's camera box.
const S3_FRAME := {"ruintown": [-20.0, 1.827], "deepworks": [0.0, 1.74]}
const FRAME := Vector2i(1920, 1080)
var _out := ""
var _main: Node
var _pivot: Node3D
var _manifest := {"stills": [], "perf": []}
var _trays := false   # trays=1: both players' army trays beside the board, as in a match
var _setting_off := false   # setting=off: the boards' TableSetting hidden (the same-run A/B of the setting's cost)
var _failed := false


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
	var cams: Array = CAMS[opt.get("cams", "setting")]
	var mask: bool = opt.get("mask", "0") == "1"
	_trays = opt.get("trays", "0") == "1"
	if opt.get("venues", "0") == "1":   # the venues switch (BoardgenSetting.VENUES_SETTING), off on main until the venues' acceptance
		ProjectSettings.set_setting("boardgen/venues", true)
	DirAccess.make_dir_recursive_absolute(_out)
	change_scene_to_file("res://scenes/main.tscn")
	await process_frame
	await process_frame
	_main = current_scene
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(FRAME)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	_main.atmosphere_controller.set_fires_enabled(false)
	_main.atmosphere_controller.set_war_sounds_enabled(false)
	if opt.get("fresh", "0") != "1" and await _main.save_manager.load_game("res://assets/tutorial/tutorial_board.nml") != OK:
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
			if opt.get("cams", "setting") == "venue":
				await _still(case, "G1", preset_name, mask)   # the camera as the board's own start view left it
			for cam: Array in cams:
				var frame: Array = S3_FRAME.get(case, [cam[3], cam[2]]) if cam[0] == "S3" else [cam[3], cam[2]]
				_aim(cam[1], frame[1], frame[0])
				await _still(case, cam[0], preset_name, mask)
			if perf:
				for cam: Array in cams.slice(0, 2):
					_aim(cam[1], cam[2], cam[3])
					await _perf(case, preset_name, cam[0])
	_manifest["failed"] = _failed
	var f := FileAccess.open(_out.path_join("manifest.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(_manifest, "\t"))
	f.close()
	print("TSCAP_DONE ", _out)
	quit(1 if _failed else 0)


## One still (and with `mask` its board-only pair) plus the camera's real transform in the manifest; a frame of another size fails the run.
func _still(case: String, cam: String, preset_name: String, mask: bool) -> void:
	await _wait_s(1.0)
	var file := "%s_%s_%s.png" % [case, cam, preset_name]
	var image := root.get_texture().get_image()
	if image.get_size() != FRAME:
		_fail("frame %s, not %s" % [image.get_size(), FRAME])
	image.save_png(_out.path_join(file))
	var camera := root.get_camera_3d()
	_manifest["stills"].append({"file": file, "camera": var_to_str(camera.global_transform), "fov": camera.fov,
		"yaw": _pivot.get("_yaw"), "pitch": _pivot.get("_pitch"), "zoom": _pivot.call("get_zoom"), "target": var_to_str(_pivot.get("_target_position"))})
	if not mask:
		return
	var settings: Array[Node] = _main.table.find_children("TableSetting", "", true, false)
	var env: Environment = camera.environment if camera.environment != null else root.world_3d.environment
	var was := [env.background_mode, env.background_color, env.fog_enabled, env.volumetric_fog_enabled]
	for s: Node in settings:
		(s as Node3D).visible = false
	env.background_mode = Environment.BG_COLOR
	env.fog_enabled = false   # fog paints the background in its own colour over black and white alike (the town's dusk)
	env.volumetric_fog_enabled = false
	for bg: Array in [["K", Color.BLACK], ["W", Color.WHITE]]:
		env.background_color = bg[1]
		await _wait_s(0.5)
		root.get_texture().get_image().save_png(_out.path_join(file.replace(".png", "_mask%s.png" % bg[0])))
	env.background_mode = was[0]
	env.background_color = was[1]
	env.fog_enabled = was[2]
	env.volumetric_fog_enabled = was[3]
	for s: Node in settings:
		(s as Node3D).visible = not _setting_off


func _fail(why: String) -> void:
	printerr("TSCAP_FAIL ", why)
	_failed = true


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
	if _trays:
		for player in [1, 2]:
			_main.opr_army_manager.call("_create_army_tray", player, "Player %d" % player, Color(0.75, 0.3, 0.2) if player == 1 else Color(0.25, 0.4, 0.75))
		await _wait_s(1.0)
	_clear_ui()
	for s: Node in _main.table.find_children("TableSetting", "", true, false) if _setting_off else []:
		(s as Node3D).visible = false
		if s.get_parent().has_node("Surround"):   # today's look: the town's planks back
			(s.get_parent().get_node("Surround") as Node3D).visible = true


## The table setup sheet opens over the table after a load or a fresh table, the game's UI comes back with a fresh table.
func _clear_ui() -> void:
	for w: Node in root.find_children("*", "Window", true, false):
		if w.get_script() != null and str(w.get_script().resource_path).ends_with("table_size_dialog.gd"):   # (by path: an -s script compiles before the autoloads)
			(w as Window).hide()
	_main.get_node("UI").visible = false


func _aim(pitch: float, diag_share: float, yaw: float) -> void:
	_clear_ui()
	var feet: Vector2 = _main.table.table_size
	var zoom := feet.length() * 0.3048 * diag_share
	_pivot.set("_tilt_pending", false)   # before set_zoom: a pending tilt moves the pivot up the old view ray (camera_controller._mark_dirty)
	_pivot.set("_target_position", Vector3.ZERO)
	_pivot.set("_yaw", yaw)
	_pivot.set("_pitch", pitch)
	_pivot.call("set_zoom", zoom)
	_pivot.call("_apply_camera_transform")
	var want := Vector3(0.0, -sin(deg_to_rad(pitch)), cos(deg_to_rad(pitch))).rotated(Vector3.UP, deg_to_rad(yaw)) * zoom
	var got := root.get_camera_3d().global_position
	if got.distance_to(want) > 0.001:
		_fail("camera at %s, not %s (pitch %s, zoom %s, yaw %s)" % [got, want, pitch, zoom, yaw])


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
