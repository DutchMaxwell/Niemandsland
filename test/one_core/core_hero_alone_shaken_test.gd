extends GdUnitTestSuite
## From epoch 199 a living joined Hero that is Shaken makes the whole unit idle, exactly like a Shaken
## host; both flags clear at the end of that activation. A fallen Hero has no effect. Below 199 nothing changes.
## Real: the main scene, NmlCore, the AI body (`SoloHarness.activate_one_ai`), the player's activation start
## (`main.core_activation_start`) and the start-inch roll. Constructed: plain host + joined Hero units (ParityTable).

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const Harness := preload("res://test/one_core/golden_witness_harness.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 1, "count": 1, "rules": []}
const STAFF := {"name": "Staff", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 1, "rules": []}
const BASE := {"quality": 3, "defense": 4, "tough": 1, "z_step_in": 1.2, "game_system": "gf",
	"faction_folder": "alien_hives", "rules": []}

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _enforce_before: bool


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	_enforce_before = GraphicsSettings.enforce_movement_limit
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 1)
	_main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	SoloHarness.auto_saves(_main, true)
	SoloHarness.fast(_main)
	SoloHarness.lesson_paused(_main)
	GraphicsSettings.enforce_movement_limit = true
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before
	GraphicsSettings.enforce_movement_limit = _enforce_before
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _unit(player: int, unit_name: String, x_in: float, rules: Array, models := 3, weapon := RIFLE,
		faction := "alien_hives", system := "gf") -> GameUnit:
	var spec: Dictionary = BASE.merged({"player": player, "name": unit_name, "models": models, "x_in": x_in,
		"rules": rules, "faction_folder": faction, "game_system": system}, true)
	var w: Dictionary = weapon.duplicate()
	w["count"] = models
	return ParityTable._make_unit(_main, spec, w)


func _join(host: GameUnit, hero: GameUnit) -> void:
	hero.unit_properties["attached_to"] = host
	host.unit_properties["attached_heroes"] = [hero]


func _nodes_of(host: GameUnit) -> Array:
	var out: Array = []
	for u in [host] + host.get_attached_heroes():
		for m in (u as GameUnit).models:
			var nd: Node3D = (m as ModelInstance).node
			if nd != null and is_instance_valid(nd):
				out.append(nd)
	return out


func _at(nodes: Array) -> Array:
	return nodes.map(func(nd: Variant) -> Vector3: return (nd as Node3D).global_position)


func _shifted(before: Array, after: Array) -> bool:
	if before.size() != after.size():
		return true
	for i in before.size():
		if (after[i] as Vector3).distance_to(before[i] as Vector3) > 0.001:
			return true
	return false


func _count(lines: Array, needle: String) -> int:
	return lines.filter(func(l: String) -> bool: return l.contains(needle)).size()


func _attack_lines(lines: Array) -> Array:
	return lines.filter(func(l: String) -> bool: return l.contains(" fires ") or l.contains(" charges ") \
		or l.contains(" fights ") or l.contains(" defends") or l.contains(" strikes ") or l.contains(" loses ") \
		or l.ends_with(" destroyed"))


func _cast_lines(lines: Array) -> Array:
	return lines.filter(func(l: String) -> bool: return l.contains(" casts ") or l.contains("cast roll"))


## One whole AI activation (`SoloHarness.activate_one_ai`) of `host`; what moved, what was said, the report and the flags.
func _activate(seed_n: int, host: GameUnit, foe: GameUnit) -> Dictionary:
	var nodes := _nodes_of(host)
	var before := _at(nodes)
	var foe_before := foe.get_alive_count()
	var tokens_before := 0
	for h in host.get_attached_heroes():
		tokens_before += (h as GameUnit).casts_current
	_main.seed_tray_rng(seed_n)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	var runs := CoreActivation.ai_runs
	var done: GameUnit = await SoloHarness.activate_one_ai(_main)
	_main.battle_log.entry_added.disconnect(tap)
	var report: Dictionary = _main.solo_controller.last_report
	var tokens_after := 0
	for h in host.get_attached_heroes():
		tokens_after += (h as GameUnit).casts_current
	return {"done": done, "ran": CoreActivation.ai_runs - runs, "lines": lines, "report": report,
		"idle": bool(report.get("idle_shaken", false)), "moved": _shifted(before, _at(nodes)),
		"attacks": _attack_lines(lines), "casts": _cast_lines(lines), "foe_alive": foe.get_alive_count(),
		"foe_hurt": foe.get_alive_count() != foe_before, "tokens_before": tokens_before, "tokens_after": tokens_after}


