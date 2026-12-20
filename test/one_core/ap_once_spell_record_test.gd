extends GdUnitTestSuite
## Corrode Weapons, Elemental Form, Psy-Emowerment (core pending epoch 186, `PENDING_EPOCH_TRAY_AP_ONCE`): the table lands a cast
## the core resolved from its own spell entry (`CoreActivation.land_cast_effect`). The entries are kind "utility" with nothing
## to record, so from 186 `cast_effect_of` adds the own-weapon AP once-record, its number from the core
## (`NmlCore.utility_ap_once`), and the table's record (`spell_record`, what the next capture hands the core) carries `ap_mod`.
## Below 186 nothing changes, and a record without AP keeps its old keys (no `ap_mod`), so held records still compare equal.

const AP_ONCE_EPOCH := 186   # core acts.rs PENDING_EPOCH_TRAY_AP_ONCE


func _record(spell_name: String, epoch: int) -> Dictionary:
	var effect := CoreActivation.cast_effect_of(spell_name, {"kind": "utility"}, epoch)
	return CoreActivation.rules_core().spell_record(SpellsRegistry.effect_fields(spell_name, effect), false, false, epoch)


func test_the_table_records_the_ap_once_from_the_pending_epoch() -> void:
	for row in [["Corrode Weapons", -1, "shooting"], ["Elemental Form", 1, "melee"], ["Psy-Emowerment", 1, ""]]:
		var rec := _record(str(row[0]), AP_ONCE_EPOCH)
		assert_int(int(rec.get("ap_mod", 0))).override_failure_message(str(row[0])).is_equal(int(row[1]))
		assert_str(str(rec.get("scope", "?"))).is_equal(str(row[2]))
		assert_str(str(rec.get("duration", ""))).is_equal("once")
		assert_str(str(rec.get("beneficiary", "?"))).is_equal("")


func test_below_the_pending_epoch_and_for_other_records_nothing_changes() -> void:
	assert_dict(_record("Corrode Weapons", AP_ONCE_EPOCH - 1)).is_empty()
	assert_dict(CoreActivation.cast_effect_of("Elemental Form", {"kind": "utility"}, AP_ONCE_EPOCH - 1)).is_equal({"kind": "utility"})
	var buff := SpellsRegistry.effect_fields("Some Buff", {"kind": "buff", "modifier": {"hit_mod": 1}})
	assert_bool(buff.has("ap_mod")).is_false()
	assert_bool(CoreActivation.rules_core().spell_record(buff, false, false, AP_ONCE_EPOCH).has("ap_mod")).is_false()
