class_name SetupLayout
extends Node
## The layout behind step 04 of the table setup ("Lay out the table"): one hidden instance of the layout editor,
## run in the menu without a table. The only script that touches the editor from the menu. It lays out the chosen
## way, reads its facts for the rail, and on Create table hands the choice to the table (PendingLayout).

signal changed

const DEFAULT_WAY := "empty"
const FILE := "user://pending_layout.json"
const LABELS := {"empty": "Empty table", "generated": "Auto-generated", "theme": "Ruined Borderland",
	"file": "Loaded layout", "edited": "Edited layout", "board": "Generated board"}
const THEME_ID := "ruined_borderland"
const CHECK := "✓"
const CROSS := "✗"

var way := DEFAULT_WAY
var editor: Control
var note := ""   # one line under the way cards: why a layout was dropped
var board := {}   # GEN-5: the generated board's record on way "board" (GeneratedBoard), else {}
var system := ""   # the setup's game system (set_table)
var biome := ""   # the table's biome: the setup's pick, or the system's own (GameSystem.board_biome)
## The setup's render of the table (the rail picture's): the editor lays a generated board's render under its zones and
## objectives once it is ready.
var renderer: TablePreviewRender:
	set(value):
		renderer = value
		if renderer != null:
			renderer.rendered.connect(_on_rendered)
const NO_DRAW := "No generated board could be drawn. Try again."


func _init() -> void:
	editor = (load("res://scenes/map_layout.tscn") as PackedScene).instantiate()
	editor.visible = false
	add_child(editor)
	editor.layout_closed.connect(_on_editor_closed)
	editor.theme_requested.connect(func(_id: String) -> void:
		editor.hide()
		choose("theme"))


## Today's layout editor, full-window over the setup with whatever the chosen way laid out; its system row stays
## locked. Its Close returns to step 04 and the way reads "Edited layout".
## `mode` "deployment" opens its Deployment tab (custom zones are drawn there), "objectives" its objectives mode.
## A generated board is never laid out by hand: there the editor opens only for its zones and objectives.
func open_editor(mode := "") -> void:
	if way == "board" and mode.is_empty():
		return
	editor.board_underlay = GeneratedBoard.tiers(board) if way == "board" else {}   # the board under its zones and objectives
	editor.board_render = _board_render()   # its render once ready; the schematic until then
	editor.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	editor.show()
	if mode == "deployment":
		(editor.find_child("TabDeploymentButton", true, false) as Button).pressed.emit()
	elif mode == "objectives":
		(editor.find_child("TabObjectivesButton", true, false) as Button).pressed.emit()
		editor._objectives_toggle_btn.button_pressed = true


func _on_editor_closed() -> void:
	if way not in ["theme", "board"]:   # zones and objectives placed on a generated board keep the board
		way = "edited"
	changed.emit()


## The setup's table size and game system; a generated layout is laid out again for a new size or system (the same
## size and system, as a unit switch hands over, keep it), a loaded or edited one falls back to the default way with
## its note.
func set_table(size_feet: Vector2, system_id: String) -> void:
	var resized: bool = editor.table_size_feet != size_feet
	var same_table := not resized and system_id == system
	system = system_id
	editor.set_table_size(size_feet)
	editor.set_game_system(system_id, "Chosen in step 01")
	if way in ["generated", "theme"] and not offers(way):
		way = DEFAULT_WAY   # Firefight / Skirmish: their board is the generated layout, the ready-made table is battle scale
	elif way == "theme" and not TableTheme.load_theme(THEME_ID).fits(size_feet):
		way = DEFAULT_WAY   # the ready-made table needs 6 x 4 ft; the step-04 row says so by its new name
	elif way == "board" and not board_offered():
		way = DEFAULT_WAY
		board = {}
		note = "A generated board needs a 4 x 4 ft table."
	elif way == "board" and str(board.get("id", "")) not in GameSystem.generated_boards(system):
		way = DEFAULT_WAY   # GENCLICK: a board drawn for another system (Tiefwerk is gff's) does not travel to this one
		note = "%s is not a board of %s." % [str(board.get("id", "")).capitalize(), GameSystem.label(system)]
		board = {}
	elif way in ["file", "edited"] and resized:   # the editor's set_table_size has just wiped its map
		way = DEFAULT_WAY
		note = "The layout was made for another table size."
	if way == "generated" and not same_table:
		generate()
	else:
		changed.emit()


## Chooses a way; the ready-made table is refused off 6 x 4 ft, a generated board off 4 x 4 ft or for a system
## without one (false). A generated board starts with a fresh record and Front Line deployment.
func choose(new_way: String) -> bool:
	if not offers(new_way):
		return false
	if new_way == "theme" and not TableTheme.load_theme(THEME_ID).fits(editor.table_size_feet):
		return false
	if new_way == "board":
		var fresh := GeneratedBoard.random(GameSystem.generated_boards(system)[0]) if board_offered() else {}
		if fresh.is_empty():
			note = NO_DRAW if board_offered() else note
			changed.emit()
			return false
		board = fresh
	else:
		board = {}
	way = new_way
	note = ""
	if way == "generated":
		generate()
		return true
	editor._clear_terrain()
	if way == "board":
		editor._on_deployment_type_selected(1)   # Front Line: the board's deployment bands face the long edges
	changed.emit()
	return true


