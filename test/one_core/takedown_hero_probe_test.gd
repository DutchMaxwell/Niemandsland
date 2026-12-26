extends GdUnitTestSuite
## A human Takedown shot at a ONE-model host with a joined Hero asks the shooter's pick (GF Advanced Rules v3.6.0,
## Takedown: "pick any model in the target unit"; the core's `takedown_choice` lists the host's slot and `hero:<key>`).
## The table probes the shot's Takedown pick for every Takedown shooter and the core decides whether 2+ options exist;
## before, the table counted the HOST's living models and never probed here, so the Hero could not be picked at all.
## Real: the main scene, NmlCore, `CoreActivation.pending_choices` and `drive`, the owner-choice door, the pick prompt.
## Constructed: the units (ParityTable) and the hit die in the transcript.
## RED (on main): no `takedown_model` probe for the one-model host, so the prompt never opens and the host is hit.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const RosterSweep := preload("res://test/one_core/roster_sweep.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const TAKEDOWN_HERO_EPOCH := 180   # the core's EPOCH_180_TAKEDOWN_HERO
const JOINED_HERO_PICK_EPOCH := 192   # the core's EPOCH_192_TAKEDOWN_JOINED_HERO_PICK

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _epoch_before: int
var _lines: Array = []


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main, false)   # the pick prompt waits for the click, as on the table
	SoloHarness.fast(_main)
	SoloHarness.auto_saves(_main)
	SoloHarness.lesson_paused(_main)
	assert_int(AiActRecorder.rules_epoch).is_greater_equal(TAKEDOWN_HERO_EPOCH)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	_main.battle_log.entry_added.disconnect(_tap)
	SoloHarness.instant(_main)
	CoreActivation._choice_on.erase("post_melee")
	CoreActivation._choice_on.erase("strike_back")
	CoreActivation.reset_all(_main)
	AiActRecorder.rules_epoch = _epoch_before
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


## [sniper (human, one Takedown rifle), host (AI, `host_models` models), hero (AI, joined to the host)].
func _table(host_models := 1) -> Array[GameUnit]:
	var sniper := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Sniper", "models": 1, "x_in": 0.0}, true),
		{"name": "Long Rifle", "range_in": 30, "attacks": 1, "count": 1, "rules": ["Takedown"]})
	var host := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Guard", "models": host_models, "x_in": 12.0}, true), {})
	var hero := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Captain", "models": 1, "x_in": 13.0,
		"rules": ["Hero"]}, true), {})
	EquipmentDistributor.attach_hero_to_unit(hero, host)
	return [sniper, host, hero]


@warning_ignore('unused_parameter')
func test_a_one_model_host_with_a_joined_hero_asks_the_pick_and_the_hero_click_lands(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := _table()
	var sniper: GameUnit = units[0]
	var host: GameUnit = units[1]
	var hero: GameUnit = units[2]
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": host.unit_id}]
	var key := "takedown_model:%s:%s" % [sniper.unit_id, host.unit_id]
	assert_array(CoreActivation.pending_choices(_main, sniper, intent)).override_failure_message(
		"the seam never probes the one-model host's pick").contains([key])
	var h := CoreActivation.capture(_main)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, sniper, intent + [{"t": "faces", "faces": [6]}], false)
	go.call()
	var clicked := false
	var until := Time.get_ticks_msec() + 20000   # a time budget: the prompt waits on real-time pacing, not on frames
	while Time.get_ticks_msec() < until and done[0] == null:
		if not clicked:
			clicked = SoloHarness.click_model_pick(_main, hero, 0)
		await get_tree().process_frame
	assert_bool(clicked).override_failure_message("the pick prompt never opened: %s" % [_lines]).is_true()
	assert_bool(done[0] != null).override_failure_message("the activation never finished: %s" % [_lines]).is_true()
	var picks: Array = _lines.filter(func(l: String) -> bool: return l.contains("Takedown") and l.contains("Captain"))
	assert_array(picks).override_failure_message("no Takedown line names the Hero: %s" % [_lines]).is_not_empty()
	RosterSweep.free_units(_main, units)


## From epoch 192 (GF v3.6.1 p.2, Takedown: "pick any model in the target unit"; a joined Hero is part of the unit): a
## shot NAMED at the joined Hero hits the host's unit, and the core asks the pick over the host's models and its Heroes. The
## table answers by the option that names the clicked model, never by the named key's slots. Host of two models + Hero;
## the shooter clicks `click`'s model `index`. Returns the units, the drive's step and the battle-log lines.
func _named_hero_pick(click: int, index: int) -> Array:
	AiActRecorder.rules_epoch = JOINED_HERO_PICK_EPOCH
	var units := _table(2)
	var sniper: GameUnit = units[0]
	var hero: GameUnit = units[2]
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": hero.unit_id}]
	var key := "takedown_model:%s:%s" % [sniper.unit_id, hero.unit_id]
	assert_array(CoreActivation.pending_choices(_main, sniper, intent)).override_failure_message(
		"the seam never probes the pick named at the Hero").contains([key])
	var h := CoreActivation.capture(_main)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, sniper, intent + [{"t": "faces", "faces": [6]}, {"t": "faces", "faces": [1]}],
			false)   # the hit, then the picked model's failed save
	go.call()
	var clicked := false
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until and done[0] == null:
		if not clicked:
			clicked = SoloHarness.click_model_pick(_main, units[click], index)
		await get_tree().process_frame
	assert_bool(clicked).override_failure_message("the pick prompt never opened: %s" % [_lines]).is_true()
	assert_bool(done[0] != null).override_failure_message("the activation never finished: %s" % [_lines]).is_true()
	return units


