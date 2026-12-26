extends GdUnitTestSuite
## E2E — the ☰ game menu, rows 1-6 of the UI inventory (uimenu PR 1: the slide-out shell, "Table and
## army", "Save / Load / Graphics / End Battle"; PR 2: "Multiplayer" + the room code; PR 3: the NACHTMAHR
## solo section with the grade picker, deployment zones, host tools, Start Game; mockup LOOK, today's FULL
## function set). Every control of today's menu is found in the open column by the words the player
## reads, is reached by a REAL click and does what it does today.
## test_inventory_check_names_a_removed_control proves the presence check can fail.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

## Rows 2 and 4: every button by its text ("Next Round" by prefix: its label names the round).
const BUTTONS := ["Import OPR Army...", "Opponent…", "Map Layout...", "Terrain Mode", "Clear Table",
	"Sort Table", "Next Round", "Settings", "Save Game...", "Load Game...", "End Battle - To Main Menu"]
## Row 3 while offline (Disconnect shows once connected).
const MP_BUTTONS := ["Host Online Game", "Join Online Game"]
## The section labels.
const LABELS := ["Import / Load:", "Multiplayer:", "Save / Load:", "Graphics:"]
## Row 3's status line: [handler, its arguments, today's text, the tone it reads in]. Only the handlers
## that touch no socket and send no RPC. Not here: "Reconnect failed (…)" — _on_relay_reconnect_failed
## tears the relay down; it has its own test below.
const STATES := [
	[&"_on_internet_disconnected", [], "Offline", "muted"],
	[&"_on_guest_reconnected", [], "Reconnected", "ok"],
	[&"_on_relay_reconnecting", [], "Reconnecting…", "warn"],
	[&"_on_host_paused", [], "Host disconnected — waiting for reconnect…", "warn"],
	[&"_on_internet_failed", ["relay unreachable"], "Online failed: relay unreachable", "danger"],
	[&"_on_network_failed", [], "Connection failed!", "danger"],
	[&"_on_network_disconnected", [], "Server disconnected", "danger"],
	[&"_on_version_rejected", ["0.3.14.0", "0.3.13.0"],
		"Version mismatch: host 0.3.14.0, you 0.3.13.0 — update to match", "danger"],
]
## The graphics quality dropdown, in GraphicsSettings.QualityPreset order.
const GRAPHICS := ["Performance", "Low", "Medium", "High", "Ultra"]
## Buttons that explain themselves on hover.
const TOOLTIPS := ["Sort Table", "Next Round", "Settings", "Opponent…"]
## Row 6: deployment zones and the phase gate (the host tools show only to the host of a live session).
const DEPLOY_BUTTONS := ["Show Deployment Zones", "Flip Zone Colours", "Start Game"]
const DEPLOY_LABELS := ["Deployment Zones:", "(Configure in Map Layout)"]
## Row 5 with two imported armies (no army object: "Army"); the grade picker joins the AI seat's row.
const SOLO_BUTTONS := ["Fast AI (short pauses)", "AI reasoning in the log", "AI plays P1 — Army",
	"AI plays P2 — Army", "Start Deployment"]
const SOLO_LABELS := ["NACHTMAHR:", "Mission:"]
## Solo preferences are saved: to a test file, never the player's own user://solo.cfg (as e2e_solo_grade_test).
const SOLO_CFG := "user://e2e_game_menu_solo.cfg"
const FAST_AI_SAVE := "user://e2e_game_menu_fast_ai.nml"
const SOLO_CFG_OVERRIDE := "niemandsland/solo_cfg_override"

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _peer_before: MultiplayerPeer


func before_test() -> void:
	CoreActivation.offer_override = 1   # M-3: this suite tests the offered solo / Automatic flow, not the core
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_peer_before = get_tree().get_multiplayer().multiplayer_peer
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SOLO_CFG))
	ProjectSettings.set_setting(SOLO_CFG_OVERRIDE, SOLO_CFG)
	await _mount_table()


func _mount_table(save_path: String = "") -> void:
	if not save_path.is_empty():
		ProjectSettings.set_setting("niemandsland/pending_load_path", save_path)
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	if not save_path.is_empty():
		await _main.save_manager.load_completed
	await _runner.simulate_frames(4)


func after_test() -> void:
	CoreActivation.offer_override = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	# Disconnect (network_manager.disconnect_game) sets the TREE's peer to null — the whole test process
	# shares it, so every later suite logged "No multiplayer peer is assigned" and the card suite's AI
	# seat read differently (measured: 131 errors over 15 suites). Put the offline peer back.
	get_tree().get_multiplayer().multiplayer_peer = _peer_before
	ProjectSettings.set_setting(SOLO_CFG_OVERRIDE, "")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SOLO_CFG))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FAST_AI_SAVE))
	_main = null
	_runner = null


# === helpers ==================================================================================

func _scroll() -> ScrollContainer:
	return _main.left_panel_scroll


## Opens the menu with the ☰ button and waits out the 0.2 s fade-in (the column is IGNORE until solid).
func _open_menu() -> void:
	if _scroll().visible:
		return
	await _click(_main.hamburger_button)
	await get_tree().create_timer(0.35).timeout
	await _runner.simulate_frames(2)


