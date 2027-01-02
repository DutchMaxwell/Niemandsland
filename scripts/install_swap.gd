class_name InstallSwap
extends RefCounted
## Exchanges installed files for new ones. Everything a try lays down stands in one folder of its own beside the game: the new files, which are
## complete and compared before any installed name changes, and later the old ones. Names only move between that folder and the game, so the old
## files are there until a later start of the game has looked at every file and found a whole version. Nothing outside of it is ever removed.

const NEW := "new"
const OLD := "old"
## In the folder, with the number of the try in it: without it the folder is not ours.
const MARK := "made by an update of Niemandsland.txt"
const SPARE_BYTES := 50 * 1024 * 1024

## The try this game's start has looked at. When it is still open, another start would not help.
static var _looked_at := ""

## Why nothing was exchanged, in words for the player.
var why := ""

var _record: UpdateRecord
## Where a file (or a whole .app) goes -> {NEW: {"/file below it": SHA-256}, OLD: the same of what stood there}. The last one tells the version: it
## changes last and goes back first, so a game closed in between is the new version only when every other file is new too.
var _places: Dictionary


func _init(record: UpdateRecord) -> void:
	_record = record
	_places = record.read().get("places", {})


## Lays a release beside the game. `version`: the one installed now. `release`: where a file (or a whole .app) goes -> {"from": its unpacked new
## one, "files": {"/file below it": SHA-256}}. False: `why` says it, and the installed files were not touched.
func lay_beside(version: String, release: Dictionary) -> bool:
	why = _refusal(release)
	if why.is_empty():
		if not _record.begin(version, _places):
			why = "the game could not write down what it is about to do"
		elif not _make_folder():
			why = "the game may not write to the folder it is in"
		elif not release.keys().all(func(place: String) -> bool: return _copy(release[place], place)):
			why = "the new files could not be written completely"
		if not why.is_empty():
			clean()
	if not why.is_empty():
		UpdateRecord.free_lock()
	return why.is_empty()


func _refusal(release: Dictionary) -> String:
	if not UpdateRecord.take_lock():
		return "another copy of the game is installing an update, or another program uses port %d" % UpdateRecord.lock_port
	if not _record.state().is_empty():
		return "an earlier update is not finished, " + ("close the game and start it once more first" if _record.id != _looked_at else
			"the game could not change or remove its folder %s" % _folder().get_file())
	var need := SPARE_BYTES
	for place: String in release:
		if not _kind(place) in [0, _kind(release[place].from)]:
			return "something else in the game's folder has the name of one of its files"
		for rel: String in release[place].files:
			need += 2 * maxi(0, FileAccess.get_size(release[place].from + rel))
	if _space_left(release.keys()[0].get_base_dir()) < need:
		return "there is not enough free space on the disk, %d MB are needed" % ceili(need / 1048576.0)
	for place: String in release:
		_places[place] = {NEW: release[place].files, OLD: _sums(place)}
	return "the download holds the version you already have" if stands(NEW) else ""


## Every new file gets its name. False: `why` says it, and the old ones have theirs back unless `stands` says no.
func swap() -> bool:
	if not _places.keys().all(_turn.bind(NEW, OLD)) or not stands(NEW):
		why = "the new files could not take the place of the old ones"
		put_back()
	return why.is_empty()


## The old files get their names back. False: something there is not ours, or an old file is not there as it was, and then nothing moves; or a name could
## not change.
func put_back() -> bool:
	var places := _places.keys()
	places.reverse()
	return _can_go_back() and places.all(func(place: String) -> bool: return _fits(place, _places[place][OLD]) or _turn(place, OLD, NEW))


## Every file of that version, NEW or OLD, is there under its name as it was noted.
func stands(what: String) -> bool:
	return not _places.is_empty() and _places.keys().all(func(place: String) -> bool: return _fits(place, _places[place][what]))


## A whole version stands there, as far as anybody knows: the new files and their game has answered; or no try is open or the old files are there, and
## whatever was put aside has its old files there too.
func is_whole() -> bool:
	return (_record.state() == UpdateRecord.STARTED and stands(NEW)) or ((_record.state().is_empty() or stands(OLD)) and _record.numbers(true).all(
		func(number: String) -> bool: return InstallSwap.new(UpdateRecord.new(_record.home, number)).stands(OLD)))


## A later start of the game looks at every file of a try that nobody waits for any more; `version`: the one that starts. What the try has laid down
## goes only when a whole version stands. True: new and old files were mixed and the old ones have their names back, so this game has to start again.
func look(version: String) -> bool:
	_looked_at = _record.id
	if stands(OLD) or not _kind(_folder()):
		clean()
	elif stands(NEW) and (_record.state() == UpdateRecord.STARTED or version != _record.read().get("version")):
		clean()
		for number: String in _record.numbers(true):
			InstallSwap.new(UpdateRecord.new(_record.home, number)).clean()
	elif stands(NEW) or not _can_go_back():   # all new: this game was here before, so nobody knows yet whether the new one starts
		_record.change(UpdateRecord.KEPT, _record.state())
		print("[Update] %s stays: nobody can tell whether its files are still needed." % _folder())
	elif put_back():
		clean()
		_record.change(UpdateRecord.KEPT, _record.state())   # still there when the system lets nobody remove a file: the game starts again only once
		return true
	return false


