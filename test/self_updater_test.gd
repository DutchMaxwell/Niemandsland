extends GdUnitTestSuite
## Guards the risky file mechanics of the in-game self-updater (extract a release zip, copy it over
## the install) against a synthetic zip — no network, no touching the real install. The download
## (HTTPRequest) and the platform-specific relaunch are covered by the browser-download fallback.

const TMP := "user://_selfupdater_test"


## Starts and ends no program of ours. `new_game`: what the started version does; it gives the process id of what started it.
class Quiet extends SelfUpdater:
	var started: Array = []
	var reasons: Array[String] = []
	var ended := false
	var new_game := func() -> int: return OS.create_process("true", [])
	var refused_rename := 0   # the number of the one that fails

	func _init() -> void:
		start_limit_ms = 1000
		update_failed.connect(func(reason: String) -> void: reasons.append(reason))

	func _start(program: String, arguments: PackedStringArray) -> int:
		started.append([program, Array(arguments)])
		return new_game.call()

	func _quit() -> void:
		ended = true

	func _new_swap(record: UpdateRecord) -> InstallSwap:
		var swap := Refused.new(record)
		swap.number = refused_rename
		return swap


## A system that refuses one change of a name.
class Refused extends InstallSwap:
	var number := 0

	func _rename(from: String, to: String) -> Error:
		number -= 1
		return ERR_FILE_CANT_WRITE if number == 0 else super(from, to)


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
	(load("res://scripts/self_updater.gd") as GDScript).set("_menu_was_there", false)
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	UpdateRecord.lock_port = server.get_local_port()
	server.stop()


func after_test() -> void:
	UpdateRecord.free_lock()
	for app: String in ["Niemandsland.app", "My table.app"]:
		_forget(_record(app).home)
	for program: String in ["Niemandsland.x86_64", "table", "My table.bin", "Niemandsland.exe", "My table.exe"]:
		_forget(ProjectSettings.globalize_path(TMP.path_join("game")).path_join(program))
	_forget("/nowhere/table")
	OS.execute("chmod", ["-R", "u+rwX", ProjectSettings.globalize_path(TMP)])
	var u := SelfUpdater.new()
	u._rmrf(ProjectSettings.globalize_path(TMP))
	u.free()


func test_extract_writes_every_entry() -> void:
	var u: SelfUpdater = auto_free(SelfUpdater.new())
	var zip_path := _make_flat_zip("Linux")
	var dest := TMP.path_join("extracted")
	assert_bool(u._extract(zip_path, dest)).is_true()
	assert_bool(FileAccess.file_exists(dest.path_join("Niemandsland.x86_64"))).is_true()
	assert_bool(FileAccess.file_exists(dest.path_join("Niemandsland.pck"))).is_true()
	assert_str(FileAccess.get_file_as_string(dest.path_join("Niemandsland.pck"))).is_equal("new data")


func test_extract_rejects_a_corrupt_zip() -> void:
	var u: SelfUpdater = auto_free(SelfUpdater.new())
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TMP))
	var bad := TMP.path_join("bad.zip")
	var fa := FileAccess.open(bad, FileAccess.WRITE)
	fa.store_string("not a zip")
	fa.close()
	assert_bool(u._extract(bad, TMP.path_join("out"))).is_false()


