extends CanvasLayer
class_name OPRImportDialog
## Import OPR Army Forge armies via share link — an in-viewport house-style sheet (D98 a).

signal army_imported(army: OPRApiClient.OPRArmy, player_id: int, ai_controlled: bool)

const PREVIEW_NAME_PX := 26   # the army preview's name (sheet 04 .ptitle h3)
const PREVIEW_GAP := 12
const LAYER := 108
const EMPTY_CLIPBOARD := "Clipboard is empty"
const SHEET_W := 620
const ARMY_FORGE_URL := "https://army-forge.onepagerules.com"
const SHEET_W_MAX := 1320   # sheet 04: up to 1320 px wide, inputs left and the preview right
const TWO_COLUMNS_MIN_W := 1100.0   # a narrower window stacks the two columns as before
const MenuView = preload("res://scripts/startup_menu_view.gd")
const SHIELD := "<path d='M12 3l7 3v5.5c0 4.4-3 7.7-7 9.5-4-1.8-7-5.1-7-9.5V6z'/>"
const PREVIEW_H := 590.0   # sheet 04's preview card: eight unit rows and Cancel / Import army under them
const CLIPBOARD := "<rect x='6' y='5' width='12' height='16' rx='1.5'/><path d='M9 5V3.5h6V5M9 11h6M9 15h4'/>"

## UI Elements
var player_option: OptionButton
var ai_check: CheckBox   # "AI-controlled (Solo)" — goal 001 / bus 038
var army_preview: ScrollContainer   # the loaded list: a header, then one row per unit (sheet 04)
var _preview_rows: VBoxContainer
var state_panel: StatePanel
var import_btn: Button
var cancel_btn: Button
var fetch_btn: Button
var share_link_input: LineEdit
var link_status_label: Label
var _sheet: Control
var _columns: BoxContainer
var _preview_panel: Control
var _recent: VBoxContainer   # "RECENT LISTS" and up to five rows (sheet 04); hidden without a stored list
var _opponent_line: HBoxContainer   # "Need an opponent? … AI Opponent ›" (offline tables only)

## Parsed army (preview)
var _preview_army: OPRApiClient.OPRArmy = null
var _preview_link := ""

## API Client for parsing
var api_client: OPRApiClient
var _load_generation := 0
var _offer_third_seat := false
## The table's armies by seat (main sets it): an import into a held seat asks first. Null = no question.
var army_manager: OPRArmyManager = null
## The table can refuse a list. A standalone picker has no table admission step.
var import_to_table: Callable
## Asked on every open: true when the host of a two-human room may offer seat 3 for co-op.
var third_seat_offered: Callable
var _assigned_seat: int = 1
## Where the recent lists are kept (tests hand in a temporary file).
var recent_path := RecentArmyLists.DEFAULT
var read_clipboard: Callable = DisplayServer.clipboard_get


func _ready() -> void:
	layer = LAYER
	add_to_group(PromptCard.COVERING)
	visibility_changed.connect(func() -> void:
		if visible:
			_offer_third_seat = third_seat_offered.is_valid() and bool(third_seat_offered.call())
			var fallback := not _offer_third_seat and _assigned_seat != 3 and player_option.selected == 2
			_select_player(0 if fallback else player_option.selected)
			_fill_recent()
			_opponent_line.visible = _table() != null and not _table().network_manager.is_multiplayer_active()
			UiPolish.grab_first_focus.call_deferred(self))
	_setup_ui()