## Removes what this try has laid down, and then its record. A folder without our mark stays, and nobody waits for it any more.
func clean() -> void:
	if _has_our_mark():
		for place: String in _places:
			for what: String in [NEW, OLD]:
				remove(_beside(place, what))
				if _kind(_beside(place, what)):
					return   # it is running, or the system refuses: a later start tries again
		_remove_folder()
	_record.close()


## Removes a file or a whole folder; of a link only the link.
static func remove(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir != null and not dir.is_link(path):
		dir.include_hidden = true
		for entry in dir.get_files() + dir.get_directories():
			remove(path.path_join(entry))
	DirAccess.remove_absolute(path)


## The file that waits as `comes` takes its name, and the one that had it waits as `goes`. False: it is not as it was noted, or a name could not change.
func _turn(place: String, comes: String, goes: String) -> bool:
	if not _fits(_beside(place, comes), _places[place][comes]) or (_kind(place) and _rename(place, _beside(place, goes)) != OK):
		return false
	if _kind(_beside(place, comes)) and _rename(_beside(place, comes), place) != OK:
		_rename(_beside(place, goes), place)   # no name stays empty
		return false
	return true


## The folder has our mark, and every old file stands in its place or waits there. Then its place is empty, or has a new one whose name there is free.
func _can_go_back() -> bool:
	return _has_our_mark() and not _places.is_empty() and _places.keys().all(func(place: String) -> bool:
		return _fits(place, _places[place][OLD]) or (_fits(_beside(place, OLD), _places[place][OLD])
			and (not _kind(place) or (not _kind(_beside(place, NEW)) and _is_left_of(place, _places[place][NEW])))))


## Some of the files are there, each as it was noted: a virus scanner may have taken the others.
func _is_left_of(path: String, files: Dictionary) -> bool:
	var there := files.keys().filter(func(rel: String) -> bool: return FileAccess.file_exists(path + rel))
	return not there.is_empty() and there.all(func(rel: String) -> bool: return FileAccess.get_sha256(path + rel) == files[rel])


## Every file is there as it was noted; `files` empty: nothing is there.
func _fits(path: String, files: Dictionary) -> bool:
	if files.is_empty():
		return not _kind(path)
	return files.keys().all(func(rel: String) -> bool: return FileAccess.file_exists(path + rel) and FileAccess.get_sha256(path + rel) == files[rel])


## The sums of a file, or of every file below a folder; empty when nothing is there. Hidden files are left out: the system writes its own.
func _sums(path: String, rel := "") -> Dictionary:
	var out := {}
	if FileAccess.file_exists(path + rel):
		out[rel] = FileAccess.get_sha256(path + rel)
	for entry in DirAccess.get_files_at(path + rel) + DirAccess.get_directories_at(path + rel) if _kind(path + rel) == 2 else PackedStringArray():
		out.merge(_sums(path, rel + "/" + entry))
	return out


func _folder() -> String:
	return _record.home.get_base_dir().path_join("niemandsland-update-" + _record.id)


func _beside(place: String, what: String) -> String:
	return _folder().path_join(what).path_join(place.get_file())


func _has_our_mark() -> bool:
	return FileAccess.get_file_as_string(_folder().path_join(MARK)) == _record.id


func _make_folder() -> bool:
	for own: String in [NEW, OLD]:
		DirAccess.make_dir_recursive_absolute(_folder().path_join(own))
	var mark := FileAccess.open(_folder().path_join(MARK), FileAccess.WRITE)
	if mark != null:
		mark.store_string(_record.id)
		mark.close()
	if not _has_our_mark():
		_remove_folder()   # no right to write, or the disk is full
	return _has_our_mark()


## Our folder with nothing of a try in it any more. When the player has put something there, that stays.
func _remove_folder() -> void:
	for own: String in [NEW, OLD, MARK, ""]:
		DirAccess.remove_absolute(_folder().path_join(own).trim_suffix("/"))   # of folders only an empty one


## The engine's copy says OK when the end of a file did not fit on the disk, so what was written is read again.
func _copy(release: Dictionary, place: String) -> bool:
	for rel: String in release.files:
		var to := _beside(place, NEW) + rel
		DirAccess.make_dir_recursive_absolute(to.get_base_dir())
		_copy_file(release.from + rel, to)
	return _fits(_beside(place, NEW), release.files)


## 0 nothing, 1 a file, 2 a folder.
static func _kind(path: String) -> int:
	return 2 if DirAccess.dir_exists_absolute(path) else int(FileAccess.file_exists(path))


func _space_left(folder: String) -> int:
	return DirAccess.open(folder).get_space_left()


func _copy_file(from: String, to: String) -> Error:
	return DirAccess.copy_absolute(from, to, 0x1ED)   # rwxr-xr-x: unpacking has lost the program's right to run


func _rename(from: String, to: String) -> Error:
	return DirAccess.rename_absolute(from, to)
