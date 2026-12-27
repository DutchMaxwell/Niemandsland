extends GdUnitTestSuite
## An Age of Fantasy: Regiments base is named by its shape on the card and the tooltip:
## square "30mm square", rectangular "25x50mm rectangular"; GF round and oval keep their words.
## The units come from a real Regiments list import; the GF list is the existing wolf brothers list.

const REGIMENTS := "res://test/fixtures/regiment_base_text.json"
const WOLF := "res://test/fixtures/wolf_brothers_3000.json"
const WIDTH_TEXT := "60x100mm rectangular"

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _import(path: String) -> Array[GameUnit]:
	_t = await SkirmishTable.boot(self, "H")
	var army := await _t.import_list(path, 1)
	var out: Array[GameUnit] = []
	for u: OPRApiClient.OPRUnit in army.units:
		var gu := _t.main.opr_army_manager.get_game_unit(u) as GameUnit
		if gu != null:
			out.append(gu)
	return out


func _named(units: Array[GameUnit], name: String) -> GameUnit:
	for gu in units:
		if gu.get_name() == name:
			return gu
	return null


static func _texts(root: Node) -> Array:
	var out: Array = []
	for c in root.find_children("*", "Label", true, false):
		if (c as CanvasItem).is_visible_in_tree() and not (c as Node).is_queued_for_deletion():
			out.append((c as Label).text)
	for c in root.find_children("*", "RichTextLabel", true, false):
		if (c as CanvasItem).is_visible_in_tree() and not (c as Node).is_queued_for_deletion():
			out.append((c as RichTextLabel).get_parsed_text())
	return out


func _check(gu: GameUnit, expected: String) -> void:
	assert_object(gu).override_failure_message("the list import produced no unit").is_not_null()
	var opr := gu.source_data as OPRApiClient.OPRUnit
	var stats := opr.get_stats_text()
	assert_bool(stats.contains("%s base" % expected)).override_failure_message("get_stats_text: %s" % [stats]).is_true()
	assert_str(str(UnitDock.retired_card_lines(gu)["base"])).override_failure_message("retired card line").is_equal(expected)
	_t.main.unit_dock.present_unit(gu)
	await _t.runner.simulate_frames(4)
	var shown := _texts(_t.main.unit_dock._presented)
	assert_bool(shown.has(expected)).override_failure_message("the presented card shows no %s: %s" % [expected, shown]).is_true()
	var tip: OPRStatsTooltip = _t.main.opr_stats_tooltip
	tip.show_unit(opr, (gu.models[0] as ModelInstance).node, true)
	await _t.runner.simulate_frames(2)
	var tip_texts := _texts(tip)
	assert_bool(tip_texts.any(func(s: String) -> bool: return s.contains(expected))) \
		.override_failure_message("the tooltip shows no %s: %s" % [expected, tip_texts]).is_true()
	tip.hide_tooltip()


func test_a_real_regiments_list_names_its_square_and_rectangular_bases() -> void:
	var units := await _import(REGIMENTS)
	await _check(_named(units, "Vale Defender"), "30mm square")
	await _check(_named(units, "Mounted Peasants"), "25x50mm rectangular")
	await _check(_named(units, "Slimey Beast"), "60x100mm rectangular")
	await _check(_named(units, "Saurian Veteran"), "25x50mm rectangular")


func test_gf_round_and_oval_keep_their_words() -> void:
	var units := await _import(WOLF)
	await _check(_named(units, "Wolf Master Brother"), "32mm round")
	await _check(_named(units, "Hunting Wolves"), "35x60mm oval")


func test_the_longest_new_base_text_does_not_wrap_at_360_px() -> void:
	var root := get_tree().root
	var old_size := root.size
	var units := await _import(REGIMENTS)
	root.size = Vector2i(360, 720)
	await _t.runner.simulate_frames(4)
	var beast := _named(units, "Slimey Beast")
	_t.main.unit_dock.present_unit(beast)
	await _t.runner.simulate_frames(4)
	var label: Label = null
	for c in _t.main.unit_dock._presented.find_children("*", "Label", true, false):
		if (c as Label).text == WIDTH_TEXT:
			label = c as Label
	assert_object(label).override_failure_message("the card shows no base line %s" % WIDTH_TEXT).is_not_null()
	var font := label.get_theme_font("font")
	var font_size := label.get_theme_font_size("font_size")
	var text_w := font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	assert_float(text_w).override_failure_message("the base line is %.1f px wide" % text_w).is_less_equal(label.size.x)
	assert_int(label.get_line_count()).override_failure_message("the base line wrapped at 360 px: %s in %.1f px" % [label.text, label.size.x]).is_equal(1)
	root.size = old_size
