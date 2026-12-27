extends GdUnitTestSuite
## Each model of a unit with a joined Hero moves by its own rules (GF / AoF Core Rules v3.6.1 p. 2, Hero;
## `openspec/changes/joined-model-movement`): how far the core lets a player draw the squad and the Hero.
## Real: game units joined and given their auras as the import does it, the table's capture with the distances it measures for
## each of them, the NmlCore extension. Constructed: a squad of two plain models, its Hero, one enemy far off.

const IN2M := 0.0254
const EPOCH := 248

var _epoch: int


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch


func _unit(system: String, book: String, player: int, uid: String, at: Array, rules: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": player, "name": uid, "quality": 4, "defense": 4, "special_rules": rules.duplicate(),
		"game_system": system, "faction_folder": book}
	for p: Vector3 in at:
		var m := ModelInstance.new()
		m.is_alive = true
		m.unit = u
		m.node = auto_free(Node3D.new())
		add_child(m.node)
		m.node.global_position = p * IN2M
		u.models.append(m)
	return u


## `[squad's Advance, its Rush, the Hero's Advance, his Rush]`: the furthest whole inch a player may draw them. `alone`: the
## squad has fallen, so only the Hero is drawn.
func _drawn(system: String, book: String, squad: Array, hero: Array, epoch := EPOCH, alone := false) -> Array:
	AiActRecorder.rules_epoch = epoch
	var a := _unit(system, book, 1, "Squad", [Vector3.ZERO, Vector3(0, 0, 2)], squad)
	var ah := _unit(system, book, 1, "Hero", [Vector3(0, 0, 4)], ["Hero"] + hero)
	var foe := _unit(system, book, 2, "Foe", [Vector3(0, 0, -40)], [])
	EquipmentDistributor.attach_hero_to_unit(ah, a)
	OPRArmyManager.expand_auras_of([a], {a: a})
	if alone:
		for m: ModelInstance in a.models:
			m.is_alive = false
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"Squad": a, "Hero": ah, "Foe": foe}
	var state := BattleSim.capture(army, func() -> Array: return [], func(_i: int) -> int: return 0, 1, 4)
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_bool(core.set_game_header(AiActRecorder._header_line(state, Callable()))).override_failure_message(str(core.last_error())).is_true()
	var h: int = core.capture_plain(BattleSim.state_to_plain(state))
	assert_int(h).override_failure_message(str(core.last_error())).is_not_equal(0)
	var out: Array = []
	for who: GameUnit in ([ah] if alone else [a, ah]) as Array[GameUnit]:
		for mode in [1, 2]:
			var far := 0
			for inches in range(1, 25):
				var placed := PackedVector3Array()
				for m: ModelInstance in a.get_alive_models() + ah.models:
					placed.append(m.node.global_position + Vector3(inches * IN2M if m.unit == who else 0.0, 0, 0))
				if core.check_move(h, "Squad", {"mode": mode, "positions": placed}, true)["ok"]:
					far = inches
			out.append(far)
	return out


@warning_ignore("unused_parameter")
func test_squad_and_hero_go_their_own_distance(system: String, book: String, test_parameters := [["gf", "robot_legions"], ["aof", "dwarves"]]) -> void:
	assert_array(_drawn(system, book, ["Fast"], [])).is_equal([8, 16, 6, 12])
	assert_array(_drawn(system, book, [], ["Fast"])).is_equal([6, 12, 8, 16])
	assert_array(_drawn(system, book, ["Slow"], [])).is_equal([4, 8, 6, 12])
	assert_array(_drawn(system, book, [], ["Slow"])).is_equal([6, 12, 4, 8])
	assert_array(_drawn(system, book, ["Fast"], [], EPOCH - 1)).is_equal([8, 16, 8, 16])


func test_a_musician_on_either_side_gives_the_unit_one_inch() -> void:
	for sides: Array in [[["Musician"], []], [[], ["Musician"]], [["Musician"], ["Musician"]]]:
		assert_array(_drawn("aof", "human_empire", sides[0], sides[1])).override_failure_message(str(sides)).is_equal([7, 13, 7, 13])


## An aura gives its rule to every model of the unit, whoever of it bears the aura.
func test_an_aura_moves_every_model() -> void:
	assert_array(_drawn("aof", "vampiric_undead", ["Fast Aura"], [])).is_equal([8, 16, 8, 16])
	assert_array(_drawn("aof", "vampiric_undead", [], ["Fast Aura"])).is_equal([8, 16, 8, 16])


## The Hero who survives his squad has his own distance, as before.
func test_a_hero_who_survives_his_squad() -> void:
	for epoch in [EPOCH - 1, EPOCH]:
		assert_array(_drawn("aof", "human_empire", ["Fast"], ["Slow"], epoch, true)).is_equal([4, 8])
		assert_array(_drawn("aof", "human_empire", ["Musician"], [], epoch, true)).is_equal([6, 12])


## Firefight and Skirmish keep one distance for the whole unit (Regiments: the core's own cases).
@warning_ignore("unused_parameter")
func test_the_other_games_are_unchanged(system: String, test_parameters := [["gff"], ["aofs"]]) -> void:
	assert_array(_drawn(system, "", ["Fast"], [])).is_equal(_drawn(system, "", ["Fast"], [], EPOCH - 1))
