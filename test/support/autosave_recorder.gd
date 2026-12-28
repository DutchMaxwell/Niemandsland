extends Node
## The save manager a table's autosave writes through in a test: it counts what would be written, and no slot on disk is touched.

var written: Array = []        # per autosave: what `look` said of the table at that moment
var building := false          # a table or an army is being built
var look := Callable()
var _of: AutosaveController


static func attach(main: Node, look_at := Callable()) -> Node:
	var recorder: Node = load("res://test/support/autosave_recorder.gd").new()
	recorder.look = look_at
	recorder._of = main._autosave_controller
	recorder._of.set_lesson_paused(false)
	recorder._of.test_slot_dir = "user://"
	recorder._of._save_manager = recorder
	main.add_child(recorder)
	return recorder


## The five minutes are over.
func tick() -> void:
	_of._timer.timeout.emit()


func save_game(_path: String) -> Error:
	written.append(look.call() if look.is_valid() else null)
	return OK


func is_restore_in_flight() -> bool:
	return building
