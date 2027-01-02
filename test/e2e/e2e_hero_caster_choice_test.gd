extends GdUnitTestSuite
## A Caster Group host and its joined Hero with Caster(X) each cast with their own tokens (GF/AoF v3.6.1 p. 2):
## the menu offers both when both may cast, names each caster's spell picker, and hides the one without tokens.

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


## Picks Expel Threat in `picker`, then casts it at the foe and waits for the cast to spend its token.
func _cast_at_foe(picker: SpellPickerDialog, caster: GameUnit, other: GameUnit, other_tokens: int, caster_after := 0) -> void:
	var spell := _button_in(picker, BOOK[1])
	assert_object(spell).is_not_null()
	if spell == null:
		return
	assert_bool(spell.disabled).is_false()
	spell.pressed.emit()
	for i in 20:
		await get_tree().process_frame
		if _t.main._solo_target_mode.get("cast_member") != null:
			break
	assert_object(_t.main._solo_target_mode.get("cast_member")).is_same(caster)
	_t.main._solo_cast_click(_foe)
	var answered := false
	var started := Time.get_ticks_msec()
	while caster.casts_current > caster_after and Time.get_ticks_msec() - started < 8000:
		await get_tree().process_frame
		if not answered:
			for n in _t.main.get_children():
				if n is InterferenceDialog and not n.is_queued_for_deletion():
					for c in n.get_children():
						if c is PromptCard and not c.is_queued_for_deletion():
							(c as PromptCard).resolve(0)
							answered = true
	assert_int(caster.casts_current).override_failure_message(_cast_log()).is_equal(caster_after)
	assert_int(other.casts_current).override_failure_message(_cast_log()).is_equal(other_tokens)


func _cast_log() -> String:
	return "\n".join(_t.lines)


func test_the_hero_casts_when_the_group_has_no_tokens() -> void:
	await _table(0, 1)
	assert_bool(await _t.start(_guard)).is_true()
	_t.main.solo_begin_cast(_guard)
	var picker := await _spell_picker("Seer (with Guard)")
	assert_object(picker).override_failure_message("the Hero got no spell picker").is_not_null()
	if picker == null:
		return
	await _cast_at_foe(picker, _seer, _guard, 0)


@warning_ignore("unused_parameter")
func test_both_with_tokens_offer_both_and_spend_the_chosen_pool(chosen: String, expected: String,
		test_parameters := [["Guard", "Guard"], ["Seer", "Seer (with Guard)"]]) -> void:
	await _table(1, 1)
	assert_bool(await _t.start(_guard)).is_true()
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
	await _cast_at_foe(picker, _seer if chosen == "Seer" else _guard, _guard if chosen == "Seer" else _seer, 1)


func test_the_who_casts_card_shows_each_casters_current_token_number() -> void:
	await _table(2, 1)
	assert_bool(await _t.start(_guard)).is_true()
	_t.main.solo_begin_cast(_guard)
	var card := await _prompt("Who casts?")
	assert_object(card).is_not_null()
	if card == null:
		return
	assert_object(_button_in(card, "Guard (2)")).override_failure_message("the group's token number is not on the card").is_not_null()
	assert_object(_button_in(card, "Seer (with Guard) (1)")).override_failure_message("the Hero's token number is not on the card").is_not_null()


func test_the_who_casts_card_shows_the_number_after_one_cast_in_the_same_activation() -> void:
	await _table(2, 2)
	assert_bool(await _t.start(_guard)).is_true()
	_t.main.solo_begin_cast(_guard)
	var first := await _prompt("Who casts?")
	assert_object(first).is_not_null()
	if first == null:
		return
	_button_in(first, "Seer").pressed.emit()
	var picker := await _spell_picker("Seer (with Guard)")
	assert_object(picker).is_not_null()
	if picker == null:
		return
	await _cast_at_foe(picker, _seer, _guard, 2, 1)
	for i in 20:
		await get_tree().process_frame
	_t.main.solo_begin_cast(_guard)
	var second := await _prompt("Who casts?")
	assert_object(second).override_failure_message("the card did not come again after one cast").is_not_null()
	if second == null:
		return
	assert_object(_button_in(second, "Guard (2)")).is_not_null()
	assert_object(_button_in(second, "Seer (with Guard) (1)")).override_failure_message("the card did not refresh the Hero's token number").is_not_null()


