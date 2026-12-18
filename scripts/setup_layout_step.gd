class_name SetupLayoutStep
extends Control
## Step 05 of the table setup, "Lay out the table" (the setup's second state): steps 01-04 folded into rows with
## their values and "Change", the heading, and the ways as cards bound to a SetupLayout.

signal change_requested(step: int)
signal create_requested

const WAYS := [
	["empty", "Empty table", "Place terrain yourself once you are at the table.", &"table"],
	["generated", "Auto-Generate Layout", "A balanced layout for this table size. Generate again until you like it.", &"table"],
	["file", "Load a layout", "Open a layout file you saved in the layout editor.", &"folder"],
	["board", "Auto-Generate Layout", "", &"table"]]   # the systems with a board show it in place of "generated"
## GEN-6: the names of the generated boards (GameSystem.generated_boards ids) on the board card.
const BOARD_NAMES := {"tiefwerk": "Tiefwerk", "ruined_town": "Ruined town"}
## GEN-13: the kit theme of a generated board id, and how long a download may stand still before the card says it failed.
const KIT_THEMES := {"tiefwerk": "tiefwerk", "ruined_town": "ruintown"}
const KIT_STALL_S := 20.0
const STEPS := ["Game system", "Biome", "Table size", "Opponent"]
const REFRESH := "<path d='M20 12a8 8 0 1 1-2.3-5.6M20 4v4.5h-4.5'/>"
const CROSS := "<path d='M7 7l10 10M17 7L7 17'/>"
const DEPLOYMENT := ["", " · Front Line (12\")", " · Custom Zones"]
const RAIL_LINE_H := 40   # a summary row of the rail (sheets 03b, 03c)
const TICK := "<path d='M5 12.5l4.5 4.5L19 7.5'/>"
const MenuView = preload("res://scripts/startup_menu_view.gd")

var left: VBoxContainer
var _layout: SetupLayout
var _cards: Dictionary = {}
var _note: Label
var _last_layout_note := ""
var _file: FileDialog
var _legend: HBoxContainer
var _facts: Label
var _copy: Button   # GEN-6: copies the generated board's code (way "board" only)
var _paste: LineEdit   # GEN-17: a pasted board code lays that board (way "board" only)
var _lines: VBoxContainer
var _layout_row: Label
var _opponent_value: Label
var _again: Button
var _edit: Button   # "Edit in the layout editor": not on a generated board, which is never laid out by hand
var _mirror: CheckButton
var _zones: Array[Button] = []
var _rail: PanelContainer
var _picture: LayoutPreview
var _keys: HBoxContainer
var _body_scroll: ScrollContainer   # the left column and the rail, under the setup's title and over the key legend
var _left_clip: Control   # the left column's window in the body: from the column's top, so it never draws over the title
var _left_top := Vector2.ZERO   # where the left column stands in the body, unscrolled
var _body: Control                  # their page inside it: as tall as they reach, so a short window scrolls them
var _stacked := false               # the rail under the left column: the two do not fit side by side
var _folded: Array[Control] = []
var _head: HBoxContainer
var _objectives: Label
## GEN-13: (kit theme) -> {state, pct}, main.gd's door by default (BoardgenKit.wait_state); tests put a stub here.
var kit_state: Callable
var _kit := {"state": "not_used", "pct": 100}
var _kit_seen := {"pct": -1, "at": 0.0}
var _main_script: GDScript = null   # main.gd, loaded on a thread for its kit door
const MAIN_SCRIPT := "res://scripts/main.gd"
var _tool_cards: Array[PanelContainer] = []   # the tools and the two option cards: roomier from 800 px (sheet 03c)


