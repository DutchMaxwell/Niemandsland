extends GdUnitTestSuite
## E2E — DEFECT 1: play could be STARTED with units still standing on their tray.
##
## The maintainer's report (2026-07-27): "Ich konnte das Deployment einfach umgehen. Ich habe die
## Einheit einfach nach vorne geschoben und Start Game gedrückt. Kein Deployment notwendig." The units
## left on the tray kept their TRAY coordinates, so NACHTMAHR targeted and charged them out there and he
## had to delete his own units by hand to keep playing.
##
## There are FOUR doors into play and every one of them had to be closed:
##   1. the Start/Ready button          — _on_start_game_pressed        (main.gd:11429)
##   2. the first solo activation       — _on_solo_human_activated      (main.gd:994)
##   3. the guided deployment FSM       — _solo_deploy_phase_advance    (main.gd:1991)
##   4. the F11 hotkey                  — _run_solo_ai_turn             (main.gd:777)
## All four funnel through _deployment_gate_refuses_start (main.gd:11395), so this suite drives each
## DOOR (not the shared predicate) and asserts the door's OWN side effects — a gate that returns true
## while its caller ignores it is exactly the shape of the original bug.
##
## WHAT IS REAL vs CONSTRUCTED. Real: scenes/main.tscn with its real _ready(), the real
## OPRArmyManager + phase machine, the real table geometry (_table_rect over the real 6x4 ft table), the
## real SoloController, the real toast + battle log, and the real door functions. Constructed: the
## GameUnits and their model nodes — importing a real Army Forge list needs the network, and spawning a
## real army needs R2 GLBs, neither of which may touch CI. The units are placed at genuine world
## coordinates and judged by the game's own on-table test, so the geometry is not faked.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ReserveFacade := preload("res://test/support/reserve_facade.gd")
const RollOffFacade := preload("res://test/support/roll_off_facade.gd")

## Well inside the real 6x4 ft table rect (±0.914 x ±0.610 m).
const ON_TABLE := Vector3(0.2, 0.0, -0.2)
const ON_TABLE_2 := Vector3(-0.2, 0.0, 0.2)
## Where OPRArmyManager parks an army tray: strictly outside the rect. This is the maintainer's bug.
const ON_TRAY := Vector3(3.0, 0.0, 0.0)

var _runner: GdUnitSceneRunner
var _main: Node
var _roll: RollOffFacade
var _root_before: Array


func before_test() -> void:
	CoreActivation.offer_override = 1   # M-3: this suite tests the offered solo / Automatic flow, not the core
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	_roll = RollOffFacade.new(_main)
	await _runner.simulate_frames(4)
	# Solo, player 2 = NACHTMAHR — the configuration every one of these doors ships in.
	_main.solo_ai_slots = {2: true}


func after_test() -> void:
	CoreActivation.offer_override = -1
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


## Register a unit with the REAL army manager, exactly as the import/restore path does.
func _register(pid: int, unit_name: String, at: Vector3, models: int = 2) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(at + Vector3(0.034 * i, 0.0, 0.0))
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _log_text() -> String:
	var out := ""
	for e in _main.battle_log.entries():
		out += str((e as Dictionary)["text"]) + "\n"
	return out


func _toast_text() -> String:
	var t := _main.get_node_or_null("UI/SoloActionToast") as Label
	return "" if t == null else t.text


func _is_deployment() -> bool:
	return _main.opr_army_manager.is_deployment_phase()


func test_trays_and_turn_counts_use_the_live_formation_centre() -> void:
	var rect := preload("res://test/support/arrival_facade.gd").table_rect(_main)
	var split := _register(1, "Split", Vector3(rect.end.x - 0.02, 0, 0), 3)
	split.models[2].node.global_position = ON_TRAY
	split.models[2].is_alive = false
	_register(1, "Near", Vector3(rect.position.x, 0, rect.position.y), 1)
	var far := _register(1, "Far", Vector3(rect.end.x, 0, 0), 1)
	var back := _register(2, "Back", Vector3(0, 0, rect.end.y), 1)
	var pending := _register(2, "Pending", ON_TRAY, 1)
	var node := pending.models[0].node
	pending.models[0].node = null
	assert_array(ReserveFacade.still_on_tray(_main, 1)).is_equal([far])
	assert_array(ReserveFacade.still_on_tray(_main, 2)).is_equal([back])
	assert_int(ReserveFacade.deployed_count(_main, 1)).is_equal(2)
	assert_int(ReserveFacade.deployed_count(_main, 2)).is_equal(1)
	pending.models[0].node = node
	node.global_position = ON_TABLE
	ReserveFacade.press_start(_main)
	assert_bool(_is_deployment()).is_true()
	assert_str(_log_text()).contains("Start refused")
	assert_str(_log_text()).contains("Far")
	assert_str(_log_text()).contains("Back")