## A real click at the centre of `c`; a control inside the column is scrolled into view first.
func _click(c: Control) -> void:
	if c == null:
		fail("the control to click is missing")
		return
	if _scroll().is_ancestor_of(c):
		_scroll().ensure_control_visible(c)
		await _runner.simulate_frames(2)
		assert_bool(_scroll().get_global_rect().has_point(c.get_global_rect().get_center())) \
			.override_failure_message("%s is not inside the open menu" % c.name).is_true()
	var vp := c.get_viewport()
	var at := c.get_global_rect().get_center()
	E2EBoot.motion_canvas(vp, at)
	# The pointer must be ON the control: another surface over it would take the click instead.
	var under := vp.gui_get_hovered_control()
	assert_bool(under == c or (under != null and c.is_ancestor_of(under))).override_failure_message(
		"%s is covered at %s by %s" % [c.name, at, under.get_path() if under != null else "nothing"]).is_true()
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	await _runner.simulate_frames(3)


func _button(text: String) -> Button:
	for n: Node in _scroll().find_children("*", "Button", true, false):
		var b := n as Button
		if b.is_queued_for_deletion():   # the solo section rebuilds: its old nodes linger to the frame's end
			continue
		if not (b is OptionButton) and (b.text == text or (text == "Next Round" and b.text.begins_with(text))):
			return b
	return null


func _label(text: String) -> Label:
	for n: Node in _scroll().find_children("*", "Label", true, false):
		if (n as Label).text == text and not n.is_queued_for_deletion():
			return n as Label
	return null


## A dropdown of the solo section by its first entry's text or metadata.
func _solo_option(first: String) -> OptionButton:
	for n: Node in _main.solo_panel_box.get_children():
		var o := n as OptionButton
		if o != null and not o.is_queued_for_deletion() and o.item_count > 0 \
				and (o.get_item_text(0) == first or str(o.get_item_metadata(0)) == first):
			return o
	return null


## Picks entry `index` of a dropdown as a player does: a real PRESS opens the list (asserted), the entry is
## chosen, the list closes, then the button is let go. Not a plain click: a dropdown at the screen's bottom
## opens its list OVER its own button, and the release then picks whatever entry lies under the pointer —
## measured on the mission dropdown: entry 3, with 0 ms and with 200 ms between press and release.
func _pick(o: OptionButton, index: int) -> void:
	_scroll().ensure_control_visible(o)
	await _runner.simulate_frames(2)
	var vp := o.get_viewport()
	var at := o.get_global_rect().get_center()
	E2EBoot.motion_canvas(vp, at)
	assert_object(vp.gui_get_hovered_control()).override_failure_message("%s is covered" % o.name).is_same(o)
	E2EBoot.click_canvas(vp, at, true)
	assert_bool(o.get_popup().visible).override_failure_message("the %s list did not open" % o.name).is_true()
	o.get_popup().index_pressed.emit(index)
	o.get_popup().hide()
	E2EBoot.click_canvas(vp, at, false)
	await _runner.simulate_frames(3)


## The column's widest control in a section, as "path (min px)" — the one that decides the column's width.
func _widest() -> String:
	var best: Control = null
	for n: Node in _scroll().get_node("LeftPanelVBox").get_children():
		for c: Node in [n] + n.find_children("*", "Control", true, false):
			var ctl := c as Control
			if ctl != null and ctl.is_visible_in_tree() and not (ctl is Container) \
					and (best == null or ctl.get_combined_minimum_size().x > best.get_combined_minimum_size().x):
				best = ctl
	return "%s (%d px)" % [_scroll().get_path_to(best), best.get_combined_minimum_size().x] if best != null else "none"


## Row 5 appears once armies are imported: two, as e2e_solo_grade_test (the section rebuilds deferred).
func _show_solo_section() -> void:
	_main.opr_army_manager.armies = {1: null, 2: null}
	_main._refresh_solo_panel()
	await E2EBoot.settle(get_tree())
	await _open_menu()


func _graphics() -> OptionButton:
	for n: Node in _scroll().find_children("*", "OptionButton", true, false):
		var o := n as OptionButton
		var items: Array = []
		for i in o.item_count:
			items.append(o.get_item_text(i))
		if items == GRAPHICS:
			return o
	return null


## True when `c` shows in the open menu and lies across the column's width (not cut at its sides).
func _shown(c: Control) -> bool:
	if c == null or not c.is_visible_in_tree():
		return false
	var col := _scroll().get_global_rect().grow(1.0)
	var r := c.get_global_rect()
	return r.size.x > 0.0 and r.position.x >= col.position.x and r.end.x <= col.end.x


## Every inventory control that is missing or not shown in the open menu — [] when all are there.
func _missing_controls() -> Array:
	await _open_menu()
	var missing: Array = []
	for t: String in BUTTONS + MP_BUTTONS + DEPLOY_BUTTONS:
		if not _shown(_button(t)):
			missing.append("button: " + t)
	for t: String in DEPLOY_LABELS:
		if not _shown(_label(t)):
			missing.append("label: " + t)
	if not _shown(_main.network_status_label) or _main.network_status_label.text != "Offline":
		missing.append("status: Offline")
	for t: String in LABELS:
		if not _shown(_label(t)):
			missing.append("label: " + t)
	if not _shown(_graphics()):
		missing.append("dropdown: Graphics quality")
	return missing


## Runs one STATES handler and returns the status line's colour.
func _show_state(state: Array) -> Color:
	_main.callv(state[0], state[1])
	await _runner.simulate_frames(1)
	return _main.network_status_label.get_theme_color(&"font_color")


## The tone a status colour reads as: grey, green, amber / yellow or red ("" = none of them).
func _tone_of(c: Color) -> String:
	if maxf(c.r, maxf(c.g, c.b)) - minf(c.r, minf(c.g, c.b)) < 0.15:
		return "muted"
	if c.g > c.r and c.g > c.b:
		return "ok"
	if c.r > c.b + 0.3 and c.g > c.b + 0.2:
		return "warn"
	if c.r > c.g + 0.3 and c.r > c.b + 0.3:
		return "danger"
	return ""


