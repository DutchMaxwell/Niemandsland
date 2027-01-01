extends GdUnitTestSuite
## Step 04 of the setup, "Who is at the table?" (sheet 03b): the folded rows 01-03, the heading and the three cards
## with the sheet's texts; the chosen card carries the gold rim, a press chooses, Solo is off without lists.

const MANIFEST := {
	"alien_hives": {"name": "Alien Hives", "lists": [
		{"points": 3000, "file": "alien_hives_3000.json"}, {"points": 750, "file": "alien_hives_750.json"}]},
	"orc_tribes": {"name": "Orc Tribes", "lists": [{"points": 1000, "file": "orc_tribes_1000.json"}]},
}
const TEXTS := ["Solo against NACHTMAHR", "The computer opponent builds its own list and plays by the rules.",
	"Two players, one screen", "Share this computer and take turns like at a real table.",
	"Online room", "Create a room for your group and share the invitation code."]


func _step(manifest: Dictionary = MANIFEST, page := Vector2(1920, 1080)) -> Control:
	var opponent := SetupOpponent.new()
	opponent.set_system("gf")
	opponent.set_manifest(manifest)
	var step: Control = auto_free(SetupOpponentStep.new())
	step.size = page
	add_child(step)
	step.setup(opponent, ["Grimdark Future", "Urban ruins", "72 × 48 in", "Empty table"])
	return step


func _texts(step: Control) -> Array:
	return step.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)


func _card(step: Control, id: String) -> Button:
	return step.find_child("Who_" + id, true, false) as Button


func test_the_folded_rows_the_heading_and_the_three_cards() -> void:
	var step := _step()
	assert_array(_texts(step)).contains(["01", "Game system", "Grimdark Future", "72 × 48 in", "04",
		"Who is at the table?"])
	assert_array(_texts(step)).contains(TEXTS)
	for id: String in ["solo", "local", "online"]:
		assert_object(_card(step, id)).is_not_null()


func test_the_chosen_card_carries_the_rim_and_a_press_chooses() -> void:
	var step := _step()
	assert_bool(_card(step, "solo").get_meta("chosen")).is_true()
	assert_bool(_card(step, "solo").has_theme_stylebox_override(&"normal")).is_true()
	_card(step, "online").pressed.emit()
	assert_str(step.get("_opponent").who).is_equal("online")
	assert_bool(_card(step, "online").get_meta("chosen")).is_true()
	assert_bool(_card(step, "solo").has_theme_stylebox_override(&"normal")).is_false()


func test_solo_is_off_without_lists() -> void:
	var step := _step({})
	assert_bool(_card(step, "solo").disabled).is_true()
	assert_bool(_card(step, "local").get_meta("chosen")).is_true()


func test_a_change_asks_for_that_step() -> void:
	var step := _step()
	var asked: Array = []
	step.connect("change_requested", func(i: int) -> void: asked.append(i))
	(step.find_child("Change3", true, false) as Button).pressed.emit()
	assert_array(asked).is_equal([3])


func test_the_solo_card_has_the_three_dropdowns_with_the_manifests_values() -> void:
	var step := _step()
	var faction := step.find_child("Faction", true, false) as OptionButton
	var points := step.find_child("Points", true, false) as OptionButton
	var seat := step.find_child("Seat", true, false) as OptionButton
	assert_array(range(faction.item_count).map(func(i: int) -> String: return faction.get_item_text(i))).is_equal(
		["Alien Hives", "Orc Tribes"])
	assert_str(points.get_item_text(points.selected)).is_equal("3000 points")
	assert_str(seat.get_item_text(seat.selected)).is_equal("Player 2 (Red)")
	assert_array(_texts(step)).contains(["FACTION", "POINTS", "AI PLAYS AS"])


func test_a_faction_change_refills_the_points_and_picks_the_largest() -> void:
	var step := _step()
	var faction := step.find_child("Faction", true, false) as OptionButton
	faction.select(1)
	faction.item_selected.emit(1)
	var points := step.find_child("Points", true, false) as OptionButton
	assert_int(points.item_count).is_equal(1)
	assert_str(points.get_item_text(points.selected)).is_equal("1000 points")
	assert_str(step.get("_opponent").faction).is_equal("orc_tribes")