# A damaged entry was written as an empty file and installed.
func test_extract_rejects_a_damaged_entry(entry: String, test_parameters := [["Niemandsland.x86_64"], ["Niemandsland.pck"]]) -> void:
	var zip_path := _make_flat_zip("Linux")
	var bytes := FileAccess.get_file_as_bytes(zip_path)
	var at := _find(bytes, entry.to_utf8_buffer()) + entry.length()
	bytes[at + 1] ^= 0xFF
	var file := FileAccess.open(zip_path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
	var u: SelfUpdater = auto_free(SelfUpdater.new())
	assert_bool(u._extract(zip_path, TMP.path_join("extracted"))).is_false()


# On a Mac the whole app was deleted before the new one was copied: a copy that failed left the player without a game.
func test_a_mac_app_that_cannot_be_copied_leaves_the_old_one_whole() -> void:
	var exe := _install_mac("Niemandsland.app")
	var before := _mac_folder()
	var u := _updater()
	u._exe = exe
	assert_bool(u._extract(_make_mac_zip(), TMP.path_join("extracted"))).is_true()
	OS.execute("chmod", ["000", ProjectSettings.globalize_path(TMP.path_join("extracted/Niemandsland.app/Contents/Resources/icon.icns"))])
	await u._apply_macos(ProjectSettings.globalize_path(TMP.path_join("extracted")))
	assert_dict(_mac_folder()).is_equal(before)
	assert_array(u.reasons).has_size(1)
	assert_array(u.started).is_empty()
	assert_bool(u.old_version_works).is_true()


# The old game waits for the answer of the new one and ends. It removes nothing: the old app waits until a later start has looked.
func test_a_mac_release_takes_the_place_when_the_new_game_has_started(app: String, test_parameters := [["Niemandsland.app"], ["My table.app"]]) -> void:
	var exe := _install_mac(app)
	var mac := ProjectSettings.globalize_path(TMP.path_join("Applications"))
	var before := _mac_folder()
	var u := _updater()
	u.start_limit_ms = 60_000
	u.new_game = _answers.bind(exe)
	await _update(u, exe)
	assert_array(u.reasons).is_empty()
	var number := _record(app).id
	assert_array(u.started).is_equal([["/usr/bin/open", ["-n", mac.path_join(app), "--args", "--", "--after-update=" + number]]])
	assert_bool(u.ended).is_true()
	assert_str(_record(app).state()).is_equal(UpdateRecord.STARTED)
	var fresh := _mac_folder()
	for file: String in before:
		if file != "/mine.txt":
			assert_str(fresh.get("/niemandsland-update-%s/old%s" % [number, file], "missing")).is_equal(before[file])
	assert_str(FileAccess.get_file_as_string(exe.get_base_dir().path_join("../Resources/Niemandsland.pck"))).is_equal("new data")
	assert_bool(_starts_later(exe, "the new one")).is_true()
	assert_array(Array(DirAccess.get_directories_at(mac))).is_equal([app])
	assert_str(FileAccess.get_file_as_string(exe.get_base_dir().path_join("../Resources/Niemandsland.pck"))).is_equal("new data")
	assert_str(FileAccess.get_file_as_string(mac.path_join("mine.txt"))).is_equal("mine")
	assert_str(_record(app).state()).is_empty()


# The word of the launcher is none: whatever keeps the new version from its menu, the player still sits in the old one, and it is whole.
func test_a_new_game_that_does_not_start_gives_the_old_app_back(what: String, says: String, test_parameters := [
		["nothing started", "could not be started"], ["the launcher gives up", "could not be started"],
		["it never gets to its menu", "within two minutes"]]) -> void:
	var exe := _install_mac("My table.app")
	var before := _mac_folder()
	var u := _updater()
	u.new_game = _starts_badly.bind(what)
	await _update(u, exe)
	assert_str(str(u.reasons)).contains(says)
	assert_bool(u.ended).is_false()
	assert_bool(u.old_version_works).is_true()
	assert_bool(UpdateRecord._lock.is_listening()).override_failure_message("the next copy finds the lock taken").is_false()
	assert_dict(_mac_folder("", false)).is_equal(before)
	# What comes up too late for the one that waited has to end again, and changes nothing. The next start throws the new files away.
	var number: String = str(u.started[0][1].back()).trim_prefix(SelfUpdater.AFTER_UPDATE)
	var after := _mac_folder()
	assert_bool(_comes_up(exe, "the new one", number)).is_false()
	assert_dict(_mac_folder()).is_equal(after)
	assert_bool(_starts_later(exe, "1.0")).is_true()
	assert_dict(_mac_folder()).is_equal(before)


# Two minutes are over and the old game cannot write down that it gives up. The new one may answer in the next instant and go on, so no file may move
# under it, and nobody can promise that the old version works.
func test_without_a_decision_no_file_moves(what: String, test_parameters := [["the record is gone"], ["the disk refuses it"]]) -> void:
	var exe := _install_mac("My table.app")
	var u := _updater()
	u.new_game = _starts_badly.bind(what)
	await _update(u, exe)
	assert_str(str(u.reasons)).contains("within two minutes")
	assert_bool(u.ended).is_false()
	assert_bool(u.old_version_works).is_false()
	assert_str(FileAccess.get_file_as_string(exe.get_base_dir().path_join("../Resources/Niemandsland.pck"))).is_equal("new data")
	var after := _mac_folder()
	var number: String = str(u.started[0][1].back()).trim_prefix(SelfUpdater.AFTER_UPDATE)
	assert_bool(_comes_up(exe, "the new one", number)).is_equal(what == "the disk refuses it")
	assert_dict(_mac_folder()).is_equal(after)
	DirAccess.remove_absolute(UpdateRecord.new(SelfUpdater.place_of(exe), number)._path(UpdateRecord.BACK))


# The player does not want to wait and unzips another version over the game. It is theirs, now and after the next start.
func test_a_mac_app_that_was_replaced_while_it_waited_stays() -> void:
	var exe := _install_mac("My table.app")
	var data := exe.get_base_dir().path_join("../Resources/Niemandsland.pck").simplify_path()
	var u := _updater()
	u.new_game = _is_replaced.bind(data)
	await _update(u, exe)
	assert_array(u.reasons).has_size(1)
	assert_bool(u.old_version_works).is_false()
	assert_str(FileAccess.get_file_as_string(data)).is_equal("third")
	assert_bool(_starts_later(exe, "another one")).is_true()
	assert_str(FileAccess.get_file_as_string(data)).is_equal("third")


# The answer and the giving up are the same change of one name: who comes first decides, and the other one does nothing.
func test_the_first_of_answer_and_giving_up_decides(answers_first: bool, test_parameters := [[true], [false]]) -> void:
	var exe := _install_mac("Niemandsland.app")
	var swap := _laid(exe)
	var laid := _mac_folder()
	if answers_first:
		assert_bool(_comes_up(exe, "1.1", swap._record.id)).is_true()
		assert_bool(swap._record.change(UpdateRecord.BACK)).is_false()
	else:
		assert_bool(swap._record.change(UpdateRecord.BACK)).is_true()
		assert_bool(_comes_up(exe, "1.1", swap._record.id)).is_false()
	assert_dict(_mac_folder()).is_equal(laid)


# A new game of an earlier try was held up before its menu. The old files went back, a second try has laid its own, and that one is broken. Only
# the game of the second try may answer for it. A game with the number from before that was started by hand does not answer either.
func test_a_game_of_an_earlier_try_answers_for_nobody() -> void:
	var exe := _install_mac("Niemandsland.app")
	var first := _laid(exe)
	var late := first._record.id
	first._record.change(UpdateRecord.BACK)
	first.put_back()
	assert_bool(_starts_later(exe, "1.0")).is_true()
	var second := _laid(exe)
	var laid := _mac_folder()
	assert_bool(_comes_up(exe, "1.1", late)).is_false()
	assert_str(second._record.state()).is_equal(UpdateRecord.OPEN)
	var waits := _lock_of_another_program()
	assert_bool(_comes_up(exe, "1.0", "")).is_true()
	waits.stop()
	assert_str(second._record.state()).is_equal(UpdateRecord.OPEN)
	assert_dict(_mac_folder()).is_equal(laid)


# A try is looked at once in a game's life, and never while the copy that installs it is still there.
func test_a_start_looks_once_and_not_while_another_copy_installs() -> void:
	var exe := "/nowhere/table"
	var record := UpdateRecord.new(exe)
	assert_bool(record.begin("1.0", {exe: {"new": {"": "1"}, "old": {}}})).is_true()   # its folder is gone, so a look closes it
	var other := _lock_of_another_program()
	assert_bool(_comes_up(exe, "1.0", "")).is_true()
	other.stop()
	assert_str(record.state()).is_equal(UpdateRecord.OPEN)
	assert_bool(SelfUpdater.menu_is_there(exe, "1.0", [])).is_true()   # the same game comes back to its menu
	assert_str(record.state()).is_equal(UpdateRecord.OPEN)
	assert_bool(_starts_later(exe, "1.1")).is_true()
	assert_str(record.state()).is_empty()


# The game the update has started has answered, and the old one is about to end: a second one that was started by hand goes on beside it.
func test_a_new_version_started_by_hand_goes_on_when_the_other_has_answered() -> void:
	var exe := _install_mac("Niemandsland.app")
	var swap := _laid(exe)
	assert_bool(swap._record.change(UpdateRecord.STARTED)).is_true()
	var other := _lock_of_another_program()
	assert_bool(_comes_up(exe, "1.1", "")).is_true()
	other.stop()
	assert_str(swap._record.state()).is_equal(UpdateRecord.STARTED)


# While the old game waits, only the new version over its own files answers by hand: not a copy that reads the record while it is being written, not one
# that comes up before the names have changed, and not an old version that was started before.
func test_a_start_by_hand_that_is_not_surely_the_new_version_does_not_answer(what: String, version: String, test_parameters := [
		["nothing is written yet", "1.0"], ["half of it is written", "1.0"], ["the old files are still there", "1.1"], ["an old version", "1.0"]]) -> void:
	var exe := _install_mac("Niemandsland.app")
	var swap := _laid(exe)
	var record: String = swap._record._path(UpdateRecord.OPEN)
	var written := FileAccess.get_file_as_string(record)
	if what == "nothing is written yet":
		_write(record, "")
	elif what == "half of it is written":
		_write(record, written.left(60))
	elif what == "the old files are still there":
		assert_bool(swap.put_back()).is_true()
	var before := _mac_folder()
	var other := _lock_of_another_program()
	assert_bool(_comes_up(exe, version, "")).is_true()
	other.stop()
	assert_str(swap._record.state()).is_equal(UpdateRecord.OPEN)
	assert_dict(_mac_folder()).is_equal(before)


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


# The same, but the new game was held up before its menu and comes up first. The lock is free, and it has the right number: it removes nothing, so the
# start after it still finds every file and makes the game whole.
func test_a_new_game_that_was_held_up_makes_no_mix_final(given_up: bool, test_parameters := [[false], [true]]) -> void:
	var exe := _small_game()
	for stop: Dictionary in _all_stops(exe, given_up):
		_go_back_to(stop, exe)
		var before := _flat_folder(true)
		var waited_for := UpdateRecord.new(exe).state() == UpdateRecord.OPEN
		assert_bool(_comes_up(exe, "1.1", UpdateRecord.new(exe).id)).is_equal(waited_for)
		assert_dict(_flat_folder(true)).is_equal(before)
		if stop.has(exe) and stop.has(exe + ".pck"):
			_starts_later(exe, "1.0" if stop[exe + ".pck"].contains("old") else "1.1")
			var texts := _flat_folder(true).values()
			assert_array(texts).has_size(3)
			assert_bool(texts.all(func(text: String) -> bool: return text == texts[0])).is_true()


# The published packages hold the data file first. It tells the version, so it has to change last.
func test_the_data_file_of_a_flat_release_comes_last() -> void:
	var u: SelfUpdater = auto_free(SelfUpdater.new())
	u._exe = _install_flat("Linux", "table", "table.pck")
	u._unpacked = {"Niemandsland.pck": "", "libnml_core_godot.so": "", "LICENSE": "", "Niemandsland.x86_64": ""}
	assert_str(u._flat_release("", "Niemandsland.x86_64", "libnml_core_godot.so").keys().back()).is_equal(u._exe.get_basename() + ".pck")


# The lock is a port, and a port may bring up the question of a firewall: a game without an update opens none.
func test_an_ordinary_start_does_not_ask_for_the_lock() -> void:
	var exe := "/nowhere/table"
	UpdateRecord.take_lock()
	assert_bool(_comes_up(exe, "1.0", "")).is_true()
	assert_bool(UpdateRecord._lock.is_listening()).is_true()


# On a Mac the system starts an app, and without `-n` it only shows the one that runs already: the whole game would never start after a mix.
func test_a_game_starts_a_second_time_beside_itself(exe: String, command: Array, test_parameters := [
		["/games/table", ["/games/table", ["--"]]],
		["/Applications/My table.app/Contents/MacOS/Niemandsland", ["/usr/bin/open", ["-n", "/Applications/My table.app", "--args", "--"]]]]) -> void:
	assert_array(SelfUpdater._command(exe, ["--"])).is_equal(command)


func test_an_incomplete_mac_release_is_refused(file: String, test_parameters := [["MacOS/Niemandsland"], ["Resources/Niemandsland.pck"],
		["Frameworks/libnml_core_godot.dylib"], ["Info.plist"]]) -> void:
	await _refused({file: null}, "the download")


func test_a_mac_release_without_an_app_is_refused() -> void:
	await _refused({"": null}, "incomplete")


func test_a_mac_release_must_name_its_program(plist: String, test_parameters := [
		["<key>CFBundleExecutable</key><string>Helper</string><key>CFBundleName</key><string>Niemandsland</string></plist>"],
		["<key>CFBundleName</key><string>Niemandsland</string></plist>"], ["bplist00 CFBundleExecutable Niemandsland"],
		["<!-- <key>CFBundleExecutable</key>\n<string>Niemandsland</string> --><key>CFBundleExecutable</key><string>Helper</string></plist>"],
		["<!-- <key>CFBundleExecutable</key><string>Niemandsland</string> --><key>CFBundleName</key><string>Niemandsland</string></plist>"],
		["<key>CFBundleExecutable</key><string>Niemandsland</string><key>CFBundleExecutable</key><string>Helper</string></plist>"],
		["<plist><dict><key>CFBundleExecutable</key><string>Niemandsland</string>"]]) -> void:
	await _refused({"Info.plist": plist.to_utf8_buffer()}, "no program that can start")


func test_a_mac_release_must_hold_a_mac_program(what: String, test_parameters := [["one byte"], ["a text"], ["cut short"], ["no program inside"],
		["an empty one inside"], ["one kind only"], ["another head"]]) -> void:
	var program := _mac_program()
	match what:
		"one byte":
			program = PackedByteArray([0xCA])
		"a text":
			program = "#!/bin/sh\necho this file is long enough to be read as the head of a program\n".to_utf8_buffer()
		"cut short":
			program = program.slice(0, program.size() - 1)
		"no program inside":
			program[80] = 0
		"another head":
			program[0] = 0xCB
		"an empty one inside":
			program[16 + 20 + 7] = 0
		"one kind only":
			program[7] = 1
	await _refused({"MacOS/Niemandsland": program}, "no program that can start")


# A second try after the old app could not get its name back, or after the new one has answered and was thrown away, or without any earlier try: the
# notice said that the version "still works" where no app was, also when the download itself was bad.
func test_a_mac_app_that_is_not_there_is_not_said_to_work(changed: Dictionary, state: String, test_parameters := [[{}, "open"],
		[{"Info.plist": null}, "open"], [{}, "started"], [{"Info.plist": null}, ""]]) -> void:
	var exe := _install_mac("Niemandsland.app")
	var swap := _laid(exe)
	if state.is_empty():
		swap.clean()
	else:
		swap._record.change(state)
	InstallSwap.remove(SelfUpdater.place_of(exe))
	UpdateRecord.free_lock()
	var before := _mac_folder()
	var u := _updater()
	await _update(u, exe, changed)
	assert_dict(_mac_folder()).is_equal(before)
	assert_array(u.reasons).has_size(1)
	assert_bool(u.old_version_works).is_false()
	assert_str(swap._record.state()).is_equal(state)


# Another copy of the game is changing names at this moment and has the app aside. Who cannot look promises nothing, also when the app stands there.
func test_a_busy_lock_promises_nothing(aside: bool, test_parameters := [[true], [false]]) -> void:
	var exe := _install_mac("Niemandsland.app")
	var other := TCPServer.new()
	assert_int(other.listen(UpdateRecord.lock_port, "127.0.0.1")).is_equal(OK)
	if aside:
		DirAccess.rename_absolute(SelfUpdater.place_of(exe), SelfUpdater.place_of(exe) + ".aside")
	var u := _updater()
	await _update(u, exe, {"Info.plist": null})
	other.stop()
	assert_array(u.reasons).has_size(1)
	assert_bool(u.old_version_works).is_false()


# The new version never came up and the way back was refused. Another copy of the old game has put the try aside since, so no try is open any more.
func test_after_a_try_was_put_aside_nothing_is_promised() -> void:
	var exe := _install_mac("Niemandsland.app")
	var swap := _laid(exe)
	assert_bool(swap._record.change(UpdateRecord.BACK)).is_true()
	assert_bool(_starts_later(exe, "1.0")).is_true()
	assert_str(swap._record.state()).is_equal(UpdateRecord.KEPT)
	var u := _updater()
	await _update(u, exe, {"Info.plist": null})
	assert_array(u.reasons).has_size(1)
	assert_bool(u.old_version_works).is_false()


# The same, and the next update starts from these files: its way back leads to them, not to a version that is known to work.
func test_the_way_back_to_files_nobody_has_answered_for_promises_nothing() -> void:
	var exe := _install_mac("Niemandsland.app")
	var swap := _laid(exe)
	swap._record.change(UpdateRecord.BACK)
	assert_bool(_starts_later(exe, "1.0")).is_true()
	var before := _mac_folder("", false)
	var u := _updater()
	u.new_game = _starts_badly.bind("nothing started")
	await _update(u, exe)
	assert_str(str(u.reasons)).contains("could not be started")
	assert_dict(_mac_folder("", false)).is_equal(before)
	assert_bool(u.old_version_works).is_false()


# A start has put the old files back, only the folder of the try could not be removed.
func test_old_files_that_went_back_work_also_when_their_folder_stays() -> void:
	var exe := _install_mac("Niemandsland.app")
	var swap := _laid(exe)
	swap._record.change(UpdateRecord.BACK)
	assert_bool(swap.put_back()).is_true()
	assert_bool(swap._record.change(UpdateRecord.KEPT, UpdateRecord.BACK)).is_true()
	var u := _updater()
	await _update(u, exe, {"Info.plist": null})
	assert_array(u.reasons).has_size(1)
	assert_bool(u.old_version_works).is_true()


# The program is there, but is the version whole? New files nobody has answered for, or with one missing, are not said to work.
func test_only_a_whole_mac_app_is_said_to_work(state: String, whole: bool, works: bool, test_parameters := [["started", true, true],
		["started", false, false], ["open", true, false], ["open", false, false]]) -> void:
	var exe := _install_mac("Niemandsland.app")
	var swap := _laid(exe)
	if state == UpdateRecord.STARTED:
		swap._record.change(state)
	if not whole:
		DirAccess.remove_absolute(exe.get_base_dir().path_join("../Resources/Niemandsland.pck").simplify_path())
	UpdateRecord.free_lock()
	var before := _mac_folder()
	var u := _updater()
	await _update(u, exe)
	assert_dict(_mac_folder()).is_equal(before)
	assert_array(u.reasons).has_size(1)
	assert_str(str(u.reasons)).contains("an earlier update is not finished")
	assert_bool(u.old_version_works).is_equal(works)
	assert_bool(UpdateRecord._lock.is_listening()).override_failure_message("the next copy finds the lock taken").is_false()


func test_the_notice_says_what_happened_and_what_to_do(old_works: bool, says: String, test_parameters := [
		[true, "The installed version still works."], [false, "may not be complete"]]) -> void:
	assert_str(SelfUpdater.notice("the disk is full", old_works, "https://a.page")).contains("could not be installed: the disk is full.").contains(says) \
		.contains("If it does not open").contains("https://a.page")


# ===== helpers =====

func _make_flat_zip(system: String, changed := {}) -> String:
	var files := _new_game(system, SelfUpdater.FLAT[system].program, "Niemandsland.pck")
	files.erase("mine.txt")
	files.merge(changed, true)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TMP))
	var zip_path := TMP.path_join("rel.zip")
	var packer := ZIPPacker.new()
	packer.open(ProjectSettings.globalize_path(zip_path))
	for file: String in files:
		if files[file] != null:
			packer.start_file(file); packer.write_file(files[file].to_utf8_buffer()); packer.close_file()
	packer.close()
	return zip_path


