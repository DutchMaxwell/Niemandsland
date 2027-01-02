extends GdUnitTestSuite
## `InstallSwap` on made-up folders: whatever goes wrong, a whole game lies there and nothing of the player's is touched. Every case runs
## for single files (Linux) and for one whole .app folder (macOS).

const TMP := "user://_install_swap_test"
const MB := 1024 * 1024
## What a player keeps beside the game.
const MINE := {"my notes.txt": "mine", "screenshots/one.png": "picture", ".hidden": "hidden", "My.update-new.app/notes.txt": "mine too",
	"niemandsland-update-0123456789abcdef/old/notes.txt": "mine as well"}

var _home: String
var _package: String
var _record: UpdateRecord


## Fails on purpose: a number counts the calls from 1, 0 = never.
class Faulty extends InstallSwap:
	var fail_copy := 0
	var cut_copy := 0
	var fail_rename: Array[int] = []
	var space := 1 << 40
	var copies := 0
	var renames := 0
	var before_each := Callable()   # what to do before every copy and every change of a name

	func _copy_file(from: String, to: String) -> Error:
		if before_each.is_valid():
			before_each.call()
		copies += 1
		if copies == fail_copy:
			return ERR_FILE_CANT_WRITE
		var result := super(from, to)
		if copies == cut_copy:
			var whole := FileAccess.get_file_as_bytes(to)
			var file := FileAccess.open(to, FileAccess.WRITE)
			file.store_buffer(whole.slice(0, whole.size() - 1))
		return result

	func _rename(from: String, to: String) -> Error:
		if before_each.is_valid():
			before_each.call()
		renames += 1
		return FAILED if renames in fail_rename else super(from, to)

	func _space_left(_folder: String) -> int:
		return space


## The disk with the player's data is full: nothing of the note stays.
class Forgetful extends UpdateRecord:
	func read() -> Dictionary:
		return {}


## The disk of the game is full: our mark cannot be written, because something else has its name.
class Unmarked extends UpdateRecord:
	func begin(version: String, places: Dictionary) -> bool:
		var written := super(version, places)
		DirAccess.make_dir_recursive_absolute(home.get_base_dir().path_join("niemandsland-update-" + id).path_join(InstallSwap.MARK))
		return written


func before_test() -> void:
	UpdateRecord.lock_port = _free_port()
	InstallSwap.remove(ProjectSettings.globalize_path(TMP))
	_home = ProjectSettings.globalize_path(TMP.path_join("game"))
	_package = ProjectSettings.globalize_path(TMP.path_join("package"))


func after_test() -> void:
	UpdateRecord.free_lock()
	_close_all()
	OS.execute("chmod", ["-R", "u+rwX", ProjectSettings.globalize_path(TMP)])
	InstallSwap.remove(ProjectSettings.globalize_path(TMP))


func test_the_new_files_take_the_place_and_the_old_ones_wait_in_our_folder(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var before := _tree(_home)
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release)).override_failure_message(swap.why).is_true()
	assert_dict(_without_ours(_tree(_home), swap)).is_equal(before)
	assert_str(FileAccess.get_file_as_string(swap._folder().path_join(InstallSwap.MARK))).is_equal(_record.id)
	assert_bool(swap.swap()).override_failure_message(swap.why).is_true()
	assert_dict(_game_files(release)).is_equal(_new_files(release))
	assert_dict(_waiting(swap)).is_equal(_old_files(before, release))
	assert_dict(_of_the_player()).is_equal(MINE)
	assert_str(_record.state()).is_equal(UpdateRecord.OPEN)
	var program := _home.path_join("Niemandsland.app/Contents/MacOS/Niemandsland" if app else "Niemandsland.x86_64")
	assert_bool(FileAccess.get_unix_permissions(program) & FileAccess.UNIX_EXECUTE_OWNER != 0).is_true()


