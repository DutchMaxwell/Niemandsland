extends GdUnitTestSuite
## GF / AoF army books 3.6.1: a spell lends a rule in its own right. A unit that also has that rule from an aura keeps it
## when the aura's bearer falls, for as long as the spell stands. Units from the real list import, the spell cast through the
## table's casting door.
##
## Real book pairs (a spell and an aura in one book): Blessed Sisters and Volcanic Dwarves. No GF or AoF book holds both for
## Stealth, so those two rows join the book's spell with a made-up Hero's aura.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const PAIRS := [["gf", "blessed_sisters", "Holy Rage", "Piercing Marksman"],
	["aof", "volcanic_dwarves", "Seismic Shift", "Grounded Protection"],
	["gf", "dark_elf_raiders", "Fade in the Dark", "Stealth"],
	["aof", "deep_sea_elves", "High Tide", "Stealth"]]

var _t: SkirmishTable
var _epoch0 := 0
var _squad: GameUnit
var _chief: GameUnit
var _seer: GameUnit
var _rule := ""
var _system := ""
var _faction := ""
var _spell := ""


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests


func _entry(id: String, size: int, rules: Array) -> Dictionary:
	var weapon := {"name": "Rifle", "type": "ArmyBookWeapon", "range": 24, "attacks": 1, "count": size, "specialRules": [],
		"label": "Rifle"}
	var typed := rules.map(func(text: String) -> Dictionary:
		if not text.contains("("):
			return {"name": text, "label": text}
		return {"name": text.get_slice("(", 0), "rating": int(text.get_slice("(", 1)), "label": text})
	return {"id": id, "selectionId": id + "-0", "name": id, "customName": "", "size": size, "cost": 50, "quality": 4,
		"defense": 4, "bases": {"round": "32", "square": "25"}, "rules": typed, "items": [], "weapons": [weapon],
		"loadout": [weapon], "upgrades": [], "combined": false, "armyId": "synthetic", "selectedUpgrades": []}


## A "Squad" of three with a "Chief" joined who prints the aura of `pair`'s rule, and a lone "Seer" who casts its spell.
func _table(pair: Array, epoch := 199) -> void:
	_system = pair[0]
	_faction = pair[1]
	_spell = pair[2]
	_rule = pair[3]
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(epoch)
	var chief := _entry("Chief", 1, ["Hero", _rule + " Aura"])
	chief["joinToUnit"] = "Squad-0"
	var path := "user://spell_beside_aura_list.json"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify({"id": "beside", "name": "Beside", "gameSystem": _system, "forceOrg": false,
		"pointsLimit": 500, "listPoints": 500, "modelCount": 5, "activationCount": 2, "specialRules": [], "forceOrgErrors": [],
		"units": [_entry("Squad", 3, []), chief, _entry("Seer", 1, ["Hero", "Caster(3)", "Tough(3)"])]}))
	file.close()
	await _t.import_list(path, 1)
	for u: GameUnit in _t.main.opr_army_manager.game_units.values():
		u.unit_properties["faction_folder"] = _faction
		if u.get_name().begins_with("Squad"):
			_squad = u
		elif u.get_name().begins_with("Chief"):
			_chief = u
		else:
			_seer = u
	for i in _squad.models.size():
		(_squad.models[i] as ModelInstance).node.global_position = Vector3(-6.0 * INCH, 0.0, (2.0 * i) * INCH)
	(_chief.models[0] as ModelInstance).node.global_position = Vector3(-6.0 * INCH, 0.0, -2.0 * INCH)
	(_seer.models[0] as ModelInstance).node.global_position = Vector3(0.0, 0.0, 0.0)
	assert_bool(_has()).override_failure_message("the import gave the squad no %s from the aura: %s" % [
		_rule, _squad.get_special_rules()]).is_true()