## The house-style ink of a tone (the danger text lifted as on End Battle).
func _tone_ink(tone: String) -> Color:
	match tone:
		"ok":
			return HouseStyle.OK
		"warn":
			return HouseStyle.WARN
		"danger":
			return HouseStyle.DANGER.lightened(HouseStyle.DANGER_INK_LIFT)
	return HouseStyle.MUTED


# === tests ====================================================================================

func test_the_menu_button_opens_and_closes_the_column(timeout := 120000) -> void:
	var menu: Button = _main.hamburger_button
	assert_bool(_scroll().visible).is_false()
	assert_str(menu.text).is_equal("☰")
	await _click(menu)
	assert_bool(_scroll().visible).override_failure_message("☰ did not open the game menu").is_true()
	assert_str(menu.text).is_equal("×")
	# Fading in: not yet a surface — an invisible column over the table must not eat clicks.
	assert_int(_scroll().mouse_filter).is_equal(Control.MOUSE_FILTER_IGNORE)
	await get_tree().create_timer(0.35).timeout
	await _runner.simulate_frames(2)
	assert_float(_scroll().modulate.a).is_equal_approx(1.0, 0.01)
	assert_int(_scroll().mouse_filter).override_failure_message("the open menu does not own its clicks") \
		.is_equal(Control.MOUSE_FILTER_STOP)
	# The column opens under the menu button, at the left edge.
	assert_float(_scroll().get_global_rect().position.y).is_greater_equal(menu.get_global_rect().end.y)
	assert_float(_scroll().get_global_rect().position.x).is_less_equal(menu.get_global_rect().position.x)
	# The column keeps the width the scene gives it: no menu line pushes it wider.
	var width: float = _scroll().offset_right - _scroll().offset_left
	assert_float(_scroll().get_combined_minimum_size().x).override_failure_message(
		"a menu line needs %d px, the column has %d" % [_scroll().get_combined_minimum_size().x, width]).is_less_equal(width)
	assert_float(_scroll().size.x).is_equal_approx(width, 0.5)
	await _click(menu)
	assert_str(menu.text).is_equal("☰")
	assert_int(_scroll().mouse_filter).override_failure_message("the closing menu dropped its clicks early") \
		.is_equal(Control.MOUSE_FILTER_STOP)
	await get_tree().create_timer(0.3).timeout
	await _runner.simulate_frames(2)
	assert_bool(_scroll().visible).override_failure_message("× did not close the game menu").is_false()


func test_scrolled_menu_keeps_close_clicks_out_of_next_round(timeout := 120000) -> void:
	await _open_menu()
	var panel := _scroll()
	var menu: Button = _main.hamburger_button
	var next_round := _button("Next Round")
	# Make the short empty-table menu scroll as far as a game with two armies.
	var spacer: Control = auto_free(Control.new())
	spacer.custom_minimum_size.y = panel.size.y
	panel.get_node("LeftPanelVBox").add_child(spacer)
	await _runner.simulate_frames(3)
	var at := menu.get_global_rect().get_center()
	panel.scroll_vertical = roundi(next_round.get_global_rect().get_center().y - at.y)
	await _runner.simulate_frames(3)
	assert_bool(panel.get_global_rect().has_point(at)).is_false()
	assert_bool(next_round.get_global_rect().has_point(at)).override_failure_message(
		"the scrolled row must overlap the close point in canvas coordinates").is_true()
	assert_int(panel.clip_children).override_failure_message(
		"the translucent panel must not multiply row opacity").is_equal(CanvasItem.CLIP_CHILDREN_DISABLED)
	assert_bool(panel.draw.is_connected(RenderingServer.canvas_item_set_clip.bind(panel.get_canvas_item(), true))) \
		.override_failure_message("clip rows to the panel rectangle when drawing").is_true()
	assert_bool(panel.clip_contents).override_failure_message(
		"input clipping blocks the lower edge of the mission and grade pickers").is_false()
	var actions: Array[String] = []
	next_round.pressed.connect(func() -> void: actions.append("round"))
	menu.pressed.connect(func() -> void: actions.append("close"))
	await _click(menu)
	await get_tree().create_timer(0.3).timeout
	assert_array(actions).is_equal(["close"])
	assert_bool(panel.visible).is_false()


## Advance only the animation started by this press. Sampling it synchronously avoids
## guessing how many frames fit inside a fade on a slow machine.
func _press_menu_at_once(elapsed_seconds: float = 0.0) -> void:
	var menu: Button = _main.hamburger_button
	var vp := menu.get_viewport()
	var at := menu.get_global_rect().get_center()
	E2EBoot.motion_canvas(vp, at)
	var previous := get_tree().get_processed_tweens()
	E2EBoot.click_canvas(vp, at, true)
	E2EBoot.click_canvas(vp, at, false)
	for tween in get_tree().get_processed_tweens():
		if elapsed_seconds > 0.0 and not previous.has(tween):
			tween.custom_step(elapsed_seconds)