func test_the_old_files_go_back(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var before := _tree(_home)
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
	assert_bool(swap.stands(InstallSwap.OLD)).is_false()
	assert_bool(swap.put_back()).is_true()
	assert_bool(swap.stands(InstallSwap.OLD)).is_true()
	assert_dict(_without_ours(_tree(_home), swap)).is_equal(before)
	assert_bool(swap.put_back()).override_failure_message("once more").is_true()
	assert_dict(_without_ours(_tree(_home), swap)).is_equal(before)


func test_a_copy_that_fails_or_is_cut_short_changes_nothing(app: bool, cut: bool, test_parameters := [[false, false], [false, true], [true, false], [true, true]]) -> void:
	for number in range(1, 5):
		var release := _game(app)
		var before := _tree(_home)
		var swap := _swap()
		if cut:
			swap.cut_copy = number
		else:
			swap.fail_copy = number
		assert_bool(swap.lay_beside("1.0", release)).is_false()
		assert_str(swap.why).contains("could not be written completely")
		assert_int(swap.renames).is_equal(0)
		assert_dict(_tree(_home)).is_equal(before)
		assert_str(_record.state()).is_empty()


# `new_first`: a file that came with this release stands in its place already when a later name cannot change.
func test_a_name_that_cannot_change_puts_every_old_file_back(app: bool, renames: int, new_first: bool, test_parameters := [
		[false, 7, false], [false, 7, true], [true, 2, false]]) -> void:
	for number in range(1, renames + 1):
		var release := _game(app)
		if new_first:
			var order := release.keys()
			order.reverse()
			release = order.reduce(func(turned: Dictionary, place: String) -> Dictionary: return turned.merged({place: release[place]}), {})
		var before := _tree(_home)
		var swap := _swap()
		swap.fail_rename = [number]
		assert_bool(swap.lay_beside("1.0", release)).is_true()
		assert_bool(swap.swap()).is_false()
		assert_str(swap.why).contains("could not take the place")
		assert_bool(swap.stands(InstallSwap.OLD)).is_true()
		assert_dict(_without_ours(_tree(_home), swap)).override_failure_message("rename %d: %s" % [number, _tree(_home)]).is_equal(before)
		swap.clean()


func test_all_names_changed_needs_the_counted_renames(app: bool, renames: int, test_parameters := [[false, 7], [true, 2]]) -> void:
	var release := _game(app)
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
	assert_int(swap.renames).is_equal(renames)


# The game is killed, or the power goes, before any single step on the way there or back, and nobody waits any more. The next start looks: then a
# whole version has every name, nothing of ours is left, and a second start changes nothing.
func test_a_game_closed_at_any_step_is_whole_after_the_next_start(app: bool, steps: int, test_parameters := [[false, 18], [true, 8]]) -> void:
	var release := _game(app)
	var before := _tree(_home)
	var stops := []
	var swap := _swap()
	swap.before_each = _keep_stop.bind(stops)
	assert_bool(swap.lay_beside("1.0", release) and swap.swap() and swap.put_back()).is_true()
	assert_int(stops.size()).is_equal(steps)
	var fresh := _new_files(release)
	fresh.merge(MINE)
	for number in stops.size():
		_go_to(stops[number])
		var data: String = stops[number][0].get(_rel(release.keys().back()) + ("/Contents/Resources/Niemandsland.pck" if app else ""), "")
		var version := "1.1" if data.begins_with("new") else "1.0"
		var mixed: bool = not _swap().stands(InstallSwap.OLD) and not _swap().stands(InstallSwap.NEW)
		assert_bool(_swap().look(version)).override_failure_message("step %d" % [number + 1]).is_equal(mixed)
		assert_dict(_tree(_home)).override_failure_message("step %d: %s" % [number + 1, _tree(_home)]).is_equal(fresh if data.begins_with("new") and not mixed else before)
		assert_str(UpdateRecord.new(_record.home).state()).is_empty()


# The last place tells the version. A game closed between two names, on the way there or back, says it is the new one only when all of it is.
func test_the_last_place_is_new_only_when_all_others_are() -> void:
	var release := _game(false)
	var seen := []
	var swap := _swap()
	swap.before_each = _keep_new_ones.bind(release, seen)
	assert_bool(swap.lay_beside("1.0", release) and swap.swap() and swap.put_back()).is_true()
	assert_array(seen.filter(func(news: Array) -> bool: return news.back() and news.has(false))).is_empty()
	assert_array(seen.filter(func(news: Array) -> bool: return news.has(true) and not news.back())).is_not_empty()


# Two refused names in a row: the only old file waits in our folder, no other update begins, and the next start tries again.
func test_an_old_file_that_cannot_go_back_waits_for_the_next_start() -> void:
	var release := _game(false)
	var before := _tree(_home)
	var swap := _swap()
	swap.fail_rename = [2, 3, 4]
	assert_bool(swap.lay_beside("1.0", release)).is_true()
	assert_bool(swap.swap()).is_false()
	assert_bool(swap.stands(InstallSwap.OLD)).is_false()
	UpdateRecord.free_lock()
	var again := _swap()
	assert_bool(again.lay_beside("1.0", release)).is_false()
	assert_str(again.why).contains("start it once more")
	assert_bool(_port_is_free()).is_true()
	assert_bool(_swap().look("1.0")).is_true()
	assert_dict(_tree(_home)).is_equal(before)


# A start could not finish it: to start once more would change nothing, so the player reads which folder it is.
func test_a_try_that_a_start_could_not_finish_is_named() -> void:
	var release := _game(false)
	var swap := _swap()
	swap.fail_rename = [2, 3, 4]
	assert_bool(swap.lay_beside("1.0", release)).is_true()
	assert_bool(swap.swap()).is_false()
	var at_start := _swap()
	at_start.fail_rename = [1]
	assert_bool(at_start.look("1.0")).is_false()
	var again := _swap()
	assert_bool(again.lay_beside("1.0", release)).is_false()
	assert_str(again.why).contains("niemandsland-update-" + UpdateRecord.new(_record.home).id).not_contains("once more")


# The system refuses the way back as well: then the new file keeps the name, and the next start finds a whole game under every name.
func test_a_refused_way_back_leaves_no_name_empty(app: bool, renames: int, test_parameters := [[false, 7], [true, 2]]) -> void:
	for number in range(1, renames + 1):
		var release := _game(app)
		var before := _tree(_home)
		var fresh := _new_files(release)
		fresh.merge(MINE)
		var swap := _swap()
		assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
		assert_int(swap.renames).is_equal(renames)
		swap.fail_rename = [renames + number]
		assert_bool(swap.put_back()).is_false()
		for file: String in _files(app).slice(0, 3):
			assert_bool(FileAccess.file_exists(_home.path_join(file))).override_failure_message("rename %d: no %s" % [number, file]).is_true()
		UpdateRecord.free_lock()
		_swap().look("1.1")
		assert_array([before, fresh]).override_failure_message("rename %d: %s" % [number, _tree(_home)]).contains([_tree(_home)])
		assert_str(_record.state()).is_empty()


# An old file is lost while the new game is waited for: half a way back would leave two versions, so it is not begun.
func test_without_every_old_file_nothing_goes_back(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
	DirAccess.remove_absolute(swap._folder().path_join(InstallSwap.OLD).path_join(_files(app)[0]))
	assert_bool(swap.put_back()).is_false()
	assert_dict(_game_files(release)).is_equal(_new_files(release))


# While the new game is waited for the player unzips a third version over it, or takes our folder for something else: no file may move, at once or at
# the next start. What the system has taken away is no reason to stay with half a game.
func test_what_was_changed_while_the_new_game_was_waited_for(what: String, goes: bool, test_parameters := [["a third version", false],
		["one file of a third version", false], ["no mark", false], ["another mark", false], ["something in the way", false],
		["something else has its name", false], ["a file is gone", true]]) -> void:
	for app: bool in [false, true]:
		var release := _game(app)
		var before := _tree(_home)
		var swap := _swap()
		assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
		match what:
			"a third version":
				for file: String in _files(app):
					_write(_home.path_join(file), "third " + file)
			"one file of a third version":
				_write(_home.path_join(_files(app)[1]), "third")
			"no mark":
				DirAccess.remove_absolute(swap._folder().path_join(InstallSwap.MARK))
			"another mark":
				_write(swap._folder().path_join(InstallSwap.MARK), "0123456789abcdef")
			"something in the way":
				_write(swap._folder().path_join(InstallSwap.NEW).path_join(_files(app)[0]), "mine")
			"something else has its name":
				var place := _home.path_join(_files(app)[0].get_slice("/", 0))
				InstallSwap.remove(place)
				_write(place.path_join("Contents/my own.txt"), "mine")
			"a file is gone":
				DirAccess.remove_absolute(_home.path_join(_files(app)[0]))
		var changed := _tree(_home)
		_record.change(UpdateRecord.BACK)
		assert_bool(swap.put_back()).is_equal(goes)
		assert_dict(_without_ours(_tree(_home), swap) if goes else _tree(_home)).is_equal(before if goes else changed)
		UpdateRecord.free_lock()
		if what in ["a third version", "one file of a third version"]:
			assert_bool(_swap().look("1.2")).is_false()
			assert_dict(_tree(_home)).is_equal(changed)
			assert_str(_record.state()).is_equal(UpdateRecord.KEPT)
		_close_all()
		InstallSwap.remove(swap._folder())


# The system writes hidden files of its own into an app and changes them whenever it likes.
func test_a_hidden_file_of_the_system_does_not_stop_the_way_back() -> void:
	var release := _game(true)
	_write(_home.path_join("Niemandsland.app/Contents/.DS_Store"), "one")
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
	_write(swap._folder().path_join("old/Niemandsland.app/Contents/.DS_Store"), "two")
	assert_bool(swap.put_back()).is_true()
	assert_bool(swap.stands(InstallSwap.OLD)).is_true()
	assert_str(FileAccess.get_file_as_string(_home.path_join("Niemandsland.app/Contents/.DS_Store"))).is_equal("two")


# A folder without our mark would never be removed.
func test_a_folder_that_cannot_be_marked_goes_again() -> void:
	var release := _game(false)
	var before := _tree(_home)
	var folders := DirAccess.get_directories_at(_home)
	var swap := Faulty.new(Unmarked.new(_record.home))
	assert_bool(swap.lay_beside("1.0", release)).is_false()
	assert_str(swap.why).contains("may not write")
	assert_dict(_tree(_home)).is_equal(before)
	assert_array(DirAccess.get_directories_at(_home)).is_equal(folders)
	assert_array(_record.numbers(false)).is_empty()


# Without a note on disk a later start would find a mix and know nothing of it.
func test_without_a_record_nothing_is_laid(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var before := _tree(_home)
	var swap := Faulty.new(Forgetful.new(_record.home))
	assert_bool(swap.lay_beside("1.0", release)).is_false()
	assert_str(swap.why).contains("could not write down")
	assert_int(swap.copies).is_equal(0)
	assert_dict(_tree(_home)).is_equal(before)
	assert_array(_record.numbers(false)).is_empty()
	assert_bool(_port_is_free()).is_true()


# The answer of the new game does not replace the look: a file can be lost after it, also one inside of an app. That is a mix, which goes back.
func test_after_the_answer_a_later_start_still_looks_at_every_file(app: bool, test_parameters := [[false], [true]]) -> void:
	_game(app)
	var before := _tree(_home)
	var folder := _updated(app)
	_record.change(UpdateRecord.STARTED)
	DirAccess.remove_absolute(_home.path_join(_files(app)[2]))
	assert_bool(_swap().look("1.1")).is_true()
	assert_dict(_tree(_home)).is_equal(before)
	assert_bool(DirAccess.dir_exists_absolute(folder)).is_false()


# Which version stands, which one starts, and whether the new one has answered: only then the old files may go.
func test_a_later_start_removes_only_what_is_not_needed(version: String, state: String, goes: bool, test_parameters := [
		["1.1", "open", true], ["1.1", "back", true], ["1.1", "started", true], ["1.0", "started", true], ["1.0", "open", false], ["1.0", "back", false]]) -> void:
	for app: bool in [false, true]:
		var folder := _updated(app)
		_record.change(state)
		var waiting := _tree(_home)
		assert_bool(_swap().look(version)).is_false()
		var left := _tree(_package)
		left.merge(MINE)
		assert_dict(_tree(_home)).is_equal(left if goes else waiting)
		assert_bool(DirAccess.dir_exists_absolute(folder)).is_not_equal(goes)
		assert_str(_record.state()).is_equal("" if goes else UpdateRecord.KEPT)
		_record.close()


# A game closed before any name has changed: the new files are not needed.
func test_a_later_start_removes_the_new_files_when_the_old_version_stands(app: bool, test_parameters := [[false], [true]]) -> void:
	var folder := _updated(app)
	for place: String in _record.read().places:
		DirAccess.rename_absolute(place, folder.path_join("new").path_join(place.get_file()))
		DirAccess.rename_absolute(folder.path_join("old").path_join(place.get_file()), place)
	assert_bool(_swap().look("1.0")).is_false()
	var left := {}
	for file: String in _files(app).slice(0, 3):
		left[file] = "old " + file
	left.merge(MINE)
	assert_dict(_tree(_home)).is_equal(left)
	assert_bool(DirAccess.dir_exists_absolute(folder)).is_false()
	assert_str(_record.state()).is_empty()


# The player has unzipped a third version over the game, a file is damaged, an old one is gone or was changed, the record cannot be read, our mark is not
# in the folder, something stands where a new file would go back to, or the new version has the number of the old one and never answered: nothing is moved
# or removed at any start, and the next update may begin. What was kept goes with the first update after it that is whole.
func test_what_nobody_can_decide_is_kept_until_an_update_has_succeeded(what: String, test_parameters := [
		["a third version"], ["a damaged file"], ["an old file is gone"], ["an old file was changed"], ["no record to read"], ["no mark"], ["another mark"],
		["something in the way"], ["the same number"], ["the same number, given up"]]) -> void:
	var release := _game(false)
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
	var places := release.keys()
	match what:
		"a third version":
			for place: String in places:
				_write(place, "third " + place.get_file())
		"a damaged file":
			_write(places[1], "")
		"an old file is gone":
			DirAccess.rename_absolute(swap._beside(places[2], InstallSwap.OLD), places[2])
			DirAccess.remove_absolute(swap._beside(places[0], InstallSwap.OLD))
		"an old file was changed":
			DirAccess.rename_absolute(swap._beside(places[2], InstallSwap.OLD), places[2])
			_write(swap._beside(places[0], InstallSwap.OLD), "cut")
		"no record to read":
			_write(_record._path(UpdateRecord.OPEN), "{")
		"no mark", "another mark", "something in the way":   # each in a mix that could go back otherwise
			DirAccess.rename_absolute(swap._beside(places[2], InstallSwap.OLD), places[2])
			DirAccess.remove_absolute(swap._folder().path_join(InstallSwap.MARK))
			if what != "no mark":
				_write(swap._folder().path_join(InstallSwap.MARK), "0123456789abcdef" if what == "another mark" else _record.id)
			if what == "something in the way":
				_write(swap._beside(places[0], InstallSwap.NEW), "mine")
		"the same number, given up":
			_record.change(UpdateRecord.BACK)
	var before := _tree(_home)
	UpdateRecord.free_lock()
	assert_bool(_swap().look("1.0" if what.begins_with("the same number") else "1.2")).is_false()
	assert_dict(_tree(_home)).is_equal(before)
	assert_str(_record.state()).is_equal(UpdateRecord.KEPT)
	assert_bool(_swap().look("1.0")).is_false()
	assert_dict(_tree(_home)).is_equal(before)
	var next := _swap()
	assert_bool(next.lay_beside("1.2", _pack(false, "newest"))).override_failure_message(next.why).is_true()
	assert_bool(next.swap()).is_true()
	assert_bool(DirAccess.dir_exists_absolute(swap._folder())).is_true()
	assert_bool(_swap().look("1.3")).is_false()
	assert_bool(DirAccess.dir_exists_absolute(next._folder())).is_false()
	assert_bool(DirAccess.dir_exists_absolute(swap._folder())).is_equal(what in ["no record to read", "no mark", "another mark"])
	assert_dict(_of_the_player()).is_equal(MINE)


# Our folder without our mark, or with the one of another try, is not ours to remove. What the player has put into ours stays as well.
func test_only_our_own_folder_is_removed(mark: Variant, goes: bool, test_parameters := [[null, false], ["0123456789abcdef", false], ["", false], ["ours", true]]) -> void:
	var folder := _updated(true)
	var at := folder.path_join(InstallSwap.MARK)
	_write(folder.path_join("old/notes.txt"), "mine")
	if mark == null:
		DirAccess.remove_absolute(at)
	elif mark != "ours":
		_write(at, mark)
	var before := _tree(_home)
	assert_bool(_swap().look("1.1")).is_false()
	if goes:
		assert_dict(_tree(folder)).is_equal({"old/notes.txt": "mine"})
	else:
		assert_dict(_tree(_home)).is_equal(before)
	assert_str(_record.state()).is_empty()   # an open one would refuse every later update


func test_a_try_whose_folder_is_gone_is_closed() -> void:
	InstallSwap.remove(_updated(false))
	var before := _tree(_home)
	assert_bool(_swap().look("1.0")).is_false()
	assert_dict(_tree(_home)).is_equal(before)
	assert_str(_record.state()).is_empty()


func test_old_files_that_cannot_be_removed_yet_go_at_the_next_start() -> void:
	var folder := _updated(true)
	var held := folder.path_join("old/Niemandsland.app/Contents/MacOS")
	OS.execute("chmod", ["555", held])
	assert_bool(_swap().look("1.1")).is_false()
	OS.execute("chmod", ["755", held])
	assert_str(_record.state()).is_not_empty()
	assert_bool(DirAccess.dir_exists_absolute(held)).is_true()
	assert_bool(_swap().look("1.1")).is_false()
	assert_bool(DirAccess.dir_exists_absolute(folder)).is_false()
	assert_str(_record.state()).is_empty()


# The system lets nobody remove a file: after the old app was put back the game starts itself again, and that start must not find the same try.
func test_an_old_app_is_put_back_only_once_also_when_nothing_can_be_removed() -> void:
	var release := _game(true)
	var before := _tree(_home)
	var swap := _swap()
	swap.fail_rename = [2, 3, 4, 5]   # also the last one, which gives an empty name the new app
	assert_bool(swap.lay_beside("1.0", release)).is_true()
	assert_bool(swap.swap()).is_false()
	assert_bool(DirAccess.dir_exists_absolute(release.keys()[0])).is_false()
	var held := swap._beside(release.keys()[0], InstallSwap.NEW) + "/Contents/MacOS"
	OS.execute("chmod", ["555", held])
	assert_bool(_swap().look("1.0")).is_true()
	OS.execute("chmod", ["755", held])
	assert_dict(_old_files(_tree(_home), release)).is_equal(_old_files(before, release))
	assert_bool(DirAccess.dir_exists_absolute(held)).is_true()
	assert_str(UpdateRecord.new(_record.home).state()).is_empty()
	assert_array(_record.numbers(true)).is_equal([swap._record.id])


# The same build under a newer number: the next check would offer it again and again.
func test_the_version_that_is_there_already_is_refused(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release) and swap.swap()).is_true()
	assert_bool(_swap().look("1.1")).is_false()
	var before := _tree(_home)
	var again := _swap()
	assert_bool(again.lay_beside("1.1", release)).is_false()
	assert_str(again.why).contains("the version you already have")
	assert_int(again.copies).is_equal(0)
	assert_dict(_tree(_home)).is_equal(before)


func test_while_another_program_holds_the_lock_nothing_happens(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var before := _tree(_home)
	var other := TCPServer.new()
	other.listen(UpdateRecord.lock_port, "127.0.0.1")
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release)).is_false()
	other.stop()
	assert_str(swap.why).contains("another copy of the game").contains("port %d" % UpdateRecord.lock_port)
	assert_str(_record.state()).is_empty()
	assert_dict(_tree(_home)).is_equal(before)


func test_the_lock_is_free_again_when_nothing_was_laid(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	for end: String in ["refused", "cut", "laid"]:
		var swap := _swap()
		swap.space = 1 if end == "refused" else swap.space
		swap.cut_copy = 1 if end == "cut" else 0
		assert_bool(swap.lay_beside("1.0", release)).is_equal(end == "laid")
		assert_bool(_port_is_free()).override_failure_message(end).is_equal(end != "laid")


# A virus scanner takes a file away, or the end of one: from the unpacked release, or from the new app after it was compared.
func test_a_new_app_that_lost_something_does_not_stay(file: String, unpacked: bool, cut: bool, test_parameters := [
		["MacOS/Niemandsland", true, false], ["Resources/Niemandsland.pck", true, true], ["MacOS/Niemandsland", false, false],
		["Resources/Niemandsland.pck", false, true]]) -> void:
	var release := _game(true)
	var before := _tree(_home)
	var swap := _swap()
	var from: String = release.values()[0].from
	if not unpacked:
		assert_bool(swap.lay_beside("1.0", release)).is_true()
		from = swap._beside(release.keys()[0], InstallSwap.NEW)
	DirAccess.remove_absolute(from.path_join("Contents").path_join(file))
	if cut:
		_write(from.path_join("Contents").path_join(file), "ne")
	assert_bool(swap.lay_beside("1.0", release) if unpacked else swap.swap()).is_false()
	assert_bool(swap.stands(InstallSwap.OLD)).is_true()
	assert_dict(_without_ours(_tree(_home), swap)).is_equal(before)


# The scanner comes in the instant in which one file has its name already and the others still wait.
func test_a_file_taken_while_names_change_brings_the_old_game_back() -> void:
	var release := _game(false)
	var before := _tree(_home)
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release)).is_true()
	swap.before_each = _take_when_new.bind(release.keys()[0])
	assert_bool(swap.swap()).is_false()
	assert_bool(swap.stands(InstallSwap.OLD)).is_true()
	assert_dict(_without_ours(_tree(_home), swap)).is_equal(before)