func setup(layout: SetupLayout, values: Array) -> void:
	_layout = layout
	theme = HouseStyle.menu_theme()
	_body_scroll = ScrollContainer.new()   # menu/ui-scale-fit: a window too short for the page scrolls it
	_body_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_body_scroll.follow_focus = true
	add_child(_body_scroll)
	_body = Control.new()
	_body.mouse_filter = MOUSE_FILTER_IGNORE   # like the page: the way back under it stays clickable
	_body_scroll.add_child(_body)
	left = VBoxContainer.new()
	left.add_theme_constant_override(&"separation", 8)
	_left_clip = Control.new()   # nml-4wzz: cuts the scrolled column at its own top, under the setup's title
	_left_clip.clip_contents = true
	_left_clip.mouse_filter = MOUSE_FILTER_IGNORE
	_body.add_child(_left_clip)
	_left_clip.add_child(left)
	_body_scroll.get_v_scroll_bar().value_changed.connect(_clip_left.unbind(1))
	left.resized.connect(_clip_left)
	var folded_rows := VBoxContainer.new()   # sheet 03c .done: 8 px apart, whatever the column's rhythm below
	folded_rows.name = "FoldedRows"
	folded_rows.add_theme_constant_override(&"separation", 8)
	left.add_child(folded_rows)
	var steps := shown_steps(values, STEPS.size())
	for n in steps.size():
		var i: int = steps[n]
		var folded := folded_row(i + 1, STEPS[i], str(values[i]), change_requested.emit.bind(i + 1), n + 1)
		folded_rows.add_child(folded)
		_folded.append(folded)
	var head := HBoxContainer.new()
	head.add_theme_constant_override(&"separation", 12)
	_head = head
	head.add_child(_text("%02d" % (steps.size() + 1), 16, HouseStyle.mono(), HouseStyle.GOLD))
	var heading := _text("Lay out the table", 22, HouseStyle.font(500), HouseStyle.INK)
	heading.size_flags_horizontal = SIZE_EXPAND_FILL
	head.add_child(heading)
	head.add_child(_text("Terrain can still be moved at the table.", 15, HouseStyle.font(400), HouseStyle.MUTED))
	left.add_child(head)
	var ways := HBoxContainer.new()
	ways.add_theme_constant_override(&"separation", 12)
	left.add_child(ways)
	for way: Array in WAYS:
		ways.add_child(_way_card(way[0], way[1], str(way[2]), way[3]))
	left.add_child(_tools())
	left.add_child(_zones_and_objectives())
	_note = _text("", 15, HouseStyle.font(400), HouseStyle.WARN)
	left.add_child(_note)
	_file = FileDialog.new()
	_file.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file.access = FileDialog.ACCESS_FILESYSTEM
	_file.filters = PackedStringArray(["*.json ; Layout files"])
	_file.title = "Load Terrain Layout"
	_file.file_selected.connect(func(path: String) -> void: _note.text = _layout.load_file(path))
	add_child(_file)
	_build_rail(values)
	_layout.changed.connect(_refresh)
	if not kit_state.is_valid():
		kit_state = _kit_door
	var poll := Timer.new()   # the kit download starts when step 05 opens; the card follows it
	poll.wait_time = 0.5
	poll.autostart = true
	poll.timeout.connect(poll_kit)
	add_child(poll)
	var keys := HBoxContainer.new()   # the key legend at the foot of the page
	_keys = keys
	keys.add_theme_constant_override(&"separation", 8)
	for pair: Array in [["Tab", "next step"], ["← →", "choose"], ["G", "generate again"], ["Enter", "create table"],
			["Esc", "back"]]:
		keys.add_child(HouseStyle.key_cap(pair[0]))
		keys.add_child(_text(pair[1], 15, HouseStyle.font(400), HouseStyle.MUTED))
	add_child(keys)
	resized.connect(_place)
	_place()
	_refresh()