# ===== Door 1 — the Start / Ready button =====

func test_start_button_refuses_while_a_unit_is_still_on_the_tray(timeout := 120000) -> void:
	_register(1, "Wachtturm", ON_TABLE)
	var stranded := _register(1, "Vergessene", ON_TRAY)
	assert_bool(_is_deployment()).is_true()

	_main._on_start_game_pressed()

	# The evidence the gate collects...
	var left: Array = _main._units_still_on_tray(-1)
	assert_int(left.size()).is_equal(1)
	assert_that(left[0]).is_same(stranded)
	# ...the phase it must NOT have flipped (this is the maintainer's exact bug)...
	assert_bool(_is_deployment()) \
		.override_failure_message("Start Game began play with a unit still on its tray — the deployment gate is bypassable again; the AI will target that unit at its TRAY coordinates") \
		.is_true()
	# ...and the two places the player is told why.
	assert_str(_toast_text()) \
		.override_failure_message("the start was refused SILENTLY — no toast; a silently-refused button reads as a broken button") \
		.contains("Vergessene")
	assert_str(_log_text()) \
		.override_failure_message("the refusal never reached the battle log (rules-must-log: every applied rule states its line)") \
		.contains("Start refused")


## First Steps stays available alongside the guided deployment's Done button.
func _guided_last_placement(ai_won: bool) -> GameUnit:
	SoloHarness.start(_main)
	_register(1, "Walker", ON_TABLE)
	var opener := _register(2, "Pathfinders", ON_TABLE_2)
	_roll.set_solo_fsm({"phase": "main", "winner_is_ai": ai_won})
	_roll.show_human_turn()
	return opener


func test_deploy_and_start_cannot_skip_the_roll_or_a_mission_placement(timeout := 120000) -> void:
	SoloHarness.start(_main)
	_register(1, "Walker", ON_TABLE)
	_roll.set_solo_fsm({"phase": "rolloff", "human_turn": false})
	_roll.press_start_game()
	assert_bool(_is_deployment()).is_true()

	_roll.set_solo_fsm({"phase": "main", "human_turn": true, "phases": [["attacker", "all"]]})
	_roll.press_start_game()
	assert_bool(_is_deployment()).is_true()
	assert_str(_roll.solo_phase()).is_equal("main")


func test_deploy_and_start_gives_the_winning_ai_the_first_activation(timeout := 120000) -> void:
	var opener := _guided_last_placement(true)
	_roll.press_start_game()
	while _roll.ai_busy():
		await get_tree().process_frame

	assert_bool(_is_deployment()).is_false()
	assert_bool(opener.is_activated).is_true()
	assert_str(_roll.solo_phase()).is_equal("done")
	assert_bool(_roll.strip_button().is_visible_in_tree()).is_false()
	assert_int(_log_text().count("it takes the first turn")).is_equal(1)


func test_deploy_and_start_closes_the_guide_without_spending_an_ai_turn_when_i_win(timeout := 120000) -> void:
	var opponent := _guided_last_placement(false)
	var last := _register(1, "Infantry", ON_TRAY)
	_roll.press_start_game()
	assert_bool(_is_deployment()).is_true()
	assert_bool(_roll.strip_button().is_visible_in_tree()).is_true()

	E2EBoot.place_unit_at(last, ON_TABLE + Vector3(0, 0, 0.2))
	_roll.press_start_game()
	assert_bool(_is_deployment()).is_false()
	assert_bool(_roll.strip_button().is_visible_in_tree()).is_false()
	assert_bool(_roll.ai_busy()).is_false()
	assert_bool(opponent.is_activated).is_false()
	assert_int(_log_text().count("Deployment complete")).is_equal(1)