## Where `part` begins in `bytes`, -1 if nowhere.
func _find(bytes: PackedByteArray, part: PackedByteArray) -> int:
	for at in bytes.size() - part.size() + 1:
		if bytes.slice(at, at + part.size()) == part:
			return at
	return -1


# A file that was overwritten in place left a mix of two versions when the next one failed.
func test_a_flat_game_that_cannot_be_copied_stays_whole(system: String, test_parameters := [["Linux"], ["Windows"]]) -> void:
	var exe := _install_flat(system, SelfUpdater.FLAT[system].program, "Niemandsland.pck")
	var before := _flat_folder()
	var u := _updater()
	u._exe = exe
	assert_bool(u._extract(_make_flat_zip(system), TMP.path_join("extracted"))).is_true()
	OS.execute("chmod", ["000", ProjectSettings.globalize_path(TMP.path_join("extracted/THIRD_PARTY.md"))])
	await u._apply_flat(ProjectSettings.globalize_path(TMP.path_join("extracted")), system)
	assert_dict(_flat_folder()).is_equal(before)
	assert_array(u.reasons).has_size(1)
	assert_array(u.started).is_empty()
	assert_bool(u.old_version_works).is_true()


func test_a_flat_release_takes_the_names_it_finds(system: String, program: String, data: String, test_parameters := [
		["Linux", "Niemandsland.x86_64", "Niemandsland.pck"], ["Linux", "table", "table.pck"], ["Linux", "My table.bin", "My table.bin.pck"],
		["Windows", "Niemandsland.exe", "Niemandsland.pck"], ["Windows", "My table.exe", "My table.pck"]]) -> void:
	var exe := _install_flat(system, program, data)
	var u := _updater()
	u.start_limit_ms = 60_000
	u.new_game = _answers.bind(exe)
	await _update_flat(u, system, exe)
	assert_array(u.reasons).is_empty()
	assert_array(u.started).is_equal([[exe, ["--", "--after-update=" + UpdateRecord.new(exe).id]]])
	assert_bool(u.ended).is_true()
	assert_dict(_flat_folder()).is_equal(_new_game(system, program, data))
	assert_bool(_starts_later(exe, "the new one")).is_true()
	assert_dict(_flat_folder(true)).is_equal(_new_game(system, program, data))
	assert_bool(FileAccess.get_unix_permissions(exe) & FileAccess.UNIX_EXECUTE_OWNER != 0).is_true()
	assert_str(UpdateRecord.new(exe).state()).is_empty()


