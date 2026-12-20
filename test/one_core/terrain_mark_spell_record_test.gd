extends GdUnitTestSuite
## Cursed Stride / Summoned Vipers (Dangerous Terrain), Aura of Pestilence / Desert Storm (Difficult Terrain), core pending epoch
## 184 (`PENDING_EPOCH_TRAY_TERRAIN_MARK`): the table lands a cast the core resolved from its own spell entry
## (`CoreActivation.land_cast_effect`). The entries are kind "utility" with nothing to record, so from 184 `cast_effect_of` adds
## the terrain once-mark the core's cast placed (`NmlCore.terrain_mark`), and the table's record carries it. Below 184: unchanged.

const TERRAIN_EPOCH := 184   # core acts.rs PENDING_EPOCH_TRAY_TERRAIN_MARK


func _record(spell_name: String, epoch: int) -> Dictionary:
	var effect := CoreActivation.cast_effect_of(spell_name, {"kind": "utility"}, epoch)
	return CoreActivation.rules_core().spell_record(SpellsRegistry.effect_fields(spell_name, effect), false, false, epoch)


func test_the_table_records_the_terrain_mark_from_the_pending_epoch() -> void:
	for row in [["Cursed Stride", "Dangerous Terrain"], ["Summoned Vipers", "Dangerous Terrain"],
			["Aura of Pestilence", "Difficult Terrain"], ["Desert Storm", "Difficult Terrain"]]:
		var rec := _record(str(row[0]), TERRAIN_EPOCH)
		assert_str(str(rec.get("grants_rule", ""))).override_failure_message(str(row[0])).is_equal(str(row[1]))
		assert_str(str(rec.get("duration", ""))).is_equal("once")
		assert_str(str(rec.get("beneficiary", "?"))).is_equal("")


func test_below_the_pending_epoch_nothing_changes() -> void:
	assert_dict(_record("Cursed Stride", TERRAIN_EPOCH - 1)).is_empty()
	assert_dict(CoreActivation.cast_effect_of("Aura of Pestilence", {"kind": "utility"}, TERRAIN_EPOCH - 1)).is_equal({"kind": "utility"})