func test_the_solo_card_hides_for_the_other_cards_and_says_why_it_is_off() -> void:
	var step := _step()
	var card := (step.find_child("Faction", true, false) as Control).get_parent().get_parent().get_parent() as Control
	_card(step, "local").pressed.emit()
	assert_bool(card.visible).is_false()
	var off := _step({})
	assert_array(_texts(off)).contains(["NACHTMAHR's lists need a connection the first time."])


func _rail_value(step: Control, key: String) -> String:
	for line: Node in (step.find_child("Rail", true, false) as Control).find_children("*", "HBoxContainer", true, false):
		if line.get_child_count() == 2 and (line.get_child(0) as Label).text == key:
			return (line.get_child(1) as Label).text
	return "<no %s>" % key


func test_the_rail_tells_the_table_and_follows_the_opponent() -> void:
	var step := _step()
	assert_str(_rail_value(step, "SYSTEM")).is_equal("Grimdark Future")
	assert_str(_rail_value(step, "BIOME")).is_equal("Urban ruins")
	assert_str(_rail_value(step, "SIZE")).is_equal("72 × 48 in")
	assert_str(_rail_value(step, "OPPONENT")).is_equal("NACHTMAHR · Alien Hives · 3000")
	var faction := step.find_child("Faction", true, false) as OptionButton
	faction.select(1)
	faction.item_selected.emit(1)
	assert_str(_rail_value(step, "OPPONENT")).is_equal("NACHTMAHR · Orc Tribes · 1000")
	assert_array(_texts(step)).contains(["YOUR TABLE", "Next at the table: bring your own army, then deploy."])


func test_create_and_the_layout_row_ask_the_setup() -> void:
	var step := _step()
	var asked: Array = []
	step.connect("create_requested", func() -> void: asked.append("create"))
	step.connect("layout_requested", func() -> void: asked.append("layout"))
	(step.find_child("CreateTable", true, false) as Button).pressed.emit()
	(step.find_child("LayoutRow", true, false) as Button).pressed.emit()
	assert_array(asked).is_equal(["create", "layout"])
	assert_array(_texts(step)).contains(["05", "Lay out the table", "Empty table"])


func test_the_page_fits_a_720p_window() -> void:
	var step := _step(MANIFEST, Vector2(1280, 720))
	for _i in 3:
		await get_tree().process_frame
	var window := Rect2(Vector2.ZERO, Vector2(1280, 720)).grow(1)
	for control: Control in step.find_children("*", "Control", true, false):
		if control.is_visible_in_tree() and control.get_global_rect().has_area():
			assert_bool(window.encloses(control.get_global_rect())).override_failure_message(
				"%s at %s" % [control.name, control.get_global_rect()]).is_true()
	assert_float((step.get("_keys") as Control).get_global_rect().position.y).is_greater_equal(
		(step.get("left") as Control).get_global_rect().end.y)


## Spec 97 (step 97.14b): the same page at the table - rows 01-03 read-only, no step 05, the rail's button says what
## it does for the chosen card, and a seat a connected human holds is not on offer (#196). Red before: no table mode.
func _table_step(human_seats: Array) -> Control:
	var opponent := SetupOpponent.new()
	opponent.set_system("gf")
	opponent.set_manifest(MANIFEST)
	var step: Control = auto_free(SetupOpponentStep.new())
	step.size = Vector2(1920, 1080)
	assert_bool("table_mode" in step).override_failure_message("no table mode").is_true()
	if not "table_mode" in step:
		return null
	step.set("table_mode", true)
	step.set("human_seats", human_seats)
	add_child(step)
	step.setup(opponent, ["Grimdark Future", "Urban ruins", "72 × 48 in"])
	return step


