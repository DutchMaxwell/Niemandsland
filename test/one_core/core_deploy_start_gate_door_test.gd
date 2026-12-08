extends GdUnitTestSuite
## one-core-deploy D6 J3: the start gate is judged by the rules core. main._units_still_on_tray packs each unit's facts
## and asks NmlCore.deploy_start_refusal (GF / AoF Advanced 3.6.0 p.6 "Once all units have been deployed, the game
## begins"; set aside, embarked, joined or dead units never hold the start). The table's old law is frozen below as
## the witness: the core answers the same on every combination of facts.


## The table's law before this door (main._units_still_on_tray's filter), frozen as the parity witness.
static func _witness(alive: bool, attached: bool, reserve: bool, ambush: bool, embarked: bool, off_table: bool) -> bool:
	if not alive or attached or reserve or ambush or embarked:
		return false
	return off_table


static func _ask(rows: Array) -> Array:
	var got: PackedInt64Array = (ClassDB.instantiate("NmlCore") as Object).call("deploy_start_refusal", JSON.stringify(rows))
	return Array(got)


func test_the_core_answers_the_tables_old_law_on_every_combination() -> void:
	var rows: Array = []
	var want: Array = []
	for bits in range(64):
		var r: Array = []
		for k in range(6):
			r.append((bits >> k) & 1 == 1)
		rows.append(r)
		if _witness(r[0], r[1], r[2], r[3], r[4], r[5]):
			want.append(bits)
	assert_int(want.size()).override_failure_message("the witness itself holds some units").is_equal(1)
	assert_array(_ask(rows)).is_equal(want)


func test_a_unit_on_the_tray_holds_the_start_and_a_placed_one_does_not() -> void:
	var tray := [true, false, false, false, false, true]
	var down := [true, false, false, false, false, false]
	assert_array(_ask([down, tray, down])).is_equal([1])
	assert_array(_ask([down, down])).is_empty()