func test_the_group_casts_when_the_hero_has_no_tokens() -> void:
	await _table(1, 0)
	assert_bool(await _t.start(_guard)).is_true()
	_t.main.solo_begin_cast(_guard)
	var picker := await _spell_picker("Guard")
	assert_object(picker).override_failure_message("the Caster Group got no spell picker").is_not_null()
	if picker == null:
		return
	await _cast_at_foe(picker, _guard, _seer, 0)


func test_the_cast_window_uses_the_heros_tokens_when_the_group_has_none() -> void:
	await _table(0, 1)
	var out: Array = []
	(func() -> void: out.append(await _t.main._solo_confirm_cast_first(_guard))).call()
	var card := await _prompt("Cast window")
	assert_object(card).override_failure_message("the group's empty pool hid the Hero's spell window").is_not_null()
	if card == null:
		return
	assert_str(str(card._text_label.text)).contains("Seer (with Guard) can still cast (1 token left).")
	_button_in(card, "Cast first").pressed.emit()
	for i in 20:
		await get_tree().process_frame
		if not out.is_empty():
			break
	assert_array(out).is_equal([true])


func _who_casts_cards() -> int:
	var count := 0
	for n in _t.main.get_children():
		if n is PromptCard and not n.is_queued_for_deletion() and str(n.title) == "Who casts?":
			count += 1
	return count


func _spell_pickers() -> int:
	var count := 0
	for n in _t.main.get_children():
		if n is SpellPickerDialog and not n.is_queued_for_deletion():
			count += 1
	return count


func test_a_second_cast_press_while_who_casts_is_open_shows_no_second_card() -> void:
	await _table(1, 1)
	assert_bool(await _t.start(_guard)).is_true()
	_t.main.solo_begin_cast(_guard)
	var card := await _prompt("Who casts?")
	assert_object(card).is_not_null()
	if card == null:
		return
	_t.main.solo_begin_cast(_guard)
	for i in 10:
		await get_tree().process_frame
	assert_int(_who_casts_cards()).override_failure_message("the second Cast press opened a second chooser").is_equal(1)
	_button_in(card, "Seer").pressed.emit()
	var picker := await _spell_picker("Seer (with Guard)")
	assert_object(picker).is_not_null()
	if picker == null:
		return
	for i in 10:
		await get_tree().process_frame
	assert_int(_who_casts_cards()).override_failure_message("a chooser card was left standing after the answer").is_equal(0)
	assert_int(_spell_pickers()).override_failure_message("the answer opened more than one spell picker").is_equal(1)


func test_answering_who_casts_after_the_chosen_caster_fell_asks_nothing_more() -> void:
	await _table(1, 1)
	assert_bool(await _t.start(_guard)).is_true()
	_t.main.solo_begin_cast(_guard)
	var card := await _prompt("Who casts?")
	assert_object(card).is_not_null()
	if card == null:
		return
	for m: ModelInstance in _seer.models:
		m.is_alive = false
	_button_in(card, "Seer").pressed.emit()
	for i in 20:
		await get_tree().process_frame
	assert_int(_spell_pickers()).override_failure_message("a spell picker opened for a caster who had fallen").is_equal(0)


@warning_ignore("unused_parameter")
func test_answering_who_casts_after_the_activation_ended_asks_nothing_more(how: String,
		test_parameters := [["ended"], ["cancelled"]]) -> void:
	await _table(1, 1)
	assert_bool(await _t.start(_guard)).is_true()
	_t.main.solo_begin_cast(_guard)
	var card := await _prompt("Who casts?")
	assert_object(card).is_not_null()
	if card == null:
		return
	if how == "ended":
		await _t.end(_guard)
	else:
		_t.main.core_activation_cancel(_guard)
	if is_instance_valid(card) and not card.is_queued_for_deletion():
		_button_in(card, "Seer").pressed.emit()
	for i in 20:
		await get_tree().process_frame
	assert_int(_spell_pickers()).override_failure_message("a spell picker opened after the activation had ended").is_equal(0)
