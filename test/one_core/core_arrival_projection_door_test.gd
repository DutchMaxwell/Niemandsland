extends GdUnitTestSuite
## D7 (M4/M5) — the arrival field door (`NmlCore.arrival_projection`, core `deployment::arrival_projection`) and the
## human arrival warning door (`NmlCore.arrival_warning`, core `deployment::arrival_warning`) against FROZEN copies of
## the table code they replace (origin/main 883b5fe69):
## - `main.gd:_solo_ambush_enemy_positions` (the per-model enemy rings of an AI Ambush arrival),
## - `solo_controller.gd:beacon_points` (the Ambush Beacon circles of a friendly arrival),
## - `main.gd:_solo_warn_ambush_proximity`'s enemy filter, beacon waiver and 12" beacon notice.
## Book text: GF v3.6 p.13 Ambush "may be deployed anywhere over 9" away from enemy units"; army books 3.6 Repel
## Ambushers "Enemy units using Ambush must be set up over 12" away from this model's unit", Ambush Beacon "Friendly
## units using Ambush may ignore distance restrictions from enemies if they are deployed within 6" of this model".

const IN := 0.0254

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _has_door(method: String) -> bool:
	return _core != null and _core.has_method(method)


## Every combination of the unit state the table packs (alive, reserve, embarked, Repel Ambushers, Ambush Beacon) with
## zero, one and two models: 96 units, each at its own spot.
func _sweep_units() -> Array:
	var out: Array = []
	var i := 0
	for alive in [true, false]:
		for reserve in [true, false]:
			for embarked in [true, false]:
				for repel_m in [0.0, 12.0 * IN]:
					for beacon_m in [0.0, 6.0 * IN, 4.0 * IN]:
						for n in [0, 1, 2]:
							var models: Array = []
							for k in n:
								models.append([Vector2(0.03 * i + 0.001 * k, -0.02 * k), 0.0125 + 0.005 * k])
							out.append({"alive": alive, "reserve": reserve, "embarked": embarked, "repel_m": repel_m,
								"beacon_m": beacon_m, "models": models})
							i += 1
	return out


## FROZEN copy of `_solo_ambush_enemy_positions` over the packed units: a unit with no alive model or held in reserve
## casts nothing; every other model rings {pos, min_dist_m = its unit's Repel, pad_m = its base radius}.
## FIX (ruling 10.12.): a unit inside a transport is not on the table and casts nothing either (`RULED_EMBARKED`).
const RULED_EMBARKED := true
static func _table_enemies(units: Array) -> Array:
	var out: Array = []
	for u: Dictionary in units:
		if not bool(u["alive"]) or bool(u["reserve"]) or (RULED_EMBARKED and bool(u["embarked"])):
			continue
		for m: Array in u["models"]:
			out.append({"pos": m[0], "min_dist_m": float(u["repel_m"]), "pad_m": float(m[1])})
	return out


## FROZEN copy of the warning's enemy filter (`get_alive_count() <= 0 or unit_in_reserve` skips).
static func _table_enemy_units(units: Array) -> Array:
	var out: Array = []
	for i in units.size():
		if bool(units[i]["alive"]) and not bool(units[i]["reserve"]) and not (RULED_EMBARKED and bool(units[i]["embarked"])):
			out.append(i)
	return out


## FROZEN copy of `beacon_points`: alive, not in reserve, a beacon ring, not inside a transport; one circle per model.
static func _table_beacons(units: Array) -> Array:
	var out: Array = []
	for i in units.size():
		var u: Dictionary = units[i]
		if not bool(u["alive"]) or bool(u["reserve"]):
			continue
		var r := float(u["beacon_m"])
		if r <= 0.0 or bool(u["embarked"]):
			continue
		for m: Array in u["models"]:
			out.append({"pos": m[0], "radius_m": r, "unit": i})
	return out


func test_the_arrival_field_door_exists() -> void:
	assert_bool(_has_door("arrival_projection")).override_failure_message("NmlCore.arrival_projection is missing").is_true()
	assert_bool(_has_door("arrival_warning")).override_failure_message("NmlCore.arrival_warning is missing").is_true()


