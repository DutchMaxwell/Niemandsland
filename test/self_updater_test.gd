extends GdUnitTestSuite
## Guards the risky file mechanics of the in-game self-updater (extract a release zip, copy it over
## the install) against a synthetic zip — no network, no touching the real install. The download
## (HTTPRequest) and the platform-specific relaunch are covered by the browser-download fallback.

const TMP := "user://_selfupdater_test"


## Keeps what lies on the disk before the first change of a name and after every one.
class Watched extends InstallSwap:
	var stops: Array[Dictionary] = []

	func _rename(from: String, to: String) -> Error:
		if stops.is_empty():
			_keep()
		var error := super(from, to)
		_keep()
		return error

	func _keep() -> void:
		var stop := {_record._path(_record.state()): FileAccess.get_file_as_string(_record._path(_record.state()))}
		for folder: String in ["", "new", "old"]:
			var at := _folder().path_join(folder) if not folder.is_empty() else _folder()
			for path: String in [at] if not folder.is_empty() else [at, _record.home.get_base_dir()]:
				for file in DirAccess.get_files_at(path):
					stop[path.path_join(file)] = FileAccess.get_file_as_string(path.path_join(file))
		stops.append(stop)


func before_test() -> void:
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	UpdateRecord.lock_port = server.get_local_port()
	server.stop()


func after_test() -> void:
	UpdateRecord.free_lock()
	for exe: String in ["/nowhere/table", ProjectSettings.globalize_path(TMP.path_join("game/table"))]:
		UpdateRecord.new(exe).close()
	var u := SelfUpdater.new()
	u._rmrf(ProjectSettings.globalize_path(TMP))
	u.free()


func test_extract_writes_every_entry() -> void:
	var u: SelfUpdater = auto_free(SelfUpdater.new())
	var zip_path := _make_linux_zip()
	var dest := TMP.path_join("extracted")
	assert_bool(u._extract(zip_path, dest)).is_true()
	assert_bool(FileAccess.file_exists(dest.path_join("Niemandsland.x86_64"))).is_true()
	assert_bool(FileAccess.file_exists(dest.path_join("Niemandsland.pck"))).is_true()
	assert_str(FileAccess.get_file_as_string(dest.path_join("Niemandsland.pck"))).is_equal("PCKDATA")


func test_extract_rejects_a_corrupt_zip() -> void:
	var u: SelfUpdater = auto_free(SelfUpdater.new())
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TMP))
	var bad := TMP.path_join("bad.zip")
	var fa := FileAccess.open(bad, FileAccess.WRITE)
	fa.store_string("not a zip")
	fa.close()
	assert_bool(u._extract(bad, TMP.path_join("out"))).is_false()


func test_copy_tree_replaces_install_files_including_the_binary() -> void:
	var u: SelfUpdater = auto_free(SelfUpdater.new())
	var src := ProjectSettings.globalize_path(TMP.path_join("src"))
	var install := ProjectSettings.globalize_path(TMP.path_join("install"))
	DirAccess.make_dir_recursive_absolute(src)
	DirAccess.make_dir_recursive_absolute(install)
	# Existing (old) install files — INCLUDING the binary — must be unlinked + replaced. In-place
	# overwrite of a running binary fails with ETXTBSY on Linux; unlink-first is what makes the swap work.
	_write(install.path_join("Niemandsland.pck"), "OLD")
	_write(install.path_join("Niemandsland.x86_64"), "OLDBIN")
	_write(src.path_join("Niemandsland.pck"), "NEW")
	_write(src.path_join("Niemandsland.x86_64"), "BINARY")
	assert_bool(u._copy_tree(src, install)).is_true()
	assert_str(FileAccess.get_file_as_string(install.path_join("Niemandsland.pck"))).is_equal("NEW")
	assert_str(FileAccess.get_file_as_string(install.path_join("Niemandsland.x86_64"))).is_equal("BINARY")


# Release 0925: the Windows zip ships nml_core_godot.dll next to the .exe (the ONNX evaluator). A
# helper that swaps only the .exe leaves the old DLL (or none) and the updated game silently falls
# back to the decision-tree AI. The helper must install EVERY file of the release zip.
func test_windows_helper_installs_every_file_including_the_extension_dll() -> void:
	var script := SelfUpdater.windows_helper_script(_make_windows_extract(), WIN_EXE)
	var dll_src := ProjectSettings.globalize_path(TMP.path_join("win/nml_core_godot.dll")).replace("/", "\\")
	assert_str(script).contains("copy /Y \"%s\" \"C:\\Games\\Niemandsland\\nml_core_godot.dll\"" % dll_src)
	assert_str(script).contains("\"C:\\Games\\Niemandsland\\Niemandsland.exe\"")


