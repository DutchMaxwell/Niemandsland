extends Node
class_name SelfUpdater
## Downloads the platform release .zip and installs it OVER the running installation, then relaunches.
##
## Defensive by design: ANY failure (download, extract, write, unsupported layout) emits
## `update_failed` so the caller can fall back to simply opening the download page — the self-update
## is therefore never WORSE than the manual flow. The update is fully staged under user:// before a
## single install file is touched, so a half-finished download can't corrupt the install. It is then laid beside
## the installed game and compared, and the old files wait until a later start has found a whole new version (`InstallSwap`).
##
## Per platform (the running binary's directory is the install dir):
##   Linux, Windows — every file of the release, program and data under the names they have here, then the program.
##   macOS          — the whole .app, then the system's `open`.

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
## What a release for these systems has in its folder; `head`: the first bytes of every program there.
const FLAT: Dictionary = {
	"Linux": {"program": "Niemandsland.x86_64", "library": "libnml_core_godot.so", "head": "\u007fELF"},
	"Windows": {"program": "Niemandsland.exe", "library": "nml_core_godot.dll", "head": "MZ"},
}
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
	match OS.get_name():
		"Linux", "FreeBSD", "NetBSD", "OpenBSD", "BSD":
			_apply_flat(extracted_abs, "Linux")
		"macOS":
			_apply_macos(extracted_abs)
		"Windows", "UWP":
			_apply_flat(extracted_abs, "Windows")
		_:
			_fail("self-update is not supported on this platform")


## Linux and Windows: the files lie in the folder of the program. A running program and its core file can get another name on both, and
## where the system refuses it, every file gets its name back. Windows lets nobody remove them while they run: that is for the next start.
func _apply_flat(extracted_abs: String, system: String) -> void:
	var program: String = FLAT[system].program
	var release := _flat_release(extracted_abs, program, FLAT[system].library)
	if release.is_empty():
		return
	var head: String = FLAT[system].head
	if FileAccess.open(extracted_abs.path_join(program), FileAccess.READ).get_buffer(head.length()) != head.to_ascii_buffer():
		_fail("the download holds no program that can start on %s" % system)
	else:
		await _exchange(release)


## Where each file of a flat release goes: program and data under the names they have here. Empty: refused, and said.
func _flat_release(extracted_abs: String, program: String, library: String) -> Dictionary:
	var data := _exe.get_basename() + ".pck"
	if not FileAccess.file_exists(data):
		data = _exe + ".pck"   # the engine looks for both
	var release := {}
	if not _unpacked.has_all([program, PROGRAM + ".pck", library]):
		_fail("the download is incomplete")
	elif not FileAccess.file_exists(data):
		_fail("the data file of the game is not beside its program")
	else:
		var others := _unpacked.keys().filter(func(entry: String) -> bool: return entry != PROGRAM + ".pck")
		for entry: String in others + [PROGRAM + ".pck"]:   # the data file tells the version, so it comes last
			var place := _exe if entry == program else data if entry == PROGRAM + ".pck" else _exe.get_base_dir().path_join(entry)
			release[place] = {"from": extracted_abs.path_join(entry), "files": {"": _unpacked[entry]}}
	return release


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


## Once in a game's life, when its menu is there. The game an update has started answers, if it is the one that is waited for, and so does the new
## version when the player has started it; every other looks at what an earlier update has left, unless the copy that installs it is still there. False: this game has to end, because it is not waited for any
## more, or because its files were a mix of two versions and the whole old one has just been started.
static func menu_is_there(exe: String, version: String, arguments: PackedStringArray) -> bool:
	if _menu_was_there:
		return true
	_menu_was_there = true
	var record := UpdateRecord.new(place_of(exe))
	for argument in arguments:
		if argument.begins_with(AFTER_UPDATE):
			return argument == AFTER_UPDATE + record.id and record.change(UpdateRecord.STARTED)
	if record.state().is_empty():   # without an update no port is opened
		return true
	if not UpdateRecord.take_lock():   # another game waits: a new version the player has started by hand has reached its menu too
		if InstallSwap.new(record).stands(InstallSwap.NEW) and version != record.read().get("version"):   # also not while the record is being written
			record.change(UpdateRecord.STARTED)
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


# ===== Helpers =====

func _first_app_bundle(dir: String) -> String:
	for d in DirAccess.get_directories_at(dir):
		if d.ends_with(".app"):
			return dir.path_join(d)
	return ""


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
	var old := "The installed version still works." if old_works else "The installed version may not be complete. This game ends when you close the notice; do this before you start it again."
	return "The update could not be installed: %s.\n%s\nYour browser opens the download now: unzip it over your Niemandsland folder (on a Mac: replace the app). If it does not open, you find the newest version at %s" % [reason, old, page]


func _fail(reason: String) -> void:
	# Without the lock another copy may be changing names right now.
	old_version_works = old_version_works and UpdateRecord.take_lock() and FileAccess.file_exists(_exe) and InstallSwap.new(UpdateRecord.new(place_of(_exe))).is_whole()
	UpdateRecord.free_lock()
	update_failed.emit(reason)