## The page's measures: as drawn at 1920 x 1080; below 800 px of height the compact ones, so a 1280 x 720 window
## shows all of state two without scrolling (rows 38, way cards 112 without captions, the picture as high as the
## space leaves, at least 200).
func _place() -> void:
	var compact := size.y < 800
	var pad := maxf(28.0, size.x * 0.04)   # the setup's own margin, so the rows stand under its title (720p too)
	var rail_w := 504.0 if compact else minf(684.0, size.x * 0.36)
	_rail.custom_minimum_size.x = rail_w
	var top := 100.0 if compact else 108.0   # the body starts with the rail's top; the left column 20 / 124 px lower
	_rail.position = Vector2(size.x - pad - rail_w, 0.0)
	_picture.custom_minimum_size.y = maxf(200.0, size.y - 460.0) if compact else 456.0   # the rest of the rail ~340
	_left_top = Vector2(pad, (120.0 if compact else 232.0) - top)   # under the setup's own title
	# menu/ui-scale-fit: the rail goes under the left column where the column's content and the rail do not fit side
	# by side (a high UI scale); the need is the content's, whatever the orientation, so the page cannot flip.
	var gap := 24.0 if compact else 44.0
	var content := 0.0
	for child in left.get_children():
		content = maxf(content, (child as Control).get_combined_minimum_size().x)
	_stacked = content + gap + rail_w > size.x - 2 * pad + 0.5
	left.custom_minimum_size.x = size.x - 2 * pad - (0.0 if _stacked else rail_w + gap)
	if _stacked:
		_rail.custom_minimum_size.x = size.x - 2 * pad
		_rail.position.x = pad
	for row in _folded:   # four folded rows, 52 px + 8 (sheet 03c .done); below 800 px 38 px (the Change button's 36)
		fit_folded_row(row, 38 if compact else 52)
	_head.custom_minimum_size.y = 40 if compact else 72
	for card: Button in _cards.values():
		card.custom_minimum_size.y = 128 if compact else 196
		(card.get_child(0).get_child(1) as Label).add_theme_font_size_override(&"font_size", 16 if compact else 20)
		(card.get_child(0).get_child(2) as Control).visible = not compact or _kit_says(card)   # the caption
		var needs := card.get_child(0).get_node_or_null("Needs") as Label
		if needs != null:
			needs.text = needs.text.trim_prefix("NEEDS ") if compact else "NEEDS " + needs.text.trim_prefix("NEEDS ")
	_legend.add_theme_constant_override(&"separation", 8 if compact else 18)
	fit_rail_lines(_rail, compact)
	left.add_theme_constant_override(&"separation", 8 if compact else 14)
	for card in _tool_cards:   # 20 px inside the cards from 800 px, as drawn; the 720 page keeps the tight cards
		# ... and below 800 px the cards' buttons at the table's scale, so Generate again, the mirror and the editor
		# fit beside the rail in one row (gap review 28.11.: 750 px of row in a 650 px column)
		card.theme = HouseStyle.theme() if compact else null
		card.remove_theme_stylebox_override(&"panel")
		if not compact:
			var roomy := card.get_theme_stylebox(&"panel").duplicate() as StyleBox
			for side: String in ["left", "right"]:
				roomy.set("content_margin_" + side, 20.0)
			for side: String in ["top", "bottom"]:
				roomy.set("content_margin_" + side, 16.0)
			card.add_theme_stylebox_override(&"panel", roomy)
	_keys.position = Vector2(pad, size.y - (44.0 if compact else 60.0))
	_body_scroll.position = Vector2(0.0, top)
	_body_scroll.size = Vector2(size.x, _keys.position.y - 8.0 - top)
	for box: Control in [left, _rail]:   # a container keeps its old height: shrink both to their new content
		box.reset_size.call_deferred()
	_fit_body.call_deferred()


## The body is as tall as the left column or the rail reaches (plus room for a hover lift), so where the window is
## too short for them the body scrolls; where they fit, nothing scrolls and nothing moves.
func _fit_body() -> void:
	if _stacked:
		_rail.position.y = _left_top.y + left.get_combined_minimum_size().y + 24.0
	var reach := maxf(_left_top.y + left.get_combined_minimum_size().y, _rail.position.y + _rail.get_combined_minimum_size().y)
	_body.custom_minimum_size.y = reach + UiMotion.LIFT_ROOM_Y   # its width: the scroll's
	_clip_left()


## The body scrolls from the rail's top, the left column starts lower, under the setup's title: the column's window
## starts where the column starts on the page, so what scrolls above it is cut (with room for a lifted control's edge).
func _clip_left() -> void:
	var lift := Vector2(UiMotion.LIFT_ROOM_X, UiMotion.LIFT_ROOM_Y)
	var scrolled := float(_body_scroll.scroll_vertical)
	_left_clip.position = _left_top - lift + Vector2(0.0, scrolled)
	_left_clip.size = left.size + 2 * lift - Vector2(0.0, minf(scrolled, left.size.y))
	left.position = lift - Vector2(0.0, scrolled)