# The suite runs on Linux, so the updater has to look for the Linux package by itself.
func test_a_flat_release_is_looked_for_as_the_system_needs_it() -> void:
	var exe := _install_flat("Linux", "table", "table.pck")
	var u := _updater()
	u.start_limit_ms = 60_000
	u.new_game = _answers.bind(exe)
	u._exe = exe
	assert_bool(u._extract(_make_flat_zip("Linux"), TMP.path_join("extracted"))).is_true()
	u._apply(ProjectSettings.globalize_path(TMP.path_join("extracted")))
	for i in 600:
		if u.ended or not u.reasons.is_empty():
			break
		await get_tree().create_timer(0.05).timeout
	assert_array(u.reasons).is_empty()
	assert_bool(u.ended).is_true()
	assert_dict(_flat_folder()).is_equal(_new_game("Linux", "table", "table.pck"))


# The program is running while its name changes, and it may be a new version that crashes: real processes here.
func test_a_flat_game_gets_its_files_back_while_it_runs(new_game: String, test_parameters := [["false"], ["true"]]) -> void:
	var exe := _install_flat("Linux", "Niemandsland.x86_64", "Niemandsland.pck")
	OS.execute("cp", ["-L", "/usr/bin/bash", exe])   # a shell runs under any name, `sleep` does not on every system
	OS.execute("chmod", ["+x", exe])
	var before := FileAccess.get_sha256(exe)
	var up := ProjectSettings.globalize_path(TMP.path_join("the old game runs"))
	var pid := OS.create_process(exe, ["-c", "touch '%s'; for i in {1..60}; do sleep 1; done" % up])
	for i in 100:
		if FileAccess.file_exists(up):
			break
		await get_tree().create_timer(0.05).timeout
	assert_bool(FileAccess.file_exists(up) and OS.is_process_running(pid)).override_failure_message("fixture: the old game does not run").is_true()
	var u := _updater()
	u.new_game = _stands_there_and_runs.bind(exe, new_game)
	await _update_flat(u, "Linux", exe)
	assert_bool(OS.is_process_running(pid)).is_true()
	OS.kill(pid)
	assert_array(u.reasons).has_size(1)
	assert_str(FileAccess.get_sha256(exe)).is_equal(before)
	assert_bool(u.old_version_works).is_true()