# The .exe AND the .dll stay locked until the game process has really exited — a fixed ~2 s pause
# races a slow shutdown. The helper waits for THIS process id to disappear.
func test_windows_helper_waits_for_this_process_to_exit() -> void:
	var script := SelfUpdater.windows_helper_script(_make_windows_extract(), WIN_EXE)
	assert_str(script).contains("tasklist /FI \"PID eq %d\"" % OS.get_process_id())


# A half-swapped install (new .exe, old .dll) is worse than no update: any failed copy restores
# every file from its .bak, so the player relaunches the version they had.
func test_windows_helper_rolls_back_every_file_on_a_failed_copy() -> void:
	var script := SelfUpdater.windows_helper_script(_make_windows_extract(), WIN_EXE)
	assert_str(script).contains("goto rollback")
	assert_str(script).contains("copy /Y \"C:\\Games\\Niemandsland\\nml_core_godot.dll.bak\" \"C:\\Games\\Niemandsland\\nml_core_godot.dll\"")
	assert_str(script).contains("copy /Y \"C:\\Games\\Niemandsland\\Niemandsland.exe.bak\" \"C:\\Games\\Niemandsland\\Niemandsland.exe\"")


# ===== helpers =====

const WIN_EXE := "C:/Games/Niemandsland/Niemandsland.exe"


## A staged Windows release as the updater extracts it: the .exe (embedded PCK) + the extension DLL.
func _make_windows_extract() -> String:
	var dir := ProjectSettings.globalize_path(TMP.path_join("win"))
	DirAccess.make_dir_recursive_absolute(dir)
	_write(dir.path_join("Niemandsland.exe"), "EXE")
	_write(dir.path_join("nml_core_godot.dll"), "DLL")
	return dir


func _make_linux_zip() -> String:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TMP))
	var zip_path := TMP.path_join("rel.zip")
	var packer := ZIPPacker.new()
	packer.open(ProjectSettings.globalize_path(zip_path))
	packer.start_file("Niemandsland.x86_64"); packer.write_file("BINARY".to_utf8_buffer()); packer.close_file()
	packer.start_file("Niemandsland.pck"); packer.write_file("PCKDATA".to_utf8_buffer()); packer.close_file()
	packer.close()
	return zip_path


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(text)
	fa.close()


# A try is looked at once in a game's life, and never while the copy that installs it is still there.
func test_a_start_looks_once_and_not_while_another_copy_installs() -> void:
	var exe := "/nowhere/table"
	var record := UpdateRecord.new(exe)
	assert_bool(record.begin("1.0", {exe: {"new": {"": "1"}, "old": {}}})).is_true()   # its folder is gone, so a look closes it
	var other := _lock_of_another_program()
	assert_bool(_comes_up(exe, "1.1")).is_true()
	other.stop()
	assert_str(record.state()).is_equal(UpdateRecord.OPEN)
	assert_bool(SelfUpdater.menu_is_there(exe, "1.1")).is_true()   # the same game comes back to its menu
	assert_str(record.state()).is_equal(UpdateRecord.OPEN)
	assert_bool(_starts_later(exe, "1.1")).is_true()
	assert_str(record.state()).is_empty()


# The game that waited is killed at any moment while names change, on the way there or on the way back. Then the player starts the game: every file is
# one version, and after a mix the whole game is started once more, but only once. Without its program or its data nothing starts.
func test_a_game_closed_between_two_names_is_whole_after_the_next_start(given_up: bool, test_parameters := [[false], [true]]) -> void:
	var exe := _small_game()
	var old := FileAccess.get_file_as_string(exe)
	var ran := ProjectSettings.globalize_path(TMP.path_join("ran"))
	var ends := []
	for stop: Dictionary in _all_stops(exe, given_up):
		_go_back_to(stop, exe)
		DirAccess.remove_absolute(ran)
		if not stop.has(exe) or not stop.has(exe + ".pck"):
			ends.append("does not start")
			continue
		var goes_on := _starts_later(exe, "1.0" if stop[exe + ".pck"] == old else "1.1")
		assert_dict(_flat_folder(true)).is_equal({"table": stop[exe + ".pck"] if goes_on else old, "core.so": stop[exe + ".pck"] if goes_on else old,
			"table.pck": stop[exe + ".pck"] if goes_on else old})
		assert_str(UpdateRecord.new(exe).state()).is_empty()
		var until := Time.get_ticks_msec() + 5000
		while not goes_on and not (FileAccess.file_exists(ran) and FileAccess.get_size(ran) > 0) and Time.get_ticks_msec() < until:
			OS.delay_msec(20)
		ends.append("goes on" if goes_on else "starts again: " + FileAccess.get_file_as_string(ran).strip_edges())
		if not goes_on:
			_write(exe, "a mix again")   # no update is open any more, so nothing starts a second time
			assert_bool(_starts_later(exe, "1.0")).is_true()
	assert_array(ends).is_equal(["goes on", "does not start", "starts again: old", "starts again: old", "starts again: old", "does not start", "goes on",
		"does not start", "starts again: old", "starts again: old", "starts again: old", "does not start", "goes on"])