func test_at_the_table_the_rows_are_read_only_and_the_button_names_the_action() -> void:
	var step := _table_step([])
	if step == null:
		return
	for change: Node in step.find_children("Change*", "Button", true, false):
		assert_bool((change as Control).is_visible_in_tree()).override_failure_message(change.name).is_false()
	assert_bool((step.find_child("LayoutRow", true, false) as Control).is_visible_in_tree()).is_false()
	var create := step.find_child("CreateTable", true, false) as Button
	assert_str(create.text).is_equal("Bring NACHTMAHR")
	_card(step, "local").pressed.emit()
	assert_str(create.text).is_equal("Bring the second army")
	_card(step, "online").pressed.emit()
	assert_str(create.text).is_equal("Host an online room")


func test_at_the_table_a_human_seat_is_not_nachtmahrs() -> void:
	var step := _table_step([2])
	if step == null:
		return
	var seat := step.find_child("Seat", true, false) as OptionButton
	assert_bool(seat.is_item_disabled(seat.get_item_index(2))).is_true()
	assert_str(seat.get_item_text(seat.get_item_index(2))).is_equal("Player 2 (Red) — human player")
	assert_int(step.get("_opponent").seat).is_equal(1)


## The chosen card is as light as on sheet 03b (#253035), not the 10 % accent wash of a hovered row (red before).
func test_the_chosen_card_has_the_sheets_fill() -> void:
	var step := _step()
	var box := _card(step, "solo").get_theme_stylebox(&"normal") as StyleBoxFlat
	assert_str(box.bg_color.to_html(false)).is_equal("253035")
	assert_bool(box.draw_center).override_failure_message("the fill is not drawn").is_true()


## At the table the key legend says what Enter and Esc do there (the rail button's action, back to the table), not
## "create table" (red before: the legend of the setup).
func test_at_the_table_the_key_legend_follows_the_button() -> void:
	var step := _table_step([])
	if step == null:
		return
	var words: Array = (step.get("_keys") as Control).find_children("*", "Label", false, false).map(
		func(l: Label) -> String: return l.text)
	assert_array(words).contains(["bring NACHTMAHR", "back to the table"])
	assert_array(words).not_contains(["create table"])
	_card(step, "local").pressed.emit()
	words = (step.get("_keys") as Control).find_children("*", "Label", false, false).map(
		func(l: Label) -> String: return l.text)
	assert_array(words).contains(["bring the second army"])


## Gap review 27.11. (sheet 03b): the rail starts level with row 01, its summary rows are 40 px with a hairline under
## each (red before: the rail at the title's height, 34 px rows without hairlines).
func test_the_rail_starts_at_row_01_and_its_rows_have_hairlines() -> void:
	var step := _step()
	await get_tree().process_frame
	var rail := step.find_child("Rail", true, false) as Control
	var left := step.get("left") as Control
	assert_float(absf(rail.get_global_rect().position.y - left.get_global_rect().position.y)).is_less_equal(2.0)
	var rows: Array = rail.find_children("*", "HBoxContainer", true, false).filter(
		func(l: Node) -> bool: return l.get_child_count() == 2 and (l.get_child(0) as Label).text in ["SYSTEM", "BIOME", "SIZE", "OPPONENT"])
	assert_int(rows.size()).is_equal(4)
	for row: Control in rows:
		assert_float(row.size.y).is_greater_equal(40.0)
		var under := row.get_parent().get_child(row.get_index() + 1) if row.get_index() + 1 < row.get_parent().get_child_count() else null
		assert_bool(under is ColorRect and (under as Control).custom_minimum_size.y == 1.0).override_failure_message(
			"no hairline under %s" % (row.get_child(0) as Label).text).is_true()


## Gap review 27.11. (03b at 1280x720): the rows start under the setup's title (4 % of the width, x 51), not 24 px left
## of it at 28 (red before).
func test_at_720p_the_rows_start_under_the_title() -> void:
	var step := _step(MANIFEST, Vector2(1280, 720))
	await get_tree().process_frame
	assert_float((step.get("left") as Control).position.x).is_equal_approx(1280.0 * 0.04, 1.0)