func _free(units: Array) -> void:
	Harness._free_units(_main, units)
	_main.solo_controller._peeked_unit = null
	await _main.get_tree().process_frame


## The fixture of the joined pair: host (AI seat 2) and a living joined Hero (Caster with 3 tokens, in range of the foe).
func _pair(hero_tough := 1, hero_shaken := true, hero_rules: Array = ["Hero", "Caster"]) -> Array:
	var host := _unit(2, "Squad", -10.0, [], 3, RIFLE)
	var hero := _unit(2, "Captain", -9.0, hero_rules, 1, STAFF)
	hero.unit_properties["tough"] = hero_tough
	hero.casts_current = 3
	hero.is_shaken = hero_shaken
	_join(host, hero)
	var foe := _unit(1, "Def", 8.0, [], 3, STAFF)
	return [host, hero, foe]


## RED: the computer passes only the host flag to `solo_activation_start`, so a healthy host with a Shaken Hero acts
## (move, attack, spell) instead of idling; neither flag clears and the unit never recovers.
@warning_ignore('unused_parameter')
func test_a_living_shaken_hero_makes_the_computer_idle_and_recovers_on_clear_ground(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var pair := _pair()
	var host: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	var foe: GameUnit = pair[2]
	_main.solo_controller._peeked_unit = host
	var first := await _activate(0, host, foe)
	assert_bool(bool(first["idle"])).override_failure_message("the Shaken Hero did not make the unit idle: %s" % [first["report"]]).is_true()
	assert_bool(bool(first["moved"])).override_failure_message("the unit moved: %s" % [first["lines"]]).is_false()
	assert_array(first["attacks"]).override_failure_message("the unit attacked: %s" % [first["attacks"]]).is_empty()
	assert_array(first["casts"]).override_failure_message("the unit cast a spell: %s" % [first["casts"]]).is_empty()
	assert_int(int(first["tokens_after"])).override_failure_message("a spell token was spent").is_equal(int(first["tokens_before"]))
	assert_int(_count(first["lines"], "recovers from Shaken")).override_failure_message("no recovery line: %s" % [first["lines"]]).is_equal(1)
	assert_bool(host.is_shaken).override_failure_message("the host flag did not clear").is_false()
	assert_bool(hero.is_shaken).override_failure_message("the Hero flag did not clear").is_false()
	# the next activation is normal
	host.is_activated = false
	_main.solo_controller._peeked_unit = host
	_main.opr_army_manager.current_round += 1
	var second := await _activate(1, host, foe)
	var acted: bool = bool(second["moved"]) or not (second["attacks"] as Array).is_empty() \
		or not (second["casts"] as Array).is_empty() or bool(second["foe_hurt"]) or int(second["tokens_after"]) < int(second["tokens_before"])
	assert_bool(bool(second["idle"])).override_failure_message("the next activation was idle again: %s" % [second["report"]]).is_false()
	assert_int(_count(second["lines"], "recovers from Shaken")).override_failure_message("the next activation recovered: %s" % [second["lines"]]).is_equal(0)
	assert_bool(acted).override_failure_message("the next activation did nothing: %s" % [second["lines"]]).is_true()
	await _free([host, hero, foe])


## RED: on Dangerous ground the same healthy host with a Shaken Hero acts; the whole unit must idle, take exactly one
## Dangerous test for the unit, recover and clear both flags, then act normally on its next activation.
@warning_ignore('unused_parameter')
func test_a_living_shaken_hero_makes_the_computer_idle_and_recovers_on_dangerous_ground(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var pair := _pair(2)
	var host: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	var foe: GameUnit = pair[2]
	var painted := Harness._paint_cover(_main, host, _main.terrain_overlay.TerrainType.DANGEROUS)
	_main.solo_controller._peeked_unit = host
	var first := await _activate(7, host, foe)
	Harness._unpaint_cover(_main, painted)
	assert_bool(bool(first["idle"])).override_failure_message("the Shaken Hero did not make the unit idle: %s" % [first["report"]]).is_true()
	assert_bool(bool(first["moved"])).override_failure_message("the unit moved: %s" % [first["lines"]]).is_false()
	assert_array(first["attacks"]).override_failure_message("the unit attacked: %s" % [first["attacks"]]).is_empty()
	assert_array(first["casts"]).override_failure_message("the unit cast a spell: %s" % [first["casts"]]).is_empty()
	assert_int(int(first["tokens_after"])).override_failure_message("a spell token was spent").is_equal(int(first["tokens_before"]))
	assert_int(_count(first["lines"], "Dangerous terrain test")).override_failure_message("not exactly one Dangerous test: %s" % [first["lines"]]).is_equal(1)
	assert_int(_count(first["lines"], "recovers from Shaken")).override_failure_message("no recovery line: %s" % [first["lines"]]).is_equal(1)
	assert_bool(host.is_shaken).override_failure_message("the host flag did not clear").is_false()
	assert_bool(hero.is_shaken).override_failure_message("the Hero flag did not clear").is_false()
	host.is_activated = false
	_main.solo_controller._peeked_unit = host
	_main.opr_army_manager.current_round += 1
	var second := await _activate(1, host, foe)
	var acted: bool = bool(second["moved"]) or not (second["attacks"] as Array).is_empty() \
		or not (second["casts"] as Array).is_empty() or bool(second["foe_hurt"]) or int(second["tokens_after"]) < int(second["tokens_before"])
	assert_bool(bool(second["idle"])).override_failure_message("the next activation was idle again: %s" % [second["report"]]).is_false()
	assert_int(_count(second["lines"], "recovers from Shaken")).override_failure_message("the next activation recovered: %s" % [second["lines"]]).is_equal(0)
	assert_bool(acted).override_failure_message("the next activation did nothing: %s" % [second["lines"]]).is_true()
	await _free([host, hero, foe])


## A fallen Hero that was Shaken has no effect: the unit acts normally and recovers nothing.
@warning_ignore('unused_parameter')
func test_a_fallen_shaken_hero_has_no_effect_on_the_computer(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	var pair := _pair()
	var host: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	var foe: GameUnit = pair[2]
	Harness._kill_models(hero, hero.models.size())
	_main.solo_controller._peeked_unit = host
	var r := await _activate(0, host, foe)
	var acted: bool = bool(r["moved"]) or not (r["attacks"] as Array).is_empty() \
		or not (r["casts"] as Array).is_empty() or bool(r["foe_hurt"]) or int(r["tokens_after"]) < int(r["tokens_before"])
	assert_bool(bool(r["idle"])).override_failure_message("a fallen Hero idled the unit: %s" % [r["report"]]).is_false()
	assert_bool(acted).override_failure_message("the unit did nothing: %s" % [r["lines"]]).is_true()
	assert_int(_count(r["lines"], "recovers from Shaken")).override_failure_message("a fallen Hero recovered: %s" % [r["lines"]]).is_equal(0)
	assert_bool(host.is_shaken).is_false()
	await _free([host, hero, foe])


## The player's start-inch roll: with only the Hero Shaken the unit is idle, so no die is rolled and no roll is kept.
@warning_ignore('unused_parameter')
func test_a_shaken_hero_stops_the_players_start_inch_roll(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	SoloHarness.start(_main, [2], 1)
	var host := _unit(1, "Wolf", 0.0, ["Wolfborn"], 1, BLADE, "wolf_brothers", "gff")
	var hero := _unit(1, "Champion", 0.5, ["Hero"], 1, STAFF, "wolf_brothers", "gff")
	hero.is_shaken = true
	_join(host, hero)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.solo_controller._rng.seed = 7
	var rng_before: int = _main.solo_controller._rng.state
	assert_bool(await _main.core_activation_start(host)).override_failure_message("the activation did not open").is_true()
	_main.battle_log.entry_added.disconnect(tap)
	var kept: bool = host.unit_properties.has("bounding_roll")
	var rolled := CoreActivation.rolled_inches(host)
	var rng_after: int = _main.solo_controller._rng.state
	var said := _count(lines, "Wolfborn:")
	await _main.core_activation_cancel(host)
	await _free([host, hero])
	assert_bool(kept).override_failure_message("a start-inch roll was kept: %s" % [lines]).is_false()
	assert_float(rolled).override_failure_message("a start-inch roll was used: %.1f" % rolled).is_equal(0.0)
	assert_int(said).override_failure_message("the start-inch roll was said: %s" % [lines]).is_equal(0)
	assert_int(rng_after).override_failure_message("the start-inch die was drawn").is_equal(rng_before)


## Control at 198: a Shaken Hero does not idle the computer and does not stop the player's start-inch roll.
@warning_ignore('unused_parameter')
func test_control_at_198_a_shaken_hero_changes_nothing(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS - 1
	var pair := _pair()
	var host: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	var foe: GameUnit = pair[2]
	_main.solo_controller._peeked_unit = host
	var r := await _activate(0, host, foe)
	var acted: bool = bool(r["moved"]) or not (r["attacks"] as Array).is_empty() \
		or not (r["casts"] as Array).is_empty() or bool(r["foe_hurt"]) or int(r["tokens_after"]) < int(r["tokens_before"])
	assert_bool(bool(r["idle"])).override_failure_message("below 199 a Shaken Hero idled the computer: %s" % [r["report"]]).is_false()
	assert_bool(acted).override_failure_message("below 199 the unit did nothing: %s" % [r["lines"]]).is_true()
	assert_int(_count(r["lines"], "recovers from Shaken")).override_failure_message("below 199 the unit recovered: %s" % [r["lines"]]).is_equal(0)
	assert_bool(host.is_shaken).is_false()
	assert_bool(hero.is_shaken).override_failure_message("below 199 the Hero flag changed").is_true()
	await _free([host, hero, foe])
	# the player's start-inch roll still rolls below 199
	SoloHarness.start(_main, [2], 1)
	var p_host := _unit(1, "Wolf", 0.0, ["Wolfborn"], 1, BLADE, "wolf_brothers", "gff")
	var p_hero := _unit(1, "Champion", 0.5, ["Hero"], 1, STAFF, "wolf_brothers", "gff")
	p_hero.is_shaken = true
	_join(p_host, p_hero)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	_main.solo_controller._rng.seed = 7
	var rng_before: int = _main.solo_controller._rng.state
	assert_bool(await _main.core_activation_start(p_host)).override_failure_message("the activation did not open").is_true()
	_main.battle_log.entry_added.disconnect(tap)
	var kept: bool = p_host.unit_properties.has("bounding_roll")
	var rolled := CoreActivation.rolled_inches(p_host)
	var rng_after: int = _main.solo_controller._rng.state
	var said := _count(lines, "Wolfborn:")
	await _main.core_activation_cancel(p_host)
	await _free([p_host, p_hero])
	assert_bool(kept).override_failure_message("below 199 no start-inch roll was kept: %s" % [lines]).is_true()
	assert_float(rolled).override_failure_message("below 199 no start-inch roll was used").is_greater(0.0)
	assert_int(said).override_failure_message("below 199 the start-inch roll was not said: %s" % [lines]).is_equal(1)
	assert_int(rng_after).override_failure_message("below 199 the start-inch die was not drawn").is_not_equal(rng_before)


## Control at 198: a Shaken host still idles and recovers as today.
@warning_ignore('unused_parameter')
func test_control_at_198_a_shaken_host_still_idles(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS - 1
	var pair := _pair(1, false)
	var host: GameUnit = pair[0]
	var hero: GameUnit = pair[1]
	var foe: GameUnit = pair[2]
	host.is_shaken = true
	_main.solo_controller._peeked_unit = host
	var r := await _activate(0, host, foe)
	assert_bool(bool(r["idle"])).override_failure_message("below 199 a Shaken host did not idle: %s" % [r["report"]]).is_true()
	assert_bool(bool(r["moved"])).override_failure_message("below 199 a Shaken host moved: %s" % [r["lines"]]).is_false()
	assert_int(_count(r["lines"], "recovers from Shaken")).override_failure_message("below 199 a Shaken host did not recover: %s" % [r["lines"]]).is_equal(1)
	assert_bool(host.is_shaken).override_failure_message("below 199 the host flag did not clear").is_false()
	assert_bool(hero.is_shaken).override_failure_message("below 199 the mirror did not clear the Hero flag").is_false()
	await _free([host, hero, foe])


## Teleport and Ethereal are not offered while only the joined Hero is Shaken: the whole unit is idle from 199.
## RED: TeleportLanding.offer reads unit.is_shaken only, so the landing opens although the Hero is Shaken.
@warning_ignore('unused_parameter')
func test_a_shaken_hero_offers_no_teleport_or_ethereal_landing(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	SoloHarness.start(_main, [2], 1)
	for row in [["gff", "wormhole_daemons_of_change", "Teleport"], ["aofs", "shadow_stalkers", "Ethereal"]]:
		var host := _unit(1, "Scout", 0.0, [row[2]], 1, RIFLE, row[1], row[0])
		var hero := _unit(1, "Captain", 0.5, ["Hero"], 1, STAFF, row[1], row[0])
		hero.is_shaken = true
		_join(host, hero)
		var done := [false, false]
		var run := func() -> void:
			var ok: bool = await TeleportLanding.offer(_main, host, [{"t": "intent", "kind": AiDecision.Action.ADVANCE}], {})
			done[0] = ok
			done[1] = true
		run.call()
		await _main.get_tree().process_frame
		var ghost := _main.get_node_or_null("TeleportLanding") as PlacementGhost
		var offered := ghost != null
		if offered:
			ghost._finish(false)
			for i in 8:
				if done[1]:
					break
				await _main.get_tree().process_frame
		await _free([host, hero])
		assert_bool(offered).override_failure_message("%s was offered while the joined Hero is Shaken" % row[2]).is_false()
		assert_bool(done[1]).override_failure_message("%s did not return" % row[2]).is_true()


## The auto-point shooting preview is closed while only the joined Hero is Shaken.
## RED: main._solo_auto_point_can_shoot reads unit.is_shaken only, so Advance still offers its shot.
@warning_ignore('unused_parameter')
func test_a_shaken_hero_closes_the_auto_point_shooting_preview(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	SoloHarness.start(_main, [2], 1)
	var host := _unit(1, "Squad", 0.0, [], 1, RIFLE)
	var hero := _unit(1, "Captain", 0.5, ["Hero"], 1, STAFF)
	hero.is_shaken = true
	_join(host, hero)
	var advance := SoloHarness.auto_point_can_shoot(_main, host, AiDecision.Action.ADVANCE)
	var rush := SoloHarness.auto_point_can_shoot(_main, host, AiDecision.Action.RUSH)
	hero.is_shaken = false
	var steady := SoloHarness.auto_point_can_shoot(_main, host, AiDecision.Action.ADVANCE)
	await _free([host, hero])
	assert_bool(advance).override_failure_message("Advance preview shoots while the joined Hero is Shaken").is_false()
	assert_bool(rush).override_failure_message("Rush preview shoots while the joined Hero is Shaken").is_false()
	assert_bool(steady).override_failure_message("a steady Advance preview lost its shot").is_true()


## A player drag while only the joined Hero is Shaken is noted like a Shaken host: one warning line and the
## unit stays Shaken. RED: drop_refused and moved_while_shaken read gu.is_shaken only, so the drag is not noted.
@warning_ignore('unused_parameter')
func test_a_shaken_hero_notes_a_drag_and_the_unit_stays_shaken(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	SoloHarness.start(_main, [2], 1)
	var host := _unit(1, "Squad", -10.0, [], 1, RIFLE)
	var hero := _unit(1, "Captain", -9.0, ["Hero"], 1, STAFF)
	hero.is_shaken = true
	_join(host, hero)
	var lines: Array = []
	var tap := func(e: Dictionary) -> void: lines.append(str(e["text"]))
	_main.battle_log.entry_added.connect(tap)
	assert_bool(await E2EBoot.start_activation(_main, host)).override_failure_message("the host did not start").is_true()
	var both: Array = host.get_alive_models() + hero.get_alive_models()
	await SkirmishTable.over(self, _main, _runner).walk(host, -3.0, 0.0, CoreActivation.CAP_ADVANCE, both)
	await _main.radial_menu_controller.card_end_activation(host)
	_main.battle_log.entry_added.disconnect(tap)
	var warned := lines.filter(func(l: String) -> bool: return l.contains("moved while Shaken") and l.contains("Squad"))
	var stayed := hero.is_shaken
	var recovered := _count(lines, "recovers from Shaken")
	await _free([host, hero])
	assert_int(warned.size()).override_failure_message("no drag warning: %s" % [lines]).is_equal(1)
	assert_bool(stayed).override_failure_message("the dragged unit recovered: %s" % [lines]).is_true()
	assert_int(recovered).override_failure_message("the dragged unit recovered: %s" % [lines]).is_equal(0)


## A table whose Start Game nobody pressed opens no activation. Ending a Shaken unit there asked the open activation
## where the unit started and stopped with a script error. RED: start_rows reads a session that does not exist.
@warning_ignore('unused_parameter')
func test_a_shaken_unit_ends_before_the_game_is_started(timeout := 600000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "no NmlCore") -> void:
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
	var unit := _unit(1, "Squad", -10.0, [])
	var other := _unit(1, "Other", -5.0, [])   # one unit still to act: the round does not end and clear the mark
	unit.is_shaken = true
	await _main.radial_menu_controller.card_toggle_activation(unit)
	var asked: bool = CoreActivation.moved_while_shaken(_main, unit)
	var ended := unit.is_activated
	await _free([unit, other])
	assert_bool(ended).override_failure_message("the End did not go through").is_true()
	assert_bool(asked).override_failure_message("a unit that never moved counts as moved").is_false()