# The lock is a port, and a port may bring up the question of a firewall: a game without an update opens none.
func test_an_ordinary_start_does_not_ask_for_the_lock() -> void:
	var exe := "/nowhere/table"
	UpdateRecord.take_lock()
	assert_bool(_comes_up(exe, "1.0")).is_true()
	assert_bool(UpdateRecord._lock.is_listening()).is_true()


# On a Mac the system starts an app, and without `-n` it only shows the one that runs already: the whole game would never start after a mix.
func test_a_game_starts_a_second_time_beside_itself(exe: String, command: Array, test_parameters := [
		["/games/table", ["/games/table", ["--"]]],
		["/Applications/My table.app/Contents/MacOS/Niemandsland", ["/usr/bin/open", ["-n", "/Applications/My table.app", "--args", "--"]]]]) -> void:
	assert_array(SelfUpdater._command(exe, ["--"])).is_equal(command)


## The first menu of another game from this place.
func _comes_up(exe: String, version: String) -> bool:
	(load("res://scripts/self_updater.gd") as GDScript).set("_menu_was_there", false)
	return SelfUpdater.menu_is_there(exe, version)


## A start by hand after every other game has ended, so the lock is free; afterwards it is free again.
func _starts_later(exe: String, version: String) -> bool:
	UpdateRecord.free_lock()
	var goes_on := _comes_up(exe, version)
	assert_bool(UpdateRecord._lock.is_listening()).is_false()
	return goes_on


## A game of three files, each a program that writes down that it ran, and a release for it.
func _small_game() -> String:
	var ran := ProjectSettings.globalize_path(TMP.path_join("ran"))
	for file: String in ["table", "core.so", "table.pck"]:
		_write(ProjectSettings.globalize_path(TMP.path_join("game/" + file)), "#!/bin/sh\necho old >> '%s'\n" % ran)
		_write(ProjectSettings.globalize_path(TMP.path_join("new/" + file)), "#!/bin/sh\necho new >> '%s'\n" % ran)
	return ProjectSettings.globalize_path(TMP.path_join("game/table"))


## What lies on the disk after every change of a name, when an update puts its files there and back again.
func _all_stops(exe: String, given_up: bool) -> Array[Dictionary]:
	var release := {}
	for file: String in ["table", "core.so", "table.pck"]:
		var from := ProjectSettings.globalize_path(TMP.path_join("new/" + file))
		release[exe.get_base_dir().path_join(file)] = {"from": from, "files": {"": FileAccess.get_sha256(from)}}
	var swap := Watched.new(UpdateRecord.new(exe))
	assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
	if given_up:
		swap._record.change(UpdateRecord.BACK)
	swap.put_back()
	assert_int(swap.stops.size()).is_equal(13)
	return swap.stops


## The disk as it was at that moment; the game that waited is gone, and its lock is free.
func _go_back_to(stop: Dictionary, exe: String) -> void:
	InstallSwap.remove(exe.get_base_dir())
	for number: String in UpdateRecord.new(exe).numbers(false):
		UpdateRecord.new(exe, number).close()
	UpdateRecord.free_lock()
	for path: String in stop:
		_write(path, stop[path])
		OS.execute("chmod", ["+x", path])


func _lock_of_another_program() -> TCPServer:
	var server := TCPServer.new()
	assert_int(server.listen(UpdateRecord.lock_port, "127.0.0.1")).is_equal(OK)
	return server


## `deep`: with everything below it, also what an update has laid down.
func _flat_folder(deep := false, rel := "") -> Dictionary:
	var home := TMP.path_join("game").path_join(rel).trim_suffix("/")
	var out := {}
	for file in DirAccess.get_files_at(home):
		out[rel + file] = FileAccess.get_file_as_string(home.path_join(file))
	for sub in DirAccess.get_directories_at(home) if deep else PackedStringArray():
		out.merge(_flat_folder(true, rel + sub + "/"))
	return out
