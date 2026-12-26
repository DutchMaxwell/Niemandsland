extends GdUnitTestSuite
## E2E — the unit dialogs, rows 16 and 17 of the UI inventory (row 19 was dropped) (uiprompts step 7a): Wounds and Caster points
## (row 19, Model info, was dropped 30.09. — D104 — the test below proves the radial menu no longer offers it).
## Each dialog is opened the way the radial menu opens it (the controller's action pipe), then every control
## of TODAY's dialog is found and clicked for real: − / + step within the bounds (disabled at them), HEAL
## FULL / KILL / RESET do what they do and every change is emitted for the network sync, the spell list
## names each spell with its cost and effect, CLOSE and Esc close, − / + keys step, the dim backdrop keeps a
## click beside the panel off the table. The − / + buttons are found by their node names (their glyph is
## the kind of thing a restyle swaps); every word is checked as the player reads it.
## test_the_inventory_check_names_a_removed_control proves the control check can fail.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _spy: Node = null
var _window_before: Array = []


func before_test() -> void:
	_window_before = [get_tree().root.size, get_tree().root.content_scale_factor]
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	get_tree().root.size = _window_before[0]
	get_tree().root.content_scale_factor = _window_before[1]
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_spy = null
	_main = null
	_runner = null


# === helpers ==================================================================================

func _rmc() -> RadialMenuController:
	return _main.radial_menu_controller


## A lone Tough(3) caster hero (orcs, AoF) with one session spell on its army.
func _hero() -> GameUnit:
	var u := E2EBoot.make_unit(_main, 1, "Warboss", [Vector3.ZERO])
	u.unit_properties["special_rules"] = ["Caster(1)", "Tough(3)"]
	u.unit_properties["game_system"] = "aof"
	u.unit_properties["faction_folder"] = "orcs"
	_main.opr_army_manager.game_units[u.unit_id] = u
	var m := u.models[0] as ModelInstance
	m.node.set_meta("model_instance", m)
	m.wounds_max = 3
	m.wounds_current = 3
	u.casts_per_round = 1
	u.casts_current = 2
	_main.opr_army_manager._session_spells[1] = [{"name": "Bolt", "threshold": 1, "effect": "Deal 2 hits."}]
	return u


func _controls(d: Node, type: String) -> Array:
	var out: Array = []
	for n: Node in d.find_children("*", type, true, false):
		if (n as Control).is_visible_in_tree() and not n.is_queued_for_deletion():
			out.append(n)
	return out


func _button(d: Node, text: String) -> Button:
	for b: Button in _controls(d, "Button"):
		if b.text == text or b.name == text:
			return b
	return null


## Everything the dialog says (plain labels and the spell list's parsed text).
func _text(d: Node) -> String:
	var t := ""
	for l: Label in _controls(d, "Label"):
		t += l.text + "\n"
	for r: RichTextLabel in _controls(d, "RichTextLabel"):
		t += r.get_parsed_text() + "\n"
	return t


## Today's controls the dialog no longer shows; empty = all there.
func _missing(d: Node, buttons: Array) -> Array:
	var out: Array = []
	for t: Variant in buttons:
		var b := _button(d, str(t))
		if b == null:
			out.append("button: %s" % t)
	return out


func _click(c: Control) -> void:
	if c == null:
		fail("the control to click is missing")
		return
	var vp := _main.get_viewport()
	var at := c.get_global_rect().get_center()
	E2EBoot.motion_canvas(vp, at)
	var under := vp.gui_get_hovered_control()
	assert_bool(under == c or (under != null and c.is_ancestor_of(under))).override_failure_message(
		"'%s' is covered at %s by %s" % [c.name, at, under.get_path() if under != null else "nothing"]).is_true()
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _runner.simulate_frames(3)


func _key(code: Key) -> void:
	var vp := _main.get_viewport()
	for down: bool in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.physical_keycode = code
		ev.pressed = down
		vp.push_input(ev)
	await _runner.simulate_frames(2)


## Counts left presses that reach the table's unhandled stage (added last under /root, consumes nothing).
func _arm_spy() -> Node:
	var s := GDScript.new()
	s.source_code = "extends Node\nvar presses := 0\nfunc _unhandled_input(e: InputEvent) -> void:\n" \
		+ "\tif e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:\n\t\tpresses += 1\n"
	s.reload()
	_spy = Node.new()
	_spy.set_script(s)
	get_tree().root.add_child(_spy)
	return _spy


