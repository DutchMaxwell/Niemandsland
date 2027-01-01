extends Node
class_name SelfUpdater
## Downloads the platform release .zip and installs it OVER the running installation, then relaunches.
##
## Defensive by design: ANY failure (download, extract, write, unsupported layout) emits
## `update_failed` so the caller can fall back to simply opening the download page — the self-update
## is therefore never WORSE than the manual flow. The update is fully staged under user:// before a
## single install file is touched, so a half-finished download can't corrupt the install. On macOS it is then
## laid beside the installed app and compared, and the old app waits until a later start has found a whole new one (`InstallSwap`).
##
## Per platform (the running binary's directory is the install dir):
##   Linux  — overwrite Niemandsland.x86_64 + .pck (the running process keeps its old inodes), relaunch.
##   macOS  — replace the .app bundle, relaunch via `open`.
##   Windows— the running .exe and .dll are LOCKED, so a tiny helper .bat waits for us to exit, swaps
##            every file of the release (.bak copies it restores on failure), and relaunches.

# ===== Signals =====

## stage: "Downloading" / "Extracting" / "Installing"; ratio in [0,1] while downloading, -1 = busy.
signal progress(stage: String, ratio: float)
## Could not self-update — the caller should fall back to opening the download URL in a browser.
signal update_failed(reason: String)
## Files are staged + the relaunch is about to happen; the app is quitting.
signal restarting()

# ===== Constants =====

const STAGING_DIR: String = "user://_update"
const USER_AGENT: String = "Niemandsland-SelfUpdater"
## The name of the program and its data in every release.
const PROGRAM: String = "Niemandsland"
## The new version is started with it and the number of the try. It answers that it has reached its menu; when that is too late, it ends again.
const AFTER_UPDATE: String = "--after-update="

## How long the new version may take to its menu.
var start_limit_ms := 120_000
## False when a failed update has touched the installed game.
var old_version_works := true

# ===== Private state =====

var _http: HTTPRequest = null
var _zip_path: String = ""
var _exe := OS.get_executable_path()
var _unpacked := {}   # every file of the release, as it was packed: {"path in the zip": SHA-256}
static var _menu_was_there := false

# ===== Public API =====

## Begin a self-update from a release .zip asset URL (all three platform assets are zips).
func install(asset_url: String) -> void:
	if not asset_url.ends_with(".zip"):
		_fail("the release has no installable .zip for this platform")
		return
	var staging_abs := ProjectSettings.globalize_path(STAGING_DIR)
	_rmrf(staging_abs)
	if DirAccess.make_dir_recursive_absolute(staging_abs) != OK:
		_fail("could not create the staging folder")
		return
	_zip_path = STAGING_DIR.path_join("download.zip")
	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.download_file = _zip_path  # stream to disk; never holds the whole zip in memory
	add_child(_http)
	_http.request_completed.connect(_on_downloaded)
	progress.emit("Downloading", 0.0)
	var err := _http.request(asset_url, PackedStringArray(["User-Agent: %s" % USER_AGENT]))
	if err != OK:
		_fail("the download could not start (error %d)" % err)


func _process(_delta: float) -> void:
	if _http != null and _http.get_http_client_status() == HTTPClient.STATUS_BODY:
		var total := _http.get_body_size()
		var got := _http.get_downloaded_bytes()
		progress.emit("Downloading", (float(got) / float(total)) if total > 0 else -1.0)


# ===== Download -> extract -> apply =====

