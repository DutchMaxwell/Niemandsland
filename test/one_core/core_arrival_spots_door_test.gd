extends GdUnitTestSuite
## one-core-deploy 3.2: a unit the table creates mid-game lands where the rules core puts it. Reinforcement's copy
## takes NmlCore.arrive_one over the 12" edge strip (zone_kind edge_strip), Spawn and Split take it over their circle
## (zone_kind circle); the table's own lattice searches no longer pick a spot. RED on a table that searches itself.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, count: int, at: Vector3) -> GameUnit:
	var p := OPRApiClient.OPRUnit.new()
	p.name = unit_name
	p.size = count
	p.quality = 4
	p.defense = 4
	p.base_size_round = 25
	p.game_system = "gf"
	p.special_rules.assign(["Reinforcement"])
	var spots: Array = []
	for i in count:
		spots.append(at + Vector3(float(i) * 1.2 * INCH, 0.0, 0.0))
	var u: GameUnit = _main.opr_army_manager.create_runtime_unit({"opr_unit": p, "faction_folder": "ratmen_clans"},
		pid, spots, "fixture")
	assert_object(u).is_not_null()
	return u


## The core's answer for the same question, asked by hand (the door contract).
func _core_positions(q: Dictionary, count: int, base_r: float, blockers: Array) -> Array:
	q["occupied"] = blockers.map(func(b: Dictionary) -> Dictionary:
		return {"pos": Vector2((b["p"] as Vector3).x, (b["p"] as Vector3).z), "radius": float(b["r"])})
	q["model_count"] = count
	q["base_r"] = base_r
	q["regiment"] = false
	q["rules_epoch"] = AiActRecorder.rules_epoch
	q["terrain"] = null
	var res: Dictionary = (ClassDB.instantiate("NmlCore") as Object).call("arrive_one", q)
	var out: Array = []
	for p: Vector2 in res.get("positions", PackedVector2Array()):
		out.append(Vector3(p.x, 0.0, p.y))
	return out


func test_the_reinforcement_copy_lands_on_the_cores_edge_strip_spot() -> void:
	var u := _unit(2, "Clan Rats", 3, Vector3(0.0, 0.0, 0.0))
	_unit(1, "Wall", 2, Vector3(0.0, 0.0, 0.55))
	var radii: Array = [0.0125, 0.0125, 0.0125]
	var trect: Rect2 = ArrivalFacade.table_rect(_main)
	var prefer: Vector3 = ArrivalFacade.reinforcement_prefer_point(_main, u, trect)
	var want := _core_positions({"zone": trect, "zone_kind": "edge_strip", "band_m": float(SoloController.reinforcement_zone_of(u)["edge_m"]),
		"objectives": [Vector2(prefer.x, prefer.z)], "flying": false, "system": "gf"}, 3, 0.0125, ArrivalFacade.reinforcement_blockers(_main, u))
	assert_int(want.size()).override_failure_message("NmlCore.arrive_one placed nothing").is_equal(3)
	var got: Array = await ArrivalFacade.reinforcement_pick_spots(_main, u, radii, true)
	assert_array(got).override_failure_message("the copy must land on the core's spots %s, got %s" % [want, got]).is_equal(want)


func test_a_spawned_unit_lands_on_the_cores_circle_spot() -> void:
	var carrier := _unit(2, "Carrier", 1, Vector3(0.1, 0.0, 0.1))
	var anchor := carrier.models[0] as ModelInstance
	var centre := anchor.node.global_position
	var reach_m: float = 6.0 * INCH + SoloController.model_base_radius_m(anchor)
	var want := _core_positions({"zone": ArrivalFacade.table_rect(_main), "zone_kind": "circle", "center": Vector2(centre.x, centre.z),
		"radius_m": reach_m, "objectives": [Vector2(centre.x, centre.z)], "flying": false, "system": "gf"}, 3, 0.0125,
		ArrivalFacade.reinforcement_blockers(_main, null))
	assert_int(want.size()).is_equal(3)
	var got: Array = ArrivalFacade.core_arrival_spots(_main, {"zone": ArrivalFacade.table_rect(_main), "zone_kind": "circle",
		"center": Vector2(centre.x, centre.z), "radius_m": reach_m, "objectives": [Vector2(centre.x, centre.z)],
		"flying": false, "system": "gf"}, 3, 0.0125, ArrivalFacade.reinforcement_blockers(_main, null))
	assert_array(got).is_equal(want)
	for p: Vector3 in got:
		assert_float(Vector2(p.x, p.z).distance_to(Vector2(centre.x, centre.z))).is_less_equal(reach_m)