# The game the update has started hangs, and the player starts the new version by hand. It has reached its menu: the old game ends, and no file goes
# away under the game that is played.
func test_a_new_version_started_by_hand_answers_over_flat_files_too(app: bool, test_parameters := [[true], [false]]) -> void:
	var exe := _install_mac("Niemandsland.app") if app else _install_flat("Linux", "table", "table.pck")
	var u := _updater()
	u.start_limit_ms = 60_000
	u.new_game = _hangs_and_another_is_started.bind(exe)
	if app:
		await _update(u, exe)
	else:
		await _update_flat(u, "Linux", exe)
	assert_array(u.reasons).is_empty()
	assert_bool(u.ended).is_true()
	assert_str(UpdateRecord.new(SelfUpdater.place_of(exe)).state()).is_equal(UpdateRecord.STARTED)
	assert_str(FileAccess.get_file_as_string(exe)).is_not_equal("old")


# As on a Mac: what the player has unzipped over the waiting game is theirs.
func test_a_flat_game_that_was_replaced_while_it_waited_stays(system: String, test_parameters := [["Linux"], ["Windows"]]) -> void:
	var exe := _install_flat(system, SelfUpdater.FLAT[system].program, "Niemandsland.pck")
	var u := _updater()
	u.new_game = _is_replaced.bind(exe.get_base_dir().path_join("Niemandsland.pck"))
	await _update_flat(u, system, exe)
	assert_array(u.reasons).has_size(1)
	assert_bool(u.old_version_works).is_false()
	for later in 2:
		assert_str(_flat_folder()["Niemandsland.pck"]).is_equal("third")
		assert_str(_flat_folder()[exe.get_file()]).is_equal(SelfUpdater.FLAT[system].head + "new program")
		assert_bool(_starts_later(exe, "another one")).is_true()


