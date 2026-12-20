extends GdUnitTestSuite
## GF v3.6.1 DAO Union, Coordinated Aggression / AoF v3.6.1 Dragon Empire, Ancestral Guidance: the table lands a cast the core
## resolved from its own spell entry (`CoreActivation.land_cast_effect`). Both entries are kind "utility" with nothing to record,
## so from the core's pending epoch 170 `cast_effect_of` adds the attackers-side once-record the core's cast placed, and the
## table's record (`spell_record`, what the next capture hands the core) carries it. Below 170 and for any other spell: unchanged.
## RED: `cast_effect_of` returning the entry's effect -> the table writes no record and the next core volley reads no mark.

const MARKED_EPOCH := 170   # core acts.rs EPOCH_170_MARKED_TARGET_SPELLS


func _record(spell_name: String, epoch: int) -> Dictionary:
	var effect := CoreActivation.cast_effect_of(spell_name, {"kind": "utility"}, epoch)
	return CoreActivation.rules_core().spell_record(SpellsRegistry.effect_fields(spell_name, effect), false, false, epoch)


func test_the_table_records_the_mark_from_the_pending_epoch() -> void:
	var live := AiActRecorder.rules_epoch
	var ca := _record("Coordinated Aggression", live)
	assert_str(str(ca.get("grants_rule", ""))).is_equal("AP(+1) when shooting")
	assert_str(str(ca.get("beneficiary", ""))).is_equal("attackers")
	assert_str(str(ca.get("duration", ""))).is_equal("once")
	assert_str(str(ca.get("scope", ""))).is_equal("shooting")
	assert_str(str(_record("Ancestral Guidance", live).get("grants_rule", ""))).is_equal("Indirect weapons")


func test_below_the_pending_epoch_and_for_other_spells_nothing_changes() -> void:
	assert_dict(_record("Coordinated Aggression", MARKED_EPOCH - 1)).is_empty()
	assert_dict(_record("Ancestral Guidance", MARKED_EPOCH - 1)).is_empty()
	assert_dict(CoreActivation.cast_effect_of("Psy-Empowerment", {"kind": "utility"}, MARKED_EPOCH)).is_equal({"kind": "utility"})


## Berserker Frenzy (core `PENDING_EPOCH_GFF_MELEE_MARK`): the bridge hands the table each mark's own scope, so the record the
## table writes is read and spent by the attack the core's cast meant: melee for the melee mark, shooting for the others.
func test_the_bridge_hands_each_mark_its_own_scope() -> void:
	var core := CoreActivation.rules_core()
	assert_str(str(core.marked_target_scope("AP(+1) in melee against"))).is_equal("melee")
	assert_str(str(core.marked_target_scope("AP(+1) when shooting"))).is_equal("shooting")
	assert_str(str(core.marked_target_scope("Indirect weapons"))).is_equal("shooting")


## Berserker Frenzy (GF: Firefight v3.6.1 Berserker Clans): from the core's pending epoch 182 the table writes the core's melee mark,
## an attackers-side once-record in melee scope; one below, and for AoF: Skirmish's Furious Frenzy, nothing changes.
func test_berserker_frenzy_record_is_melee_once() -> void:
	var gate := 182   # core acts.rs PENDING_EPOCH_GFF_MELEE_MARK
	var bf := _record("Berserker Frenzy", gate)
	assert_str(str(bf.get("grants_rule", ""))).is_equal("AP(+1) in melee against")
	assert_str(str(bf.get("scope", ""))).is_equal("melee")
	assert_str(str(bf.get("beneficiary", ""))).is_equal("attackers")
	assert_str(str(bf.get("duration", ""))).is_equal("once")
	assert_dict(_record("Berserker Frenzy", gate - 1)).is_empty()
	assert_dict(CoreActivation.cast_effect_of("Furious Frenzy", {"kind": "utility"}, gate)).is_equal({"kind": "utility"})
