extends GdUnitTestSuite
## A human Takedown click on the target's joined Hero answers the core's `hero:<id>` option (GF Advanced Rules v3.6.0 /
## AoF / AoF: Regiments v3.6.1, Takedown: "pick any model in the target unit"). Before, the click was looked up among the
## HOST's models, found nothing and was dropped without a word, and a host down to one model never opened the prompt.
## Where the core lists no Hero option (earlier rules epochs), the click says why the automatic pick stands.
## Real: the main scene, `_solo_choice_local` and its pick prompt. Constructed: a one-model host with a joined Hero.
## RED (on main): the Hero click returns "" in both cases and no line names the refusal.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)   # the prompt waits for the click, as on the table


func after_test() -> void:
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(uid: String, pid: int, x_m: float) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": []}
	var m := ModelInstance.new()
	m.unit = u
	m.is_alive = true
	m.wounds_max = 1
	m.wounds_current = 1
	m.properties = {"weapons": [{"name": "Rifle"}], "equipment": []}
	var n: Node3D = auto_free(Node3D.new())
	n.position = Vector3(x_m, 0, 0)
	m.node = n
	u.models.append(m)
	_main.opr_army_manager.game_units[uid] = u
	return u


## Asks the Takedown choice with `options` against a host of `host_models` models, clicks the Hero once the prompt is
## open; returns the answer.
func _ask_and_click_hero(options: Array, host_models := 1) -> String:
	var shooter := _unit("td_sniper", 1, 0.0)
	var host := _unit("td_host", 2, 0.4)
	for k in host_models - 1:
		var extra: ModelInstance = _unit("td_host_%d" % k, 2, 0.5 + 0.05 * k).models[0]
		_main.opr_army_manager.game_units.erase("td_host_%d" % k)
		extra.unit = host
		host.models.append(extra)
	var hero := _unit("td_hero", 2, 0.45)
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var out := {}
	var ask := func() -> void:
		out["opt"] = await SoloHarness.choice_local(_main, shooter, "takedown_model:td_sniper:td_host", options)
	ask.call()
	var clicked := false
	for _i in 120:
		if out.has("opt"):
			break
		if not clicked:
			clicked = SoloHarness.click_model_pick(_main, hero, 0)
		await get_tree().process_frame
	assert_bool(clicked).override_failure_message("the pick prompt never opened (answer %s)" % [out]).is_true()
	return str(out.get("opt", "still waiting"))


func test_a_hero_click_answers_the_cores_hero_option() -> void:
	assert_str(await _ask_and_click_hero(["slot:0", "hero:td_hero"])).is_equal("hero:td_hero")


## Two host models: the prompt opened on main too, and the Hero click was looked up among the host's models and lost.
func test_a_hero_click_beside_two_host_models_is_not_lost() -> void:
	assert_str(await _ask_and_click_hero(["slot:0", "slot:1", "hero:td_hero"], 2)).is_equal("hero:td_hero")


func test_a_hero_click_without_a_hero_option_says_why_the_automatic_pick_stands() -> void:
	_main.battle_log.clear()
	assert_str(await _ask_and_click_hero(["slot:0", "slot:1"])).is_equal("")
	var said: Array = _main.battle_log.entries().map(func(e) -> String: return str(e.text))
	assert_bool(said.any(func(t: String) -> bool: return t.contains("td_hero cannot be picked under these rules"))) \
		.override_failure_message("no line names the refused Hero click: %s" % [said]).is_true()