@warning_ignore('unused_parameter')
func test_a_shot_named_at_the_hero_lands_a_hero_click_on_the_hero_at_192(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := await _named_hero_pick(2, 0)
	var host: GameUnit = units[1]
	var hero: GameUnit = units[2]
	assert_array([host.get_alive_count(), hero.get_alive_count()]) \
		.override_failure_message("the clicked Hero is not the one that fell: %s" % [_lines]).is_equal([2, 0])
	RosterSweep.free_units(_main, units)


@warning_ignore('unused_parameter')
func test_a_shot_named_at_the_hero_lands_a_host_click_on_that_host_model_at_192(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := await _named_hero_pick(1, 0)
	var host: GameUnit = units[1]
	var hero: GameUnit = units[2]
	# the core's automatic pick is the host's LAST model, so the clicked first one tells the answer from the default
	assert_array([host.models[0].is_alive, host.models[1].is_alive, hero.get_alive_count()]) \
		.override_failure_message("the clicked first host model is not the one that fell: %s" % [_lines]) \
		.is_equal([false, true, 1])
	RosterSweep.free_units(_main, units)


## Melee: `charger` charges `charged` and `asker`, the owner of the Takedown weapon, clicks the Hero. Returns nothing; the click and
## the end of the activation are asserted here, the losses by the caller.
func _melee_hero_pick(charger: GameUnit, charged: GameUnit, asker: GameUnit, hero: GameUnit, faces: Array) -> void:
	hero.unit_properties["defense"] = 2   # the picked Hero saves at its own Defense 2+, not the host's 4+
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": charged.unit_id,
		"no_defender_step": false}]
	var key := "takedown_model:%s:%s:melee" % [asker.unit_id, (charged if asker == charger else charger).unit_id]
	CoreActivation._choice_on["post_melee"] = false   # the winner's consolidation drag is not this test's choice
	CoreActivation._choice_on["strike_back"] = false   # nor is the choice to strike back
	assert_array(CoreActivation.pending_choices(_main, charger, intent)).override_failure_message(
		"the seam never probes the melee pick").contains([key])
	var h := CoreActivation.capture(_main)
	var done := [null]
	var go := func() -> void:
		done[0] = await CoreActivation.drive(_main, h, charger, intent + faces.map(func(f: int) -> Dictionary:
			return {"t": "faces", "faces": [f]}), charger != asker)   # the asker is the player's
	go.call()
	var clicked := false
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until and done[0] == null:
		if not clicked:
			clicked = SoloHarness.click_model_pick(_main, hero, 0)
		await get_tree().process_frame
	assert_bool(clicked).override_failure_message("the pick prompt never opened: %s" % [_lines]).is_true()
	assert_bool(done[0] != null).override_failure_message("the activation never finished: %s" % [_lines]).is_true()
	assert_bool(_lines.any(func(l: String) -> bool: return l.ends_with("saves at its own Defense 2+"))) \
		.override_failure_message("no line names the Hero's own Defense: %s" % [_lines]).is_true()


func _brute() -> GameUnit:
	return ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Brute", "models": 1, "x_in": 9.0}, true),
		{"name": "Garrotte", "range_in": 0, "attacks": 1, "count": 1, "rules": ["Takedown"]})