## The tools card: Generate again and the mirror (the generated way only), and the layout editor.
func _tools() -> PanelContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 14)
	_again = HouseStyle.button("Generate again", HouseStyle.BUTTON, HouseStyle.MENU_H_ACTION)
	_again.name = "GenerateAgain"
	_again.icon = HouseStyle.svg_icon(MenuView.ICON_SVG % REFRESH)
	_again.add_theme_constant_override(&"icon_max_width", 16)
	_again.size_flags_horizontal = SIZE_SHRINK_BEGIN
	_again.pressed.connect(_layout.generate)
	row.add_child(_again)
	_mirror = CheckButton.new()
	_mirror.name = "Mirror"
	_mirror.text = "Point Symmetry (Mirror)"
	_mirror.layout_direction = Control.LAYOUT_DIRECTION_RTL   # sheet 03c: the switch first, its words after it;
	_mirror.text_direction = Control.TEXT_DIRECTION_LTR       # only the order flips, the words read as written
	_mirror.toggled.connect(_layout.set_mirror)
	row.add_child(_mirror)
	var air := Control.new()
	air.size_flags_horizontal = SIZE_EXPAND_FILL
	row.add_child(air)
	var edit := HouseStyle.button("Edit in the layout editor", HouseStyle.BUTTON, HouseStyle.MENU_H_ACTION)
	edit.name = "EditInEditor"
	_edit = edit
	edit.icon = MenuView._icon(&"go")
	edit.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	edit.add_theme_constant_override(&"icon_max_width", 14)
	edit.size_flags_horizontal = SIZE_SHRINK_END
	edit.pressed.connect(_layout.open_editor)
	row.add_child(edit)
	for b: BaseButton in [_again, _mirror, edit]:
		b.focus_mode = FOCUS_ALL
	var card := HouseStyle.card(row)
	_tool_cards.append(card)
	return card


## DEPLOYMENT ZONES (the editor's own three types; Custom Zones opens its Deployment tab) and MISSION OBJECTIVES
## (the count, and Deploy Objectives, which opens the editor in its objectives mode).
func _zones_and_objectives() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 12)
	var zones := VBoxContainer.new()
	zones.add_child(_text("DEPLOYMENT ZONES", 14, HouseStyle.eyebrow_font(), HouseStyle.MUTED))
	var segments := HouseStyle.button_row(["None", "Front Line (12\")", "Custom Zones"], HouseStyle.SEGMENT, 40)
	segments.size_flags_horizontal = SIZE_SHRINK_BEGIN   # a compact joined group at the left (sheet 03c)
	segments.add_theme_constant_override(&"separation", 0)
	for i in 3:
		var segment := segments.get_child(i) as Button
		segment.name = ["ZoneNone", "ZoneFrontLine", "ZoneCustom"][i]
		segment.focus_mode = FOCUS_ALL
		segment.pressed.connect(func() -> void:
			_layout.set_deployment(i)
			if i == 2:
				_layout.open_editor("deployment"))
		_zones.append(segment)
	zones.add_child(segments)
	var aims := VBoxContainer.new()
	aims.add_child(_text("MISSION OBJECTIVES", 14, HouseStyle.eyebrow_font(), HouseStyle.MUTED))
	var line := HBoxContainer.new()
	_objectives = _text("", 15, HouseStyle.font(400), HouseStyle.MUTED)
	_objectives.size_flags_horizontal = SIZE_EXPAND_FILL
	_objectives.clip_text = true   # gives way beside the rail at 720p, cut with an ellipsis
	_objectives.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	line.add_child(_objectives)
	var deploy := HouseStyle.button("Deploy Objectives", HouseStyle.BUTTON, 40)
	deploy.name = "DeployObjectives"
	deploy.focus_mode = FOCUS_ALL
	deploy.size_flags_horizontal = SIZE_SHRINK_END
	deploy.pressed.connect(_layout.open_editor.bind("objectives"))
	line.add_child(deploy)
	aims.add_child(line)
	for part: VBoxContainer in [zones, aims]:
		var card := HouseStyle.card(part)
		card.size_flags_horizontal = SIZE_EXPAND_FILL
		_tool_cards.append(card)
		row.add_child(card)
	return row


## G generates again while the generated way is chosen and no text field has the focus.
func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and event.keycode == KEY_G and not _again.disabled \
			and not get_viewport().gui_get_focus_owner() is LineEdit:
		get_viewport().set_input_as_handled()
		_layout.generate()


