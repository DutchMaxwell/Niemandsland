extends GdUnitTestSuite
## RegimentFormation: ranks-and-files layout for Age of Fantasy: Regiments.
## Pure/static — no nodes, no network. See docs notes in regiment_formation.gd.

const CELL := 0.025  # 25mm square base


func _uniform(n: int) -> Array:
	var fps: Array = []
	for i in range(n):
		fps.append(Vector2(CELL, CELL))
	return fps


# ===== default_frontage =====


func test_default_frontage_follows_convention() -> void:
	assert_int(RegimentFormation.default_frontage(1)).is_equal(1)
	assert_int(RegimentFormation.default_frontage(5)).is_equal(5)
	assert_int(RegimentFormation.default_frontage(10)).is_equal(5)
	assert_int(RegimentFormation.default_frontage(3)).is_equal(3)
	assert_int(RegimentFormation.default_frontage(6)).is_equal(3)
	# 7 is neither /5 nor /3 -> capped at 5
	assert_int(RegimentFormation.default_frontage(7)).is_equal(5)


# ===== rank_count =====


func test_rank_count() -> void:
	assert_int(RegimentFormation.rank_count(10, 5)).is_equal(2)
	assert_int(RegimentFormation.rank_count(8, 5)).is_equal(2)
	assert_int(RegimentFormation.rank_count(5, 5)).is_equal(1)
	assert_int(RegimentFormation.rank_count(1, 1)).is_equal(1)


# ===== local_offsets =====


func test_ten_models_at_frontage_five_form_two_full_ranks() -> void:
	var offs := RegimentFormation.local_offsets(_uniform(10), 5)
	assert_int(offs.size()).is_equal(10)
	# Front rank (index 0) toward +Z, rear rank (-Z); two ranks => +/- half a cell.
	assert_float(offs[0].z).is_equal_approx(CELL / 2.0, 0.0001)
	assert_float(offs[5].z).is_equal_approx(-CELL / 2.0, 0.0001)
	# 5-wide centred: columns at -2..+2 cells.
	assert_float(offs[0].x).is_equal_approx(-2.0 * CELL, 0.0001)
	assert_float(offs[2].x).is_equal_approx(0.0, 0.0001)
	assert_float(offs[4].x).is_equal_approx(2.0 * CELL, 0.0001)
	# File alignment: model 5 sits directly behind model 0.
	assert_float(offs[5].x).is_equal_approx(offs[0].x, 0.0001)


func test_short_last_rank_follows_rg_01c() -> void:
	# RG-01c: a short last rank stands in the files of the full ranks, centred on
	# the frontage and shifted half a file toward the unit's own left (+x) when
	# that centre falls between two files.
	var seven := RegimentFormation.local_offsets(_uniform(7), 5)
	assert_float(seven[5].x).is_equal_approx(0.0, 0.0001)
	assert_float(seven[6].x).is_equal_approx(1.0 * CELL, 0.0001)
	for i in range(5):
		assert_float(seven[i].x).is_equal_approx(float(i - 2) * CELL, 0.0001)
	var eight := RegimentFormation.local_offsets(_uniform(8), 5)
	assert_float(eight[5].x).is_equal_approx(-1.0 * CELL, 0.0001)
	assert_float(eight[6].x).is_equal_approx(0.0, 0.0001)
	assert_float(eight[7].x).is_equal_approx(1.0 * CELL, 0.0001)
	var six := RegimentFormation.local_offsets(_uniform(6), 5)
	assert_float(six[5].x).is_equal_approx(0.0, 0.0001)


func test_rerank_after_casualties_is_relayout() -> void:
	# Removing 2 from a 10-block (re-lay 8) shrinks the rear rank to 3.
	var offs := RegimentFormation.local_offsets(_uniform(8), 5)
	assert_int(offs.size()).is_equal(8)
	assert_int(RegimentFormation.rank_count(8, 5)).is_equal(2)


func test_single_large_model_is_one_block() -> void:
	var offs := RegimentFormation.local_offsets(_uniform(1), 1)
	assert_int(offs.size()).is_equal(1)
	assert_vector(offs[0]).is_equal(Vector3.ZERO)


func test_empty_returns_empty() -> void:
	assert_int(RegimentFormation.local_offsets([], 5).size()).is_equal(0)


