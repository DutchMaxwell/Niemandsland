extends SceneTree
## The new version of an update, in a process of its own: it answers as the first frame of the menu does, and ends. Arguments: its
## program, its version, the port of the lock, then what the update has handed to it.

func _init() -> void:
	var given := OS.get_cmdline_user_args()
	UpdateRecord.lock_port = given[2].to_int()
	quit(0 if SelfUpdater.menu_is_there(given[0], given[1], given.slice(3)) else 3)
