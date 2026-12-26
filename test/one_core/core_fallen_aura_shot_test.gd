extends GdUnitTestSuite
## A rule from a picked aura ends when the aura's carrier falls, in the shot itself and not only in the battle log: "If this model is
## killed, picked models that are deployed lose the rule" (GF: Firefight army books v3.6.1, Regeneration Aura; AoF: Skirmish army
## books v3.6.1, Shred when Shooting Aura).
## Real: the main scene, NmlCore, the table's picks at battle start, the opponent's shots, the player's Start and shots.
## Constructed: three units of one book on one board; every case shoots twice.
## RED before: the log said "Friend loses Regeneration" and Friend rolled its regeneration dice in the same volley; the shooter's Shred
## likewise. The cases with a living carrier are the control.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "models": 1, "tough": 30, "z_step_in": 1.5}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 12, "count": 1, "rules": ["AP(1)"]}
## aura base name -> the picked unit, the book, and what the battle log says when the rule pays
const AURAS := {
	"Regeneration": {"picked": "Friend", "system": "gff", "faction": "voidspace_stalkers", "pays": "regeneration dice"},
	"Shred when Shooting": {"picked": "Gunner", "system": "aofs", "faction": "change_disciples", "pays": "Shred"},
}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)


func after_test() -> void:
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


@warning_ignore('unused_parameter')
func test_a_picked_aura_rule_ends_with_its_carrier(aura: String, human: bool, fallen: bool, test_parameters := [
		["Regeneration", false, false], ["Regeneration", false, true], ["Regeneration", true, false], ["Regeneration", true, true],
		["Shred when Shooting", false, false], ["Shred when Shooting", false, true],
		["Shred when Shooting", true, false], ["Shred when Shooting", true, true]]) -> void:
	if human:
		SoloHarness.start(_main, [2], 1)
	else:
		SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	var row: Dictionary = AURAS[aura]
	var gunner := _unit(row, 1, "Gunner", 0.0, [], RIFLE)
	var friend := _unit(row, 2, "Friend", 12.0, [], {})
	var picked := gunner if row["picked"] == "Gunner" else friend
	var carrier := _unit(row, int(picked.unit_properties["player_id"]), "Carrier", -4.0 if picked == gunner else 16.0, [aura + " Aura"], {})
	carrier.is_activated = true
	AuraPicks.at_battle_start(_main.opr_army_manager)
	assert_array(picked.get_special_rules()).contains([aura + " (aura)"])
	carrier.models[0].is_alive = not fallen
	var from: int = _main.battle_log.entries().size()
	_main.seed_tray_rng(1)
	for _volley in 2:
		gunner.is_activated = false
		if human:
			assert_bool(await _main.core_activation_start(gunner)).is_true()
			await SoloHarness.fire(_main, gunner, friend)
			await RoundHarness.ai_reply_played(_main)   # the round may turn here: the next shot waits for the computer
		else:
			await SoloHarness.ai_shoot_through_core(_main, {"unit": gunner, "moved": false, "action": AiDecision.Action.HOLD})
	var text := "\n".join(_main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"])))
	var loss := "%s loses %s - the aura's bearer has fallen" % [row["picked"], aura]
	assert_int(text.count("Gunner fires Rifle at Friend")).override_failure_message(text).is_equal(2)
	assert_int(text.count(loss)).override_failure_message("said once, over two volleys:\n" + text).is_equal(1 if fallen else 0)
	var paid := text.replace(loss, "").contains(row["pays"])
	assert_bool(paid).override_failure_message("the rule pays only while its carrier lives:\n" + text).is_equal(not fallen)


func _unit(row: Dictionary, player: int, uname: String, x_in: float, rules: Array, weapon: Dictionary) -> GameUnit:
	var u := ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": uname, "x_in": x_in, "rules": rules,
		"game_system": row["system"], "faction_folder": row["faction"]}), weapon)
	u.is_activated = player == 2
	u.models[0].node.set_meta("network_id", 810 + int(x_in))
	u.models[0].node.set_meta("model_instance", u.models[0])
	return u