## The negative control. Without this the suite would also pass on a Start button that never starts.
func test_start_button_starts_play_once_every_unit_stands_on_the_table(timeout := 120000) -> void:
	_register(1, "Wachtturm", ON_TABLE)
	var stranded := _register(1, "Vergessene", ON_TRAY)
	_main._on_start_game_pressed()
	assert_bool(_is_deployment()).is_true()          # refused, as above

	E2EBoot.place_unit_at(stranded, ON_TABLE_2)      # the player deploys it for real
	_main._on_start_game_pressed()

	assert_int(_main._units_still_on_tray(-1).size()).is_equal(0)
	assert_bool(_is_deployment()) \
		.override_failure_message("every unit stands on the table and Start Game STILL refuses — the gate has become unsatisfiable and the game cannot be started at all") \
		.is_false()


## Fields are off by a hair? An acceptance game settled with 2 units on forbidden rest and still started.
## A 32 mm base whose edge dips 1 mm into an impassable cell is inside it (TerrainRules.base_in_terrain: "a base
## even slightly inside ... is in it"): the drop/✓ must refuse it and Start must not begin over it. RED on main:
## the rest checker's 2.5 mm touch tolerance reads the spot clean and the gate only looks at the tray.
func test_a_base_just_inside_an_impassable_cell_is_refused_and_never_started_over(timeout := 120000) -> void:
	SoloHarness.start(_main)
	var o: Node3D = _main.terrain_overlay
	var cell_m := 3.0 * 0.0254   # GRID_SIZE_INCHES
	o.grid_cells[o.world_to_cell(Vector3(cell_m * 0.5, 0.0, cell_m * 0.5))] = o.TerrainType.CONTAINER
	var r := 0.016   # 32 mm round base (DEFAULT_BASE_MM)
	# Centre 15 mm left of the cell border, edge 1 mm inside the container.
	var stuck := _register(1, "Interloper", Vector3(-r + 0.001, 0.0, cell_m * 0.5), 1)
	_roll.set_solo_fsm({"phase": "main"})
	assert_str(DeployRest.of_unit(_main, stuck)) \
		.override_failure_message("a base 1 mm inside a container read clean") \
		.is_not_empty()
	assert_bool(_main.deploy_drop_refused(stuck.get_alive_models())) \
		.override_failure_message("the drop was allowed onto forbidden ground") \
		.is_true()
	_roll.set_solo_fsm({})
	_register(2, "Pathfinders", ON_TABLE_2)

	ReserveFacade.press_start(_main)

	assert_bool(_is_deployment()) \
		.override_failure_message("Start began play with a unit standing in impassable terrain") \
		.is_true()
	assert_str(_toast_text()) \
		.override_failure_message("the forbidden-rest refusal was silent: no toast") \
		.contains("Interloper")
	assert_str(_log_text()) \
		.override_failure_message("the forbidden-rest refusal never reached the battle log") \
		.contains("Start refused").contains("Interloper")

	_main.solo_controller.deploy_finish()
	assert_str(_log_text()) \
		.override_failure_message("the deployment settlement left a forbidden-rest unit with no table warning") \
		.contains("forbidden rest").contains("Interloper")

	E2EBoot.place_unit_at(stuck, Vector3(-0.5, 0.0, 0.4))
	assert_str(DeployRest.of_unit(_main, stuck)).is_empty()
	ReserveFacade.press_start(_main)
	assert_bool(_is_deployment()) \
		.override_failure_message("the unit is on open ground and Start still refuses") \
		.is_false()


## A model whose stock profile already carries Tough(9) on a 25 mm base keeps that 25 mm base on the
## table. The finish passed its raw Tough to the core, which enlarged it to 80 mm and called it forbidden
## rest while the drop (impossible_rest, the true table base) read the same 25 mm base clear.
func test_a_stock_tough_base_keeps_its_table_size_at_the_finish(timeout := 120000) -> void:
	SoloHarness.start(_main)
	var o: Node3D = _main.terrain_overlay
	var cell_m := 3.0 * 0.0254   # GRID_SIZE_INCHES
	o.grid_cells[o.world_to_cell(Vector3(cell_m * 0.5, 0.0, cell_m * 0.5))] = o.TerrainType.CONTAINER
	var r := 0.0125   # 25 mm round base
	# Centre 2.5 mm left of the container border: the true base is clear, an 80 mm base reaches in.
	var keeper := _register(1, "Grail Keeper", Vector3(-r - 0.0025, 0.0, cell_m * 0.5), 1)
	keeper.unit_properties.merge({
		"base_size_round": 25, "base_width_mm": 25, "base_depth_mm": 25, "base_is_oval": false,
		"base_stock_tough": 9,
	}, true)
	keeper.models[0].properties = {"tough": 9}
	_register(2, "Pathfinders", ON_TABLE_2)

	assert_str(DeployRest.of_unit(_main, keeper)) \
		.override_failure_message("the drop judge enlarged a stock Tough(9) 25 mm base") \
		.is_empty()
	var offenders: Array = _main.solo_controller.deploy_finish(true)
	assert_array(offenders) \
		.override_failure_message("the finish called the true 25 mm base forbidden rest: %s" % str(offenders)) \
		.is_empty()