## The table's answer to "does the squad have it": the rule list every reader takes, and the rule check.
func _has(u: GameUnit = null) -> bool:
	var unit := u if u != null else _squad
	var listed := AuraPicks.live_rules(unit, unit.get_special_rules()).any(
		func(r: Variant) -> bool: return GameUnit.rule_name_matches(str(r), _rule))
	assert_bool(RulesRegistry.unit_rule_active(unit, _rule) == listed or not RulesRegistry.has_primitive(
		_system, _faction, _rule)).override_failure_message("rule check and rule list disagree on %s" % _rule).is_true()
	return listed


func _cast() -> void:
	assert_bool(await _t.start(_seer)).override_failure_message("\n".join(_t.lines)).is_true()
	assert_bool(SkirmishTable.next_dice(_t.main, [6])).is_true()
	var spell: Dictionary = SpellsRegistry.entry_for(_system, _faction, _spell).duplicate(true)
	assert_bool(spell.is_empty()).is_false()
	var done := [false]
	var run := func() -> void:
		await SoloHarness.cast(_t.main, _seer, spell, [_squad], _seer)
		done[0] = true
	run.call()
	while not done[0]:
		for n in _t.main.get_children():
			if n is InterferenceDialog and not n.is_queued_for_deletion():
				for c in n.get_children():
					if c is PromptCard:
						(c as PromptCard).resolve(0)
		await _t.main.get_tree().process_frame
	assert_int(_records().size()).override_failure_message("the cast left no record:\n" + "\n".join(_t.lines)).is_greater(0)


func _records() -> Array:
	return _t.main._solo_spell_mods.get(_squad.get_instance_id(), [])


## The spell's record leaves the squad the way a consumed or expired one does.
func _spell_ends(at := 0) -> void:
	_t.main._solo_spend_records(_squad, [_records()[at]])


func _bearer_falls() -> void:
	_t.main.radial_menu_controller._kill_loose_to_tray(_chief.models[0], _chief)
	await E2EBoot.settle(get_tree())
	assert_int(_chief.get_alive_count()).is_equal(0)


func _bearer_returns() -> void:
	_t.main.radial_menu_controller.card_revive(_chief)
	await E2EBoot.settle(get_tree())
	assert_int(_chief.get_alive_count()).is_equal(1)


## Rule names on the squad's card that read as the rule.
func _card_names() -> Array:
	return (_t.main.unit_dock._card_data(_squad)["rules_list"] as Array).filter(
		func(n: Variant) -> bool: return GameUnit.rule_name_matches(str(n), _rule))


func test_the_spell_keeps_the_rule_when_the_bearer_falls(row: int, test_parameters := [[0], [1], [2], [3]]) -> void:
	await _table(PAIRS[row])
	await _cast()
	assert_bool(_has()).is_true()
	await _bearer_falls()
	assert_bool(_has()).override_failure_message("the spell stands, %s is gone: %s" % [_rule, _squad.get_special_rules()]) \
		.is_true()
	assert_array(_card_names()).override_failure_message("card: %s" % [_card_names()]).is_equal([_rule + " (spell)"])


func test_the_spell_ends_when_only_its_mark_is_left(row: int, test_parameters := [[0], [1], [2], [3]]) -> void:
	await _table(PAIRS[row])
	await _cast()
	await _bearer_falls()
	assert_array(_card_names()).is_equal([_rule + " (spell)"])
	_spell_ends()
	assert_bool(_has()).override_failure_message("the spell ended: %s" % [_squad.get_special_rules()]).is_false()
	assert_array(_card_names()).override_failure_message("card: %s" % [_card_names()]).is_empty()


## The other way round: the spell is cast while the bearer is down, then he comes back.
func test_spell_first_then_the_aura(row: int, test_parameters := [[0], [1]]) -> void:
	await _table(PAIRS[row])
	await _bearer_falls()
	assert_bool(_has()).is_false()
	await _cast()
	assert_bool(_has()).is_true()
	await _bearer_returns()
	assert_bool(_has()).is_true()
	assert_array(_card_names()).override_failure_message("mark written first, bearer back: %s" % [_card_names()]).is_equal([_rule])
	await _bearer_falls()
	assert_bool(_has()).is_true()