## The rail: the picture, the legend with counts, the facts line, the editor's first two guideline lines (ways
## generated and file only), what the table will be, and Create table.
func _build_rail(values: Array) -> void:
	var rail := PanelContainer.new()
	_rail = rail
	rail.name = "Rail"
	rail.theme_type_variation = HouseStyle.PANEL_VARIANT
	_body.add_child(rail)
	var box := VBoxContainer.new()
	box.add_theme_constant_override(&"separation", 10)
	rail.add_child(box)
	var picture := LayoutPreview.new()
	_picture = picture
	picture.show_layout(_layout)
	var renderer := TablePreviewRender.new()   # freed with the step: a build still running goes stale
	renderer.name = "PreviewRender"
	add_child(renderer)
	picture.use_renderer(renderer)
	_layout.renderer = renderer   # the same render under the editor's zones and objectives on a generated board
	box.add_child(picture)
	_legend = HBoxContainer.new()
	_legend.add_theme_constant_override(&"separation", 18)
	box.add_child(_legend)
	_facts = _text("", 14, HouseStyle.mono(), HouseStyle.MUTED)
	var facts_row := HBoxContainer.new()
	_facts.size_flags_horizontal = SIZE_EXPAND_FILL
	facts_row.add_child(_facts)
	_copy = HouseStyle.button("Copy", HouseStyle.BUTTON, 32)
	_copy.name = "CopyBoardCode"
	_copy.focus_mode = FOCUS_ALL
	_copy.size_flags_horizontal = SIZE_SHRINK_END
	_copy.pressed.connect(func() -> void: DisplayServer.clipboard_set(GeneratedBoard.code(_layout.board)))
	facts_row.add_child(_copy)
	_paste = LineEdit.new()
	_paste.name = "PasteBoardCode"
	_paste.placeholder_text = "Paste code"
	_paste.custom_minimum_size.x = 150
	_paste.add_theme_font_override(&"font", HouseStyle.mono())
	_paste.text_submitted.connect(_on_code_pasted)
	facts_row.add_child(_paste)
	box.add_child(facts_row)
	_lines = VBoxContainer.new()
	box.add_child(_lines)
	var summary := VBoxContainer.new()   # the rows flush, one hairline apart (sheet 03c), not the box's 12 px
	summary.add_theme_constant_override(&"separation", 0)
	box.add_child(summary)
	var size_row := ["SIZE", values[2]] if str(values[1]).is_empty() else ["BIOME · SIZE", "%s · %s" % [values[1], values[2]]]
	for row: Array in [["SYSTEM", values[0]], size_row,
			["OPPONENT", values[3]], ["LAYOUT", ""]]:
		var value := _text(str(row[1]), 18, HouseStyle.font(400), HouseStyle.INK)
		summary.add_child(rail_line(row[0], value))
		if row[0] == "OPPONENT":
			_opponent_value = value
		_layout_row = value
	var create := HouseStyle.button("Create table", HouseStyle.PRIMARY, 56)
	create.name = "CreateTable"
	create.focus_mode = FOCUS_ALL
	create.alignment = HORIZONTAL_ALIGNMENT_LEFT
	create.pressed.connect(func() -> void: create_requested.emit())
	HouseStyle.place_key_cap(create, HouseStyle.key_cap_on_gold("Enter"))
	box.add_child(create)


## GEN-17: a pasted board code lays that board; the note line under the cards says why not.
func _on_code_pasted(text: String) -> void:
	var why := _layout.use_code(text)
	_note.text = why
	if why.is_empty():
		_paste.clear()


## The setup may receive the list index while the player is choosing a layout.
func set_opponent_summary(text: String) -> void:
	_opponent_value.text = text
	(_folded.back().find_child("FoldedValue", true, false) as Label).text = text