## A real click beside the dialog's panel: it must neither close the dialog nor reach the table.
func _click_beside(d: Control) -> void:
	var panel := d.find_child("Panel", true, false) as Control
	var spy := _arm_spy()
	var vp := _main.get_viewport()
	var at := panel.get_global_rect().position - Vector2(40, 40)
	E2EBoot.motion_canvas(vp, at)
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _runner.simulate_frames(3)
	assert_bool(d.visible).override_failure_message("a click beside the panel closed the dialog").is_true()
	assert_int(spy.get("presses")).override_failure_message("a click beside the panel reached the table").is_equal(0)


# === row 16: Wounds ===========================================================================

func test_wounds_step_heal_kill_and_close(timeout := 120000) -> void:
	var u := _hero()
	var m := u.models[0] as ModelInstance
	var sent: Array = []
	_rmc().wounds_dialog.wounds_changed.connect(func(_mi: ModelInstance, w: int) -> void: sent.append(w))
	_rmc()._on_action_selected("wounds", {"model_instance": m, "game_unit": u})
	await _runner.simulate_frames(3)
	var d: Control = _rmc().wounds_dialog
	assert_bool(d.visible).is_true()
	assert_array(_missing(d, ["MinusButton", "PlusButton", "HEAL FULL", "KILL", "CLOSE"])).override_failure_message(
		"today's wounds controls missing: %s" % [_missing(d, ["MinusButton", "PlusButton", "HEAL FULL", "KILL", "CLOSE"])]) \
		.is_empty()
	assert_str(_text(d).to_upper()).contains("WOUNDS")
	assert_str(_text(d)).contains("Warboss - %s" % m.get_display_name())
	assert_str(_text(d)).contains("3 / 3")
	assert_bool(_button(d, "PlusButton").disabled).is_true()
	await _click(_button(d, "MinusButton"))
	assert_str(_text(d)).contains("2 / 3")
	await _click(_button(d, "HEAL FULL"))
	assert_int(m.wounds_current).is_equal(3)
	await _click(_button(d, "KILL"))
	assert_bool(m.is_alive).is_false()
	assert_str(_text(d)).contains("0 / 3")
	assert_bool(_button(d, "MinusButton").disabled).is_true()
	await _click(_button(d, "PlusButton"))
	assert_bool(m.is_alive).is_true()
	await _key(KEY_EQUAL)
	assert_int(m.wounds_current).is_equal(2)
	await _key(KEY_MINUS)
	assert_int(m.wounds_current).is_equal(1)
	assert_array(sent).is_equal([2, 3, 0, 1, 2, 1])
	await _click_beside(d)
	await _key(KEY_ESCAPE)
	assert_bool(d.visible).override_failure_message("Esc did not close the dialog").is_false()
	_rmc()._on_action_selected("wounds", {"model_instance": m, "game_unit": u})
	await _runner.simulate_frames(3)
	await _click(_button(d, "CLOSE"))
	assert_bool(d.visible).is_false()


# === row 17: Caster points ====================================================================

func test_caster_points_step_reset_list_spells_and_close(timeout := 120000) -> void:
	var u := _hero()
	var sent: Array = []
	_rmc().casts_dialog.casts_changed.connect(func(_gu: GameUnit, c: int) -> void: sent.append(c))
	_rmc()._on_action_selected("casts", {"game_unit": u})
	await _runner.simulate_frames(3)
	var d: Control = _rmc().casts_dialog
	assert_bool(d.visible).is_true()
	assert_array(_missing(d, ["MinusButton", "PlusButton", "RESET TO PER-ROUND", "CLOSE"])).override_failure_message(
		"today's casts controls missing: %s" % [_missing(d, ["MinusButton", "PlusButton", "RESET TO PER-ROUND", "CLOSE"])]) \
		.is_empty()
	assert_str(_text(d)).contains("WARBOSS - CASTER POINTS")
	assert_str(_text(d)).contains("2 / %d" % GameUnit.CASTER_POINTS_CAP)
	assert_str(_text(d)).contains("+1 PER ROUND")
	assert_str(_text(d)).contains("SPELLS")
	assert_str(_text(d)).contains("Bolt (1)")
	assert_str(_text(d)).contains("Deal 2 hits.")
	await _click(_button(d, "PlusButton"))
	assert_int(u.casts_current).is_equal(3)
	await _click(_button(d, "MinusButton"))
	await _click(_button(d, "MinusButton"))
	await _click(_button(d, "MinusButton"))
	assert_int(u.casts_current).is_equal(0)
	assert_bool(_button(d, "MinusButton").disabled).is_true()
	await _click(_button(d, "RESET TO PER-ROUND"))
	assert_int(u.casts_current).is_equal(1)
	await _key(KEY_EQUAL)
	assert_int(u.casts_current).is_equal(2)
	assert_array(sent).is_equal([3, 2, 1, 0, 1, 2])
	await _click_beside(d)
	await _click(_button(d, "CLOSE"))
	assert_bool(d.visible).is_false()
	_rmc()._on_action_selected("casts", {"game_unit": u})
	await _runner.simulate_frames(3)
	await _key(KEY_ESCAPE)
	assert_bool(d.visible).override_failure_message("Esc did not close the dialog").is_false()