func _setup_ui() -> void:
	var parts := HouseStyle.overlay_sheet("Army import", SHEET_W)
	(parts["close"] as Button).pressed.connect(_on_cancel)
	HouseStyle.sheet_close_box(parts["close"] as Button)   # the 44 px close box of a menu sheet (as 05, 09)
	add_child(parts["root"] as Control)
	(parts["root"] as Control).theme = HouseStyle.menu_theme()   # sheet 04 stands at the menu's scale, as the arrival card
	_sheet = parts["sheet"]
	var body: VBoxContainer = parts["body"]
	var title := HouseStyle.label("Bring your army.", HouseStyle.BODY)
	title.add_theme_font_override("font", HouseStyle.font(500))
	title.add_theme_font_size_override("font_size", HouseStyle.FONT_PAGE_TITLE)
	body.add_child(title)
	var air := Control.new()   # sheet 04: the columns stand 24 px under the title
	air.custom_minimum_size.y = HouseStyle.MENU_GAP_SECTION - HouseStyle.GAP_SECTION
	body.add_child(air)
	_columns = BoxContainer.new()
	_columns.add_theme_constant_override("separation", 30)
	body.add_child(_columns)
	var vbox := VBoxContainer.new()   # left: the link, its buttons and the player
	vbox.add_theme_constant_override("separation", HouseStyle.MENU_GAP_SECTION)
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_columns.add_child(vbox)
	var right := VBoxContainer.new()   # right: the preview with Cancel and Import army under it
	right.add_theme_constant_override("separation", HouseStyle.GAP_SECTION)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.15
	_columns.add_child(right)

	var link_section := VBoxContainer.new()
	link_section.add_theme_constant_override("separation", HouseStyle.GAP_ROW)
	vbox.add_child(link_section)
	link_section.add_child(_eyebrow("Army Forge share link or list ID"))
	share_link_input = LineEdit.new()
	share_link_input.text_changed.connect(_link_changed)
	# A focused LineEdit consumes Enter before the sheet gets unhandled keys.
	share_link_input.gui_input.connect(_import_key)
	share_link_input.placeholder_text = "Paste a share link or list ID here..."
	share_link_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	share_link_input.custom_minimum_size.y = HouseStyle.MENU_H_FIELD
	link_section.add_child(share_link_input)   # first, so it takes the first focus (sheet 04: no ring on the link)
	var example := HBoxContainer.new()
	example.add_child(HouseStyle.label("e.g. https://army-forge.onepagerules.com/share?id=XXX", HouseStyle.CAPTION))
	example.get_child(0).add_theme_font_override("font", HouseStyle.mono())   # sheet 04: the example in mono
	example.get_child(0).add_theme_font_size_override("font_size", HouseStyle.MENU_FONT_MONO)
	example.get_child(0).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var forge := _link_button("Open Army Forge", HouseStyle.ACCENT)
	forge.pressed.connect(func() -> void: OS.shell_open(ARMY_FORGE_URL))
	example.add_child(forge)
	link_section.add_child(example)

	var link_btn_row := HBoxContainer.new()
	link_btn_row.add_theme_constant_override("separation", HouseStyle.GAP_ROW)
	link_section.add_child(link_btn_row)
	var paste_link_btn := HouseStyle.button("From clipboard", HouseStyle.BUTTON, HouseStyle.H_ACTION)
	paste_link_btn.icon = HouseStyle.svg_icon(MenuView.ICON_SVG % CLIPBOARD)   # sheet 04: the clipboard before the words
	paste_link_btn.add_theme_constant_override("icon_max_width", 20)
	paste_link_btn.pressed.connect(_on_paste_link)
	link_btn_row.add_child(paste_link_btn)
	fetch_btn = HouseStyle.button("Load army", HouseStyle.PRIMARY)
	fetch_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN   # sheet 04: the button hugs its words
	fetch_btn.pressed.connect(_on_fetch_from_link)
	link_btn_row.add_child(fetch_btn)
	link_status_label = HouseStyle.label("", HouseStyle.CAPTION)
	link_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	link_btn_row.add_child(link_status_label)

	var player_row := HBoxContainer.new()   # sheet 04: the eyebrow above a joined pair, the check box level with it
	player_row.add_theme_constant_override("separation", 18)
	vbox.add_child(player_row)
	var assign := VBoxContainer.new()
	assign.add_theme_constant_override("separation", HouseStyle.GAP_ROW)
	player_row.add_child(assign)
	assign.add_child(_eyebrow("Assign player"))
	player_option = OptionButton.new()
	player_option.theme_type_variation = HouseStyle.BUTTON
	player_option.add_item("Player 1 (Blue)", 1)
	player_option.add_item("Player 2 (Red)", 2)
	player_option.add_item("Player 3 (Green)", 3)
	player_option.add_item("Player 4 (Gold)", 4)
	player_option.select(0)
	player_option.visible = false   # the hidden twin of the segment pair: holds the value the import reads
	assign.add_child(player_option)
	# Two players as drawn (maintainer 27.11.); a room seats a third or fourth guest at 3 or 4, so set_player
	# shows that seat's own segment as well - the menu control changes, no seat loses its import.
	var segments := HouseStyle.button_row(["Player 1 (Blue)", "Player 2 (Red)", "Player 3 (Green)", "Player 4 (Gold)"],
		HouseStyle.SEGMENT, HouseStyle.MENU_H_SEGMENT)
	segments.name = "PlayerSegments"
	segments.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	for i in segments.get_child_count():
		var segment := segments.get_child(i) as Button
		segment.custom_minimum_size.x = 150
		segment.visible = i < 2
		segment.pressed.connect(func() -> void: _select_player(i))
	assign.add_child(segments)
	_select_player(0)
	# Solo mode: mark this army as AI-controlled at import (changeable later in the left-panel Solo section).
	ai_check = CheckBox.new()
	ai_check.text = "AI-controlled (Solo)"
	ai_check.tooltip_text = "The Solo AI plays this army (F11 runs its activations)."
	ai_check.focus_mode = Control.FOCUS_NONE
	ai_check.size_flags_vertical = Control.SIZE_SHRINK_END
	ai_check.custom_minimum_size.y = HouseStyle.MENU_H_SEGMENT
	player_row.add_child(ai_check)
	_recent = VBoxContainer.new()
	_recent.name = "RecentLists"
	_recent.add_theme_constant_override("separation", HouseStyle.GAP_ROW)
	vbox.add_child(_recent)

	# Sheet 04's preview card: its eyebrow, the list and Cancel / Import army inside, 22 px from the rim.
	var preview_panel := HouseStyle.card()
	preview_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview_panel = preview_panel
	right.add_child(preview_panel)
	var inner := MarginContainer.new()
	for side: String in ["left", "right"]:
		inner.add_theme_constant_override("margin_" + side, HouseStyle.MENU_PAD_PANEL - HouseStyle.PAD_CARD_X)
	for side: String in ["top", "bottom"]:
		inner.add_theme_constant_override("margin_" + side, HouseStyle.MENU_PAD_PANEL - HouseStyle.PAD_CARD_Y)
	preview_panel.add_child(inner)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", HouseStyle.GAP_SECTION)
	inner.add_child(stack)
	stack.add_child(_eyebrow("Preview"))
	var well := MarginContainer.new()   # the list and its empty / loading / error state share one place
	well.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.add_child(well)
	army_preview = ScrollContainer.new()
	army_preview.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# Small minimum so a long army list never pushes the buttons off: the rows fill the well and scroll.
	army_preview.custom_minimum_size = Vector2(0, 180)
	army_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview_rows = VBoxContainer.new()
	_preview_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_preview_rows.add_theme_constant_override("separation", 0)
	army_preview.add_child(_preview_rows)
	well.add_child(army_preview)
	# Empty / loading / error state over the same well, so a wait never reads as blank.
	state_panel = StatePanel.new()
	state_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	state_panel.action_pressed.connect(_on_fetch_from_link)
	state_panel.use_house_style()
	well.add_child(state_panel)
	_show_empty_state()

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", HouseStyle.GAP_ROW)
	btn_row.alignment = BoxContainer.ALIGNMENT_END
	stack.add_child(btn_row)
	cancel_btn = HouseStyle.button("Cancel", HouseStyle.BUTTON, HouseStyle.H_ACTION)
	cancel_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
	cancel_btn.pressed.connect(_on_cancel)
	btn_row.add_child(cancel_btn)
	import_btn = HouseStyle.button("Import army", HouseStyle.PRIMARY, HouseStyle.MENU_H_ACTION)
	import_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
	import_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	import_btn.custom_minimum_size.x = 210   # room for its Enter cap at the right (sheet 04)
	HouseStyle.place_key_cap(import_btn, HouseStyle.key_cap_on_gold("Enter"))
	cancel_btn.custom_minimum_size.y = HouseStyle.MENU_H_ACTION
	import_btn.disabled = true
	import_btn.pressed.connect(_on_import)
	btn_row.add_child(import_btn)

	_opponent_line = HBoxContainer.new()   # sheet 04 .cross: a shield, the line and the gold link, in a 44 px row
	_opponent_line.add_theme_constant_override("separation", 14)
	_opponent_line.custom_minimum_size.y = HouseStyle.MENU_H_ACTION
	var shield := TextureRect.new()
	shield.texture = HouseStyle.svg_icon(MenuView.ICON_SVG % SHIELD)
	shield.modulate = HouseStyle.MUTED
	shield.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shield.custom_minimum_size = Vector2(18, 18)
	shield.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_opponent_line.add_child(shield)
	_opponent_line.add_child(HouseStyle.label("Need an opponent? NACHTMAHR builds its own list.", HouseStyle.CAPTION))
	var ai := _link_button("AI Opponent ›", HouseStyle.GOLD)
	ai.add_theme_font_size_override("font_size", HouseStyle.MENU_FONT_CAPTION)   # the line's own size
	ai.pressed.connect(func() -> void:
		_on_cancel()
		TableOpponentLayer.open(_table()))   # the table's one opponent page (lead 27.11., Q1)
	_opponent_line.add_child(ai)
	_opponent_line.visible = false
	(parts["body"] as VBoxContainer).add_child(_opponent_line)

	api_client = OPRApiClient.new()
	add_child(api_client)
	get_viewport().size_changed.connect(_fit)
	_fit()