# Nobody has seen yet whether Windows changes the name of a running program here. When it refuses one, no file may have moved.
func test_a_refused_name_keeps_the_old_game(number: int, test_parameters := [[1], [2], [3], [4], [5], [6], [7]]) -> void:
	var exe := _install_flat("Windows", "Niemandsland.exe", "Niemandsland.pck")
	var before := _flat_folder()
	var u := _updater()
	u.refused_rename = number
	await _update_flat(u, "Windows", exe)
	assert_dict(_flat_folder()).is_equal(before)
	assert_array(u.reasons).is_equal(["the new files could not take the place of the old ones"])
	assert_array(u.started).is_empty()
	assert_bool(u.ended).is_false()
	assert_bool(u.old_version_works).is_true()


func test_a_flat_release_that_is_not_whole_is_refused(system: String, file: String, text: Variant, says: String, test_parameters := [
		["Linux", "Niemandsland.x86_64", null, "incomplete"], ["Linux", "Niemandsland.pck", null, "incomplete"],
		["Linux", "libnml_core_godot.so", null, "incomplete"], ["Linux", "Niemandsland.pck", "", "damaged"],
		["Linux", "Niemandsland.x86_64", "MZ and a text", "start on Linux"], ["Windows", "Niemandsland.exe", null, "incomplete"],
		["Windows", "nml_core_godot.dll", null, "incomplete"], ["Windows", "Niemandsland.exe", "a text", "start on Windows"]]) -> void:
	await _refused_flat(system, _install_flat(system, SelfUpdater.FLAT[system].program, "Niemandsland.pck"), {file: text}, says)


