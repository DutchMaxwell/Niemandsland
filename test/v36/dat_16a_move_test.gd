extends GdUnitTestSuite
## DAT-16a-move (0.3.15, rules 3.6): a move names the move rules that widened it, and a held-back
## ambush names Repel Ambushers.
##
## Two rules applied silently until now:
##   • Move bands — Agile / Scurry / Lustbound (Quick shape) and Highborn (Royal Legion shape) widen
##     Advance / Rush / Charge. A committed move now writes ONE battle-log line naming the carried
##     rules that did it; a unit without such a rule stays quiet.
##   • Repel Ambushers — an enemy's 12" ring pushes an Ambush arrival out. The placement now names
##     the rule and the unit that carries it.
## No inches move: the bands and placements are asserted unchanged where they are cheap to assert.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ArrivalFacade := preload("res://test/support/arrival_facade.gd")
const INCH := 0.0254
const TRAY := Vector3(5.0, 0.0, 0.0)

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_epoch_before = AiActRecorder.rules_epoch
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.start(_main)
	SoloHarness.instant(_main)


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _log_text() -> String:
	var text := ""
	for e in _main.battle_log.entries():
		text += str((e as Dictionary)["text"]) + "\n"
	return text


## A real GF book unit: its own faction section holds the rule, so the registry supplies the inches.
func _carrier(pid: int, name: String, faction: String, rules: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, name, [Vector3.ZERO])
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = faction
	u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _drop(u: GameUnit) -> void:
	_main._on_battle_log_dropped([{"node": (u.models[0] as ModelInstance).node, "arc_in": 5.0}])


func _zone() -> Rect2:
	return Rect2(Vector2(-0.61, -0.61), Vector2(1.22, 1.22))


## Dark Elf Raiders' Agile (+1\" Advance, +2\" Rush/Charge) — the move names the rule.
func test_an_agile_move_names_agile_in_the_battle_log() -> void:
	var u := _carrier(1, "Dark Riders", "dark_elf_raiders", ["Agile"])
	_drop(u)
	assert_str(_log_text()) \
		.override_failure_message("Agile widened the move bands and NO log line names it") \
		.contains("move bands widened by Agile")


func test_a_drop_logs_each_widening_rule_once_in_pass_order() -> void:
	var u := _carrier(1, "Dark Riders", "dark_elf_raiders",
		["Agile", "Quick", "Slow", "Rapid Rush", "Quick", "Agile"])
	_drop(u)
	var lines := []
	for line in _log_text().split("\n"):
		if line.contains("move bands widened by "):
			lines.append(line.get_slice("move bands widened by ", 1))
	assert_array(lines).is_equal(["Quick, Rapid Rush, Agile"])


## Ratmen Clans' Scurry (+1\"/+2\") — the same shape, named by its own book name.
func test_a_scurry_move_names_scurry_in_the_battle_log() -> void:
	var u := _carrier(1, "Scurriers", "ratmen_clans", ["Scurry"])
	_drop(u)
	assert_str(_log_text()) \
		.override_failure_message("Scurry widened the move bands and NO log line names it") \
		.contains("move bands widened by Scurry")


## Wolf Brothers' Wolfborn (up to D3" on activation): the human's rings and strict cap carry the best
## roll, so the move names the rule that widened them.
func test_a_wolfborn_move_names_wolfborn_in_the_battle_log() -> void:
	var u := _carrier(1, "Wolf Pack", "wolf_brothers", ["Wolfborn"])
	_drop(u)
	assert_str(_log_text()) \
		.override_failure_message("Wolfborn widened the rings and cap and NO log line names it") \
		.contains("move bands widened by Wolfborn")


## No move-band rule: the move keeps its plain summary and invents no rule line.
func test_a_plain_move_stays_quiet() -> void:
	var u := _carrier(1, "Watchers", "human_defense_force", ["Fearless"])
	_drop(u)
	var text := _log_text()
	assert_str(text).contains("Watchers")
	assert_str(text) \
		.override_failure_message("a unit with no move-band rule got a phantom widening line") \
		.not_contains("move bands widened by")


## An enemy Repel Ambushers unit widens this arrival's ring to 12" — the placement names the rule
## and the carrier. The wider distance must actually be in force (the real registry value).
func test_an_arrival_held_back_by_repel_ambushers_names_the_rule_and_its_carrier() -> void:
	var solo = _main.solo_controller
	var enemy := _carrier(1, "Wardens", "human_defense_force", ["Repel Ambushers"])
	var ambusher := _carrier(2, "Infiltrators", "dark_elf_raiders", ["Ambush"])
	ambusher.unit_properties["ambush_reserve"] = true
	solo.ambush_reserve = [ambusher]
	solo._deploy_objectives = [Vector2.ZERO]
	var repel_m: float = float(SoloController.arrival_rings_of(enemy)["repel_m"])
	assert_float(repel_m / INCH) \
		.override_failure_message("fixture: the real GF book must carry Repel Ambushers' 12\"") \
		.is_equal_approx(12.0, 0.01)
	var entries: Array = []
	for m in enemy.get_alive_models():
		var mi := m as ModelInstance
		entries.append({"pos": Vector2(mi.node.global_position.x, mi.node.global_position.z),
			"min_dist_m": repel_m, "pad_m": SoloController.model_base_radius_m(mi)})
	var arrived: GameUnit = solo.arrive_one_ambush_unit(_zone(), entries, [], 2, [])
	assert_object(arrived).is_equal(ambusher)
	_main._solo_log_ambush_variant_lines(ambusher, 2, false)
	var text := _log_text()
	assert_str(text) \
		.override_failure_message("Repel Ambushers held the arrival back and NO log line names it") \
		.contains("Repel Ambushers")
	assert_str(text).contains("Wardens")