func _refresh_rail() -> void:
	var facts := _layout.facts()
	for child: Node in _legend.get_children() + _lines.get_children():
		child.get_parent().remove_child(child)
		child.queue_free()
	for type: int in facts.pieces_by_type:
		var name_label := _text("%s %d" % [_layout.editor.TERRAIN_NAMES[type], facts.pieces_by_type[type]], 15,
			HouseStyle.font(400), HouseStyle.INK)
		var swatch := ColorRect.new()
		swatch.color = Color(_layout.editor.TERRAIN_COLORS[type], 1.0)
		swatch.custom_minimum_size = Vector2(12, 12)
		swatch.size_flags_vertical = SIZE_SHRINK_CENTER
		_legend.add_child(swatch)
		_legend.add_child(name_label)
	_facts.text = "%d PIECES · COVERAGE %.1f %%" % [facts.pieces, facts.coverage_pct]
	_copy.visible = _layout.way == "board"
	_paste.visible = _copy.visible
	# The editor grid does not describe the pieces in a generated board.
	_legend.visible = _layout.way != "board"
	if _layout.way == "board":
		_facts.text = "BOARD " + GeneratedBoard.code(_layout.board)
	if _layout.way in ["generated", "file"]:
		for line: Dictionary in (facts.lines as Array).slice(0, 2):
			var row := HBoxContainer.new()
			var mark := TextureRect.new()
			mark.texture = HouseStyle.svg_icon(MenuView.ICON_SVG % (TICK if line.ok else CROSS))
			mark.custom_minimum_size = Vector2(14, 14)
			mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			mark.modulate = HouseStyle.OK if line.ok else HouseStyle.WARN
			row.add_child(mark)
			row.add_child(_text(str(line.text), 15, HouseStyle.font(400), HouseStyle.OK if line.ok else HouseStyle.WARN))
			_lines.add_child(row)
	_layout_row.text = _layout.label() + DEPLOYMENT[_layout.editor.deployment_type]


## The key legend's promise: ← → choose, Enter creates the table. A focused way or who card took Enter as its own press
## (choosing again; on the generated way a new board, nml-1v1e); Space still presses the card.
static func enter_creates(card: Button, create: Callable) -> void:
	card.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventKey and event.is_pressed() and (event as InputEventKey).keycode in [KEY_ENTER, KEY_KP_ENTER]:
			card.accept_event()
			create.call())


func _way_card(way: String, title: String, caption: String, icon: StringName) -> Button:
	var card := Button.new()
	card.name = "Way_" + way
	card.custom_minimum_size = Vector2(0, 196)
	card.size_flags_horizontal = SIZE_EXPAND_FILL
	card.focus_mode = FOCUS_ALL
	enter_creates(card, create_requested.emit)
	card.pressed.connect(func() -> void:
		if way == "file":
			_file.popup_centered_ratio(0.6)
		else:
			_layout.choose(way))
	var words := VBoxContainer.new()
	words.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 18)
	words.mouse_filter = MOUSE_FILTER_IGNORE
	var mark := TextureRect.new()
	mark.texture = MenuView._icon(icon)
	mark.custom_minimum_size = Vector2(28, 28)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	mark.modulate = HouseStyle.ACCENT
	words.add_child(mark)
	var name_label := _text(title, 20, HouseStyle.font(500), HouseStyle.INK)
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	words.add_child(name_label)
	var line := _text(caption, 15, HouseStyle.font(400), HouseStyle.MUTED)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD
	words.add_child(line)
	if way == "board":   # the size line; below 800 px (four narrow cards) without "NEEDS" (_place)
		var needs := _text("NEEDS 4 × 4 FT", 13, HouseStyle.mono(), HouseStyle.MUTED)
		needs.name = "Needs"
		words.add_child(needs)
	card.add_child(words)
	_cards[way] = card
	return card


## GEN-13: main.gd's kit door. The menu has not loaded main.gd (a cold load holds the main thread ~6 s), so it is loaded on a
## thread first; until then the kit counts as "waiting" at 0 %.
func _kit_door(kit_theme: String) -> Dictionary:
	if _main_script == null:
		var status := ResourceLoader.load_threaded_get_status(MAIN_SCRIPT)
		if status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			ResourceLoader.load_threaded_request(MAIN_SCRIPT)
			return {"state": "waiting", "pct": 0}
		if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return {"state": "waiting", "pct": 0}
		_main_script = (ResourceLoader.load_threaded_get(MAIN_SCRIPT) if status == ResourceLoader.THREAD_LOAD_LOADED else load(MAIN_SCRIPT)) as GDScript
	return _main_script.call("board_kit_state", self, kit_theme)