func _on_downloaded(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code >= 300:
		_fail("the download failed (result %d, HTTP %d)" % [result, code])
		return
	progress.emit("Extracting", -1.0)
	var extracted := STAGING_DIR.path_join("extracted")
	if not _extract(_zip_path, extracted):
		_fail("the download is damaged, or the disk is full")
		return
	progress.emit("Installing", -1.0)
	_apply(ProjectSettings.globalize_path(extracted))


## Extract every entry of `zip_path` into `dest` (cleared first). Returns false on any I/O error.
func _extract(zip_path: String, dest: String) -> bool:
	var reader := ZIPReader.new()
	if reader.open(ProjectSettings.globalize_path(zip_path)) != OK:
		return false
	var g_dest := ProjectSettings.globalize_path(dest)
	_unpacked.clear()
	_rmrf(g_dest)
	if DirAccess.make_dir_recursive_absolute(g_dest) != OK:
		reader.close()
		return false
	for entry in reader.get_files():
		if entry.ends_with("/"):
			continue
		var out_path := g_dest.path_join(entry)
		if DirAccess.make_dir_recursive_absolute(out_path.get_base_dir()) != OK:
			reader.close()
			return false
		var data := reader.read_file(entry)   # a damaged entry reads as an empty one
		var fa := FileAccess.open(out_path, FileAccess.WRITE)
		if fa != null:
			fa.store_buffer(data)
			fa.close()
		_unpacked[entry] = FileAccess.get_sha256(out_path)
		if data.is_empty() or FileAccess.get_file_as_bytes(out_path) != data:
			reader.close()
			return false
	reader.close()
	return true


func _apply(extracted_abs: String) -> void:
	var exe := OS.get_executable_path()
	match OS.get_name():
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD":
			_apply_unix(extracted_abs, exe.get_base_dir(), exe)
		"macOS":
			_apply_macos(extracted_abs)
		"Windows", "UWP":
			_apply_windows(extracted_abs, exe.get_base_dir(), exe)
		_:
			_fail("self-update is not supported on this platform")


## Linux: overwrite the install-dir files in place. The running process keeps its old open inodes, so
## the swap is safe and the new files take effect on the relaunch below.
func _apply_unix(extracted_abs: String, install_dir: String, exe: String) -> void:
	if not _copy_tree(extracted_abs, install_dir):
		old_version_works = false   # some files may be new already
		_fail("the new files could not be written completely")
		return
	OS.execute("chmod", ["+x", exe])
	restarting.emit()
	OS.create_process(exe, [])
	get_tree().quit()


## macOS: the whole .app bundle (the program is …/Niemandsland.app/Contents/MacOS/Niemandsland), under the name it has here. The extracted
## zip contains a single top-level *.app.
func _apply_macos(extracted_abs: String) -> void:
	var new_app := _first_app_bundle(extracted_abs)
	var files := {}
	for entry: String in _unpacked:
		if entry.begins_with(new_app.get_file() + "/"):
			files[entry.trim_prefix(new_app.get_file())] = _unpacked[entry]
	if not files.has_all(["/Contents/Resources/%s.pck" % PROGRAM, "/Contents/Frameworks/libnml_core_godot.dylib"]):
		_fail("the download is incomplete")
	elif not _starts_our_program(new_app.path_join("Contents/Info.plist")) or not _is_mac_program(new_app.path_join("Contents/MacOS/" + PROGRAM)):
		_fail("the download holds no program that can start on a Mac")
	else:
		await _exchange({place_of(_exe): {"from": new_app, "files": files}})


## `open` starts the program this file names: another one, two of them, or a file that is no whole text, is not ours to guess.
static func _starts_our_program(plist: String) -> bool:
	var text := RegEx.create_from_string("(?s)<!--.*?-->").sub(FileAccess.get_file_as_string(plist), "", true)
	var parts := text.split("<key>CFBundleExecutable</key>")
	return parts.size() == 2 and parts[1].strip_edges().begins_with("<string>%s</string>" % PROGRAM) and text.strip_edges().ends_with("</plist>")


## A file of programs, one for each kind of Mac, as every release has it: each of them begins as one and lies inside the file.
static func _is_mac_program(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 48:
		return false
	file.big_endian = true
	var kinds := file.get_32() == 0xCAFEBABE and file.get_32() == 2
	for kind in 2:
		file.seek(16 + 20 * kind)
		var at := file.get_32()
		var size := file.get_32()
		file.seek(at)
		kinds = kinds and size > 0 and at + size <= file.get_length() and file.get_32() == 0xCFFAEDFE
	return kinds


## What the record of an update is kept for: on a Mac the app around the program.
static func place_of(exe: String) -> String:
	var app := exe.get_base_dir().get_base_dir().get_base_dir()
	return app if app.ends_with(".app") else exe


## The new files in the place of the old ones, then the new version is started. This game waits for its answer and decides only whether the old
## files go back; they are removed by a later start.
func _exchange(release: Dictionary) -> void:
	var record := UpdateRecord.new(place_of(_exe))
	var swap := _new_swap(record)
	if not swap.lay_beside(str(ProjectSettings.get_setting("application/config/version")), release) or not swap.swap():
		_fail(swap.why)
		return
	progress.emit("Starting the new version", -1.0)
	var command := _command(_exe, ["--", AFTER_UPDATE + record.id])
	var launcher := _start(command[0], command[1])
	var until := Time.get_ticks_msec() + start_limit_ms
	var reason := ""
	while reason.is_empty():
		await get_tree().create_timer(0.25).timeout
		if launcher <= 0 or has_failed(OS.get_process_exit_code(launcher)):
			reason = "the new version could not be started"
		elif Time.get_ticks_msec() > until:
			reason = "the new version did not get to its menu within two minutes"
		if not reason.is_empty():   # no file moves when the record says something else by now, or the system refuses to change it
			old_version_works = record.change(UpdateRecord.BACK) and swap.put_back()
		if record.state() == UpdateRecord.STARTED:
			restarting.emit()
			_quit()
			return
	_fail(reason)


## Once in a game's life, when its menu is there. The game an update has started answers, if it is the one that is waited for; every other looks at
## what an earlier update has left, unless the copy that installs it is still there. False: this game has to end, because it is not waited for any
## more, or because its files were a mix of two versions and the whole old one has just been started.
static func menu_is_there(exe: String, version: String, arguments: PackedStringArray) -> bool:
	if _menu_was_there:
		return true
	_menu_was_there = true
	var record := UpdateRecord.new(place_of(exe))
	for argument in arguments:
		if argument.begins_with(AFTER_UPDATE):
			return argument == AFTER_UPDATE + record.id and record.change(UpdateRecord.STARTED)
	if record.state().is_empty() or not UpdateRecord.take_lock():   # without an update no port is opened
		return true
	var again := InstallSwap.new(record).look(version)
	UpdateRecord.free_lock()
	var command := _command(exe, [])
	return not again or OS.create_process(command[0], command[1]) <= 0


## -1: it is still running. A program that Windows ends for a fault has another number below zero.
static func has_failed(exit_code: int) -> bool:
	return not exit_code in [-1, 0]


func _new_swap(record: UpdateRecord) -> InstallSwap:
	return InstallSwap.new(record)


## How a game is started: on a Mac by the system. Without `-n` that would only bring a running one to the front.
static func _command(exe: String, arguments: Array) -> Array:
	return [exe, arguments] if place_of(exe) == exe else ["/usr/bin/open", ["-n", place_of(exe), "--args"] + arguments]


func _start(program: String, arguments: PackedStringArray) -> int:
	return OS.create_process(program, arguments)


func _quit() -> void:
	get_tree().quit()


## Windows: the running .exe and .dll are locked, so a helper .bat waits for us to exit, swaps every
## file of the release (see windows_helper_script), and relaunches.
func _apply_windows(extracted_abs: String, install_dir: String, exe: String) -> void:
	var new_exe := extracted_abs.path_join(exe.get_file())
	if not FileAccess.file_exists(new_exe):
		_fail("the Windows update contained no %s" % exe.get_file())
		return
	var bat := ProjectSettings.globalize_path(STAGING_DIR).path_join("apply_update.bat")
	var fa := FileAccess.open(bat, FileAccess.WRITE)
	if fa == null:
		_fail("could not write the Windows update helper")
		return
	fa.store_string(windows_helper_script(extracted_abs, exe))
	fa.close()
	restarting.emit()
	OS.create_process("cmd.exe", ["/c", "start", "", "/min", bat])
	get_tree().quit()


## The helper .bat that swaps the install once this process has exited. Static and side-effect free,
## so the swap the player cannot see (no Windows machine in CI) is pinned by a unit test.
## It installs EVERY top-level file of the release — the .exe (embedded PCK) AND nml_core_godot.dll;
## swapping only the .exe left the old DLL and the updated game silently ran the decision-tree AI.
## Both files stay locked until the game has exited, so it waits for THIS pid (at most ~30 s), backs
## every target up, and on any failed copy restores every backup: never a half-swapped install.
static func windows_helper_script(extracted_abs: String, exe: String) -> String:
	var pid := OS.get_process_id()
	var install := exe.get_base_dir()
	var files := DirAccess.get_files_at(extracted_abs)
	var script := "@echo off\r\n"
	script += "set tries=0\r\n"
	script += ":wait\r\n"
	script += "tasklist /FI \"PID eq %d\" 2>nul | find \" %d \" >nul\r\n" % [pid, pid]
	script += "if errorlevel 1 goto install\r\n"
	script += "set /a tries+=1\r\n"
	script += "if %tries% geq 30 goto install\r\n"
	script += "ping 127.0.0.1 -n 2 >nul\r\n"
	script += "goto wait\r\n"
	script += ":install\r\n"
	for f in files:
		var dst := _win_path(install.path_join(f))
		script += "if exist \"%s\" copy /Y \"%s\" \"%s.bak\" >nul\r\n" % [dst, dst, dst]
	for f in files:
		script += "copy /Y \"%s\" \"%s\" >nul\r\n" % [_win_path(extracted_abs.path_join(f)), _win_path(install.path_join(f))]
		script += "if errorlevel 1 goto rollback\r\n"
	script += "goto done\r\n"
	script += ":rollback\r\n"
	for f in files:
		var dst := _win_path(install.path_join(f))
		script += "if exist \"%s.bak\" copy /Y \"%s.bak\" \"%s\" >nul\r\n" % [dst, dst, dst]
	script += ":done\r\n"
	for f in files:
		script += "del \"%s.bak\" >nul 2>&1\r\n" % _win_path(install.path_join(f))
	script += "start \"\" \"%s\"\r\n" % _win_path(exe)
	return script


## cmd.exe's native separator: Godot hands out forward-slash paths on Windows too.
static func _win_path(path: String) -> String:
	return path.replace("/", "\\")


# ===== Helpers =====

func _first_app_bundle(dir: String) -> String:
	for d in DirAccess.get_directories_at(dir):
		if d.ends_with(".app"):
			return dir.path_join(d)
	return ""


## Recursively copy everything in `src` into `dst` (created if missing), replacing files — each
## existing target is unlinked first so an in-use file (the running binary, the mapped .pck) swaps cleanly.
func _copy_tree(src: String, dst: String) -> bool:
	if DirAccess.make_dir_recursive_absolute(dst) != OK:
		return false
	var da := DirAccess.open(src)
	if da == null:
		return false
	for f in da.get_files():
		var target := dst.path_join(f)
		# A running executable / mapped .pck cannot be overwritten in place on Linux (ETXTBSY), but it
		# CAN be unlinked first — the running process keeps its open inode and the fresh file appears at
		# the freed path. (macOS already _rmrf's its bundle first; Windows swaps the locked exe post-exit.)
		if FileAccess.file_exists(target):
			DirAccess.remove_absolute(target)
		if da.copy(src.path_join(f), target) != OK:
			return false
	for sub in da.get_directories():
		if not _copy_tree(src.path_join(sub), dst.path_join(sub)):
			return false
	return true


func _rmrf(abs_path: String) -> void:
	var da := DirAccess.open(abs_path)
	if da == null:
		return
	for f in da.get_files():
		da.remove(abs_path.path_join(f))
	for sub in da.get_directories():
		_rmrf(abs_path.path_join(sub))
		da.remove(abs_path.path_join(sub))


## What the player reads when an update failed. `page`: where the newest version lies.
static func notice(reason: String, old_works: bool, page: String) -> String:
	var old := "The installed version still works." if old_works else "The installed version may not be complete, so do this before you start the game again."
	return "The update could not be installed: %s.\n%s\nYour browser opens the download now: unzip it over your Niemandsland folder (on a Mac: replace the app). If it does not open, you find the newest version at %s" % [reason, old, page]


func _fail(reason: String) -> void:
	# Without the lock another copy may be changing names right now.
	old_version_works = old_version_works and UpdateRecord.take_lock() and FileAccess.file_exists(_exe) and InstallSwap.new(UpdateRecord.new(place_of(_exe))).is_whole()
	UpdateRecord.free_lock()
	update_failed.emit(reason)