func test_a_flat_game_without_its_data_file_is_refused(system: String, test_parameters := [["Linux"], ["Windows"]]) -> void:
	await _refused_flat(system, _install_flat(system, SelfUpdater.FLAT[system].program, "Other.pck"), {}, "data file")


# A program that Windows ends for a fault has an exit code below zero here.
func test_every_exit_code_but_running_and_success_is_a_failure(code: int, failed: bool, test_parameters := [
		[-1, false], [0, false], [1, true], [139, true], [-1073741819, true]]) -> void:
	assert_bool(SelfUpdater.has_failed(code)).is_equal(failed)


# Methods and not lambdas: with a lambda that uses the suite gdUnit cannot read the parameters of the first parametrised case.
func _starts_badly(what: String) -> int:
	match what:
		"nothing started":
			return -1
		"the launcher gives up":
			return OS.create_process("false", [])
		"the record is gone":
			_record("My table.app").close()
		"the disk refuses it":   # a folder has the name the record would get
			DirAccess.make_dir_absolute(_record("My table.app")._path(UpdateRecord.BACK))
	return OS.create_process("true", [])


func _is_replaced(data: String) -> int:
	_write(data, "third")
	return OS.create_process("true", [])


func _stands_there_and_runs(exe: String, program: String) -> int:
	assert_str(FileAccess.get_file_as_string(exe)).is_equal(SelfUpdater.FLAT.Linux.head + "new program")
	return OS.create_process(program, [])


func _updater() -> Quiet:
	var u: Quiet = auto_free(Quiet.new())
	add_child(u)
	return u


## The whole way of a Mac from the downloaded file on. `changed`: files of the release with other bytes, null = left out.
func _update(u: Quiet, exe: String, changed := {}) -> void:
	u._exe = exe
	if u._extract(_make_mac_zip(changed), TMP.path_join("extracted")):
		await u._apply_macos(ProjectSettings.globalize_path(TMP.path_join("extracted")))
	else:
		u._fail("the download is damaged")


func _update_flat(u: Quiet, system: String, exe: String, changed := {}) -> void:
	u._exe = exe
	if u._extract(_make_flat_zip(system, changed), TMP.path_join("extracted")):
		await u._apply_flat(ProjectSettings.globalize_path(TMP.path_join("extracted")), system)
	else:
		u._fail("the download is damaged")


func _refused_flat(system: String, exe: String, changed: Dictionary, says: String) -> void:
	var before := _flat_folder()
	var u := _updater()
	await _update_flat(u, system, exe, changed)
	assert_dict(_flat_folder()).is_equal(before)
	assert_array(u.reasons).has_size(1)
	assert_str(str(u.reasons)).contains(says)
	assert_array(u.started).is_empty()
	assert_bool(u.old_version_works).is_true()


func _install_flat(system: String, program: String, data: String) -> String:
	var home := ProjectSettings.globalize_path(TMP.path_join("game"))
	_write(home.path_join("mine.txt"), "mine")
	for file: String in [program, data, SelfUpdater.FLAT[system].library]:
		_write(home.path_join(file), "old")
	return home.path_join(program)


func _new_game(system: String, program: String, data: String) -> Dictionary:
	return {program: SelfUpdater.FLAT[system].head + "new program", data: "new data", SelfUpdater.FLAT[system].library: "new core",
		"THIRD_PARTY.md": "new text", "mine.txt": "mine"}


## `deep`: with everything below it, also what an update has laid down.
func _flat_folder(deep := false, rel := "") -> Dictionary:
	var home := TMP.path_join("game").path_join(rel).trim_suffix("/")
	var out := {}
	for file in DirAccess.get_files_at(home):
		out[rel + file] = FileAccess.get_file_as_string(home.path_join(file))
	for sub in DirAccess.get_directories_at(home) if deep else PackedStringArray():
		out.merge(_flat_folder(true, rel + sub + "/"))
	return out


## The new version as a second program: it gets to its menu with what the update has handed to it.
func _answers(exe: String) -> int:
	return OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s",
		"res://test/support/update_word_program.gd", "--", exe, "the new one", str(UpdateRecord.lock_port),
		SelfUpdater.AFTER_UPDATE + UpdateRecord.new(SelfUpdater.place_of(exe)).id])