## From epoch 192, melee: a Takedown charge at a host with a joined Hero offers the Hero beside the host's models
## (the core's `hero:<key>` option), and the shooter's Hero click lands on the Hero. RED below 192: the melee pick lists
## the host's models only, so the click finds no option and the automatic pick takes a host model.
@warning_ignore('unused_parameter')
func test_a_melee_takedown_hero_click_lands_on_the_joined_hero_at_192(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	AiActRecorder.rules_epoch = JOINED_HERO_PICK_EPOCH
	var units := _table(2)
	var brute := _brute()
	units.append(brute)
	await _melee_hero_pick(brute, units[1], brute, units[2], [6, 1, 6])   # the hit, the picked model's failed save, passed morale
	assert_array([units[1].get_alive_count(), units[2].get_alive_count()]) \
		.override_failure_message("the clicked Hero is not the one that fell: %s" % [_lines]).is_equal([2, 0])
	RosterSweep.free_units(_main, units)


## The same pick at a unit of ONE model with a joined Hero, two models to choose from. RED on main: the table counted the unit's
## own models before it probed, so the melee pick never opened and the unit's last model fell.
@warning_ignore('unused_parameter')
func test_a_melee_takedown_at_a_one_model_unit_with_a_joined_hero_asks(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := _table(1)
	var brute := _brute()
	units.append(brute)
	await _melee_hero_pick(brute, units[1], brute, units[2], [6, 1, 6])
	assert_array([units[1].get_alive_count(), units[2].get_alive_count()]) \
		.override_failure_message("the clicked Hero is not the one that fell: %s" % [_lines]).is_equal([1, 0])
	RosterSweep.free_units(_main, units)


## And in the strike back: the computer's unit of one model with a joined Hero charges, the player's Takedown bearer strikes back.
@warning_ignore('unused_parameter')
func test_a_takedown_strike_back_at_a_one_model_unit_with_a_joined_hero_asks(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var units := _table(1)
	var brute := _brute()
	units.append(brute)
	await _melee_hero_pick(units[1], brute, brute, units[2], [6, 1, 6])
	assert_array([units[1].get_alive_count(), units[2].get_alive_count()]) \
		.override_failure_message("the clicked Hero is not the one that fell: %s" % [_lines]).is_equal([1, 0])
	RosterSweep.free_units(_main, units)


## One model without a Hero is no choice: the probe is sent, the core asks nothing.
@warning_ignore('unused_parameter')
func test_a_melee_takedown_at_a_single_model_asks_nothing(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var guard := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Guard", "models": 1, "x_in": 12.0}, true), {})
	var units: Array[GameUnit] = [_brute(), guard]
	CoreActivation._choice_on["post_melee"] = false
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": guard.unit_id, "no_defender_step": false}]
	var h := CoreActivation.capture(_main)
	var step: Variant = await CoreActivation.drive(_main, h, units[0], intent + [{"t": "faces", "faces": [6]}, {"t": "faces", "faces": [1]}], false)
	assert_object(step).is_not_null()
	assert_bool(SoloHarness.model_pick_open(_main)).is_false()
	assert_int(guard.get_alive_count()).override_failure_message("%s" % [_lines]).is_equal(0)
	RosterSweep.free_units(_main, units)


## A melee Takedown pick after an earlier casualty in the same activation: the charger's Impact kills one host model
## before the strike, so the core's melee options are capture slots that skip the dead one (`slot:1, slot:2`). A click on
## the first LIVING host model answers the option at its living position and takes the wound. RED (the #5412 guard): the
## click looked for `slot:0`, found none, said "the core does not offer" and the automatic pick (the last model) stood.
@warning_ignore('unused_parameter')
func test_a_melee_takedown_click_after_an_impact_casualty_lands_on_the_clicked_model(timeout := 300000,
		do_skip := not ClassDB.class_exists("NmlCore"), skip_reason := "NmlCore extension not loaded") -> void:
	var host := ParityTable._make_unit(_main, SIDE.merged({"player": 2, "name": "Guard", "models": 3, "x_in": 12.0}, true), {})
	var brute := ParityTable._make_unit(_main, SIDE.merged({"player": 1, "name": "Brute", "models": 1, "x_in": 9.0,
		"rules": ["Impact(1)"]}, true), {"name": "Garrotte", "range_in": 0, "attacks": 1, "count": 1, "rules": ["Takedown"]})
	var units: Array[GameUnit] = [brute, host]
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": host.unit_id,
		"no_defender_step": false}]
	CoreActivation._choice_on["post_melee"] = false   # the winner's consolidation drag is not this test's choice
	var h := CoreActivation.capture(_main)
	var done := [null]
	var go := func() -> void:   # Impact hits and kills, then the Takedown hits and the pick fails its save
		done[0] = await CoreActivation.drive(_main, h, brute, intent + [{"t": "faces", "faces": [6]}, {"t": "faces", "faces": [1]},
			{"t": "faces", "faces": [6]}, {"t": "faces", "faces": [1]}, {"t": "faces", "faces": [6]}], false)   # ... and passed morale
	go.call()
	var clicked: ModelInstance = null
	var until := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < until and done[0] == null:
		if clicked == null and SoloHarness.model_pick_open(_main):
			clicked = host.get_alive_models()[0]
			SoloHarness.click_model_pick(_main, host, host.models.find(clicked))
		await get_tree().process_frame
	assert_object(clicked).override_failure_message("the pick prompt never opened: %s" % [_lines]).is_not_null()
	assert_bool(done[0] != null).override_failure_message("the activation never finished: %s" % [_lines]).is_true()
	assert_int(host.models.find(clicked)).override_failure_message("Impact killed no model before the pick: %s" % [_lines]) \
		.is_greater(0)
	assert_array([clicked.is_alive, host.get_alive_count()]) \
		.override_failure_message("the clicked first living model is not the one that fell: %s" % [_lines]).is_equal([false, 1])
	RosterSweep.free_units(_main, units)