## Gap review 28.11. (sheet 03b): at 1920 x 1080 the rail card is 590 px wide and the left column about 1128 px, as drawn
## (red before: a 684 px rail and a 1038 px left column).
func test_the_rail_and_the_left_column_have_the_sheets_widths() -> void:
	var step := _step()
	for _i in 3:
		await get_tree().process_frame
	var rail := (step.get("_rail") as Control).get_global_rect()
	var left := (step.get("left") as Control).get_global_rect()
	assert_float(rail.size.x).override_failure_message("the rail is %d px" % int(rail.size.x)).is_between(585.0, 600.0)
	assert_float(left.size.x).override_failure_message("the left column is %d px" % int(left.size.x)).is_greater_equal(1100.0)
	assert_float(rail.position.x).is_greater(left.end.x)
	var solo := _card(step, "solo")
	assert_float(solo.size.y).override_failure_message("the who card is %d px" % int(solo.size.y)).is_greater_equal(150.0)


## Gap review 28.11. (sheets 03b/03c .done .e): "Change" is a 15 px accent link in every folded row, as drawn (red before:
## 17 px buttons in rows 01-03, 16 px in the layout row).
func test_the_change_links_are_15_px() -> void:
	var step := _step()
	await get_tree().process_frame
	var sizes: Array = []
	for n: Node in step.find_children("*", "", true, false):
		if (n is Button or n is Label) and str(n.get("text")).strip_edges() == "Change":
			sizes.append((n as Control).get_theme_font_size(&"font_size"))
	assert_array(sizes).override_failure_message("Change sizes: %s" % [sizes]).is_not_empty()
	for px: int in sizes:
		assert_int(px).is_equal(15)


## Gap review 29.11. (sheet 03b): the folded rows 01-03 stood 60 px apart; the sheet draws them 56 px high, 10 apart
## (red before: 60 px pitch).
func test_the_folded_rows_keep_the_sheets_pitch() -> void:
	var step := _step()
	await get_tree().process_frame
	await get_tree().process_frame
	var rows := (step.get("left") as Control).get_children().slice(0, 3)
	assert_float((rows[1] as Control).global_position.y - (rows[0] as Control).global_position.y).is_equal(66.0)
	assert_float((rows[0] as Control).size.y).is_equal(56.0)


## Gap review 29.11. (sheets 03b, 03c): the rail's summary rows stood about 53 px apart, the sheets draw them about 40 -
## the rows flush, one hairline between them (red before: 53 px, the rail box's 12 px between every two rows).
func test_the_rails_rows_stand_flush() -> void:
	var step := _step()
	await get_tree().process_frame
	await get_tree().process_frame
	var lines := step.find_children("*", "HBoxContainer", true, false).filter(func(n: Node) -> bool: return n.has_meta("rail_line"))
	assert_int(lines.size()).is_equal(4)
	var pitch: float = (lines[1] as Control).global_position.y - (lines[0] as Control).global_position.y
	assert_float(pitch).override_failure_message("rail rows %d px apart" % int(pitch)).is_equal(SetupLayoutStep.RAIL_LINE_H + 1.0)


## Gap review 29.11. (sheet 03b): the solo opponent's dropdowns stood about 42 px high, the sheet's fields 46 (red before:
## 44 px).
func test_the_opponent_fields_are_the_sheets_46_px() -> void:
	var step := _step()
	await get_tree().process_frame
	for field_name: String in ["Faction", "Points", "Seat"]:
		var pick := step.find_child(field_name, true, false) as Control
		assert_object(pick).override_failure_message("no %s field" % field_name).is_not_null()
		var tall := pick.custom_minimum_size.y if pick != null else 0.0
		assert_float(tall).override_failure_message("%s %d px" % [field_name, int(tall)]).is_equal(46.0)


