extends GdUnitTestSuite
## A Caster Group host and its joined Hero with Caster(X) are both casters (GF/AoF v3.6.1 p. 2):
## both stand for the cast choice, and a Hero with spell tokens can cast even when the group has none.

const BLADE := {"name": "Blade", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BOOK := ["human_inquisition", "Expel Threat", "Shock Speed"]

var _t: SkirmishTable
var _guard: GameUnit
var _seer: GameUnit
var _foe: GameUnit


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## `group_tokens` on the Caster Group Guard and `hero_tokens` on its joined Caster(3) Seer.
func _table(group_tokens: int, hero_tokens: int) -> void:
	_t = await SkirmishTable.boot(self, "H")
	_foe = _t.unit("gf", 2, "Foe", 1, 12, 12.0, 0.0, BLADE)
	_guard = _t.unit("gf", 1, "Guard", 2, 1, 0.0, 1.5, BLADE, ["Caster Group"])
	_seer = _t.unit("gf", 1, "Seer", 1, 3, 0.0, 0.0, BLADE, ["Hero", "Caster(3)"])
	for u: GameUnit in [_foe, _guard, _seer]:
		u.unit_properties["faction_folder"] = BOOK[0]
	_guard.casts_current = group_tokens
	_seer.casts_current = hero_tokens
	EquipmentDistributor.attach_hero_to_unit(_seer, _guard)


func _prompt(title: String, frames := 40) -> PromptCard:
	for i in frames:
		await get_tree().process_frame
		for n in _t.main.get_children():
			if n is PromptCard and not n.is_queued_for_deletion() and str(n.title) == title:
				return n
	return null


func _button_in(root: Node, prefix: String) -> Button:
	for b: Button in root.find_children("*", "Button", true, false):
		if b.text.begins_with(prefix) and not b.is_queued_for_deletion():
			return b
	return null


func _spell_picker(caster_name: String, frames := 40) -> SpellPickerDialog:
	for i in frames:
		await get_tree().process_frame
		for n in _t.main.get_children():
			if n is SpellPickerDialog and not n.is_queued_for_deletion() and n._card != null \
					and str(n._card.title).begins_with(caster_name + " — cast a spell"):
				return n
	return null


@warning_ignore("unused_parameter")
func test_both_casters_stand_for_the_cast_choice(chosen: String, expected: String,
		test_parameters := [["Guard", "Guard"], ["Seer", "Seer"]]) -> void:
	await _table(2, 3)
	assert_bool(await _t.start(_guard)).is_true()
	assert_bool(_guard.is_caster()).is_true()
	assert_bool(_seer.is_caster()).is_true()
	_t.main.solo_begin_cast(_guard)
	var card := await _prompt("Who casts?")
	assert_object(card).override_failure_message("the cast flow hid one of the two casters").is_not_null()
	if card == null:
		return
	assert_object(_button_in(card, "Guard")).is_not_null()
	assert_object(_button_in(card, "Seer")).is_not_null()
	_button_in(card, chosen).pressed.emit()
	var picker := await _spell_picker(expected)
	assert_object(picker).override_failure_message("%s got no spell picker" % expected).is_not_null()
	if picker == null:
		return
	var spell := _button_in(picker, BOOK[1])
	assert_object(spell).is_not_null()
	if spell == null:
		return
	assert_bool(spell.disabled).is_false()
	spell.pressed.emit()
	for i in 10:
		await get_tree().process_frame
		if _t.main._solo_target_mode.get("cast_member") != null:
			break
	assert_object(_t.main._solo_target_mode.get("cast_member")).is_same(_guard if expected == "Guard" else _seer)
	_t.main._solo_end_targeting()


func test_the_cast_window_counts_the_heros_tokens_when_the_group_has_none() -> void:
	await _table(0, 3)
	var out: Array = []
	(func() -> void: out.append(await _t.main._solo_confirm_cast_first(_guard))).call()
	var card := await _prompt("Cast window")
	assert_object(card).override_failure_message("the group's empty pool hid the Hero's spell window").is_not_null()
	if card == null:
		return
	_button_in(card, "Cast first").pressed.emit()
	for i in 10:
		await get_tree().process_frame
		if not out.is_empty():
			break
	assert_array(out).is_equal([true])