## The one the update has started never gets to its menu, and another process comes up without any argument.
func _hangs_and_another_is_started(exe: String) -> int:
	OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s",
		"res://test/support/update_word_program.gd", "--", exe, "the new one", str(UpdateRecord.lock_port)])
	return OS.create_process("true", [])


## The first menu of another game from this place. `number`: of the try that has started it, empty for a start by hand.
func _comes_up(exe: String, version: String, number: String) -> bool:
	(load("res://scripts/self_updater.gd") as GDScript).set("_menu_was_there", false)
	return SelfUpdater.menu_is_there(exe, version, [] if number.is_empty() else [SelfUpdater.AFTER_UPDATE + number])


## A start by hand after every other game has ended, so the lock is free; afterwards it is free again.
func _starts_later(exe: String, version: String) -> bool:
	UpdateRecord.free_lock()
	var goes_on := _comes_up(exe, version, "")
	assert_bool(UpdateRecord._lock.is_listening()).is_false()
	return goes_on


## An update whose names have all changed, and the game that waited for it was killed: nobody holds the lock.
func _laid(exe: String) -> InstallSwap:
	var new_app := ProjectSettings.globalize_path(TMP.path_join("package.app"))
	var files := {}
	for file: String in ["/Contents/MacOS/Niemandsland", "/Contents/Resources/Niemandsland.pck"]:
		_write(new_app + file, "new " + file)
		files[file] = ("new " + file).sha256_text()
	var swap := InstallSwap.new(UpdateRecord.new(SelfUpdater.place_of(exe)))
	assert_bool(swap.lay_beside("1.0", {SelfUpdater.place_of(exe): {"from": new_app, "files": files}})).override_failure_message(swap.why).is_true()
	assert_bool(swap.swap()).is_true()
	UpdateRecord.free_lock()
	return swap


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


func _refused(changed: Dictionary, says: String) -> void:
	var exe := _install_mac("Niemandsland.app")
	var before := _mac_folder()
	var u := _updater()
	await _update(u, exe, changed)
	assert_dict(_mac_folder()).is_equal(before)
	assert_array(u.reasons).has_size(1)
	assert_str(str(u.reasons)).contains(says)
	assert_array(u.started).is_empty()
	assert_bool(u.old_version_works).is_true()


## Every try on record there, the ones put aside too: the next case starts without them.
func _forget(place: String) -> void:
	var record := UpdateRecord.new(place)
	for number: String in record.numbers(false) + record.numbers(true):
		UpdateRecord.new(place, number).close()


func _record(app: String) -> UpdateRecord:
	return UpdateRecord.new(ProjectSettings.globalize_path(TMP.path_join("Applications")).path_join(app))


## An installed app beside a file of the player; the path of its program.
func _install_mac(app: String) -> String:
	var mac := ProjectSettings.globalize_path(TMP.path_join("Applications"))
	_write(mac.path_join("mine.txt"), "mine")
	for file: String in ["MacOS/Niemandsland", "Resources/Niemandsland.pck", "Info.plist"]:
		_write(mac.path_join(app).path_join("Contents").path_join(file), "old")
	return mac.path_join(app).path_join("Contents/MacOS/Niemandsland")


func _make_mac_zip(changed := {}) -> String:
	var files := {"MacOS/Niemandsland": _mac_program(), "Resources/Niemandsland.pck": "new data".to_utf8_buffer(),
		"Resources/icon.icns": "icon".to_utf8_buffer(), "Frameworks/libnml_core_godot.dylib": "core".to_utf8_buffer(),
		"Info.plist": "<plist><dict>\n\t<key>CFBundleExecutable</key>\n\t<string>Niemandsland</string>\n</dict></plist>\n".to_utf8_buffer()}
	files.merge(changed, true)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TMP))
	var packer := ZIPPacker.new()
	packer.open(ProjectSettings.globalize_path(TMP.path_join("mac.zip")))
	packer.start_file("LICENSE"); packer.write_file("text".to_utf8_buffer()); packer.close_file()
	for file: String in files:
		if files[file] != null and not changed.has(""):
			packer.start_file("Niemandsland.app/Contents/" + file); packer.write_file(files[file]); packer.close_file()
	packer.close()
	return TMP.path_join("mac.zip")


## The head of a program for two kinds of Mac as the exported game has it, each of them sixteen bytes long.
func _mac_program() -> PackedByteArray:
	var buffer := StreamPeerBuffer.new()
	buffer.big_endian = true
	for number: int in [0xCAFEBABE, 2, 0x01000007, 3, 64, 16, 14, 0x0100000C, 0, 80, 16, 14, 0, 0, 0, 0, 0xCFFAEDFE, 1, 2, 3, 0xCFFAEDFE, 4, 5, 6]:
		buffer.put_u32(number)
	return buffer.data_array


## `ours`: also what an update has laid down.
func _mac_folder(rel := "", ours := true) -> Dictionary:
	var out := {}
	var dir := DirAccess.open(ProjectSettings.globalize_path(TMP.path_join("Applications" + rel)))
	for file in dir.get_files():
		out[rel + "/" + file] = FileAccess.get_file_as_string(dir.get_current_dir().path_join(file))
	for sub in dir.get_directories():
		if ours or not sub.begins_with("niemandsland-update-"):
			out.merge(_mac_folder(rel + "/" + sub))
	return out


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var fa := FileAccess.open(path, FileAccess.WRITE)
	fa.store_string(text)
	fa.close()