## The table this window imports into (the main scene), or null in a test or a tool.
func _table() -> Node:
	var scene := get_tree().current_scene if is_inside_tree() else null
	return scene if scene != null and scene.has_method("_table_system") and scene.get("network_manager") != null else null


## A field's name as sheet 04 draws it: a muted eyebrow in capitals (the text keeps its case for the code).
func _eyebrow(text: String) -> Label:
	var l := HouseStyle.label(text, HouseStyle.EYEBROW)
	l.uppercase = true
	l.add_theme_color_override("font_color", HouseStyle.MUTED)
	return l


func _link_button(text: String, colour: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.add_theme_color_override("font_color", colour)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.focus_mode = Control.FOCUS_NONE   # a quiet link, as the house buttons: no white focus box on open
	return b


func _points_label(points: int, known: bool) -> String:
	return "%d PTS" % points if known else "PTS UNKNOWN"


## RECENT LISTS (sheet 04): the stored lists as rows - name, the system's short tag (gold on the table's system), the
## points in mono and Load, which puts the stored link into the field and loads it fresh. No list, no section.
func _fill_recent() -> void:
	for child: Node in _recent.get_children():
		_recent.remove_child(child)
		child.queue_free()
	var lists := RecentArmyLists.load_all(recent_path)
	_recent.visible = not lists.is_empty()
	if lists.is_empty():
		return
	var recent_eyebrow := HouseStyle.label("RECENT LISTS", HouseStyle.EYEBROW)
	recent_eyebrow.add_theme_color_override("font_color", HouseStyle.MUTED)   # muted, as the other field names (sheet 04)
	_recent.add_child(recent_eyebrow)
	var table_system := str(_table().call("_table_system")) if _table() != null else ""
	for entry: Dictionary in lists:
		var row := HBoxContainer.new()
		row.custom_minimum_size.y = 54
		row.add_theme_constant_override("separation", 14)
		var list_name := HouseStyle.label(str(entry.name), HouseStyle.BODY)
		list_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(list_name)
		var system := str(entry.system)
		var tag := _tag(GameSystem.short(system) if GameSystem.is_known(system) else system,
			HouseStyle.GOLD if system == table_system else HouseStyle.MUTED)
		row.add_child(tag)
		row.add_child(_mono(_points_label(entry.points, entry.get("points_known", true)), HouseStyle.MUTED))
		var load_button := HouseStyle.button("Load", HouseStyle.BUTTON, 36)
		load_button.size_flags_horizontal = Control.SIZE_SHRINK_END
		load_button.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		load_button.pressed.connect(func() -> void:
			share_link_input.text = str(entry.link)
			_on_fetch_from_link())
		row.add_child(load_button)
		var framed := PanelContainer.new()   # a framed row (sheet 04 .r)
		var box := StyleBoxFlat.new()
		box.bg_color = HouseStyle.FILL
		box.border_color = HouseStyle.LINE
		box.set_border_width_all(1)
		box.set_corner_radius_all(HouseStyle.RADIUS_CARD)
		box.content_margin_left = 14
		box.content_margin_right = 8
		framed.add_theme_stylebox_override("panel", box)
		row.custom_minimum_size.y = 52
		framed.add_child(row)
		_recent.add_child(framed)


## Sheet 04's measures: up to 1320 px wide with the two columns side by side and a tall preview; below 1100 px of window
## width the columns stack in today's 620 px sheet.
func _fit() -> void:
	_fit_to(get_viewport().get_visible_rect().size)


func _fit_to(window: Vector2) -> void:
	var wide := window.x >= TWO_COLUMNS_MIN_W
	_sheet.custom_minimum_size.x = minf(SHEET_W_MAX, window.x - 160.0) if wide else float(SHEET_W)
	_columns.vertical = not wide
	_preview_panel.custom_minimum_size.y = minf(PREVIEW_H, window.y - 400.0) if wide else 0.0


## No native window to close: give the keyboard escape ourselves.
func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		_on_cancel()
		get_viewport().set_input_as_handled()
	else:
		_import_key(event)


func _import_key(event: InputEvent) -> void:
	if not visible or event is not InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode not in [KEY_ENTER, KEY_KP_ENTER] or event.get_modifiers_mask() != 0:
		return
	get_viewport().set_input_as_handled()
	if fetch_btn.disabled:
		return
	if not import_btn.disabled and share_link_input.text.strip_edges() == _preview_link:
		_on_import()
	elif share_link_input.has_focus():
		_on_fetch_from_link()


func _on_paste_link() -> void:
	var clipboard: String = read_clipboard.call()
	if clipboard.strip_edges().is_empty():
		_set_status(EMPTY_CLIPBOARD, HouseStyle.TONE_WARN)
		return
	share_link_input.text = clipboard
	_link_changed(clipboard)   # assigning LineEdit.text does not emit text_changed
	if link_status_label.text == EMPTY_CLIPBOARD:
		link_status_label.text = ""


func _link_changed(text: String) -> void:
	if _preview_army == null or text.strip_edges() == _preview_link:
		return
	_clear_preview()


func _clear_preview() -> void:
	_preview_army = null
	_preview_link = ""
	fetch_btn.disabled = false
	import_btn.disabled = true
	link_status_label.text = ""
	_update_preview()
	if state_panel:
		_show_empty_state()


func _on_fetch_from_link() -> void:
	if fetch_btn.disabled:
		return
	# Keep the requested text. The field can change while the preview is loading.
	var link := share_link_input.text.strip_edges()
	if link.is_empty():
		_set_status("No link entered", HouseStyle.TONE_WARN)
		return

	_preview_army = null
	_preview_link = ""
	_set_status("Loading…", HouseStyle.TONE_ACCENT)
	army_preview.visible = false
	state_panel.show_loading("Loading army", "Fetching from the Army Forge API…")
	import_btn.disabled = true
	fetch_btn.disabled = true

	var generation := _load_generation
	var result := await api_client.import_from_share_link(link)
	# Cancel already cleared the old load. Its reply must never reset a newer one.
	var current := generation == _load_generation
	if not current or link != share_link_input.text.strip_edges():
		if current:
			_clear_preview()
		return
	fetch_btn.disabled = false
	_preview_army = result
	if _preview_army and _preview_army.units.size() > 0:
		_preview_link = link
		_set_status("Loaded!", HouseStyle.TONE_OK)
		_show_loaded()
		_update_preview()
	elif _preview_army and _preview_army.units.size() == 0:
		_set_status("Empty", HouseStyle.TONE_WARN)
		state_panel.show_empty("Empty list", "This list contains no units. Add some in Army Forge first.")
		import_btn.disabled = true
	else:
		_set_status("Error", HouseStyle.TONE_DANGER)
		var detail := api_client.link_error if not api_client.link_error.is_empty() else api_client.unit_list_error
		state_panel.show_error("Load failed", "Check the link and your internet connection." if detail.is_empty() else detail, "RETRY")
		import_btn.disabled = true


## Toggle the preview well between the live army list and the state panel.
func _show_empty_state() -> void:
	army_preview.visible = false
	state_panel.show_empty("No army loaded", "Paste an Army Forge share link or list ID above, then Load army.")


func _show_loaded() -> void:
	state_panel.visible = false
	army_preview.visible = true


## Sets the inline link status text + its tone (a HouseStyle TONE_*).
func _set_status(text: String, tone: StringName) -> void:
	link_status_label.text = text
	link_status_label.add_theme_color_override("font_color", HouseStyle.tone_ink(tone))


## The loaded list as on sheet 04: its name and game system, "2000 PTS · 8 UNITS · 37 MODELS" in mono, then one row
## per unit - the name with quality, defense and weapons under it, the model count and the points (mono, gold).
func _update_preview() -> void:
	for child: Node in _preview_rows.get_children():
		_preview_rows.remove_child(child)
		child.queue_free()
	if not _preview_army:
		return
	var head := HBoxContainer.new()   # sheet 04 .ptitle: the 26 px name and its tags 12 px apart, 12 px over the facts
	head.name = "PreviewHead"
	head.add_theme_constant_override("separation", PREVIEW_GAP)
	var army_name := HouseStyle.label(_preview_army.name, HouseStyle.BODY)
	army_name.add_theme_font_override("font", HouseStyle.font(500))
	army_name.add_theme_font_size_override("font_size", PREVIEW_NAME_PX)
	head.add_child(army_name)
	var system := _preview_army.game_system
	head.add_child(_tag(GameSystem.label(system) if GameSystem.is_known(system) else system, HouseStyle.GOLD))
	var list_system := _preview_list_system()
	var core_version := OPRApiClient.rules_core_version(list_system)
	if not core_version.is_empty():
		head.add_child(_tag("Core " + OPRApiClient._display_version(core_version), HouseStyle.MUTED))
	if not _preview_army.book_version.is_empty():
		head.add_child(_tag("Book " + _preview_army.book_version, HouseStyle.MUTED))
	_preview_rows.add_child(head)
	var air := Control.new()
	air.custom_minimum_size.y = PREVIEW_GAP
	_preview_rows.add_child(air)
	var facts := _points_label(_preview_army.points, _preview_army.points_known)
	facts += " · %d UNITS" % _preview_army.units.size()
	if _preview_army.model_count > 0:
		facts += " · %d MODELS" % _preview_army.model_count
	_preview_rows.add_child(_mono(facts, HouseStyle.MUTED))
	var limit := _preview_army.points_limit
	if limit > 0 and _preview_army.points > limit:
		_set_status("Over limit", HouseStyle.TONE_WARN)
		var warning := _mono("%d pts over the %d-point limit" % [_preview_army.points - limit, limit], HouseStyle.WARN)
		warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_preview_rows.add_child(warning)
	var rules_warning := OPRApiClient.rules_version_warning(_preview_army.book_version, core_version, list_system)
	if not rules_warning.is_empty():
		var rules_note := _mono(rules_warning, HouseStyle.WARN)
		rules_note.name = "RulesVersionWarning"
		rules_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_preview_rows.add_child(rules_note)
	var mismatch := _system_mismatch_warning()
	if not mismatch.is_empty():
		var mismatch_note := _mono(mismatch, HouseStyle.WARN)
		mismatch_note.name = "SystemMismatchWarning"
		mismatch_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_preview_rows.add_child(mismatch_note)
	import_btn.disabled = _preview_army.units.is_empty() or not mismatch.is_empty()
	for unit in _preview_army.units:
		var weapon_strs: Array[String] = []
		for w in unit.weapons:
			weapon_strs.append("%dx %s" % [w.count, w.name] if w.count > 1 else w.name)
		var words := HouseStyle.label(unit.custom_name if not unit.custom_name.is_empty() else unit.name, HouseStyle.BODY)
		words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var row := HBoxContainer.new()   # one line per unit (sheet 04); the profile is the row's tooltip
		row.tooltip_text = "  ".join(["Q%d+ D%d+" % [unit.quality, unit.defense]] + ([", ".join(weapon_strs)] if not weapon_strs.is_empty() else []))
		row.mouse_filter = Control.MOUSE_FILTER_PASS
		row.custom_minimum_size.y = 42
		row.add_child(words)
		var count := HouseStyle.label("× %d" % unit.size, HouseStyle.CAPTION)
		count.custom_minimum_size.x = 70
		count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(count)
		var cost := _mono(str(unit.cost) if unit.cost > 0 else "", HouseStyle.GOLD)
		cost.custom_minimum_size.x = 90
		cost.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		row.add_child(cost)
		_preview_rows.add_child(row)
		var rule := ColorRect.new()
		rule.color = Color(HouseStyle.LINE, 0.6)
		rule.custom_minimum_size.y = 1
		_preview_rows.add_child(rule)


## The preview's list system slug; empty for a fixture without one, so it falls back to the
## default rule map like the old generic preview did.
func _preview_list_system() -> String:
	if _preview_army == null:
		return ""
	var raw := str(_preview_army.game_system_abbrev).strip_edges().to_lower()
	if not GameSystem.is_known(raw):
		return GameSystem.DEFAULT_ID
	return raw


## The persistent list/table system mismatch sentence, or "" when the table has no system yet
## or both sides agree. The table's own door remains the authority; this is the preview's warning.
func _system_mismatch_warning() -> String:
	if _preview_army == null:
		return ""
	var table := _table()
	var table_system := ""
	if table != null:
		table_system = str(table.call("_table_system_or_empty" if table.has_method("_table_system_or_empty") else "_table_system"))
	elif army_manager != null:
		table_system = str(army_manager.table_system)
	if table_system.is_empty():
		return ""
	var list_raw := str(_preview_army.game_system_abbrev).strip_edges().to_lower()
	if list_raw.is_empty():
		return ""
	var list_system := RulesRegistry.normalize_system(list_raw)
	var table_normalized := RulesRegistry.normalize_system(table_system)
	if list_system == table_normalized:
		return ""
	return "This list is for %s, this table plays %s" % [GameSystem.label(list_system), GameSystem.label(table_normalized)]


## A bordered mono chip (sheet 04 .tag): capitals in the colour, a rim of it, a key cap's radius.
func _tag(text: String, colour: Color) -> Label:
	var l := _mono(text, colour)
	l.uppercase = true   # drawn in capitals; the text keeps its case
	l.add_theme_font_size_override("font_size", HouseStyle.FONT_SMALL)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0, 0, 0, 0)
	box.border_color = Color(colour, HouseStyle.TAG_RIM_ALPHA)
	box.set_border_width_all(HouseStyle.BORDER)
	box.set_corner_radius_all(HouseStyle.RADIUS_KEYCAP)
	box.content_margin_left = HouseStyle.PAD_PILL_X
	box.content_margin_right = HouseStyle.PAD_PILL_X
	l.add_theme_stylebox_override("normal", box)
	return l


