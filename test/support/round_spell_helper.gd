extends RefCounted
class_name RoundSpellHelper
## Test facade for placing spell records and checking their expiry through the rules core.


## Apply a utility spell using the movement fields supplied by the core, in inches.
static func record_utility_spell(main: Node, unit: GameUnit, spell: String, fields: Dictionary) -> void:
	SoloHarness.record_spell_mod(main, unit, spell, main._solo_utility_record(fields))


static func place_mixed_records(main: Node, unit: GameUnit) -> void:
	main._solo_place_spell_tokens("Once Buff", [unit],
		{"grants_rule": "Shred", "once": true, "duration": "once", "modifier": {"advance_in": 2, "rush_in": 4}})
	main._solo_place_spell_tokens("Round Buff", [unit],
		{"grants_rule": "Poison", "once": false, "duration": "round", "modifier": {"def_mod": 1, "range_in": 6}})
	main._solo_record_spell_mod(unit, "Precision Target",
		{"modifier": {"hit_mod": 1}, "beneficiary": "attackers", "duration": "game"})


## `unit` holds a rule that `spell` lent it once.
static func place_once_grant(main: Node, unit: GameUnit, spell: String, rule: String) -> void:
	main._solo_place_spell_tokens(spell, [unit], {"grants_rule": rule, "once": true, "duration": "once"})


## A spell that gives `unit` more range once, as a cast that lands leaves it.
static func place_once_range(main: Node, unit: GameUnit, spell: String, inches: int) -> void:
	main._solo_place_spell_tokens(spell, [unit], {"modifier": {"range_in": inches}, "scope": "shooting", "once": true, "duration": "once"})


static func run_core_round_begin(main: Node, finished_first: int = -1) -> int:
	return main._solo_core_round_begin(main._solo_core_round_end(), finished_first)


static func spell_names_of(main: Node, unit: GameUnit) -> Array:
	var out: Array = []
	for rd in main._solo_spell_mods.get(unit.get_instance_id(), []):
		out.append(str((rd as Dictionary).get("spell", "")))
	return out


static func token_names_of(main: Node, unit: GameUnit) -> Array:
	var out: Array = []
	for e in main._solo_spell_tokens_active:
		if (e as Dictionary).get("unit") == unit:
			out.append(str((e as Dictionary).get("token", "")))
	return out


## Clears the spell tokens the table holds between isolated probes.
static func clear_spell_tokens(main: Node) -> void:
	main._solo_spell_tokens_active.clear()