## A page that leaves while its thread still loads main.gd waits for that load: a game that quits meanwhile cut it,
## and every script it compiled then failed to preload its shaders (~28 SCRIPT ERRORs at the quit). Leaving step 05
## goes on to the table, which loads main.gd anyway.
func _exit_tree() -> void:
	if _main_script == null and ResourceLoader.load_threaded_get_status(MAIN_SCRIPT) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		_main_script = ResourceLoader.load_threaded_get(MAIN_SCRIPT) as GDScript


## GEN-13: the board card's caption tells the kit download, so it shows in the compact layout too.
func _kit_says(card: Button) -> bool:
	return card == _cards.get("board") and _kit.state in ["waiting", "offline"]


## GEN-13: asks whether the offered board's kit is cached (starting its download) and redraws the card when that changes;
## a download that stands still for KIT_STALL_S is "offline" and the card stays off.
func poll_kit() -> void:
	var boards := GameSystem.generated_boards(_layout.system)
	if boards.is_empty() or not kit_state.is_valid():
		return
	var k: Dictionary = kit_state.call(str(KIT_THEMES.get(boards[0], boards[0])))
	var now := Time.get_ticks_msec() / 1000.0
	if int(k.get("pct", 0)) != int(_kit_seen.pct):
		_kit_seen = {"pct": int(k.get("pct", 0)), "at": now}
	elif k.get("state") == "waiting" and now - float(_kit_seen.at) > KIT_STALL_S:
		k = {"state": "offline", "pct": k.get("pct", 0)}
	if k != _kit:
		_kit = k.duplicate()   # a copy: the door may hand the same dictionary again, changed
		_refresh()
		_place()


## The indices into STEPS of the first `count` steps a page folds: without step 02 when the biome value is empty
## (Firefight, Skirmish: no biome step).
static func shown_steps(values: Array, count: int) -> Array:
	return range(count).filter(func(i: int) -> bool: return i != 1 or not str(values[1]).is_empty())


## The chosen way has the lighter fill and the 2 px gold rim; a generated board is off off 4 x 4 ft.
func _refresh() -> void:
	_refresh_rail()
	_again.disabled = _layout.way not in ["generated", "board"]
	var boards := GameSystem.generated_boards(_layout.system)
	# Firefight / Skirmish: the system's board IS the generated layout - one card. The full-size systems have no
	# board and keep every card.
	_cards["generated"].visible = _layout.offers("generated")
	_again.text = "Generate again"
	_mirror.visible = _layout.way == "generated"
	_edit.visible = _layout.way != "board"   # zones and objectives still open the editor in their own modes
	HouseStyle.join_segments(_zones[0].get_parent() as BoxContainer)   # one frame round the segments shown
	_cards["board"].visible = not boards.is_empty()
	if not boards.is_empty():
		var caption := "This game's own battlefield: %s. Generate again until you like it." % str(BOARD_NAMES.get(boards[0], boards[0]))
		if _kit.state == "waiting":
			caption = "Downloading the board kit ... %d %%" % int(_kit.pct)
		elif _kit.state == "offline":
			caption = "The board kit could not be downloaded. Check your connection."
		(_cards["board"].get_child(0).get_child(2) as Label).text = caption
	for i in _zones.size():
		HouseStyle.set_selected(_zones[i], i == _layout.editor.deployment_type)
	var count: int = _layout.editor.mission_objectives.size()
	_objectives.text = "No objectives placed" if count == 0 else "%d objective%s placed" % [count, "" if count == 1 else "s"]
	# A file or board code error can share this label. Only clear the layout's own message.
	if not _layout.note.is_empty() or _note.text == _last_layout_note:
		_note.text = _layout.note
	_last_layout_note = _layout.note
	for way: String in _cards:
		var card: Button = _cards[way]
		var on := way == _layout.way
		card.set_meta("chosen", on)
		card.disabled = way == "board" and (not _layout.board_offered() or _kit.state in ["waiting", "offline"])
		if on:
			var rim := HouseStyle.menu_theme().get_stylebox(&"normal", &"Button").duplicate() as StyleBoxFlat
			rim.bg_color = HouseStyle.CARD_CHOSEN
			rim.draw_center = true   # the theme's button box may draw its rim only
			rim.border_color = HouseStyle.GOLD
			rim.set_border_width_all(2)
			card.add_theme_stylebox_override(&"normal", rim)
		else:
			card.remove_theme_stylebox_override(&"normal")