## Acceptance 0.3.16: at 1600 x 900 the Solo card's name wraps to two lines and its caption was cut off at the
## card's lower edge (red before: a card stood at its sheet height whatever its words needed).
func test_a_cards_words_fit_inside_the_card() -> void:
	for page: Vector2 in [Vector2(1600, 900), Vector2(1920, 1080), Vector2(1280, 720)]:
		var step := _step(MANIFEST, page)
		for _i in 3:
			await get_tree().process_frame
		for id: String in ["solo", "local", "online"]:
			var card := _card(step, id)
			var words := card.get_child(0) as Control
			assert_float(words.get_combined_minimum_size().y + 36.0).override_failure_message("%s at %s: the words need %d px, the card has %d" % [
				id, page, int(words.get_combined_minimum_size().y + 36.0), int(card.size.y)]).is_less_equal(card.size.y + 0.5)


## Acceptance 0.3.16: Enter on a focused who card creates the table, as the key legend says, and does not
## take it as the card's press (red before: the card was pressed again, nothing was created).
func test_enter_on_a_focused_who_card_creates_the_table() -> void:
	var step := _step()
	var created := [0]
	step.connect("create_requested", func() -> void: created[0] += 1)
	var pressed := [0]
	_card(step, "online").pressed.connect(func() -> void: pressed[0] += 1)
	_card(step, "online").grab_focus()
	for down: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.physical_keycode = KEY_ENTER
		key.pressed = down
		get_viewport().push_input(key)
	await get_tree().process_frame
	assert_int(created[0]).override_failure_message("Enter did not create the table").is_equal(1)
	assert_int(pressed[0]).override_failure_message("Enter pressed the card").is_equal(0)


## E8: a stale cached index says so and offers Retry; after Retry the picked game's lists appear and the pick stays.
class Lists extends "res://scripts/ai_lists.gd":
	var manifests: Array = []
	var cached: Array = []

	func manifest() -> Dictionary:
		set("manifest_cached", bool(cached.pop_front()) if not cached.is_empty() else false)
		return manifests.pop_front() if not manifests.is_empty() else {}


func _with_lists(opponent: Variant, lists: Node) -> Control:
	opponent.lists = lists
	var step: Control = auto_free(SetupOpponentStep.new())
	step.size = Vector2(1920, 1080)
	add_child(step)
	step.setup(opponent, ["Age of Fantasy: Regiments", "Urban ruins", "72 × 48 in", "Empty table"])
	return step


func _wait_frames(check: Callable, limit := 60) -> bool:
	for _i in limit:
		if check.call():
			return true
		await get_tree().process_frame
	return bool(check.call())


func test_the_retry_button_reloads_a_stale_index_without_leaving_the_page() -> void:
	var opponent: Variant = SetupOpponent.new()
	assert_bool(opponent.has_method("retry")).override_failure_message("no manifest retry").is_true()
	if not opponent.has_method("retry"):
		return
	var lists: Node = auto_free(Lists.new())
	lists.manifests = [{"aofr_beastmen": {"name": "Beastmen", "system": "aofr", "lists": [
		{"points": 1000, "file": "aofr_beastmen_1000.json"}, {"points": 2000, "file": "aofr_beastmen_2000.json"}]}}]
	lists.cached = [false]
	opponent.set_system("aofr")
	opponent.set_manifest({"aof_goblins": {"name": "Goblins", "system": "aof", "lists": [
		{"points": 1000, "file": "aof_goblins_1000.json"}]}}, true)
	var step := _with_lists(opponent, lists)
	var retry := step.find_child("RetryLists", true, false) as Button
	assert_object(retry).override_failure_message("no Retry button").is_not_null()
	if retry == null:
		return
	assert_bool(retry.is_visible_in_tree()).is_true()
	assert_array(_texts(step)).contains(["NACHTMAHR's lists are from the last connection."])
	retry.pressed.emit()
	assert_bool(await _wait_frames(func() -> bool: return opponent.faction == "aofr_beastmen")).is_true()
	assert_str(_rail_value(step, "OPPONENT")).is_equal("NACHTMAHR · Beastmen · 2000")
	assert_bool(retry.is_visible_in_tree()).is_false()
	assert_array(_texts(step)).not_contains(["NACHTMAHR's lists are from the last connection."])


