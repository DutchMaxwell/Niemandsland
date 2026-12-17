extends GdUnitTestSuite
## BattleSim.capture's line-of-sight cache: one decision takes several snapshots, mostly of an unchanged board, and
## each used to ask the sight check again for every opposing pair. The answers now survive across snapshots while
## nothing the check reads has changed: every unit's standing models (place, facing, base), reserve state, joins,
## the rules epoch and the caller's environment key (the wired checkers and the terrain revision). Other units'
## bases block sight (GF/AoF v3.5.1 p.5), so a moved model invalidates EVERY pair, not only its own unit's.

const IN2M := 0.0254

var _calls := 0


func before_test() -> void:
	_calls = 0


func _unit(pid: int, positions: Array, uid: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": []}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	return u


func _army(units: Array) -> OPRArmyManager:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var gu := {}
	for u in units:
		gu[(u as GameUnit).unit_id] = u
	army.game_units = gu
	return army


func _los(_u: GameUnit, t: GameUnit) -> bool:
	_calls += 1
	return t.unit_id != "C"


func _snap(army: OPRArmyManager, env: Variant) -> Dictionary:
	return BattleSim.capture(army, Callable(), Callable(), 1, 4, Callable(), _los, Callable(), 0, env)


## A (P1) against B and C (P2): four opposing pairs per snapshot.
func _board() -> OPRArmyManager:
	return _army([_unit(1, [Vector3.ZERO], "A"), _unit(2, [Vector3(10.0 * IN2M, 0, 0)], "B"),
		_unit(2, [Vector3(20.0 * IN2M, 0, 0), Vector3(21.0 * IN2M, 0, 0)], "C")])


func test_an_unchanged_board_asks_each_pair_once() -> void:
	var army := _board()
	var env := ["terrain", 1]
	var first := _snap(army, env)
	assert_int(_calls).is_equal(4)
	var second := _snap(army, env)
	assert_int(_calls).override_failure_message("the second snapshot of an unchanged board asked the sight check again") \
		.is_equal(4)
	assert_that((second["units"]["A"] as Dictionary)["los"]).is_equal({"B": true, "C": false})
	assert_that((second["units"]["C"] as Dictionary)["los"]).is_equal((first["units"]["C"] as Dictionary)["los"])
	# a snapshot is a copy: editing its matrix never poisons the next one
	((second["units"]["A"] as Dictionary)["los"] as Dictionary)["C"] = true
	assert_that((_snap(army, env)["units"]["A"] as Dictionary)["los"]).is_equal({"B": true, "C": false})


func test_a_moved_model_asks_every_pair_again() -> void:
	var army := _board()
	var env := ["terrain", 1]
	_snap(army, env)
	# C's second model steps aside: its base may now block or free the A-B line too
	var c: GameUnit = army.game_units["C"]
	c.models[1].node.global_position = Vector3(21.0 * IN2M, 0, 3.0 * IN2M)
	_snap(army, env)
	assert_int(_calls).override_failure_message("a moved model must invalidate every pair (bases block sight)") \
		.is_equal(8)


func test_a_turn_or_a_death_asks_again() -> void:
	var army := _board()
	var env := ["terrain", 1]
	_snap(army, env)
	var b: GameUnit = army.game_units["B"]
	b.models[0].node.rotation.y = 1.0   # facing is part of the sight row
	_snap(army, env)
	assert_int(_calls).is_equal(8)
	(army.game_units["C"] as GameUnit).models[1].is_alive = false
	_snap(army, env)
	assert_int(_calls).is_equal(12)


func test_a_new_environment_key_asks_again() -> void:
	var army := _board()
	_snap(army, ["terrain", 1])
	_snap(army, ["terrain", 2])   # the terrain changed under the same units
	assert_int(_calls).is_equal(8)


func test_no_environment_key_keeps_asking_every_snapshot() -> void:
	var army := _board()
	_snap(army, null)
	_snap(army, null)
	assert_int(_calls).override_failure_message("without an environment key nothing may be cached").is_equal(8)