func test_the_spell_ends_while_the_aura_stands(row: int, test_parameters := [[0], [1], [2], [3]]) -> void:
	await _table(PAIRS[row])
	await _cast()
	assert_array(_card_names()).override_failure_message("card while both stand: %s" % [_card_names()]).is_equal([_rule])
	_spell_ends()
	assert_bool(_has()).override_failure_message("the aura stands: %s" % [_squad.get_special_rules()]).is_true()
	assert_int(_card_names().size()).is_equal(1)
	await _bearer_falls()
	assert_bool(_has()).override_failure_message("both ended: %s" % [_squad.get_special_rules()]).is_false()


func test_two_spells_of_one_rule(row: int, test_parameters := [[0], [1]]) -> void:
	await _table(PAIRS[row])
	await _cast()
	var second: Dictionary = (SpellsRegistry.entry_for(_system, _faction, _spell) as Dictionary).get("effect", {})
	_t.main._solo_record_spell_mod(_squad, "Second " + _spell, second)
	assert_int(_records().size()).is_equal(2)
	await _bearer_falls()
	assert_bool(_has()).is_true()
	_spell_ends()
	assert_bool(_has()).override_failure_message("one spell still stands: %s" % [_squad.get_special_rules()]).is_true()
	_spell_ends()
	assert_bool(_has()).override_failure_message("both spells ended: %s" % [_squad.get_special_rules()]).is_false()


func test_save_and_load_between_cast_and_fall(row: int, test_parameters := [[0], [1]]) -> void:
	await _table(PAIRS[row])
	await _cast()
	var sm = _t.main.save_manager
	var state: Dictionary = JSON.parse_string(JSON.stringify(sm._serialize_game_state()))
	var wire := {}
	for u: GameUnit in [_squad, _chief]:
		wire[u] = JSON.parse_string(JSON.stringify(u.to_dict()))
	_t.main._solo_spell_mods.clear()
	_t.main._solo_spell_tokens_active.clear()
	var units := {}
	for u: GameUnit in wire:
		var nu := GameUnit.from_dict(wire[u])
		_t.main.opr_army_manager.game_units[nu.unit_id] = nu
		units[u] = nu
	sm._deserialize_game_state(state)
	sm._restore_hero_attachments_after_load()
	_t.main._on_load_completed(0)
	_squad = units[_squad]
	_chief = units[_chief]
	assert_bool(_has()).is_true()
	for m: ModelInstance in _chief.models:
		m.is_alive = false
		m.wounds_current = 0
	assert_bool(_has()).override_failure_message("after the load: %s" % [_squad.get_special_rules()]).is_true()


## The guest takes the records off the wire and writes its own list: it must be the host's.
func test_the_guests_list_is_the_hosts(row: int, test_parameters := [[0], [1]]) -> void:
	await _table(PAIRS[row])
	await _cast()
	var hosts: Array = _squad.get_special_rules().duplicate()
	var wire: Array = JSON.parse_string(JSON.stringify(_records()))
	_t.main._on_remote_spell_mods_updated(_squad, wire)
	assert_array(_squad.get_special_rules()).is_equal(hosts)
	await _bearer_falls()
	assert_bool(_has()).override_failure_message("guest: %s" % [_squad.get_special_rules()]).is_true()


## A game stamped before this reads as it did: no mark beside the aura's own name.
func test_epoch_198_writes_no_mark(row: int, test_parameters := [[0], [1]]) -> void:
	await _table(PAIRS[row], 198)
	var before: Array = _squad.get_special_rules().duplicate()
	await _cast()
	assert_array(_squad.get_special_rules()).is_equal(before)
