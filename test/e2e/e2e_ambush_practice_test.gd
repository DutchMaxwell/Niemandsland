extends GdUnitTestSuite

const Practice := preload("res://test/support/practice_table.gd")
const Reserves := preload("res://test/support/reserve_facade.gd")

var p: Practice


func before_test() -> void:
	p = Practice.new()


func after_test() -> void:
	if p.table != null:
		p.close()
	p = null


func test_gf_ambush_seizes_on_the_following_round(timeout := 120000) -> void:
	await _play("P-GF-AMBUSH", false)


func test_gf_ambush_contests_on_the_following_round(timeout := 120000) -> void:
	await _play("P-GF-AMBUSH", true)


func test_aof_ambush_seizes_on_the_following_round(timeout := 120000) -> void:
	await _play("P-AOF-AMBUSH", false)


func test_aof_ambush_contests_on_the_following_round(timeout := 120000) -> void:
	await _play("P-AOF-AMBUSH", true)


func _offer(number: int) -> void:
	var main := p.table.main
	main.opr_army_manager.current_round = number
	Reserves.local_arrivals(main, number, 1, true)
	await p.settle()
	print("%s round %d offer slot %d" % [p.chapter, number, p.facts.snapshot().placement_turn.slot])


func _play(id: String, contest: bool) -> void:
	await p.open(self, id)
	assert_int(p.facts.snapshot().placement_turn.slot).is_equal(1)
	assert_str(p.steps.back()).is_equal("ordinary")
	p.place("line", -18, -18)
	assert_bool(await p.press("✓ Unit placed")).is_true()
	assert_bool(await p.press("✓ Done — close the phase")).is_true()
	assert_str(p.steps.back()).is_equal("opening")
	await _offer(1)
	assert_array(p.facts.snapshot().placement_turn.ready).is_empty()
	assert_str(p.steps.back()).is_equal("opening")
	assert_int(await p.score(1, 2)).is_equal(0)
	assert_str(p.steps.back()).is_equal("offer")
	await _offer(2)
	var ready: Array = p.facts.snapshot().placement_turn.ready
	assert_array(ready).is_equal([str(p.units.special.get_instance_id())])
	assert_str(p.steps.back()).is_equal("warning")
	assert_bool(await p.press("None this round — keep waiting")).is_true()
	# The opposing arrival may still be playing its explanation. Wait for the phase to close.
	for i in 200:
		if p.facts.snapshot().placement_turn.slot == 0:
			break
		await p.settle()
	assert_int(p.facts.snapshot().placement_turn.slot).is_zero()
	assert_bool(p.facts.snapshot().placements.has("special")).is_false()
	p.place("enemy_special", -18, 8)
	assert_int(await p.score(2, 2)).is_equal(0)
	assert_str(p.steps.back()).is_equal("warning")
	await _offer(3)
	var offer: Dictionary = p.facts.snapshot().placement_turn
	assert_array(offer.ready).is_equal(ready)
	# An extra Scout guards Objective 3. GF and AoF Core Rules 3.6.1 p.2 Ambush.
	var guard := p.table.unit(id.split("-")[1].to_lower(), 2, "Guard", 1, 1, 14, 8, {}, ["Scout"])
	p.place("enemy_line", 16.3, 8.2)
	var radii := (SoloController.model_base_radius_m(guard.models[0]) +
			SoloController.model_base_radius_m(p.units.special.models[0])) / Practice.INCH
	for gap: float in [8.9999, 9.0001]:
		guard.models[0].node.global_position = Vector3(14, 0, -2.7 + gap + radii) * Practice.INCH
		p.place("special", 14, -2.7)
		assert_bool(await p.press("✓ Unit placed")).is_true()
		var result: Dictionary = p.facts.snapshot().placements.get("special", {})
		print("%s at %.4f inches from Scout, ruling %s" % [p.units.special.get_name(), gap, result])
		if gap < 9:
			assert_bool(result.get("accepted", true)).is_false()
			assert_bool(result.ruling.waived).is_false()
			assert_float(result.ruling.gap_in).is_equal_approx(gap, 0.00001)
			assert_str(p.steps.back()).is_equal("landing")
			assert_bool(await p.press("Retry placement")).is_true()
			assert_dict(p.facts.snapshot().placement_turn).is_equal(offer)
			assert_str(p.steps.back()).is_equal("landing")
		else:
			assert_bool(result.get("accepted", false)).is_true()
	assert_str(p.steps.back()).is_equal("arrival")
	assert_int(p.facts.snapshot().tags.special.arrival_round).is_equal(3)
	assert_int(p.table.count("Practice retry:")).is_equal(1)
	if contest:
		p.place("enemy_line", 16.3, 2.2)
	assert_int(await p.score(3, 2)).is_equal(2 if contest else 0)
	assert_str(p.steps.back()).is_equal("contest" if contest else "later")
	assert_bool(p.progress.is_completed(id)).is_false()
	assert_int(await p.score(4, 2)).is_equal(0 if contest else 1)
	assert_bool(p.progress.is_completed(id)).is_true()
	var marker_log := p.table.lines.filter(func(line: String): return line.begins_with("Objective 3"))
	print("Ambush outcome ", marker_log)
	assert_int(p.table.count("⚠ %s stands 9.0" % p.units.special.get_name())).is_equal(1)
	assert_str(" ".join(marker_log)).contains("%s arrived from Ambush this round and cannot seize or contest" % p.units.special.get_name())
	assert_int(p.table.count("Objective 3 contested" if contest else "Objective 3 seized by P1")).is_equal(1)
