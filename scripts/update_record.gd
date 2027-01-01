class_name UpdateRecord
extends RefCounted
## What one try to update the game has begun, kept on disk: the game it starts, and every later start, have to know it too.
## Every try has a number nobody can guess. It stands in the name of the record and of the folder the try makes, and only the game that was
## started with it may answer. The state is the ending of the record's name: changing it is one renaming, so of two games only one can do it.

## The new version has not said that it started, and the game that waits for it has not given up.
const OPEN := "open"
## The new version has reached its menu.
const STARTED := "started"
## The game that waited has given up: the old files go back.
const BACK := "back"

const STATES: Array[String] = [OPEN, STARTED, BACK]

## Held on this computer only by the one copy that installs or removes. The system frees it when that copy ends, however it ends.
static var lock_port := 28461
static var _lock := TCPServer.new()

## The number of the try, empty when none is on record.
var id := ""

var home: String   # the program, or on a Mac the app, the update is for


func _init(place: String) -> void:
	home = place
	for file in DirAccess.get_files_at("user://"):
		if file.begins_with(_name("")):
			id = file.get_basename().trim_prefix(_name(""))


static func take_lock() -> bool:
	return _lock.is_listening() or _lock.listen(lock_port, "127.0.0.1") == OK


static func free_lock() -> void:
	_lock.stop()


## Empty when no try is on record.
func state() -> String:
	for one in STATES:
		if not id.is_empty() and FileAccess.file_exists(_path(one)):
			return one
	return ""


## Who renames the open record decides. False: it is no longer open.
func change(to: String) -> bool:
	return DirAccess.rename_absolute(_path(OPEN), _path(to)) == OK


## Begins a new try. `version`: the one installed now. `places`: what will be exchanged, as `InstallSwap` reads it. False when the disk does not take it.
func begin(version: String, places: Dictionary) -> bool:
	id = "%08x%08x" % [randi(), randi()]
	var file := FileAccess.open(_path(OPEN), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify({"version": version, "places": places}))
		file.close()
	return read().get("places") == places


## What `begin` has written, empty when it cannot be read.
func read() -> Dictionary:
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(_path(state()))) == OK and json.data is Dictionary:
		return json.data
	return {}


func close() -> void:
	for one in STATES:
		DirAccess.remove_absolute(_path(one))


func _path(one: String) -> String:
	return ProjectSettings.globalize_path("user://%s.%s" % [_name(id), one])


func _name(number: String) -> String:
	return "update_%s_%s" % [home.md5_text(), number]