## The AI arrival line states the unit's REAL ring: 3" for Infiltrate, 9" for plain Ambush.
func test_the_ai_arrival_line_states_the_units_real_ring() -> void:
	var infiltrator := _carrier(1, "Infiltrators", "dark_elf_raiders", ["Infiltrate"])
	assert_str(_main._solo_ambush_arrival_text(infiltrator)) \
		.override_failure_message("an Infiltrate arrival still logs the fixed 9\"") \
		.contains(">3\" from your units") \
		.contains("AI Infiltrate:")
	var ambusher := _carrier(2, "Stalkers", "dark_elf_raiders", ["Ambush"])
	assert_str(_main._solo_ambush_arrival_text(ambusher)) \
		.override_failure_message("a plain Ambush arrival must log 9\"") \
		.contains(">9\" from your units") \
		.contains("AI Ambush:")


## Metres from the unit's closest base to its nearest edge of `table`, measured like every distance from the closest
## point of the base (ADV p.5, openspec aofr-361 L15); -1.0 when a model hangs off the table.
func _unit_edge_gap_m(unit: GameUnit, table: Rect2) -> float:
	var gap := INF
	for m in unit.get_alive_models():
		var mi := m as ModelInstance
		var p := mi.node.global_position
		var r := SoloController.model_base_radius_m(mi)
		var near := minf(minf(p.x - table.position.x, table.end.x - p.x), minf(p.z - table.position.y, table.end.y - p.z)) - r
		if near < -1e-6:
			return -1.0
		gap = minf(gap, near)
	return gap


## AoF: Regiments army books 3.6.1, Infiltrate: "may be deployed within 6\" of any table edge, over 9\" away from enemy
## units". From PENDING_EPOCH_AOFR_INFILTRATE_EDGE (220) the AI infiltrator lands in the 6" band and its line says so;
## at 219 it still lands on the central objective, anywhere over 3".
func test_a_regiments_infiltrator_lands_in_the_edge_band_and_says_so_from_its_pending_epoch() -> void:
	for epoch in [219, 220]:
		AiActRecorder.rules_epoch = epoch
		var solo = _main.solo_controller
		var enemy := _carrier(1, "Watchers %d" % epoch, "human_defense_force", ["Fearless"])
		var ranger := _carrier(2, "Rangers %d" % epoch, "dwarves", ["Infiltrate"])
		ranger.unit_properties["game_system"] = "aofr"
		ranger.unit_properties["ambush_reserve"] = true
		solo.ambush_reserve = [ranger]
		solo._deploy_objectives = [Vector2.ZERO]
		var entries: Array = []
		for m in enemy.get_alive_models():
			var mi := m as ModelInstance
			entries.append({"pos": Vector2(mi.node.global_position.x, mi.node.global_position.z), "min_dist_m": 0.0,
				"pad_m": SoloController.model_base_radius_m(mi)})
		assert_object(solo.arrive_one_ambush_unit(_zone(), entries, [], 2, [])).is_equal(ranger)
		var gap := _unit_edge_gap_m(ranger, _zone())
		var in_band := gap >= 0.0 and gap <= 6.0 * INCH + 1e-6
		var text := ArrivalFacade.ambush_arrival_text(_main, ranger)
		if epoch == 220:
			assert_bool(in_band).override_failure_message("at 220 the infiltrator must land within 6\" of an edge").is_true()
			assert_str(text).contains("AI Infiltrate: Rangers 220 arrives — within 6\" of a table edge, >9\" from your units")
		else:
			assert_bool(in_band).override_failure_message("at 219 the old arrival lands on the objective").is_false()
			assert_str(text).contains("near an objective, >3\" from your units")


## The Versatile pick line names the BOOK rule (Versatile Expert), not the primitive label.
func test_the_versatile_pick_names_its_book_rule() -> void:
	var expert := _carrier(1, "Experts", "watch_brothers", ["Versatile Expert"])
	_main._solo_log_versatile_pick(expert, false)
	assert_str(_log_text()).contains("Versatile Expert: Experts")


## The Vanguard free placement's battle-log line names the BOOK entry (Drakesworn), not "Vanguard".
func test_the_vanguard_free_placement_names_its_book_entry() -> void:
	var drake := _carrier(2, "Drakes", "volcanic_dwarves", ["Drakesworn"])
	drake.unit_properties["game_system"] = "aof"
	_main.solo_controller.vanguard_notes.append(SoloController._vanguard_note(drake))
	_main._solo_log_vanguard_notes()
	assert_str(_log_text()).contains("Drakesworn")