## A faction's whole list: six spells, each with its effect and a rule it grants written out.
func _give_spells(count: int) -> void:
	var words := "The unit picked for this spell gets the effect that is written out here, line after line. ".repeat(4)
	_main.opr_army_manager._session_spells[1] = range(count).map(func(i: int) -> Dictionary:
		return {"name": "Spell %d" % (i + 1), "threshold": 1 + i / 2, "effect": words})


func _open_casts(u: GameUnit) -> Control:
	_rmc()._on_action_selected("casts", {"game_unit": u})
	await _runner.simulate_frames(6)
	return _rmc().casts_dialog


func _wheel_down(at: Vector2, notches: int) -> void:
	var vp := _main.get_viewport()
	E2EBoot.motion_canvas(vp, at)
	for i in notches:
		for down: bool in [true, false]:
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_WHEEL_DOWN
			ev.pressed = down
			ev.position = vp.get_screen_transform() * at
			ev.global_position = ev.position
			vp.push_input(ev)
	await _runner.simulate_frames(3)


## Every row of the window but the list, top to bottom.
func _fixed_rows(d: Control) -> Array:
	return [d.title_label, d.minus_button, d.plus_button, d.per_round_label, d.reset_button, d.close_button]


## A caster with a whole faction's spells: the list scrolls and everything else stays on the screen, at any size and UI scale.
func test_a_long_spell_list_scrolls_and_every_button_stays_on_the_screen(timeout := 180000) -> void:
	var u := _hero()
	_give_spells(6)
	var root := get_tree().root
	for shape: Array in [[Vector2i(1920, 1080), 1.0], [Vector2i(1280, 720), 1.0], [Vector2i(1280, 720), GraphicsSettings.UI_SCALE_MAX]]:
		root.size = shape[0]
		root.content_scale_factor = shape[1]
		await _runner.simulate_frames(3)
		u.casts_current = 2
		var d := await _open_casts(u)
		var screen := _main.get_viewport().get_visible_rect()
		for row: Control in _fixed_rows(d):
			assert_bool(screen.encloses(row.get_global_rect())).override_failure_message(
				"%s: '%s' at %s lies outside the screen %s" % [shape, row.name, row.get_global_rect(), screen]).is_true()
		var list: Control = _controls(d, "RichTextLabel")[0]
		var top: float = list.get_global_rect().position.y
		assert_float(top).override_failure_message("%s: the list does not start under its row" % [shape]) \
			.is_equal_approx(d.per_round_label.get_global_rect().end.y + HouseStyle.GAP_ROW, 1.0)
		await _click(d.plus_button)
		assert_int(u.casts_current).override_failure_message("%s: a click on + does nothing" % [shape]).is_equal(3)
		var at := Vector2(screen.get_center().x, (d.per_round_label.get_global_rect().end.y + d.reset_button.get_global_rect().position.y) / 2.0)
		await _wheel_down(at, 2)
		assert_float(list.get_global_rect().position.y).override_failure_message("%s: the wheel does not move the list" % [shape]).is_less(top)
		await _wheel_down(at, 200)
		assert_float(list.get_global_rect().end.y).override_failure_message("%s: the end of the list cannot be reached" % [shape]) \
			.is_equal_approx(d.reset_button.get_global_rect().position.y - HouseStyle.GAP_ROW, 1.0)
		await _click(d.close_button)
		assert_bool(d.visible).override_failure_message("%s: a click on CLOSE does not close" % [shape]).is_false()
		await _open_casts(u)
		assert_float(list.get_global_rect().position.y).override_failure_message("%s: opened again, the list starts in its middle" % [shape]) \
			.is_equal_approx(top, 1.0)
		d.close()