## A rail's summary row as on sheets 03b/03c: the key in eyebrow caps left, `value` right, 40 px high, a hairline under it.
static func rail_line(key: String, value: Label) -> VBoxContainer:
	var wrapper := VBoxContainer.new()
	wrapper.add_theme_constant_override(&"separation", 0)
	var line := HBoxContainer.new()
	line.custom_minimum_size.y = RAIL_LINE_H
	line.set_meta("rail_line", true)
	var key_label := _text(key, 14, HouseStyle.eyebrow_font(), HouseStyle.MUTED)
	key_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.add_child(key_label)
	line.add_child(value)
	wrapper.add_child(line)
	var rule := ColorRect.new()
	rule.color = Color(HouseStyle.LINE, 0.6)
	rule.custom_minimum_size.y = 1
	wrapper.add_child(rule)
	return wrapper


## Below 800 px the rail's summary rows close up and lose their hairlines, so the rail keeps fitting a 720p window.
static func fit_rail_lines(rail: Control, compact: bool) -> void:
	for line: Node in rail.find_children("*", "HBoxContainer", true, false):
		if line.has_meta("rail_line"):
			(line as Control).custom_minimum_size.y = 0.0 if compact else float(RAIL_LINE_H)
			(line.get_parent().get_child(1) as Control).visible = not compact


## A folded row at exactly `height`: its card drops its vertical padding (the Change button, 36 px, sets the floor).
static func fit_folded_row(row: Control, height: int) -> void:
	row.custom_minimum_size.y = height
	row.remove_theme_stylebox_override(&"panel")
	var tight := row.get_theme_stylebox(&"panel").duplicate() as StyleBox
	tight.content_margin_top = 1
	tight.content_margin_bottom = 1
	row.add_theme_stylebox_override(&"panel", tight)


## A folded step row of the setup: "01 ✓" in mono, the step's name muted, its value, "Change" (`Change<index>`)
## in accent calling `on_change`. Shared by the layout page and the opponent page.
## `number` is the number it reads when that differs from `index` (no biome step: the later steps move up one).
static func folded_row(index: int, step_name: String, value: String, on_change: Callable, number := 0) -> PanelContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 12)
	row.add_child(_text("%02d" % (number if number > 0 else index), 16, HouseStyle.mono(), HouseStyle.OK))
	var tick := TextureRect.new()   # drawn, not a glyph: the mono font's coverage of U+2713 is not proven
	tick.texture = HouseStyle.svg_icon(MenuView.ICON_SVG % TICK)
	tick.custom_minimum_size = Vector2(14, 14)
	tick.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tick.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tick.modulate = HouseStyle.OK
	row.add_child(tick)
	row.add_child(_text(step_name, 18, HouseStyle.font(400), HouseStyle.MUTED))
	var shown := _text(value, 18, HouseStyle.font(400), HouseStyle.INK)   # gives way first, cut with an ellipsis (720p)
	shown.name = "FoldedValue"
	shown.size_flags_horizontal = SIZE_EXPAND_FILL
	shown.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	shown.clip_text = true
	shown.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(shown)
	var change := HouseStyle.button("Change", HouseStyle.BUTTON, 36)
	change.name = "Change%d" % index
	change.flat = true
	var link := StyleBoxEmpty.new()   # a text link: not the 18 px padding of a menu button
	link.content_margin_left = 6
	link.content_margin_right = 6
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"focus"]:
		change.add_theme_stylebox_override(state, link)
	change.focus_mode = FOCUS_ALL
	change.size_flags_horizontal = SIZE_SHRINK_END
	change.add_theme_color_override(&"font_color", HouseStyle.ACCENT)
	change.add_theme_font_size_override(&"font_size", HouseStyle.MENU_FONT_CAPTION)   # sheets 03b/03c .done .e: 15 px
	change.pressed.connect(func() -> void: on_change.call())
	row.add_child(change)
	return HouseStyle.card(row)


static func _text(text: String, font_size: int, font: Font, colour: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override(&"font_size", font_size)
	label.add_theme_font_override(&"font", font)
	label.add_theme_color_override(&"font_color", colour)
	return label
