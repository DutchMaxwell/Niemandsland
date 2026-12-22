extends GdUnitTestSuite

const Practice := preload("res://test/support/practice_table.gd")

var p: Practice


func before_test() -> void:
	p = Practice.new()


func after_test() -> void:
	if p.table != null:
		p.close()
	p = null


func test_gf_scout_earns_the_first_marker_after_retry(timeout := 120000) -> void:
	await _play("P-GF-SCOUT")


func test_aof_scout_earns_the_first_marker_after_retry(timeout := 120000) -> void:
	await _play("P-AOF-SCOUT")


func _play(id: String) -> void:
	await p.open(self, id, true)
	var opening := p.facts.snapshot()
	assert_str(opening.placements.enemy_line.stage).is_equal("main")
	assert_bool(opening.placements.has("special")).is_false()
	assert_str(p.steps.back()).is_equal("ordinary")
	p.place("line", -18, -18)
	assert_bool(await p.press("✓ Done — close the phase")).is_true()
	var turn: Dictionary = p.facts.snapshot().placement_turn
	assert_str(turn.stage).is_equal("scout")
	assert_int(turn.slot).is_equal(1)
	var enemy: Dictionary = p.facts.snapshot().placements.enemy_special
	assert_str(enemy.stage).is_equal("scout")
	assert_int(enemy.slot).is_equal(2)
	print("%s round %d Scout, P%d placed first. P%d to place %s" % [
		id, turn.round, enemy.slot, turn.slot, p.units.special.get_name()])
	assert_array(p.steps).is_equal(["reserve", "ordinary", "order", "warning"])

	# Only the rear rim crosses the band. Even that model's centre is inside.
	p.place("special", 14, -4.0)
	var last: ModelInstance = p.units.special.models.back()
	last.node.global_position.z = -3.1 * Practice.INCH
	assert_bool(await p.press("✓ Done — close the phase")).is_true()
	var result: Dictionary = p.facts.snapshot().placements.special
	print("%s trailing base ruling %s" % [id, result.ruling])
	assert_str(result.ruling.kind).is_equal("past_edge")
	assert_bool(result.accepted).is_false()
	last.node.global_position.z = -4.0 * Practice.INCH
	await p.settle()
	assert_str(p.steps.back()).is_equal("formation")
	assert_bool(await p.press("Retry placement")).is_true()
	assert_dict(p.facts.snapshot().placement_turn).is_equal(turn)
	assert_str(p.steps.back()).is_equal("formation")
	assert_int(p.table.count("Practice retry:")).is_equal(1)

	# Only opposing Scouts are close. Stay just inside the band before a short move in round one.
	p.place("enemy_special", 14, 4)
	var radius := SoloController.model_base_radius_m(last) / Practice.INCH
	p.place("special", 14, -3.0001 - radius)
	await p.settle()
	assert_float(p.facts.snapshot().tags.special.enemy_gap_in).is_less(9.0)
	assert_str(p.steps.back()).is_equal("enemy")
	assert_bool(await p.press("✓ Done — close the phase")).is_true()
	result = p.facts.snapshot().placements.special
	assert_bool(result.accepted).is_true()
	assert_str(p.steps.back()).is_equal("scoring")
	assert_bool(p.progress.is_completed(id)).is_false()
	p.place("special", 14, -2.6)
	assert_int(await p.score(1, 2)).is_equal(1)
	assert_bool(p.progress.is_completed(id)).is_true()
	assert_int(p.table.count("Objective 3 seized by P1")).is_equal(1)