func test_press_during_close_reopens_from_the_current_opacity(timeout := 120000) -> void:
	await _open_menu()
	var panel := _scroll()
	_press_menu_at_once(0.06)
	var partial := panel.modulate.a
	assert_bool(partial > 0.0 and partial < 1.0).is_true()
	assert_bool(_main.hamburger_button.text == "☰").is_true()
	_press_menu_at_once()
	assert_bool(_main.hamburger_button.text == "×").is_true()
	assert_float(panel.modulate.a).is_equal(partial)
	assert_int(panel.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	await get_tree().create_timer(0.35).timeout
	assert_bool(panel.visible).is_true()
	assert_float(panel.modulate.a).is_equal(1.0)


func test_press_during_open_closes_without_losing_click_ownership(timeout := 120000) -> void:
	var panel := _scroll()
	_press_menu_at_once(0.08)
	var partial := panel.modulate.a
	assert_bool(partial > 0.0 and partial < 1.0).is_true()
	assert_bool(_main.hamburger_button.text == "×").is_true()
	_press_menu_at_once()
	assert_bool(_main.hamburger_button.text == "☰").is_true()
	assert_float(panel.modulate.a).is_equal(partial)
	assert_int(panel.mouse_filter).is_equal(Control.MOUSE_FILTER_STOP)
	await get_tree().create_timer(0.35).timeout
	assert_bool(panel.visible).is_false()
	assert_float(panel.modulate.a).is_equal(0.0)


func test_every_control_of_rows_2_to_4_is_in_the_open_menu(timeout := 120000) -> void:
	var missing: Array = await _missing_controls()
	assert_array(missing).override_failure_message("today's menu controls missing: %s" % str(missing)).is_empty()
	for t: String in TOOLTIPS:
		if _button(t) != null:   # a missing one is named above
			assert_str(_button(t).tooltip_text).override_failure_message("%s lost its tooltip" % t).is_not_empty()
	# End Battle reads as the dangerous one: its text is red.
	var red: Color = _button("End Battle - To Main Menu").get_theme_color(&"font_color")
	assert_bool(red.r > red.g + 0.3 and red.r > red.b + 0.3).override_failure_message("End Battle is not red: %s" % red).is_true()


func test_rows_2_to_4_wear_the_house_style(timeout := 120000) -> void:
	await _open_menu()
	for t: String in BUTTONS + MP_BUTTONS + ["Disconnect"]:
		var want: StringName = HouseStyle.DANGER_BUTTON if t.begins_with("End Battle") else HouseStyle.BUTTON
		assert_str(String(_button(t).theme_type_variation)).override_failure_message("%s is not a house-style line" % t) \
			.is_equal(String(want))
		assert_object((_button(t).get_parent() as Control).theme).override_failure_message("%s's section is not in the house theme" % t) \
			.is_same(HouseStyle.theme())
	assert_str(String(_graphics().theme_type_variation)).is_equal(String(HouseStyle.BUTTON))
	for t: String in LABELS:
		assert_str(String(_label(t).theme_type_variation)).is_equal(String(HouseStyle.EYEBROW))
	# The room code sits above the sections, in the column itself: a house-style line in the "online" ink.
	var room: Button = _main._room_code_button
	assert_str(String(room.theme_type_variation)).is_equal(String(HouseStyle.BUTTON))
	assert_object(room.theme).is_same(HouseStyle.theme())
	assert_that(room.get_theme_color(&"font_color")).is_equal(HouseStyle.OK)


func test_inventory_check_names_a_removed_control(timeout := 120000) -> void:
	var missing: Array = await _missing_controls()
	assert_array(missing).is_empty()
	var save := _button("Save Game...")
	var parent := save.get_parent()
	var at := save.get_index()
	parent.remove_child(save)
	missing = await _missing_controls()
	parent.add_child(save)
	parent.move_child(save, at)
	assert_array(missing).contains_exactly(["button: Save Game..."])


func test_table_and_army_buttons_do_what_they_do_today(timeout := 120000) -> void:
	await _open_menu()
	await _click(_button("Import OPR Army..."))
	assert_bool(_main.opr_import_dialog.visible).override_failure_message("Import OPR Army... did not open the import window").is_true()
	_main.opr_import_dialog.hide()

	var om: Node = _main.object_manager
	var terrain := _button("Terrain Mode")
	await _click(terrain)
	assert_bool(om.is_terrain_edit_mode()).override_failure_message("Terrain Mode did not switch terrain editing on").is_true()
	assert_bool(_main._sandbox_shelf.visible).override_failure_message("Terrain Mode did not open the terrain shelf").is_true()
	assert_bool(terrain.button_pressed).is_true()
	await _click(terrain)
	assert_bool(om.is_terrain_edit_mode()).is_false()
	assert_bool(_main._sandbox_shelf.visible).is_false()

	await _click(_button("Clear Table"))
	var confirm: PromptCard = _main._action_confirm_card
	assert_bool(is_instance_valid(confirm) and confirm.title == "Clear Table").override_failure_message("Clear Table did not ask first").is_true()
	confirm.cancel_button.pressed.emit()
	await _runner.simulate_frames(2)
	await _click(_button("Sort Table"))
	confirm = _main._action_confirm_card
	assert_bool(is_instance_valid(confirm) and confirm.title == "Sort Table").override_failure_message("Sort Table did not ask first").is_true()
	confirm.cancel_button.pressed.emit()
	await _runner.simulate_frames(2)
	var next := _button("Next Round")
	var before: int = _main.opr_army_manager.current_round
	assert_str(next.text).is_equal(_main.next_round_button_label(before, false))
	await _click(next)
	confirm = _main._action_confirm_card
	assert_bool(is_instance_valid(confirm) and confirm.title == next.text).override_failure_message("Next Round did not ask first").is_true()
	confirm.ok_button.pressed.emit()
	await _runner.simulate_frames(4)
	assert_int(_main.opr_army_manager.current_round).is_equal(before + 1)
	assert_str(next.text).override_failure_message("Next Round does not name the next round").is_equal(_main.next_round_button_label(before + 1, false))

	var settings: CanvasLayer = _main.lighting_panel
	var shown: bool = settings.visible
	await _click(_button("Settings"))
	assert_bool(settings.visible).override_failure_message("Settings did not toggle the settings window").is_equal(not shown)
	await _click(_button("Settings"))
	assert_bool(settings.visible).is_equal(shown)

	# Last: the map editor hides the whole HUD, menu included, until it is closed.
	await _click(_button("Map Layout..."))
	assert_bool(_main.map_layout_editor.visible).override_failure_message("Map Layout... did not open the map editor").is_true()
	assert_bool((_main.get_node("UI/HUD") as Control).visible).is_false()
	_main.map_layout_editor.layout_closed.emit()
	await _runner.simulate_frames(2)
	assert_bool((_main.get_node("UI/HUD") as Control).visible).is_true()
	await E2EBoot.settle(get_tree())


func test_save_load_graphics_and_end_battle_do_what_they_do_today(timeout := 120000) -> void:
	await _open_menu()
	await _click(_button("Save Game..."))
	var save: SaveGameDialog = _main.save_game_dialog
	assert_bool(save.visible).override_failure_message("Save Game... did not open the save dialog").is_true()
	assert_bool(save.name_field.text.begins_with("game_") and save.name_field.text.ends_with(".nml")).is_true()
	save.hide()
	await _click(_button("Load Game..."))
	assert_bool(_main.load_game_dialog.visible).override_failure_message("Load Game... did not open the load dialog").is_true()
	_main.load_game_dialog.hide()

	# Graphics: shows the current preset; picking an entry in its list applies that preset.
	var gfx := _graphics()
	var kept: int = GraphicsSettings.current_preset
	assert_int(gfx.selected).is_equal(kept)
	await _click(gfx)
	assert_bool(gfx.get_popup().visible).override_failure_message("the graphics dropdown did not open its list").is_true()
	var pick := (kept + 1) % GRAPHICS.size()
	gfx.get_popup().index_pressed.emit(pick)
	gfx.get_popup().hide()
	await _runner.simulate_frames(2)
	assert_int(gfx.selected).is_equal(pick)
	assert_int(GraphicsSettings.current_preset).override_failure_message("picking %s did not apply it" % GRAPHICS[pick]).is_equal(pick)
	gfx.select(kept)
	gfx.item_selected.emit(kept)   # back to the preset the machine had (it is saved to user://)
	assert_int(GraphicsSettings.current_preset).is_equal(kept)

	await _click(_button("End Battle - To Main Menu"))
	var end: PromptCard = _main._action_confirm_card
	assert_bool(is_instance_valid(end) and end.title == "End Battle").override_failure_message("End Battle did not ask first").is_true()
	assert_bool(_main._pending_confirm_action == Callable(_main, &"_on_end_battle_confirmed")) \
		.override_failure_message("confirming End Battle no longer returns to the main menu").is_true()
	end.cancel_button.pressed.emit()
	await E2EBoot.settle(get_tree())


func test_host_and_join_open_the_online_dialogs(timeout := 120000) -> void:
	await _open_menu()
	await _click(_button("Host Online Game"))
	var host: Window = _main._net_host_popup
	assert_bool(host != null and host.visible).override_failure_message("Host Online Game did not open its dialog").is_true()
	if host != null:
		host.hide()
	await _click(_button("Join Online Game"))
	var join: Window = _main._net_join_popup
	assert_bool(join != null and join.visible).override_failure_message("Join Online Game did not open its dialog").is_true()
	if join != null:
		join.hide()
	await E2EBoot.settle(get_tree())


func test_connection_states_read_apart_in_the_status_line(timeout := 120000) -> void:
	await _open_menu()
	var first := {}   # tone -> the first colour seen in it
	for state: Array in STATES:
		var ink: Color = await _show_state(state)
		assert_str(_main.network_status_label.text).is_equal(state[2])
		assert_str(_tone_of(ink)).override_failure_message("\"%s\" reads as \"%s\", not %s (%s)" % [
			state[2], _tone_of(ink), state[3], ink]).is_equal(state[3])
		if first.has(state[3]):
			assert_that(ink).override_failure_message("two %s states in two colours" % state[3]).is_equal(first[state[3]])
		first[state[3]] = ink
	assert_int(first.size()).is_equal(4)
	await E2EBoot.settle(get_tree())


func test_room_code_copies_and_logs_once_and_disconnect_ends_the_session(timeout := 120000) -> void:
	await _open_menu()
	var room: Button = _main._room_code_button
	var logged := func() -> int:
		return _main.battle_log.entries().filter(func(e: Dictionary) -> bool: return e["text"] == "Room code: ABC-123").size()
	_main._update_network_ui(true, true)   # a live session: Disconnect instead of Host / Join
	_main._set_room_code_display("ABC123")
	await _runner.simulate_frames(2)
	assert_bool(room.is_visible_in_tree()).override_failure_message("the room code does not show").is_true()
	assert_str(room.text).is_equal("Room: ABC-123")
	assert_object(room.get_parent()).is_same(_scroll().get_node("LeftPanelVBox"))
	assert_int(room.get_index()).override_failure_message("the room code is not at the top of the column").is_equal(0)
	assert_str(_tone_of(room.get_theme_color(&"font_color"))).override_failure_message("the room code is not green").is_equal("ok")
	assert_int(logged.call()).is_equal(1)
	await _click(room)
	assert_str(_main._solo_toast.text).override_failure_message("a click did not say the code was copied").is_equal("Room code copied")
	assert_int(logged.call()).override_failure_message("a copy click wrote to the battle log").is_equal(1)
	for t: String in MP_BUTTONS:
		assert_bool(_button(t).visible).override_failure_message("%s shows in a live session" % t).is_false()
	var bye := _button("Disconnect")
	assert_bool(bye != null and bye.is_visible_in_tree()).override_failure_message("Disconnect is missing in a live session").is_true()
	await _click(bye)
	assert_str(_main.network_status_label.text).is_equal("Offline")
	assert_str(_tone_of(_main.network_status_label.get_theme_color(&"font_color"))).is_equal("muted")
	assert_bool(bye.visible).is_false()
	assert_bool(room.visible).override_failure_message("the room code outlived the session").is_false()
	for t: String in MP_BUTTONS:
		assert_bool(_button(t).is_visible_in_tree()).override_failure_message("%s did not come back" % t).is_true()
	await E2EBoot.settle(get_tree())


func test_the_status_line_wears_house_tokens_and_wraps_inside_the_column(timeout := 120000) -> void:
	await _open_menu()
	var status: Label = _main.network_status_label
	assert_str(String(status.theme_type_variation)).is_equal(String(HouseStyle.BODY))
	var width: float = _scroll().offset_right - _scroll().offset_left
	for state: Array in STATES:
		var ink: Color = await _show_state(state)
		assert_that(ink).override_failure_message("\"%s\" is not in the house %s ink (%s)" % [state[2], state[3], ink]) \
			.is_equal(_tone_ink(state[3]))
		assert_float(_scroll().get_combined_minimum_size().x).override_failure_message("\"%s\" widens the column to %d px" % [
			state[2], _scroll().get_combined_minimum_size().x]).is_less_equal(width)
		var font := status.get_theme_font(&"font")
		for i in status.text.length():
			assert_bool(status.text.unicode_at(i) <= 0x20 or font.has_char(status.text.unicode_at(i))) \
				.override_failure_message("the status font lacks \"%s\"" % status.text[i]).is_true()
	await E2EBoot.settle(get_tree())


## "Reconnect failed (…)" tears the relay down, which emits internet_disconnected: that must not write
## "Offline" over the failure at once. The text stays until the player acts or a new connect starts.
func test_a_failed_reconnect_stays_visible_until_the_player_acts(timeout := 120000) -> void:
	await _open_menu()
	_main._on_relay_reconnect_failed("room gone")
	await _runner.simulate_frames(2)
	var status: Label = _main.network_status_label
	assert_str(status.text).override_failure_message("the failure was overwritten by \"%s\"" % status.text) \
		.is_equal("Reconnect failed (room gone)")
	assert_str(_tone_of(status.get_theme_color(&"font_color"))).is_equal("danger")
	# A later teardown of the dead session (no new connect) does not wipe it either.
	_main._on_internet_disconnected()
	assert_str(status.text).is_equal("Reconnect failed (room gone)")
	# The player acts (Disconnect): the line reads Offline again.
	_main._on_disconnect_pressed()
	assert_str(status.text).is_equal("Offline")
	# A failure, then a new attempt starts: the next teardown reads Offline as before.
	_main._on_relay_reconnect_failed("room gone")
	_main._on_relay_reconnecting()
	_main._on_internet_disconnected()
	assert_str(status.text).is_equal("Offline")
	await E2EBoot.settle(get_tree())


func test_loading_deployment_checks_silently_and_the_first_click_hides_both_zones(timeout := 120000) -> void:
	var toggle: CheckBox = _main.deployment_zone_check
	var changes: Array[bool] = []
	toggle.toggled.connect(func(on: bool) -> void: changes.append(on))
	assert_bool(toggle.button_pressed).is_false()
	assert_int(await _main.save_manager.load_game(Spielschule.chapter("S-03").scenario)).is_equal(OK)
	await E2EBoot.settle(get_tree())
	var overlay = _main.terrain_overlay
	assert_int(overlay.deployment_zone_meshes.size()).is_equal(2)
	assert_bool(overlay.deployment_zones_visible).is_true()
	assert_bool(toggle.button_pressed).is_true()
	assert_array(changes).is_empty()
	await _open_menu()
	await _click(toggle)
	assert_array(changes).is_equal([false])
	assert_bool(overlay.deployment_zones_visible).is_false()
	for mesh in overlay.deployment_zone_meshes:
		assert_bool(mesh.visible).is_false()


func test_deployment_zones_host_tools_and_start_game_do_what_they_do_today(timeout := 120000) -> void:
	await _open_menu()
	var overlay: Node = _main.terrain_overlay
	var zones := _button("Show Deployment Zones")
	var shown: bool = overlay.deployment_zones_visible
	await _click(zones)
	assert_bool(overlay.deployment_zones_visible).override_failure_message("Show Deployment Zones did not show them").is_equal(not shown)
	assert_bool(zones.button_pressed).is_equal(not shown)
	await _click(zones)
	assert_bool(overlay.deployment_zones_visible).is_equal(shown)
	var flipped: bool = overlay.deployment_colors_flipped
	await _click(_button("Flip Zone Colours"))
	assert_bool(overlay.deployment_colors_flipped).override_failure_message("Flip Zone Colours did not flip them").is_equal(not flipped)

	# Host tools: only the host of a live session sees them — offline they are hidden. Shown for the click.
	var host_box: Control = _main._host_tools_box
	assert_bool(host_box.visible).override_failure_message("the host tools show offline").is_false()
	host_box.visible = true
	var free := _button("Move all models")
	await _click(free)
	assert_bool(_main.object_manager.host_free_move).override_failure_message("Move all models did not lift the lock").is_true()
	assert_bool(_main.battle_log.entries().any(func(e: Dictionary) -> bool:
		return e["text"] == "Free-move enabled (everyone may move all models)")).override_failure_message("free-move was not logged").is_true()
	await _click(free)
	assert_bool(_main.object_manager.host_free_move).is_false()
	host_box.visible = false

	# Single player, empty table: Start Game begins round 1 and goes away.
	var start := _button("Start Game")
	assert_str(start.tooltip_text).is_not_empty()
	await _click(start)
	assert_bool(_main.opr_army_manager.is_deployment_phase()).override_failure_message("Start Game did not start the game").is_false()
	assert_bool(start.visible).is_false()
	await E2EBoot.settle(get_tree())


func test_fast_ai_survives_loading_a_battle_and_starting_a_new_table(timeout := 120000) -> void:
	const FAST := "Fast AI (short pauses)"
	# A battle saved before changing the local preference must not undo the choice.
	assert_int(_main.save_manager.save_game(FAST_AI_SAVE)).is_equal(OK)
	await _show_solo_section()
	assert_bool(_button(FAST).button_pressed).is_false()
	await _click(_button(FAST))

	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	await _mount_table(FAST_AI_SAVE)
	await _show_solo_section()
	assert_bool(_button(FAST).button_pressed).override_failure_message("Fast AI reset on load").is_true()

	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	await _mount_table()
	await _show_solo_section()
	assert_bool(_button(FAST).button_pressed).override_failure_message("Fast AI reset on a new table").is_true()
	await _click(_button(FAST))

	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	await _mount_table()
	await _show_solo_section()
	assert_bool(_button(FAST).button_pressed).override_failure_message("Fast AI stayed on after switching it off").is_false()


func test_the_solo_section_appears_with_armies_and_every_control_works(timeout := 120000) -> void:
	await _open_menu()
	assert_bool(_main.solo_panel_box.visible).override_failure_message("the solo section shows without armies").is_false()
	await _show_solo_section()
	var missing: Array = []
	for t: String in SOLO_BUTTONS:
		if not _shown(_button(t)):
			missing.append("button: " + t)
	for t: String in SOLO_LABELS:
		if not _shown(_label(t)):
			missing.append("label: " + t)
	if not _shown(_solo_option("Duel (no mission)")):
		missing.append("dropdown: Mission")
	assert_array(missing).override_failure_message("today's solo controls missing: %s" % str(missing)).is_empty()
	if not missing.is_empty():
		return
	assert_str(_label("NACHTMAHR:").tooltip_text).is_not_empty()
	var fast: bool = _main._solo_fast
	await _click(_button("Fast AI (short pauses)"))
	assert_bool(_main._solo_fast).override_failure_message("Fast AI did not switch").is_equal(not fast)
	var dev: bool = _main._solo_dev
	await _click(_button("AI reasoning in the log"))
	assert_bool(_main._solo_dev).override_failure_message("AI reasoning did not switch").is_equal(not dev)

	# Mission: Duel + every catalog mission by its display name; a pick is this game's mission.
	var ids := MissionCatalog.mission_ids()
	var mission := _solo_option("Duel (no mission)")
	assert_int(mission.item_count).is_equal(1 + ids.size())
	await _pick(mission, 1)
	assert_str(mission.get_item_text(1)).is_equal(MissionCatalog.display_name(ids[0]))
	assert_str(_main._solo_mission_id).override_failure_message("the mission pick did not take").is_equal(ids[0])

	# Start Deployment runs the guided deployment (roll-off, table edge, alternate units) — a whole game
	# flow for two empty armies; the click is proven to reach it and today's handler to be wired to it.
	var deploy := _button("Start Deployment")
	var handler := Callable(_main, &"_on_solo_deploy_pressed")
	assert_bool(deploy.pressed.is_connected(handler)).override_failure_message("Start Deployment lost its handler").is_true()
	deploy.pressed.disconnect(handler)
	var presses := [0]
	var spy := func() -> void: presses[0] += 1
	deploy.pressed.connect(spy)
	await _click(deploy)
	deploy.pressed.disconnect(spy)
	deploy.pressed.connect(handler)
	assert_int(presses[0]).override_failure_message("a click on Start Deployment did not press it").is_equal(1)

	# AI plays P2: NACHTMAHR takes the slot and the opponent selector joins that row (the section rebuilds).
	assert_object(_solo_option("nachtmahr")).override_failure_message("an opponent selector without an AI seat").is_null()
	await _click(_button("AI plays P2 — Army"))
	await E2EBoot.settle(get_tree())
	assert_bool(_main.solo_ai_slots.has(2)).override_failure_message("AI plays P2 did not seat NACHTMAHR").is_true()
	var grade := _solo_option("nachtmahr")
	assert_object(grade).override_failure_message("no NACHTMAHR selector in the AI row").is_not_null()
	if grade == null:
		return
	assert_int(grade.get_index()).is_equal(_button("AI plays P2 — Army").get_index() + 1)
	assert_int(grade.item_count).is_equal(1)
	assert_bool(grade.is_item_disabled(0)).is_false()
	assert_str(grade.text).is_equal("NACHTMAHR")
	await _pick(grade, 0)
	assert_str(grade.text).is_equal("NACHTMAHR")
	assert_str(_main._solo_interactive_grade).is_equal("nachtmahr")
	for retired in ["Dämmerung", "Zwielicht", "Finsternis", "Albtraum", "difficulty grade"]:
		assert_str(grade.tooltip_text).not_contains(retired)
	await E2EBoot.settle(get_tree())


## The last two sections in the house style: every section is a house section, its first label the
## eyebrow, later ones body or caption; every control a menu line except Start Game, the menu's one main
## action in gold (maintainer D60 = a: HouseStyle.PRIMARY); no font size or colour of its own anywhere.
## The open solo section with the grade picker still fits the column — also
## when the column scrolls: its scrollbar then takes 8 px inside it, and no line may push it wider for that
## (#1145 CI: "Show Deployment Zones" needed 230 px and pushed the column to 266 px at ui_scale 1.0; the
## local runs sat at the laptop's saved ui_scale 0.8, a taller canvas, and never scrolled).
## An Automatic table of two players holds Next Round: in the deployment until the game starts, mid-round until every unit has
## acted. Switched to Manual the button answers at once, not only after the next load; switched back it waits again.
func test_rules_automation_off_frees_next_round_at_once(timeout := 180000) -> void:
	var army: OPRArmyManager = _main.opr_army_manager
	for player: int in [1, 2]:
		var unit := E2EBoot.make_unit(_main, player, "Squad %d" % player, [Vector3(0.3 * player, 0.0, 0.0)])
		army.game_units[unit.unit_id] = unit
	for phase: int in [OPRArmyManager.GamePhase.DEPLOYMENT, OPRArmyManager.GamePhase.PLAYING]:
		var where := "deployment" if phase == OPRArmyManager.GamePhase.DEPLOYMENT else "mid-round"
		army.game_phase = phase
		army.rules_automation = RulesAutomation.Level.AUTOMATIC
		await _show_solo_section()
		var next := _button("Next Round")
		assert_bool(next.disabled).override_failure_message("fixture, %s: an Automatic table does not hold the round" % where).is_true()
		await _click(_button("Rules automation"))
		assert_int(army.rules_automation).is_equal(RulesAutomation.Level.MANUAL)
		assert_bool(next.disabled).override_failure_message("%s: Next Round stays grey on a Manual table" % where).is_false()
		await _click(next)
		var asked: Array = _main.get_children().filter(func(n: Node) -> bool: return n is PromptCard and not n.is_queued_for_deletion())
		assert_array(asked.map(func(card: PromptCard) -> String: return card.title)) \
			.override_failure_message("%s: a click on Next Round asks nothing" % where).is_equal([next.text])
		for card: PromptCard in asked:
			card.cancel_button.pressed.emit()
		await get_tree().create_timer(0.3).timeout
		await _click(_button("Rules automation"))
		assert_int(army.rules_automation).is_equal(RulesAutomation.Level.AUTOMATIC)
		assert_bool(next.disabled).override_failure_message("%s: Next Round stays live although the table waits again" % where).is_true()


func test_rows_5_and_6_wear_the_house_style(timeout := 120000) -> void:
	await _show_solo_section()
	await _click(_button("AI plays P2 — Army"))
	await E2EBoot.settle(get_tree())
	_main._host_tools_box.visible = true
	_scroll().anchor_bottom = 0.0   # a column shorter than its content, on any screen: it must scroll
	_scroll().offset_bottom = _scroll().offset_top + 400.0
	await _runner.simulate_frames(3)
	assert_bool(_scroll().get_v_scroll_bar().visible).override_failure_message("the shortened column does not scroll").is_true()
	var width: float = _scroll().offset_right - _scroll().offset_left
	assert_float(_scroll().get_combined_minimum_size().x).override_failure_message("the column needs %d px, it has %d: %s" % [
		_scroll().get_combined_minimum_size().x, width, _widest()]).is_less_equal(width)
	for section: String in ["RulesPanel", "SoloPanel", "DeploymentPanel", "GamePhasePanel", "HostToolsPanel"]:
		var box := _scroll().get_node("LeftPanelVBox/" + section) as Control
		assert_object(box.theme).override_failure_message("%s is not a house section" % section).is_same(HouseStyle.theme())
		var first := true
		for n: Node in box.get_children():
			var c := n as Control
			if c == null or c.is_queued_for_deletion():
				continue
			var where := "%s/%s" % [section, c.name]
			var v := String(c.theme_type_variation)
			if c is Label:
				var want: Array = [String(HouseStyle.EYEBROW)] if first else [String(HouseStyle.BODY), String(HouseStyle.CAPTION)]
				assert_array(want).override_failure_message("%s is a \"%s\" label" % [where, v]).contains([v])
			elif c == _main._start_game_button:
				assert_str(v).override_failure_message("Start Game is not the gold main action").is_equal(String(HouseStyle.PRIMARY))
				assert_that(c.get_theme_color(&"font_color")).override_failure_message("Start Game's text is not the ink on gold") \
					.is_equal(HouseStyle.ON_GOLD)
			elif c is Button:
				assert_str(v).override_failure_message("%s is not a menu line" % where).is_equal(String(HouseStyle.BUTTON))
			first = false
			assert_bool(c.has_theme_font_size_override(&"font_size")).override_failure_message("%s keeps its own font size" % where).is_false()
			assert_bool(c.has_theme_color_override(&"font_color")).override_failure_message("%s keeps its own colour" % where).is_false()
	await E2EBoot.settle(get_tree())


## Settings > Graphics > Quality and this dropdown agree: a preset set elsewhere shows here (red on main: the dropdown
## kept its old pick). The preset is put back.
func test_the_quality_dropdown_follows_a_preset_set_elsewhere(timeout := 120000) -> void:
	var before: int = GraphicsSettings.current_preset
	var other: int = GraphicsSettings.QualityPreset.LOW if before != GraphicsSettings.QualityPreset.LOW else GraphicsSettings.QualityPreset.HIGH
	GraphicsSettings.apply_preset(other)
	var shown: int = _main.graphics_quality_option.selected
	GraphicsSettings.apply_preset(before)
	assert_int(shown).override_failure_message("the dropdown shows %d after preset %d" % [shown, other]).is_equal(other)


## Spec 97: the opponent is chosen in the setup's step 04; the game menu has no AI Opponent line (red before: it had).
func test_the_game_menu_has_no_ai_opponent_line(timeout := 120000) -> void:
	await _open_menu()
	assert_object(_button("AI Opponent")).is_null()
	assert_object(_main.find_child("AiOpponentBtn", true, false)).is_null()