## Acceptance 0.3.16 (stacked drops): seven hand drops landed on top of each other, the core's deployment settlement
## reported "overlaps another unit" and the battle began without a word at the table. A human rule break is warned and
## allowed (29.11.): the settlement names every unit it leaves illegal, not only forbidden rest. RED on main: no line.
func test_the_settlement_warns_about_overlapping_human_units(timeout := 120000) -> void:
	SoloHarness.start(_main)
	_register(1, "Stacked A", ON_TABLE, 1)
	_register(1, "Stacked B", ON_TABLE, 1)
	_register(2, "Pathfinders", ON_TABLE_2)

	_main.solo_controller.deploy_finish()

	assert_str(_log_text()) \
		.override_failure_message("the settlement left overlapping units with no table warning:\n" + _log_text()) \
		.contains("stands on top of another unit").contains("Stacked").contains("stands as placed")


## Acceptance 0.3.16 (Done after a hand-over): a unit moved past the table edge after its hand-over was not judged
## again, and Done started the battle with two models off the table. RED on main: the settlement said nothing.
func test_the_settlement_warns_about_a_human_unit_off_the_table(timeout := 120000) -> void:
	SoloHarness.start(_main)
	var rect := preload("res://test/support/arrival_facade.gd").table_rect(_main)
	# Three models 30 mm apart: the unit's centre stays on the table (a unit wholly past the edge is a tray unit and
	# Start refuses it), the last model stands 20 mm past the edge - as the acceptance game's Cyber Lizards did.
	_register(1, "Edge Walkers", Vector3(rect.end.x - 0.04, 0.0, 0.0), 3)
	_register(2, "Pathfinders", ON_TABLE_2)

	_main.solo_controller.deploy_finish()

	assert_str(_log_text()) \
		.override_failure_message("the settlement left a unit off the table with no table warning:\n" + _log_text()) \
		.contains("has models off the table").contains("Edge Walkers").contains("stands as placed")


# ===== Door 2 — the first solo activation =====

func test_first_solo_activation_refuses_and_does_not_spend_the_unit(timeout := 120000) -> void:
	var mover := _register(1, "Wachtturm", ON_TABLE)
	_register(1, "Vergessene", ON_TRAY)
	# The radial marks the unit activated BEFORE it emits unit_activated — so a bare refusal used to
	# leave it spent: it entered round 1 already used and dropped out of the eligible list.
	mover.is_activated = true

	await _main._on_solo_human_activated(mover)

	assert_bool(_is_deployment()) \
		.override_failure_message("activating a unit began play with the rest of the army on the tray — a second, button-free way around deployment") \
		.is_true()
	assert_bool(mover.is_activated) \
		.override_failure_message("the refused activation STUCK: the unit stays marked activated, so it enters round 1 already spent and cannot act") \
		.is_false()
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


# ===== Door 3 — the guided deployment FSM completing =====

func test_deployment_fsm_reopens_the_human_turn_instead_of_completing(timeout := 120000) -> void:
	SoloHarness.start(_main)
	_register(1, "Wachtturm", ON_TABLE)
	_register(1, "Vergessene", ON_TRAY)
	# "No units left" / "✓ Done" is the player ASSERTING he is finished — nothing was verified.
	_main._solo_deploy_fsm = {"phase": "scout", "human_out": true, "winner_is_ai": false}

	_main._solo_deploy_phase_advance()

	assert_str(str(_main._solo_deploy_fsm.get("phase", ""))) \
		.override_failure_message("the deployment FSM closed the phase with a unit still on the tray — and it hides the deployment panel on the way, so the player cannot even place it afterwards") \
		.is_not_equal("done")
	assert_bool(bool(_main._solo_deploy_fsm.get("human_out", true))) \
		.override_failure_message("the human's 'I am done' assertion was not taken back — the turn is not re-opened, so the tray unit can never be placed") \
		.is_false()
	assert_bool(_is_deployment()).is_true()


