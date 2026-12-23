extends GdUnitTestSuite
## A skirmish Blast(X) spill: the owner of the unit that only the spill hits picks its casualties too
## (`wound_alloc:<attacker>:<hit unit>:blast:<k>`). Real: the main scene, the card's Activate, the radial targeting and
## click, the core's volley, the owner-choice door and the wound prompt on the table.

const INCH := 0.0254
var _t: SkirmishTable
var _asked: PackedStringArray


func before_test() -> void:
	_t = await SkirmishTable.boot(self, "H")
	_t.need_epoch(199)
	_asked = PackedStringArray()


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## P1's Blast(4) AP(2) at a two-model Squad with three Mates beside it: two hits each, the Mates save on a 6 only. The
## Mates are mixed (the first one has gear the others lack, which the automatic pick keeps to the end): their owner
## clicks that model first, so it falls only if the owner was asked.
func _spill_on_mates(sys: String, melee := false) -> void:
	var a := _t.unit(sys, 1, "Gunner", 1, 1, 10.9 if melee else 0.0, 0.0, {"name": "Mortar", "range_in": 0 if melee else 24,
		"attacks": 1, "count": 1, "rules": ["Blast(4)", "AP(2)"]})
	a.unit_properties["quality"] = 2
	var squad := _t.unit(sys, 2, "Squad", 2, 1, 12.0, 0.0)
	var mates := _t.unit(sys, 2, "Mates", 3, 1, 12.0, 3.0)
	mates.models[0].properties["equipment"] = ["Musician"]
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 1, 1])).is_true()
	assert_bool(await _t.start(a)).is_true()
	var off_batch := func(e: Dictionary) -> void:
		if str(e["text"]).begins_with("P1: "):
			SoloHarness.instant(_t.main, false)
	_t.main.battle_log.entry_added.connect(off_batch)
	var done := [false]
	var go := func() -> void:
		await _t.aim(a, squad, melee)
		done[0] = true
	go.call()
	var clicks := [0, 1]
	var until := Time.get_ticks_msec() + 40000
	while Time.get_ticks_msec() < until and not (done[0] and a.is_activated):
		for c in _t.main.find_children("*", "PromptCard", false, false):
			if str((c as PromptCard).title) == "Strike back?":
				(c as PromptCard).resolve(true)
		var whose: GameUnit = SoloHarness.wound_prompt_unit(_t.main)
		if whose != null:
			if not _asked.has(whose.get_name()):
				_asked.append(whose.get_name())
			SoloHarness.wound_pick(_t.main, whose, clicks.pop_front() if whose == mates and not clicks.is_empty() else -1)
		await get_tree().process_frame
	_t.main.battle_log.entry_added.disconnect(off_batch)
	assert_bool(_asked.has("Mates")).override_failure_message("%s: Mates' owner is asked: %s %s" % [sys, _asked, _t.lines]).is_true()
	assert_bool(mates.models[0].is_alive).override_failure_message("%s: the clicked model falls: %s" % [sys, _t.lines]).is_false()


func test_gff_the_owner_of_a_spilled_on_unit_picks(timeout := 120000) -> void:
	await _spill_on_mates("gff")


func test_aofs_the_owner_of_a_spilled_on_unit_picks(timeout := 120000) -> void:
	await _spill_on_mates("aofs")


func test_gff_a_melee_spill_asks_the_owner_too(timeout := 120000) -> void:
	await _spill_on_mates("gff", true)
