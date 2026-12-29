## The Save dialog and the list totals of a loaded main.tscn, for the suites of the save file.


## A file picked in the in-game Save dialog, as its `file_selected` signal runs it.
static func save_file(main: Node, path: String) -> void:
	main._on_save_file_selected(path)


## The list total the points advice reads for a seat.
static func list_points(main: Node, slot: int) -> int:
	return main._solo_army_points(slot)


## A mission marker the player has to move, queued and prompted the way the round end does: its 20 s clock runs.
static func prompt_marker_move(main: Node, default_pos: Vector3) -> void:
	main._solo_relic_drop_queue.append({"index": 0, "move": true, "default": default_pos, "placer": "P1",
		"centre": Vector3.ZERO, "radius": 0.02})
	main._solo_next_relic_drop_prompt()


static func open_map_editor(main: Node) -> void:
	main._on_map_layout_pressed()


## The defender's question for `required` markers by hand, as Smash & Grab asks it.
static func prompt_defender_markers(main: Node, required: int) -> void:
	main._solo_defender_markers_pick = {"defender": 1, "required": required, "seed": 1, "dropped": 0}
	main._on_map_layout_pressed()
	main.map_layout_editor.begin_marker_pick(required)