## The window grows and shrinks with the screen while it stands open.
func test_an_open_spell_list_follows_the_window_and_the_ui_scale(timeout := 120000) -> void:
	var u := _hero()
	_give_spells(6)
	var root := get_tree().root
	root.size = Vector2i(1920, 1080)
	var d := await _open_casts(u)
	for factor: float in [GraphicsSettings.UI_SCALE_MAX, 1.0]:
		root.content_scale_factor = factor
		await _runner.simulate_frames(6)
		var screen := _main.get_viewport().get_visible_rect()
		var panel := (d.find_child("Panel", true, false) as Control).get_global_rect()
		assert_bool(screen.encloses(panel)).override_failure_message("scale %s: the window %s outgrows the screen %s" % [factor, panel, screen]).is_true()
		assert_float(panel.size.y).override_failure_message("scale %s: the window leaves the room unused" % factor) \
			.is_equal_approx(screen.size.y - 2.0 * HouseStyle.H_ACTION, 2.0)


## A list that fits is shown whole, with no empty room under it - also after a long one.
func test_a_short_spell_list_keeps_the_window_small(timeout := 120000) -> void:
	var u := _hero()
	_give_spells(6)
	await _open_casts(u)
	await _key(KEY_ESCAPE)
	_give_spells(1)
	var d := await _open_casts(u)
	var list: Control = _controls(d, "RichTextLabel")[0]
	assert_float(list.size.y).override_failure_message("the text is cut").is_greater_equal(float((list as RichTextLabel).get_content_height()))
	assert_float(d.reset_button.get_global_rect().position.y - list.get_global_rect().end.y) \
		.override_failure_message("empty room under the list").is_equal_approx(HouseStyle.GAP_ROW, 1.0)
	assert_array(_controls(d, "VScrollBar").filter(func(bar: Node) -> bool: return not bar.get_parent() is RichTextLabel)) \
		.override_failure_message("a scroll bar beside a list that fits").is_empty()
	await _key(KEY_ESCAPE)
	_main.opr_army_manager._session_spells[1] = []
	await _open_casts(u)
	assert_float(d.reset_button.get_global_rect().position.y - d.per_round_label.get_global_rect().end.y) \
		.override_failure_message("a unit without spells keeps room for a list").is_equal_approx(HouseStyle.GAP_ROW, 1.0)


# === row 19: Model info — dropped (D104, 30.09.) ===============================================

func test_a_generic_object_menu_has_no_info_entry(timeout := 120000) -> void:
	var obj := Node3D.new()
	obj.name = "RuinedTower"
	_main.add_child(obj)
	_rmc().open_menu(Vector2(400, 300), [obj])
	await _runner.simulate_frames(3)
	var ids: Array = []
	for item in _rmc().radial_menu._items:
		ids.append(item.id)
	assert_array(ids).override_failure_message("a generic object's radial menu is %s" % str(ids)).contains(["delete"])
	assert_array(ids).override_failure_message("the dropped Info entry is back: %s" % str(ids)).not_contains(["info"])
	assert_bool("model_info_popup" in _rmc()).is_false()


# === the house look (restyle) =================================================================

## Controls under `root` (engine internals skipped) with a box, font, font size or ink of their own.
func _own_look(root: Control) -> Array:
	var out: Array = []
	for n: Node in [root] + root.find_children("*", "Control", true, false):
		if n != root and not n.get_parent().get_children().has(n):
			continue
		var c := n as Control
		if c.has_theme_stylebox_override(&"panel") or c.has_theme_font_override(&"font") \
				or c.has_theme_font_size_override(&"font_size") or c.has_theme_color_override(&"font_color"):
			out.append(c.name)
	return out