func _mono(text: String, colour: Color) -> Label:
	var l := HouseStyle.label(text, HouseStyle.CAPTION)
	l.add_theme_font_override("font", HouseStyle.mono())
	l.add_theme_color_override("font_color", colour)
	return l


func _on_import() -> void:
	_link_changed(share_link_input.text)
	var army := _preview_army
	if army == null:
		return

	var player_id = player_option.get_selected_id()
	if army_manager != null and ArmyReplaceConfirm.occupied(army_manager.armies, player_id) \
			and not await ArmyReplaceConfirm.ask(army_manager.armies, player_id):
		return   # Keep: the window stays open with its list, another seat can be picked
	# A Replace prompt authorizes only the preview and seat that opened it.
	_link_changed(share_link_input.text)
	if army != _preview_army or player_id != player_option.get_selected_id():
		return
	army.player_id = player_id

	# Save the choice before resetting the sheet. Hide it before spawning so it
	# never covers the loading overlay, even when the import takes several frames.
	var ai_controlled: bool = ai_check != null and ai_check.button_pressed
	var entry := {"link": _preview_link, "name": army.name, "system": army.game_system_abbrev,
		"points": army.points, "points_known": army.points_known}
	hide()
	_reset_dialog()
	if import_to_table.is_valid():
		if not await import_to_table.call(army, player_id, ai_controlled):
			return
		if army_manager.armies.get(player_id) != army:
			return
	RecentArmyLists.remember(entry, recent_path)
	army_imported.emit(army, player_id, ai_controlled)