func test_a_retry_keeps_the_chosen_faction_and_points_while_they_still_exist() -> void:
	var opponent: Variant = SetupOpponent.new()
	if not opponent.has_method("retry"):
		return
	var lists: Node = auto_free(Lists.new())
	lists.manifests = [{"aof_goblins": {"name": "Goblins", "system": "aof", "lists": [
		{"points": 1000, "file": "aof_goblins_1000.json"}]}, "aof_orcs": {"name": "Orcs", "system": "aof", "lists": [
		{"points": 2000, "file": "aof_orcs_2000.json"}]}}]
	lists.cached = [false]
	opponent.set_system("aof")
	opponent.set_manifest({"aof_goblins": {"name": "Goblins", "system": "aof", "lists": [
		{"points": 1000, "file": "aof_goblins_1000.json"}, {"points": 2000, "file": "aof_goblins_2000.json"}]}}, true)
	opponent.choose_faction("aof_goblins")
	opponent.choose_bracket(0)
	var step := _with_lists(opponent, lists)
	(step.find_child("RetryLists", true, false) as Button).pressed.emit()
	assert_bool(await _wait_frames(func() -> bool: return not opponent.can_retry())).is_true()
	assert_str(opponent.faction).is_equal("aof_goblins")
	assert_int(opponent.bracket).is_equal(0)
	assert_str(_rail_value(step, "OPPONENT")).is_equal("NACHTMAHR · Goblins · 1000")


## The servers of two games side by side: what `files` holds is answered, everything asked for is noted.
class Served extends AiLists:
	var files := {}
	var asked: Array = []

	func fetch_text(rel_path: String) -> String:
		asked.append(rel_path)
		await get_tree().process_frame
		return str(files.get(rel_path, ""))


## The folder and the cache of 0.3.15 to 0.3.17 lie beside the ones of this game. Until its own folder answers, the page says so and offers
## Retry, with nothing of the old lists on it; then Retry brings the Regiments opponent without leaving the page.
func test_the_page_never_shows_the_lists_of_an_older_game_and_retry_brings_its_own() -> void:
	if FileAccess.file_exists("%s/_manifest.json" % AiLists.DIR):
		return   # a dev bundle answers first; proven on machines without it (CI)
	var goblins := '{"aofr_goblins": {"name": "Old Goblins", "system": "aofr", "lists": [{"points": 1000, "file": "aofr_goblins_1000.json"}]}}'
	var old_cache := "user://ai_lists_cache_v36/_manifest.json"
	DirAccess.remove_absolute("%s/_manifest.json" % AiLists.CACHE_DIR)
	DirAccess.make_dir_recursive_absolute(old_cache.get_base_dir())
	FileAccess.open(old_cache, FileAccess.WRITE).store_string(goblins)
	var lists: Served = auto_free(Served.new())
	add_child(lists)
	lists.files = {"ai_lists_v36/_manifest.json": goblins, "ai_lists/_manifest.json": goblins}
	var opponent := SetupOpponent.new()
	opponent.set_system("aofr")
	var step := _with_lists(opponent, lists)
	await opponent.retry()
	DirAccess.remove_absolute(old_cache)
	assert_array(opponent.factions()).is_empty()
	assert_array(_texts(step)).contains(["NACHTMAHR's lists need a connection the first time."])
	var retry := step.find_child("RetryLists", true, false) as Button
	assert_bool(retry.is_visible_in_tree()).is_true()
	lists.files["ai_lists_v361/_manifest.json"] = goblins.replace("Old Goblins", "Goblins")
	retry.pressed.emit()
	assert_bool(await _wait_frames(func() -> bool: return opponent.faction == "aofr_goblins")).is_true()
	DirAccess.remove_absolute("%s/_manifest.json" % AiLists.CACHE_DIR)
	assert_str(_rail_value(step, "OPPONENT")).is_equal("NACHTMAHR · Goblins · 1000")
	assert_bool(retry.is_visible_in_tree()).is_false()
	assert_array(lists.asked).is_equal(["ai_lists_v361/_manifest.json", "ai_lists_v361/_manifest.json"])
