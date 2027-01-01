extends GdUnitTestSuite
## `InstallSwap` on made-up folders: old files go only when a whole game lies there, and nothing of the player's is touched. Every case runs
## for single files (Linux) and for one whole .app folder (macOS).

const TMP := "user://_install_swap_test"
## What a player keeps beside the game.
const MINE := {"my notes.txt": "mine", "screenshots/one.png": "picture", ".hidden": "hidden", "My.update-new.app/notes.txt": "mine too",
	"niemandsland-update-0123456789abcdef/old/notes.txt": "mine as well"}

var _home: String
var _package: String
var _record: UpdateRecord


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


# The answer of the new game does not replace the look: a file can be lost after it, and then the old ones are still needed.
func test_after_the_answer_a_later_start_still_looks_at_every_file(app: bool, test_parameters := [[false], [true]]) -> void:
	_updated(app)
	_record.change(UpdateRecord.STARTED)
	DirAccess.remove_absolute(_home.path_join(_files(app)[2]))
	var waiting := _tree(_home)
	_swap().look("1.1")
	assert_dict(_tree(_home)).is_equal(waiting)


# Which version stands, which one starts, and whether the new one has answered: only then the old files may go.
func test_a_later_start_removes_only_what_is_not_needed(version: String, state: String, goes: bool, test_parameters := [
		["1.1", "open", true], ["1.1", "back", true], ["1.1", "started", true], ["1.0", "started", true], ["1.0", "open", false], ["1.0", "back", false]]) -> void:
	for app: bool in [false, true]:
		var folder := _updated(app)
		_record.change(state)
		var waiting := _tree(_home)
		_swap().look(version)
		var left := _tree(_package)
		left.merge(MINE)
		assert_dict(_tree(_home)).is_equal(left if goes else waiting)
		assert_bool(DirAccess.dir_exists_absolute(folder)).is_not_equal(goes)
		assert_str(_record.state()).is_equal("" if goes else state)
		_record.close()


# A game closed before any name has changed: the new files are not needed.
func test_a_later_start_removes_the_new_files_when_the_old_version_stands(app: bool, test_parameters := [[false], [true]]) -> void:
	var folder := _updated(app)
	for place: String in _record.read().places:
		DirAccess.rename_absolute(place, folder.path_join("new").path_join(place.get_file()))
		DirAccess.rename_absolute(folder.path_join("old").path_join(place.get_file()), place)
	_swap().look("1.0")
	var left := {}
	for file: String in _files(app).slice(0, 3):
		left[file] = "old " + file
	left.merge(MINE)
	assert_dict(_tree(_home)).is_equal(left)
	assert_bool(DirAccess.dir_exists_absolute(folder)).is_false()
	assert_str(_record.state()).is_empty()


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
	_swap().look("1.1")
	if goes:
		assert_dict(_tree(folder)).is_equal({"old/notes.txt": "mine"})
	else:
		assert_dict(_tree(_home)).is_equal(before)
	assert_str(_record.state()).is_empty()   # an open one would refuse every later update


func test_a_try_whose_folder_is_gone_is_closed() -> void:
	InstallSwap.remove(_updated(false))
	var before := _tree(_home)
	_swap().look("1.0")
	assert_dict(_tree(_home)).is_equal(before)
	assert_str(_record.state()).is_empty()


func test_old_files_that_cannot_be_removed_yet_go_at_the_next_start() -> void:
	var folder := _updated(true)
	var held := folder.path_join("old/Niemandsland.app/Contents/MacOS")
	OS.execute("chmod", ["555", held])
	_swap().look("1.1")
	OS.execute("chmod", ["755", held])
	assert_str(_record.state()).is_not_empty()
	assert_bool(DirAccess.dir_exists_absolute(held)).is_true()
	_swap().look("1.1")
	assert_bool(DirAccess.dir_exists_absolute(folder)).is_false()
	assert_str(_record.state()).is_empty()


func test_removing_a_link_leaves_what_it_points_to() -> void:
	_game(false)
	var link := _home.path_join("Old.app")
	OS.execute("ln", ["-s", _home.path_join("screenshots"), link])
	assert_bool(DirAccess.dir_exists_absolute(link)).is_true()
	InstallSwap.remove(link)
	assert_bool(DirAccess.dir_exists_absolute(link)).is_false()
	assert_str(FileAccess.get_file_as_string(_home.path_join("screenshots/one.png"))).is_equal("picture")


## The exchange as a copy of the game that starts now finds it.
func _swap() -> InstallSwap:
	_record = UpdateRecord.new(_record.home)
	return InstallSwap.new(_record)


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


func _close_all() -> void:
	if _record != null:
		_record.close()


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