func test_layout_matches_the_core_door_bit_for_bit() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	(
		assert_bool(core.has_method("regiment_slot_offsets"))
		. override_failure_message("NmlCore has no regiment_slot_offsets")
		. is_true()
	)
	for n in [1, 3, 5, 6, 7, 8, 10, 20]:
		var fps: Array = []
		for i in range(n):
			fps.append(Vector2(0.025, 0.032) if i == 1 else Vector2(CELL, CELL))
		var frontage := RegimentFormation.default_frontage(n)
		var packed := PackedVector2Array(fps)
		var door: PackedVector2Array = core.call("regiment_slot_offsets", packed, frontage)
		var offs := RegimentFormation.local_offsets(fps, frontage)
		assert_int(offs.size()).is_equal(n)
		for i in range(n):
			(
				assert_bool(
					(offs[i] as Vector3).x == door[i].x and (offs[i] as Vector3).z == door[i].y
				)
				. override_failure_message("n = %d slot %d differs from the core door" % [n, i])
				. is_true()
			)


func test_start_models_keeps_the_front_rank_slot() -> void:
	var full := RegimentFormation.local_offsets(_uniform(10), 5)
	var five := RegimentFormation.local_offsets(_uniform(5), 5, 10)
	assert_int(five.size()).is_equal(5)
	for i in range(5):
		assert_vector(five[i]).is_equal(full[i])
	assert_float(five[0].z).is_equal_approx(CELL / 2.0, 0.0001)


func test_start_models_reforms_the_short_last_rank_by_rg_01c() -> void:
	var eight := RegimentFormation.local_offsets(_uniform(8), 5, 10)
	assert_float(eight[5].x).is_equal_approx(-CELL, 0.0001)
	assert_float(eight[6].x).is_equal_approx(0.0, 0.0001)
	assert_float(eight[7].x).is_equal_approx(CELL, 0.0001)
	assert_float(eight[5].z).is_equal_approx(-CELL / 2.0, 0.0001)
	assert_float(eight[0].z).is_equal_approx(CELL / 2.0, 0.0001)

	var seven := RegimentFormation.local_offsets(_uniform(7), 5, 10)
	assert_float(seven[5].x).is_equal_approx(0.0, 0.0001)
	assert_float(seven[6].x).is_equal_approx(CELL, 0.0001)
	assert_float(seven[5].z).is_equal_approx(-CELL / 2.0, 0.0001)
	assert_float(seven[0].z).is_equal_approx(CELL / 2.0, 0.0001)

	var three := RegimentFormation.local_offsets(_uniform(3), 5, 10)
	assert_float(three[0].x).is_equal_approx(-CELL, 0.0001)
	assert_float(three[1].x).is_equal_approx(0.0, 0.0001)
	assert_float(three[2].x).is_equal_approx(CELL, 0.0001)
	for i in range(3):
		assert_float(three[i].z).is_equal_approx(CELL / 2.0, 0.0001)

	var five := RegimentFormation.local_offsets(_uniform(5), 5, 10)
	for i in range(5):
		assert_float(five[i].x).is_equal_approx(float(i - 2) * CELL, 0.0001)
		assert_float(five[i].z).is_equal_approx(CELL / 2.0, 0.0001)


# ===== next_frontage (cycle) =====


func test_next_frontage_cycles_widest_to_narrowest() -> void:
	# 10-model unit: 5 -> 4 -> 3 -> 2 -> 1 -> 5 (wrap).
	assert_int(RegimentFormation.next_frontage(5, 10)).is_equal(4)
	assert_int(RegimentFormation.next_frontage(4, 10)).is_equal(3)
	assert_int(RegimentFormation.next_frontage(3, 10)).is_equal(2)
	assert_int(RegimentFormation.next_frontage(2, 10)).is_equal(1)
	assert_int(RegimentFormation.next_frontage(1, 10)).is_equal(5)


func test_next_frontage_skips_widths_wider_than_live_count() -> void:
	# 3-model remnant: only 3, 2, 1 fit (5/4 skipped). Cycle: 3 -> 2 -> 1 -> 3.
	assert_int(RegimentFormation.next_frontage(3, 3)).is_equal(2)
	assert_int(RegimentFormation.next_frontage(2, 3)).is_equal(1)
	assert_int(RegimentFormation.next_frontage(1, 3)).is_equal(3)


func test_next_frontage_single_model_returns_unchanged() -> void:
	# A lone model can only form 1-wide — nothing to cycle to.
	assert_int(RegimentFormation.next_frontage(1, 1)).is_equal(1)


func test_next_frontage_two_models_cycles_one_and_two() -> void:
	# 2-model unit: 2 -> 1 -> 2.
	assert_int(RegimentFormation.next_frontage(2, 2)).is_equal(1)
	assert_int(RegimentFormation.next_frontage(1, 2)).is_equal(2)


func test_next_frontage_unknown_current_falls_to_widest() -> void:
	# A custom 6-wide frontage (outside the 5..1 cycle) restarts at the widest that fits.
	assert_int(RegimentFormation.next_frontage(6, 10)).is_equal(5)
	assert_int(RegimentFormation.next_frontage(7, 3)).is_equal(3)