# ===== Door 4 — the F11 hotkey (the worst door: it runs the WHOLE AI side at once) =====

func test_f11_ai_turn_refuses_and_moves_nothing(timeout := 120000) -> void:
	var ai_unit := _register(2, "Nachtzehrer", ON_TABLE)
	_register(1, "Wachtturm", ON_TABLE_2)
	_register(1, "Vergessene", ON_TRAY)
	var before: Vector3 = (ai_unit.models[0] as ModelInstance).node.global_position

	await _main._run_solo_ai_turn()

	assert_bool(_is_deployment()) \
		.override_failure_message("F11 flipped the game to PLAYING with a unit on the tray — _solo_ensure_playing_phase deploys the AI's remainder and the whole AI side then runs against an army still on its tray") \
		.is_true()
	assert_vector((ai_unit.models[0] as ModelInstance).node.global_position) \
		.override_failure_message("an AI model MOVED although the start was refused — the AI turn ran past the gate") \
		.is_equal(before)
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


## Negative control for door 4: with the table clear, F11 must get through. The AI army is deliberately
## empty so the turn finds nothing to activate and returns at once — this asserts the GATE let it pass,
## not the AI's behaviour (which the solo suites cover).
func test_f11_ai_turn_proceeds_once_the_table_is_clear(timeout := 120000) -> void:
	_register(1, "Wachtturm", ON_TABLE)

	await _main._run_solo_ai_turn()

	assert_bool(_is_deployment()) \
		.override_failure_message("the table is clear and F11 still refuses — the gate has become unsatisfiable") \
		.is_false()
	await E2EBoot.settle(get_tree())   # the activation's trailing bookkeeping, before gdUnit reads


# ===== Exemptions the rules require (a gate that refuses too much is also broken) =====

## GF/AoF v3.5.1 p.13: Ambush units MAY be held back and arrive from round 2, so they are allowed to be
## off the table when play begins. The second half matters just as much: main.gd must FORMALLY set them
## aside, because that flag is what makes them off-table to the rest of the game — without it the AI
## still saw them standing at their tray coordinates, which is the charge the maintainer watched.
func test_ambush_units_may_stay_on_the_tray_and_are_formally_set_aside(timeout := 120000) -> void:
	# _set_aside_offtable_ambush is a no-op without a controller — build it, or this passes vacuously.
	SoloHarness.start(_main)
	_register(1, "Wachtturm", ON_TABLE)
	var amb := _register(1, "Hinterhalt", ON_TRAY)
	amb.unit_properties["special_rules"] = ["Ambush"]

	_main._on_start_game_pressed()

	assert_bool(_is_deployment()) \
		.override_failure_message("an army holding an Ambush unit cannot be started at all — the gate refuses a unit the rules allow to stay off the table (GF/AoF v3.5.1 p.13)") \
		.is_false()
	assert_bool(bool(amb.unit_properties.get("ambush_reserve", false))) \
		.override_failure_message("the off-table Ambush unit was NOT set aside as a reserve — to the rest of the game it is still a normal unit standing at its TRAY coordinates, which is exactly what the AI charged") \
		.is_true()
	assert_str(_log_text()) \
		.override_failure_message("holding a unit in reserve is a rule being applied and must state its battle-log line") \
		.contains("Ambush unit(s) in reserve")


## An Ambush unit that rides a transport is deployed inside it (Transport: cargo deploys inside): its
## models only park on the tray. The Start path must not set it aside as its own reserve; embarking clears that
## flag on purpose (S1.5, community #160), because a flagged cargo unit would arrive a second time on its own.
func test_an_embarked_ambush_unit_at_start_stays_cargo(timeout := 120000) -> void:
	SoloHarness.start(_main)
	var truck := _register(1, "Lastwagen", ON_TABLE, 1)
	truck.unit_properties["special_rules"] = ["Transport(6)"]
	var riders := _register(1, "Spaeher", ON_TABLE + Vector3(0.04, 0.0, 0.0))
	riders.unit_properties["special_rules"] = ["Ambush"]
	var amb := _register(1, "Hinterhalt", ON_TRAY)   # the twin: an Ambush unit left on its tray IS set aside
	amb.unit_properties["special_rules"] = ["Ambush"]
	assert_bool(_main.opr_army_manager.set_unit_embarked(riders, truck, true)) \
		.override_failure_message("the fixture must embark, or this passes vacuously").is_true()
	# A real army parks embarked models in its tray's slots; this constructed army has no tray, so park them there.
	for m in riders.models:
		(m as ModelInstance).node.global_position = ON_TRAY + Vector3(0.0, 0.0, 0.1)

	ReserveFacade.press_start(_main)

	assert_bool(_is_deployment()).is_false()
	assert_bool(bool(amb.unit_properties.get("ambush_reserve", false))).is_true()
	assert_bool(bool(riders.unit_properties.get("ambush_reserve", false))) \
		.override_failure_message("the embarked Ambush unit was set aside as its own reserve: it would arrive again on its own") \
		.is_false()
	assert_object(_main.opr_army_manager.transport_of(riders)).is_same(truck)
	assert_str(_log_text()).contains("(Hinterhalt)")