## Glyphs of the dialog's visible labels and buttons that their own font lacks.
func _lacking(d: Control) -> Array:
	var out: Array = []
	for c: Control in _controls(d, "Label") + _controls(d, "Button"):
		var text: String = c.text
		for i in text.length():
			if text[i] != " " and not c.get_theme_font(&"font").has_char(text.unicode_at(i)):
				out.append("U+%04X in '%s'" % [text.unicode_at(i), text])
	return out


## Each unit dialog in the house frame: the house theme, the scrim, the house panel, an eyebrow title, the
## number as a value, the steps as ghost buttons, the main action gold, the ending one a danger line, no
## corner brackets, no look of its own, and every glyph in its font.
func _assert_house_dialog(d: Control, title: String, roles: Dictionary) -> void:
	assert_object(d.theme).override_failure_message("%s: not the house theme" % d.name).is_same(HouseStyle.theme())
	assert_object((d.find_child("Background", true, false) as ColorRect).color).is_equal(HouseStyle.SCRIM)
	var panel := d.find_child("Panel", true, false) as Control
	assert_str(String(panel.theme_type_variation)).override_failure_message("%s: not a house panel" % d.name) \
		.is_equal(String(HouseStyle.PANEL_VARIANT))
	assert_int(d.find_children("*", "HudFrame", true, false).size()).override_failure_message("%s: brackets" % d.name) \
		.is_equal(0)
	var eyebrow := false
	for l: Label in _controls(d, "Label"):
		eyebrow = eyebrow or (l.text == title and l.theme_type_variation == HouseStyle.EYEBROW)
	assert_bool(eyebrow).override_failure_message("%s: no eyebrow title '%s'" % [d.name, title]).is_true()
	for node_name: String in roles:
		var c := d.find_child(node_name, true, false) as Control
		assert_str(String(c.theme_type_variation) if c != null else "<missing>").override_failure_message(
			"%s/%s has the wrong role" % [d.name, node_name]).is_equal(String(roles[node_name]))
	assert_array(_own_look(d)).override_failure_message("%s dresses itself: %s" % [d.name, _own_look(d)]).is_empty()
	assert_array(_lacking(d)).override_failure_message("%s: its font lacks %s" % [d.name, _lacking(d)]).is_empty()


func test_the_unit_dialogs_wear_the_house_style(timeout := 120000) -> void:
	var u := _hero()
	_rmc()._on_action_selected("wounds", {"model_instance": u.models[0], "game_unit": u})
	await _runner.simulate_frames(3)
	_assert_house_dialog(_rmc().wounds_dialog, "WOUNDS", {"WoundsLabel": HouseStyle.VALUE,
		"MinusButton": HouseStyle.BUTTON, "PlusButton": HouseStyle.BUTTON, "HealFullButton": HouseStyle.PRIMARY,
		"KillButton": HouseStyle.DANGER_BUTTON, "CloseButton": HouseStyle.BUTTON})
	_rmc().wounds_dialog.close()
	_rmc()._on_action_selected("casts", {"game_unit": u})
	await _runner.simulate_frames(3)
	_assert_house_dialog(_rmc().casts_dialog, "CASTS", {"CastsLabel": HouseStyle.VALUE,
		"MinusButton": HouseStyle.BUTTON, "PlusButton": HouseStyle.BUTTON, "ResetButton": HouseStyle.DANGER_BUTTON,
		"CloseButton": HouseStyle.PRIMARY})
	var spells := _controls(_rmc().casts_dialog, "RichTextLabel")[0] as RichTextLabel
	assert_str(spells.text).override_failure_message("the spell names are not in the house accent") \
		.contains("[color=#%s]Bolt" % HouseStyle.ACCENT.to_html(false))
	_rmc().casts_dialog.close()


# === the check itself =========================================================================

func test_the_inventory_check_names_a_removed_control(timeout := 120000) -> void:
	var u := _hero()
	_rmc()._on_action_selected("wounds", {"model_instance": u.models[0], "game_unit": u})
	await _runner.simulate_frames(3)
	var d: Control = _rmc().wounds_dialog
	assert_array(_missing(d, ["HEAL FULL", "KILL"])).is_empty()
	var kill := _button(d, "KILL")
	if kill == null:
		fail("no KILL button to remove")
		return
	kill.hide()
	assert_array(_missing(d, ["HEAL FULL", "KILL"])).contains_exactly(["button: KILL"])