## Whether the setup's system offers a way at all: a system with a generated board (Firefight, Skirmish) lays that
## board as its generated layout (no editor layout), and the ready-made table is offered at battle scale only.
func offers(a_way: String) -> bool:
	if a_way == "generated":
		return GameSystem.generated_boards(system).is_empty()
	if a_way == "theme":
		return GameSystem.offers("theme", THEME_ID, system)
	return true


## True when the setup's table is 4 x 4 ft and its system is offered a generated board.
func board_offered() -> bool:
	return editor.table_size_feet == Vector2(4, 4) and not GameSystem.generated_boards(system).is_empty()


## GEN-17: lays the board a pasted share code names ("TW-1-1234") on way "board"; "" when it did, else why not
## (no code, another version's board, a board this system or table is not offered) - and nothing changes.
func use_code(text: String) -> String:
	var parsed := GeneratedBoard.parse(text)
	if parsed.has("reason"):
		return "That is " + str(parsed["reason"]) + "." if str(parsed["reason"]).begins_with("not") \
			else "That board was " + str(parsed["reason"]) + "."
	if not board_offered() or str(parsed["id"]) not in GameSystem.generated_boards(system):
		return "That board is not offered for this game system and table."
	var record := GeneratedBoard.resolve(str(parsed["id"]), int(parsed["seed"]))
	if int(record.get("seed", -1)) != int(parsed["seed"]):
		return "This game cannot lay that board."
	board = record
	way = "board"
	note = ""
	editor._clear_terrain()
	editor._on_deployment_type_selected(1)   # Front Line, as choose("board")
	changed.emit()
	return ""


## A layout file saved in the editor; one made for another table size is refused with its line, nothing changes.
func load_file(path: String) -> String:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	var size: Dictionary = data.get("table_size", {}) if data is Dictionary else {}
	var feet := Vector2(float(size.get("x", 0)), float(size.get("y", 0)))
	if feet != editor.table_size_feet:
		return "This layout is for a %s × %s ft table." % [String.num(feet.x).trim_suffix(".0"), String.num(feet.y).trim_suffix(".0")]
	editor.load_layout(path)
	way = "file"
	note = ""
	changed.emit()
	return ""


## Point symmetry; a generated layout is generated again with it.
func set_mirror(on: bool) -> void:
	editor._on_symmetry_toggled(on)
	if way == "generated":
		generate()


## The editor's deployment type (0 none, 1 front line, 2 custom zones).
func set_deployment(type: int) -> void:
	editor._on_deployment_type_selected(type)
	changed.emit()


## The editor's own generator (unseeded): another press gives another layout.
## On way "board" it draws a new generated board of the same id instead.
func generate() -> void:
	if way == "board":
		var fresh := GeneratedBoard.random(str(board.get("id", "")))
		board = fresh if not fresh.is_empty() else board
		changed.emit()
		return
	editor._on_autogen_pressed()
	changed.emit()


## A generated board's render for the editor's underlay (asked for when missing), null on every other way or before it
## is built.
func _board_render() -> Texture2D:
	return renderer.picture(preview_spec()) if way == "board" and is_instance_valid(renderer) else null


func _on_rendered(_key: String) -> void:
	if editor.visible:
		editor.board_render = _board_render()


## What the setup preview renders (TablePreviewRender): the chosen way's table as plain data.
func preview_spec() -> Dictionary:
	return {"way": way, "feet": editor.table_size_feet, "biome": biome, "system": system, "cells": editor.grid_cells,
		"walls": editor.wall_segments, "objects": editor.placed_objects, "rotation": float(editor.grid_rotation_degrees),
		"board": board}


func label() -> String:
	return str(LABELS.get(way, way))


## What the rail shows: pieces by type, their sum, the coverage and the editor's guideline lines as it prints them.
func facts() -> Dictionary:
	var by_type: Dictionary = editor._count_terrain_pieces()
	var pieces := 0
	for count: int in by_type.values():
		pieces += count
	var dims: Vector2i = editor._calculate_grid_dimensions()
	var cells: int = editor.grid_cells.values().filter(func(t: int) -> bool: return t != 0).size()
	var lines: Array[Dictionary] = []
	for line: String in str(editor.recommendations_label.text).split("\n"):
		if line.begins_with(CHECK) or line.begins_with(CROSS):
			lines.append({"ok": line.begins_with(CHECK), "text": line.substr(2)})
	return {"pieces_by_type": by_type, "pieces": pieces, "lines": lines,
		"coverage_pct": 100.0 * cells / maxi(1, dims.x * dims.y)}


## Create table: the empty way hands over {}, every other way the editor's own file of the layout.
func commit() -> void:
	if way == "theme":
		PendingLayout.store({"theme": THEME_ID})
		return
	if way == "empty" and editor.deployment_type == 0 and editor.mission_objectives.is_empty():
		PendingLayout.store({})
		return
	editor.save_layout(FILE)
	PendingLayout.store({"board": board, "path": FILE} if way == "board" else {"path": FILE})
