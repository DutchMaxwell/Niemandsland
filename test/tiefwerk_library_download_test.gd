extends GdUnitTestSuite
## KIT-DL-SPEED: a board kit's texture sets download side by side, not one file after another. The game's HTTPRequest is
## non-threaded: every request walks connect / request / body over several frames and reads one TLS record per frame,
## so 42 town set files one by one took most of the 86 s an empty cache needed. Measured in FRAMES, so a slow CI
## runner cannot make it flaky. Files come from a local `python3 -m http.server`, stopped by its own pid.

const SERVE_DIR := "user://kitdl_test_serve"
const THEME := "kitdltest"
const FILES := 24

var _server_pid := -1


## Sleeps in every frame: a frame then costs more than a localhost request, so the count is the frames the client
## needs, not the test server's own pace.
class SlowFrames extends Node:
	func _process(_delta: float) -> void:
		OS.delay_msec(30)


func after_test() -> void:
	if _server_pid > 0:
		OS.kill(_server_pid)
		_server_pid = -1
	for dir: String in [SERVE_DIR, BoardgenKit.cache_dir_of(THEME)]:
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(f))


func _start_server() -> String:
	var port := 20000 + randi() % 20000
	_server_pid = OS.create_process("python3", ["-m", "http.server", str(port), "--bind", "127.0.0.1",
		"--directory", ProjectSettings.globalize_path(SERVE_DIR)])
	var deadline := Time.get_ticks_msec() + 10000
	while _server_pid > 0 and Time.get_ticks_msec() < deadline:
		var tcp := StreamPeerTCP.new()
		tcp.connect_to_host("127.0.0.1", port)
		for _i in range(20):
			tcp.poll()
			if tcp.get_status() == StreamPeerTCP.STATUS_CONNECTED:
				tcp.disconnect_from_host()
				return "http://127.0.0.1:%d" % port
			OS.delay_msec(10)
		OS.delay_msec(100)
	return ""


## FILES served files of 128 KiB in sets of three maps, as a kit manifest names them.
func _manifest(base: String) -> String:
	DirAccess.make_dir_recursive_absolute(SERVE_DIR)
	var sets := {}
	for i in FILES:
		var block := PackedByteArray()
		block.resize(128 << 10)
		block.encode_u32(0, i)
		var f := FileAccess.open(SERVE_DIR.path_join("f%d.ctex" % i), FileAccess.WRITE)
		f.store_buffer(block)
		f.close()
		var set_name := "s%d" % int(i / 3.0)
		if not sets.has(set_name):
			sets[set_name] = {"tile_in": 3.0}
		sets[set_name][["albedo", "normal", "orm"][i % 3]] = {"url": "f%d.ctex" % i,
			"sha256": FileAccess.get_sha256(SERVE_DIR.path_join("f%d.ctex" % i)), "size": 128 << 10}
	return JSON.stringify({"version": 1, "godot_version": Engine.get_version_info().string, "base_url": base, "sets": sets})


func _ensure_into(lib: TiefwerkLibrary, out: Dictionary) -> void:
	out["ok"] = await lib.ensure_sets()


func test_the_set_files_download_side_by_side() -> void:
	var base := _start_server()
	assert_str(base).override_failure_message("python3 http.server did not start").is_not_empty()
	var lib: TiefwerkLibrary = auto_free(TiefwerkLibrary.new(THEME))
	lib.apply_manifest_text(_manifest(base))
	add_child(lib)
	add_child(auto_free(SlowFrames.new()))
	var out := {}
	var f0 := Engine.get_process_frames()
	_ensure_into(lib, out)
	var t0 := Time.get_ticks_msec()
	while not out.has("ok") and Time.get_ticks_msec() - t0 < 60000:
		await get_tree().process_frame
	var frames := Engine.get_process_frames() - f0
	print("KIT-DL %d files: %d frames, %d ms" % [FILES, frames, Time.get_ticks_msec() - t0])
	assert_bool(out.get("ok", false)).override_failure_message("the sets did not download").is_true()
	assert_bool(lib.sets_cached()).is_true()
	# one after another a file costs at least three frames (connect, request, body); side by side the whole kit
	# fits in fewer frames than it has files
	assert_int(frames).override_failure_message("%d files took %d frames" % [FILES, frames]).is_less(FILES)
