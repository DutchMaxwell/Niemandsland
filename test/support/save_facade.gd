## The Save dialog and the list totals of a loaded main.tscn, for the suites of the save file.


## A file picked in the in-game Save dialog, as its `file_selected` signal runs it.
static func save_file(main: Node, path: String) -> void:
	main._on_save_file_selected(path)


## The list total the points advice reads for a seat.
static func list_points(main: Node, slot: int) -> int:
	return main._solo_army_points(slot)
