extends GdUnitTestSuite
## KIT-DL-SPEED: a board kit's texture sets download side by side, not one file after another. The game's HTTPRequest is
## non-threaded: every request walks connect / request / body over several frames and reads one TLS record per frame,
## so 42 town set files one by one took most of the 86 s an empty cache needed. Measured in FRAMES, so a slow CI
## runner cannot make it flaky, and against the same files fetched one after another in the same run. Files come from a
## local Python `http.server` on a port the system picks (a guessed port could be taken), stopped by its own pid.

const SERVE_DIR := "user://kitdl_test_serve"
const THEME := "kitdltest"
const FILES := 24
const SERIAL_DIR := "user://kitdl_test_serial"
const PORT_FILE := "user://kitdl_test_port.txt"
## Serves argv[1] on 127.0.0.1 at a port the system picks (port 0) and writes that port to argv[2] in one rename, so the
## test never reads half a number.
const SERVE_PY := "import functools, http.server, os, sys\n" \
	+ "d, out = sys.argv[1], sys.argv[2]\n" \
	+ "s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), functools.partial(http.server.SimpleHTTPRequestHandler, directory=d))\n" \
	+ "open(out + '.tmp', 'w').write(str(s.server_address[1]))\n" \
	+ "os.replace(out + '.tmp', out)\n" \
	+ "s.serve_forever()\n"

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
	DirAccess.remove_absolute(PORT_FILE)
	for dir: String in [SERVE_DIR, SERIAL_DIR, BoardgenKit.cache_dir_of(THEME)]:
		for f in DirAccess.get_files_at(dir):
			DirAccess.remove_absolute(dir.path_join(f))


## The server's base URL once it listens ("" when it did not start within 10 s). The port file appears only after the
## socket is bound and listening, so nothing else can hold that port.
func _start_server() -> String:
	DirAccess.remove_absolute(PORT_FILE)
	_server_pid = OS.create_process("python3", ["-c", SERVE_PY, ProjectSettings.globalize_path(SERVE_DIR),
		ProjectSettings.globalize_path(PORT_FILE)])
	var deadline := Time.get_ticks_msec() + 10000
	while _server_pid > 0 and OS.is_process_running(_server_pid) and Time.get_ticks_msec() < deadline:
		if FileAccess.file_exists(PORT_FILE):
			var port := FileAccess.get_file_as_string(PORT_FILE).to_int()
			if port > 0:
				return "http://127.0.0.1:%d" % port
		OS.delay_msec(20)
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
		var set_id := "s%d" % int(i / 3.0)
		if not sets.has(set_id):
			sets[set_id] = {"tile_in": 3.0}
		sets[set_id][["albedo", "normal", "orm"][i % 3]] = {"url": "f%d.ctex" % i,
			"sha256": FileAccess.get_sha256(SERVE_DIR.path_join("f%d.ctex" % i)), "size": 128 << 10}
	return JSON.stringify({"version": 1, "godot_version": Engine.get_version_info().string, "base_url": base, "sets": sets})


func _ensure_into(lib: TiefwerkLibrary, out: Dictionary) -> void:
	out["ok"] = await lib.ensure_sets()


func _serial_into(m: AssetDownloadManager, entries: Array, out: Dictionary) -> void:
	out["got"] = await m.ensure_batch(entries)


## Pumps frames until `out[key]` exists (at most 60 s); the frames it took.
func _frames_until(out: Dictionary, key: String) -> int:
	var f0 := Engine.get_process_frames()
	var t0 := Time.get_ticks_msec()
	while not out.has(key) and Time.get_ticks_msec() - t0 < 60000:
		await get_tree().process_frame
	return Engine.get_process_frames() - f0


func test_the_set_files_download_side_by_side() -> void:
	var base := _start_server()
	assert_str(base).override_failure_message("python3 http.server did not start").is_not_empty()
	var lib: TiefwerkLibrary = auto_free(TiefwerkLibrary.new(THEME))
	lib.apply_manifest_text(_manifest(base))
	add_child(lib)
	add_child(auto_free(SlowFrames.new()))
	# the same files one after another, as the library fetched them before: the yardstick of this runner
	var serial: AssetDownloadManager = auto_free(AssetDownloadManager.new())
	serial.cache_dir = SERIAL_DIR
	serial.file_extension = "ctex"
	add_child(serial)
	var entries: Array = []
	for i in FILES:
		entries.append({"url": base + "/f%d.ctex" % i, "sha256": FileAccess.get_sha256(SERVE_DIR.path_join("f%d.ctex" % i))})
	var one_by_one := {}
	_serial_into(serial, entries, one_by_one)
	var serial_frames := await _frames_until(one_by_one, "got")
	var out := {}
	_ensure_into(lib, out)
	var frames := await _frames_until(out, "ok")
	print("KIT-DL %d files: %d frames side by side, %d one by one" % [FILES, frames, serial_frames])
	assert_int((one_by_one.get("got", {}) as Dictionary).size()).override_failure_message("the yardstick did not download").is_equal(FILES)
	assert_bool(out.get("ok", false)).override_failure_message("the sets did not download").is_true()
	assert_bool(lib.sets_cached()).is_true()
	assert_int(frames * 2).override_failure_message("%d files: %d frames, one by one %d" % [FILES, frames, serial_frames]) \
		.is_less(serial_frames)
