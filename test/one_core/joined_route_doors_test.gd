extends GdUnitTestSuite
## openspec change joined-model-movement, task 1.5: the computer's way of a joined unit is judged as the same way drawn by a
## player (GF / AoF Core Rules v3.6.1 p.2 Hero). Real: the main scene, joined game units, the painted terrain, the table's
## capture, the NmlCore move door and its check of a player's drop, asked on one board.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254

var _runner: GdUnitSceneRunner
var _root_before: Array
var _main: Node
var _sc: SoloController
var _epoch: int
var _squad: GameUnit
var _hero: GameUnit


func before_test() -> void:
	_epoch = AiActRecorder.rules_epoch
	Boot.arm_harness_mode()
	_root_before = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	_sc = _main.solo_controller


func after_test() -> void:
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch
	Boot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(player: int, uname: String, at: Array, rules: Array) -> GameUnit:
	var u := Boot.make_unit(_main, player, uname, at.map(func(p: Vector2) -> Vector3: return Vector3(p.x, 0, p.y) * INCH))
	u.unit_properties.merge({"game_system": "gf", "faction_folder": "robot_legions", "special_rules": rules}, true)
	_sc.army_manager.game_units[u.unit_id] = u
	return u


## Two models and their Hero in one rank at x = 0, an enemy rank far off unless `way` puts it across the way to x = +11".
## `way`: "clear", "enemy" (three enemy models across x = 4"), "boxes" (containers across x = 4"), "forest" (from x = 7").
func _table(squad: Array, hero: Array, way: String) -> void:
	_squad = _unit(2, "Squad", [Vector2(0, -1.5), Vector2(0, 0)], squad)
	_hero = _unit(2, "Hero", [Vector2(0, 1.5)], ["Hero"] + hero)
	EquipmentDistributor.attach_hero_to_unit(_hero, _squad)
	var foe_x := 4.0 if way == "enemy" else 30.0
	_unit(1, "Foe", [Vector2(foe_x, -1.5), Vector2(foe_x, 0), Vector2(foe_x, 1.5)], [])
	if way == "boxes" or way == "forest":
		var ov: Node3D = _main.terrain_overlay
		for x in ([4] if way == "boxes" else [7, 10]):
			for k in range(-2, 3):
				ov.grid_cells[ov.world_to_cell(Vector3(x * INCH, 0.0, 3.0 * k * INCH))] = \
						ov.TerrainType.CONTAINER if way == "boxes" else ov.TerrainType.FOREST


## The drop a player would make of the computer's way: every model at its end with the trail it walked.
func _drop_of(r: Dictionary) -> Dictionary:
	var at := PackedVector3Array()
	var trails: Array = []
	var ids: Array = r["model_ids"]
	for u: GameUnit in [_squad, _hero]:
		for i in u.models.size():
			var id := "%s:%d" % [u.unit_id, i]
			at.append((r["units"][u.unit_id] as Array)[i])
			trails.append(PackedVector2Array(Array((r["trails"] as Array)[ids.find(id)]).map(func(p: Variant) -> Vector2:
					return p if p is Vector2 else Vector2(p.x, p.z))))
	return {"mode": AiDecision.Action.RUSH, "positions": at, "trails": trails}


@warning_ignore("unused_parameter")
func test_the_computers_way_passes_the_players_drop_check(squad: Array, hero: Array, way: String, epoch: int,
		test_parameters := [
		[[], ["Flying"], "enemy", 248], [["Flying"], [], "enemy", 248], [[], ["Flying"], "enemy", 247],
		[[], ["Flying"], "boxes", 248], [["Flying"], [], "boxes", 248], [["Flying"], [], "boxes", 247],
		[[], ["Strider"], "forest", 248], [["Strider"], [], "forest", 248], [[], [], "forest", 248],
		[[], [], "clear", 248]]) -> void:
	AiActRecorder.rules_epoch = epoch
	_table(squad, hero, way)
	var h := CoreActivation.move_board(_sc)
	var goal := Vector3(11.0 * INCH, 0.0, 0.0)
	var r: Dictionary = CoreActivation.ask_move(_sc, h, _squad, CoreActivation.CAP_RUSH, goal, null, 12.0)
	var said := "%s / %s %s %d: move ok=%s reason=%s illegal=%s ids=%s" % [squad, hero, way, epoch, r.get("ok"), r.get("reason", ""),
			r.get("illegal", []), r.get("model_ids", [])]
	assert_bool(r.has("trails")).override_failure_message(said).is_true()
	var check: Dictionary = _sc._core_node_ready().check_move(h, _squad.unit_id, _drop_of(r), true)
	_sc._core_node_ready().release(h)
	print("[route] %s | drop ok=%s %s | ends %s" % [said, check.get("ok"), check.get("reason", ""),
			Array(_drop_of(r)["positions"]).map(func(p: Vector3) -> String: return "(%.1f %.1f)" % [p.x / INCH, p.z / INCH])])
	assert_bool(bool(check.get("ok", false))).override_failure_message(said + " | drop: " + str(check.get("reason", ""))) \
			.is_equal(bool(r.get("ok", false)))


## The comparison can fail: the same check refuses a way one inch longer than the band, so a computer's way that went past
## it would be caught.
func test_the_drop_check_refuses_a_way_longer_than_the_band() -> void:
	AiActRecorder.rules_epoch = 248
	_table([], [], "clear")
	var h := CoreActivation.move_board(_sc)
	var at := PackedVector3Array()
	var trails: Array = []
	for m: ModelInstance in CoreActivation.drag_models(_squad):
		var from := m.node.global_position
		var to := from + Vector3(13.0 * INCH, 0.0, 0.0)
		at.append(to)
		trails.append(PackedVector2Array([Vector2(from.x, from.z), Vector2(to.x, to.z)]))
	var check: Dictionary = _sc._core_node_ready().check_move(h, _squad.unit_id,
			{"mode": AiDecision.Action.RUSH, "positions": at, "trails": trails}, true)
	_sc._core_node_ready().release(h)
	assert_bool(bool(check.get("ok", false))).override_failure_message(str(check)).is_false()
