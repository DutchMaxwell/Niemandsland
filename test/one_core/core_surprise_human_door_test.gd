extends GdUnitTestSuite
## Surprise Attack at a human bearer's End (OpenSpec one-core-beats, task 3.4): the core resolves a human seat's activation at its
## End and fires the burst there. The core's burst says the table's own line ("Surprise Attack: X strikes unawares - N of M dice
## hit (AP(1))") and lands its wounds as a step landing, so the table's foe loses what the core's loss lines say.
## Real: the main scene, NmlCore, the radial End (`_toggle_activation`), the tray. Constructed: a gf alien_hives bearer with
## "Surprise Attack(2)" 4 in from a three-model Defense 6 foe (so a burst hit shows as a table loss), solo (human vs AI) and hotseat.
## RED on main: the core's burst said no line and made no landing, so its wounds never reached the table.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "models": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main)
	CoreActivation._env = 1
	CoreActivation._hotseat_env = 1
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()


func after_test() -> void:
	CoreActivation.reset_all(_main)
	CoreActivation._env = -1
	CoreActivation._hotseat_env = -1
	CoreSlice.path_override = ""
	CoreSlice.reset_cache()
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(pid: int, unit_name: String, x_in: float, rules: Array, faction: String, models := 1, defense := 4) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": pid, "name": unit_name, "x_in": x_in, "rules": rules,
		"faction_folder": faction, "models": models, "defense": defense}, true), RIFLE)
	for m in u.models:
		(m as ModelInstance).node.set_meta("model_instance", m)
	return u


## One human activation of the bearer, opened and ended on the radial (the core resolves it at the End): the dice the tray threw,
## the battle-log lines and the foe's models left on the table.
func _run(seat: String, seed_n: int) -> Dictionary:
	if seat == "solo":
		SoloHarness.start(_main, [2], 1)
	else:
		_main.solo_ai_slots = {}
		SoloHarness.fresh_hotseat_turn(_main)
		SoloHarness.controller(_main)
		SoloHarness.turn_token(_main, 1)
	var bearer := _unit(1, "Lurker", 0.0, ["Surprise Attack(2)"], "alien_hives")
	_unit(1, "Second", -3.0, [], "alien_hives")
	var foe := _unit(2, "Foe", 4.0, [], "battle_brothers", 3, 6)
	if seat == "solo":
		foe.is_activated = true
	_main.seed_tray_rng(seed_n)
	var dice: Array = []
	var sums: Array = []
	var lines: Array = []
	var roll := func(total: int) -> void:
		dice.append(SoloHarness.tray_roll(_main))
		sums.append(total)
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.dice_roller_control.roll_finnished.connect(roll)
	_main.battle_log.entry_added.connect(tap)
	var taken: bool = CoreActivation.is_core_unit(_main, bearer)
	var opened: bool = await E2EBoot.start_activation(_main, bearer)
	await _main.radial_menu_controller._toggle_activation({"game_unit": bearer})
	await E2EBoot.settle(get_tree(), 8)
	_main.dice_roller_control.roll_finnished.disconnect(roll)
	_main.battle_log.entry_added.disconnect(tap)
	var at := dice.find("2@2")
	return {"taken": taken and opened, "activated": bearer.is_activated, "dice": dice, "lines": lines,
		"burst_sum": int(sums[at]) if at >= 0 else 0,
		"alive": foe.get_alive_count(), "used": bool(bearer.unit_properties.get("surprise_attack_used", false))}


## The foe's models by the core's last loss line ("Foe loses a model (2/3)", "Foe destroyed"); 3 without one.
func _said_alive(lines: Array) -> int:
	var said := lines.filter(func(l: String) -> bool: return l.contains("Foe loses ") or l.ends_with("Foe destroyed"))
	if said.is_empty():
		return 3
	var last := str(said[-1])
	return 0 if last.ends_with(" destroyed") else int(last.get_slice("(", 1).get_slice("/", 0))


## Solo and hotseat, four seeds each: the core takes the activation and ends it, the burst rolls once (2 dice at 2+) and is said once,
## the latch lands, and the table's foe equals the core's loss lines; a burst that hit (its two faces sum to 3 or more) costs the
## Defense 6 foe a model on the table.
func test_the_core_burst_at_a_human_end_lands_on_the_table(seat: String, seed_n: int, test_parameters := [
		["solo", 0], ["hotseat", 0], ["solo", 1], ["hotseat", 1], ["solo", 2], ["hotseat", 2], ["solo", 5], ["hotseat", 5]]) -> void:
	var r := await _run(seat, seed_n)
	var text := "\n".join(r["lines"])
	var burst: Array = (r["lines"] as Array).filter(func(l: String) -> bool: return l.begins_with("Surprise Attack: Lurker"))
	assert_bool(bool(r["taken"]) and bool(r["activated"])).override_failure_message("%s: not taken or not ended %s\n%s" % [seat, r, text]).is_true()
	assert_int((r["dice"] as Array).count("2@2")).override_failure_message("%s: burst dice %s\n%s" % [seat, r["dice"], text]).is_equal(1)
	assert_int(burst.size()).override_failure_message("%s: burst lines %s\n%s" % [seat, burst, text]).is_equal(1)
	assert_bool(bool(r["used"])).is_true()
	assert_int(int(r["alive"])).override_failure_message("%s: the table's foe %d, the core said %d\n%s" % [
		seat, r["alive"], _said_alive(r["lines"]), text]).is_equal(_said_alive(r["lines"]))
	if int(r["burst_sum"]) >= 3:
		assert_int(int(r["alive"])).override_failure_message("%s: the burst hit (faces sum %d), the table's foe lost nothing\n%s" % [
			seat, r["burst_sum"], text]).is_less(3)