func test_no_right_to_write_changes_nothing(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var before := _tree(_home)
	OS.execute("chmod", ["555", _home])
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release)).is_false()
	OS.execute("chmod", ["755", _home])
	assert_str(swap.why).contains("may not write")
	assert_int(swap.copies).is_equal(0)
	assert_dict(_tree(_home)).is_equal(before)


func test_the_free_space_is_asked_before_the_first_copy(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var before := _tree(_home)
	var bytes := 0
	for text: String in _tree(_package).values():
		bytes += text.length()
	var swap := _swap()
	swap.space = 2 * bytes + 50 * MB - 1
	assert_bool(swap.lay_beside("1.0", release)).is_false()
	assert_str(swap.why).contains("not enough free space").contains("51 MB")
	assert_int(swap.copies).is_equal(0)
	assert_dict(_tree(_home)).is_equal(before)
	swap = _swap()
	swap.space = 2 * bytes + 50 * MB
	assert_bool(swap.lay_beside("1.0", release)).override_failure_message(swap.why).is_true()


func test_the_real_free_space_is_a_number_of_bytes() -> void:
	_game(false)
	assert_int(InstallSwap.new(_record)._space_left(_home)).is_greater(MB)


func test_a_file_in_the_place_of_a_folder_is_refused_before_anything_is_touched(app: bool, test_parameters := [[false], [true]]) -> void:
	var release := _game(app)
	var first: String = release.keys()[0]
	InstallSwap.remove(first)
	_write(first if app else first.path_join("of the player"), "mine")
	var before := _tree(_home)
	var swap := _swap()
	assert_bool(swap.lay_beside("1.0", release)).is_false()
	assert_str(swap.why).contains("has the name of one of its files")
	assert_int(swap.copies).is_equal(0)
	assert_dict(_tree(_home)).is_equal(before)


func test_removing_a_link_leaves_what_it_points_to() -> void:
	_game(false)
	var link := _home.path_join("Old.app")
	OS.execute("ln", ["-s", _home.path_join("screenshots"), link])
	assert_bool(DirAccess.dir_exists_absolute(link)).is_true()
	InstallSwap.remove(link)
	assert_bool(DirAccess.dir_exists_absolute(link)).is_false()
	assert_str(FileAccess.get_file_as_string(_home.path_join("screenshots/one.png"))).is_equal("picture")


## The exchange as a copy of the game that starts now finds it.
func _swap() -> Faulty:
	_record = UpdateRecord.new(_record.home)
	return Faulty.new(_record)


## An installed game, what the player keeps beside it, and a release for it as `InstallSwap` takes it.
func _game(app: bool) -> Dictionary:
	InstallSwap.remove(_home)
	for file: String in MINE:
		_write(_home.path_join(file), MINE[file])
	for file: String in _files(app).slice(0, 3):
		_write(_home.path_join(file), "old " + file)
	var release := _pack(app, "new")
	_record = UpdateRecord.new(release.keys()[0])
	return release


## What an update leaves whose names have all changed, laid by hand: the new files stand, the old ones wait in its folder. Returns that folder.
func _updated(app: bool) -> String:
	var release := _game(app)
	var places := {}
	for place: String in release:
		places[place] = {"new": release[place].files, "old": {}}
	for file: String in _files(app).slice(0, 3):
		var place := _home.path_join(file.get_slice("/", 0))
		places[place].old[file.trim_prefix(place.get_file())] = ("old " + file).sha256_text()
	assert_bool(_record.begin("1.0", places)).is_true()
	var folder := _home.path_join("niemandsland-update-" + _record.id)
	_write(folder.path_join(InstallSwap.MARK), _record.id)
	for file: String in _files(app).slice(0, 3):
		_write(folder.path_join("old").path_join(file), "old " + file)
	DirAccess.make_dir_recursive_absolute(folder.path_join("new"))
	for place: String in places:
		InstallSwap.remove(place)
	for file: String in _files(app):
		_write(_home.path_join(file), "new " + file)
	return folder


## The last file came with the release, the installed game does not have it.
func _files(app: bool) -> Array:
	return ["Niemandsland.app/Contents/MacOS/Niemandsland", "Niemandsland.app/Contents/Resources/Niemandsland.pck",
		"Niemandsland.app/Contents/Frameworks/libnml_core_godot.dylib", "Niemandsland.app/Contents/.new"] if app \
		else ["Niemandsland.x86_64", "Niemandsland.pck", "libnml_core_godot.so", "NEW.txt"]


func _pack(app: bool, word: String) -> Dictionary:
	InstallSwap.remove(_package)
	var release := {}
	for file: String in _files(app):
		var top := file.get_slice("/", 0)
		var text := "%s %s" % [word, file]
		_write(_package.path_join(file), text)
		var place: Dictionary = release.get_or_add(_home.path_join(top), {"from": _package.path_join(top), "files": {}})
		place.files[file.trim_prefix(top)] = text.sha256_text()
	return release


func _rel(path: String) -> String:
	return path.trim_prefix(_home + "/")


func _new_files(release: Dictionary) -> Dictionary:
	return _tree(_package) if not release.is_empty() else {}


## What `tree` has under the places of the release.
func _old_files(tree: Dictionary, release: Dictionary) -> Dictionary:
	var out := {}
	for file: String in tree:
		if release.keys().any(func(place: String) -> bool: return (file + "/").begins_with(_rel(place) + "/")):
			out[file] = tree[file]
	return out


func _game_files(release: Dictionary) -> Dictionary:
	return _old_files(_tree(_home), release)


func _waiting(swap: InstallSwap) -> Dictionary:
	return _tree(swap._folder().path_join(InstallSwap.OLD))


func _without_ours(tree: Dictionary, swap: InstallSwap) -> Dictionary:
	var out := {}
	for file: String in tree:
		if not file.begins_with(_rel(swap._folder()) + "/"):
			out[file] = tree[file]
	return out


func _of_the_player() -> Dictionary:
	var all := _tree(_home)
	var out := {}
	for file: String in MINE:
		out[file] = all.get(file, "missing")
	return out


# Methods and not lambdas: with a lambda that uses the suite gdUnit cannot read the parameters of the first parametrised case.
func _keep_stop(stops: Array) -> void:
	var path := _record._path(_record.state())
	stops.append([_tree(_home), path, FileAccess.get_file_as_string(path)])


func _take_when_new(place: String) -> void:
	if FileAccess.file_exists(place) and FileAccess.get_file_as_string(place).begins_with("new"):
		DirAccess.remove_absolute(place)


## The disk as it was at that moment, and nobody waits any more.
func _go_to(stop: Array) -> void:
	_close_all()
	UpdateRecord.free_lock()
	InstallSwap.remove(_home)
	for file: String in stop[0]:
		_write(_home.path_join(file), stop[0][file])
	_write(stop[1], stop[2])


func _close_all() -> void:
	if _record != null:
		for aside: bool in [false, true]:
			for number: String in _record.numbers(aside):
				UpdateRecord.new(_record.home, number).close()


## For every place: does the new file stand there?
func _keep_new_ones(release: Dictionary, seen: Array) -> void:
	seen.append(release.keys().map(func(place: String) -> bool:
		return FileAccess.get_file_as_string(place) == FileAccess.get_file_as_string(release[place].from)))


func _tree(path: String) -> Dictionary:
	var out := {}
	var dir := DirAccess.open(path)
	if dir == null:
		return {"": FileAccess.get_file_as_string(path)} if FileAccess.file_exists(path) else out
	dir.include_hidden = true
	for file in dir.get_files():
		out[file] = FileAccess.get_file_as_string(path.path_join(file))
	for below in dir.get_directories():
		var inside := _tree(path.path_join(below))
		for file: String in inside:
			out[below.path_join(file)] = inside[file]
	return out


func _write(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)


func _free_port() -> int:
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	var port := server.get_local_port()
	server.stop()
	return port


func _port_is_free() -> bool:
	var server := TCPServer.new()
	var free := server.listen(UpdateRecord.lock_port, "127.0.0.1") == OK
	server.stop()
	return free