## Parity: the door's field equals the frozen table builders on the whole state sweep (exact compare).
func test_the_field_matches_the_table_builders() -> void:
	if not _has_door("arrival_projection"):
		fail("NmlCore.arrival_projection is missing")
		return
	var units := _sweep_units()
	var got: Dictionary = _core.call("arrival_projection", units)
	var enemies: Array = got["enemies"]
	var want_e := _table_enemies(units)
	assert_int(enemies.size()).is_equal(want_e.size())
	for i in mini(enemies.size(), want_e.size()):
		assert_dict(enemies[i] as Dictionary).is_equal(want_e[i] as Dictionary)
	var units_got: Array = Array(got["enemy_units"] as PackedInt64Array)
	assert_array(units_got).is_equal(_table_enemy_units(units))
	var beacons: Array = got["beacons"]
	var want_b := _table_beacons(units)
	assert_int(beacons.size()).is_equal(want_b.size())
	for i in mini(beacons.size(), want_b.size()):
		assert_dict(beacons[i] as Dictionary).is_equal(want_b[i] as Dictionary)
	# The sweep reaches every branch: rings, beacons, and both kinds of silence.
	assert_int(want_e.size()).is_greater(0)
	assert_int(want_b.size()).is_greater(0)
	assert_dict(_core.call("arrival_projection", [])).is_equal({"enemies": [], "enemy_units": PackedInt64Array(), "beacons": []})


## FROZEN copy of the warning's decision (`_solo_warn_ambush_proximity`, origin/main 883b5fe69): no breach -> no line;
## a cover -> the waiver line; else the warning. Returns "" / "waived" / "warn" plus the breach numbers.
func _table_warning(own_in: float, enemies: Array, covered: bool) -> Array:
	var breach: Dictionary = _core.call("arrival_breach", own_in, enemies)
	if breach.is_empty():
		return [""]
	return ["waived" if covered else "warn", breach["gap_in"], breach["ring_in"], breach["repel"]]


## Parity: the warning door says what the table decided, over own rings x enemy sets x cover.
func test_the_warning_matches_the_table_decision() -> void:
	if not _has_door("arrival_warning"):
		fail("NmlCore.arrival_warning is missing")
		return
	var sets := [[], [[5.0, 0.0]], [[10.0, 12.0]], [[8.0, 0.0], [4.0, 12.0]], [[7.0, 0.0], [7.0, 0.0]], [[INF, 12.0]],
		[[2.9, 0.0]], [[9.0, 0.0]], [[11.99, 12.0], [8.99, 0.0]]]
	var n := 0
	for own_in in [1.0, 3.0, 9.0]:
		for enemies: Array in sets:
			for covered in [false, true]:
				var w: Dictionary = _core.call("arrival_warning", own_in, enemies, covered)
				var got: Array = [""] if w.is_empty() else ["waived" if bool(w["waived"]) else "warn", w["gap_in"], w["ring_in"], w["repel"]]
				assert_array(got).override_failure_message("own %s enemies %s covered %s" % [own_in, enemies, covered]) \
					.is_equal(_table_warning(own_in, enemies, covered))
				n += 1
	assert_int(n).is_equal(54)


## Parity: the core's beacon notice is the table's `not covered and dist_in <= 12` (AMBUSH_BEACON_NOTICE_IN).
func test_the_beacon_notice_matches_the_table_threshold() -> void:
	if not _has_door("beacon_reads"):
		fail("NmlCore.beacon_reads is missing")
		return
	for x_in in [0.0, 5.99, 6.0, 6.02, 7.0, 11.0, 11.999, 12.0, 12.001, 13.0, 30.0]:
		var reads: Dictionary = _core.call("beacon_reads", PackedVector2Array([Vector2(x_in * IN, 0.0)]),
			[[Vector2.ZERO, 6.0 * IN]])
		var near: Dictionary = reads["nearest"]
		var table := not bool(near["covered"]) and float(near["dist_in"]) <= 12.0
		assert_bool(near.has("notice")).override_failure_message("beacon_reads has no notice").is_true()
		assert_bool(bool(near.get("notice", false))).override_failure_message("%s\"" % x_in).is_equal(table)