func _on_cancel() -> void:
	hide()
	_reset_dialog()


func _reset_dialog() -> void:
	_load_generation += 1
	if fetch_btn.disabled:
		api_client.cancel_pending_import()
	share_link_input.text = ""
	_clear_preview()
	if ai_check:
		ai_check.button_pressed = false


## Sets the pre-selected player for import.
func set_player(player_id: int) -> void:
	_assigned_seat = player_id
	# Find index for the given player ID
	for i in range(player_option.item_count):
		if player_option.get_item_id(i) == player_id:
			_select_player(i)
			return


## The segment pair and its hidden dropdown twin show the same player; a third or fourth seat shows its segment.
func _select_player(index: int) -> void:
	player_option.select(index)
	var segments := player_option.get_parent().get_node("PlayerSegments")
	for i in segments.get_child_count():
		var segment := segments.get_child(i) as Button
		HouseStyle.set_selected(segment, i == index)
		if i >= 2:
			segment.visible = (_offer_third_seat and i == 2) or i == index or i + 1 == _assigned_seat
	HouseStyle.join_segments(segments as BoxContainer)   # one frame round the pair (sheet 04 .seg)
	if ai_check != null:
		ai_check.text = "AI-controlled" if _offer_third_seat and index == 2 else "AI-controlled (Solo)"
