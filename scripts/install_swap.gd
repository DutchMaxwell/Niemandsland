class_name InstallSwap
extends RefCounted
## What an update has laid down beside the game, in one folder of its own: new files, and the old ones they have replaced. A later start of the game
## looks at every file and removes them only when a whole version stands. Nothing outside of that folder is ever removed.

const NEW := "new"
const OLD := "old"
## In the folder, with the number of the try in it: without it the folder is not ours.
const MARK := "made by an update of Niemandsland.txt"

var _record: UpdateRecord
## Where a file (or a whole .app) goes -> {NEW: {"/file below it": SHA-256}, OLD: the same of what stood there}.
var _places: Dictionary


func _init(record: UpdateRecord) -> void:
	_record = record
	_places = record.read().get("places", {})


## Every file of that version, NEW or OLD, is there under its name as it was noted.
func stands(what: String) -> bool:
	return not _places.is_empty() and _places.keys().all(func(place: String) -> bool: return _fits(place, _places[place][what]))


## A later start of the game looks at every file of a try that nobody waits for any more; `version`: the one that starts. What the try has laid down
## goes only when a whole version stands.
func look(version: String) -> void:
	if stands(OLD) or not _kind(_folder()):
		clean()
	elif stands(NEW):
		if _record.state() == UpdateRecord.STARTED or version != _record.read().get("version"):   # else this game was here before the new files
			clean()


## Removes what this try has laid down, and then its record. A folder without our mark stays, and nobody waits for it any more.
func clean() -> void:
	if FileAccess.get_file_as_string(_folder().path_join(MARK)) == _record.id:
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


## Every file is there as it was noted; `files` empty: nothing is there.
func _fits(path: String, files: Dictionary) -> bool:
	if files.is_empty():
		return not _kind(path)
	return files.keys().all(func(rel: String) -> bool: return FileAccess.file_exists(path + rel) and FileAccess.get_sha256(path + rel) == files[rel])


func _folder() -> String:
	return _record.home.get_base_dir().path_join("niemandsland-update-" + _record.id)


func _beside(place: String, what: String) -> String:
	return _folder().path_join(what).path_join(place.get_file())


## Our folder with nothing of a try in it any more. When the player has put something there, that stays.
func _remove_folder() -> void:
	for own: String in [NEW, OLD, MARK, ""]:
		DirAccess.remove_absolute(_folder().path_join(own).trim_suffix("/"))   # of folders only an empty one


## 0 nothing, 1 a file, 2 a folder.
static func _kind(path: String) -> int:
	return 2 if DirAccess.dir_exists_absolute(path) else int(FileAccess.file_exists(path))