## Unattended both-AI runs (the arena / self-play harness) deploy themselves — nobody is there to place
## anything, so the gate must stand aside or every headless batch deadlocks.
func test_unattended_both_ai_runs_are_exempt(timeout := 120000) -> void:
	_register(1, "Wachtturm", ON_TRAY)
	_register(2, "Nachtzehrer", ON_TRAY)
	assert_bool(_main._deployment_gate_refuses_start()).is_true()   # …as a normal solo game

	_main._solo_both_ai = true

	assert_bool(_main._deployment_gate_refuses_start()) \
		.override_failure_message("the gate refuses an unattended both-AI run — no human is present to place anything, so every self-play batch would deadlock on it") \
		.is_false()


func test_solo_start_names_my_units_even_when_the_opponent_fills_the_first_six_places() -> void:
	for i in 6:
		_register(2, "Opponent %d" % i, ON_TRAY)
	_register(1, "Warriors", ON_TRAY)
	_register(1, "Eternals", ON_TRAY)
	ReserveFacade.press_start(_main)
	assert_bool(_is_deployment()).is_true()
	assert_str(_toast_text()).contains("Warriors").contains("Eternals")
	assert_str(_toast_text()).not_contains("Opponent 0")
	assert_str(_toast_text()).contains("top-left menu").contains("Start Deployment")
	assert_str(_log_text()).contains("Start refused").contains("Warriors").contains("Opponent 5")


func test_solo_start_with_only_the_opponent_on_the_tray_points_to_guided_deployment() -> void:
	_register(1, "Warriors", ON_TABLE)
	_register(2, "Pathfinders", ON_TRAY)
	ReserveFacade.press_start(_main)
	assert_bool(_is_deployment()).is_true()
	assert_str(_toast_text()).contains("NACHTMAHR").contains("top-left menu").contains("Start Deployment")
	assert_str(_toast_text()).not_contains("place them")
	assert_str(_log_text()).contains("Pathfinders")


func test_solo_round_action_waits_for_play_even_after_start_is_refused(timeout := 120000) -> void:
	var human := _register(1, "Infantry", ON_TRAY)
	var ai := _register(2, "Guard", ON_TRAY)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	preload("res://test/support/roll_off_facade.gd").new(_main).tick_ai(2)
	await _runner.simulate_frames(4)
	ReserveFacade.press_start(_main)
	assert_str(_log_text()).contains("Start refused")
	var bar := _main.find_child("TopBar", true, false) as TopBar
	var next: Button = bar.items()["next"]
	assert_bool(_main.next_round_btn.disabled).is_true()
	assert_bool(next.disabled).is_true()
	assert_str(next.tooltip_text).contains("deployment")
	next.pressed.emit()  # a queued press cannot open the confirmation
	await _runner.simulate_frames(2)
	assert_bool(_main.get_children().any(func(n: Node) -> bool: return n is PromptCard)).is_false()
	await ReserveFacade.next_round(_main)  # a stale confirmation cannot settle a round either
	assert_int(_main.opr_army_manager.current_round).is_equal(1)
	assert_bool(_is_deployment()).is_true()
	E2EBoot.place_unit_at(human, ON_TABLE)
	E2EBoot.place_unit_at(ai, ON_TABLE_2)
	ReserveFacade.press_start(_main)
	await _runner.simulate_frames(4)
	assert_bool(_is_deployment()).is_false()
	assert_bool(_main.next_round_btn.disabled).is_false()
	assert_bool(next.disabled).is_false()
	assert_str(next.tooltip_text).not_contains("deployment")
