extends GdUnitTestSuite
## AI-G4 row F-H1a (rules 3.6, EPOCH_73_V36): the recorder names the LEG of every tray roll.
##
## The table's activation is [movement] -> dangerous-terrain test -> spell cast -> volley. The core prices a
## cast as an expectation and rolls no cast die, so the replay gates CUT the cast and spell legs. The cases that
## drove the table's deleted `_solo_resolve_ai_casts` (one-core-cast D4/D5) went with it: the door's own cast leg
## (`CoreActivation._cast_leg_end`) is pinned in `test/one_core/cast_door_test.gd` (each `_run` returns the `pre`
## lines the door wrote). The `pre` WRITER (`_solo_record_pre_leg`) and the hand-over of the flags taken before the
## Dangerous test (`_solo_act_flags`, read by the cast leg's tail) are pinned here. Until now they found the legs by
## re-parsing the battle log. From EPOCH_73_V36 dice.jsonl stamps `leg` (cast / spell / dangerous /
## main) on every roll, and acts.jsonl gets a `kind:"pre"` line joined by `act` (the act line itself is
## flushed before the activation runs) with the units the cast leg changed: {uid: {alive, shaken}}.
## Below 73 nothing is written, byte-identical. Every test drives the live resolvers over main.tscn.

const Boot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const _DUMP_DIR := "user://g4_h1a_test_tmp"

var _runner: GdUnitSceneRunner
var _main: Node
var _roots: Array
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36
	Boot.arm_harness_mode()
	_roots = Boot.root_children(get_tree())
	_runner = scene_runner(Boot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [1, 2], 2)
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)
	DirAccess.make_dir_recursive_absolute(_DUMP_DIR)
	# Both recorders cache their env check + stream in statics — reset per test (the idiom of
	# e2e_dice_recorder_roll_kind_test.gd and ai_planner_act_recorder_test.gd).
	AiDiceRecorder._checked = false
	AiDiceRecorder._stream = null
	AiDiceRecorder._count = 0
	AiActRecorder._checked = false
	AiActRecorder._stream = null
	AiActRecorder._header_written = false
	AiActRecorder._count = 0
	OS.set_environment("NML_DICE_DUMP", ProjectSettings.globalize_path(_DUMP_DIR))
	OS.set_environment("NML_ACT_DUMP", ProjectSettings.globalize_path(_DUMP_DIR))


func after_test() -> void:
	AiDiceRecorder.close()
	AiActRecorder.close()
	OS.set_environment("NML_DICE_DUMP", "")
	OS.set_environment("NML_ACT_DUMP", "")
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests - restore
	var d := DirAccess.open(_DUMP_DIR)
	if d != null:
		for f in d.get_files():
			d.remove(f)
	DirAccess.remove_absolute(_DUMP_DIR)
	Boot.free_stray_root_nodes(get_tree(), _roots)
	_main = null
	_runner = null


func _lines(file: String) -> Array:
	var out: Array = []
	var f := FileAccess.open(_DUMP_DIR.path_join(file), FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line()
		if line != "":
			out.append(JSON.parse_string(line))
	f.close()
	return out


func _legs() -> Array:
	var legs: Array = []
	for rec in _lines("dice.jsonl"):
		legs.append(str((rec as Dictionary).get("leg", "<none>")))
	return legs


func _foe() -> GameUnit:
	var positions: Array = []
	for i in range(5):
		positions.append(Vector3(6.0 * INCH, 0, 0.03 * i))
	var u := Boot.make_unit(_main, 2, "Brutes", positions)
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	for m in u.models:
		(m as ModelInstance).wounds_max = 1
		(m as ModelInstance).wounds_current = 1
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func test_a_dangerous_terrain_test_is_its_own_leg() -> void:
	var u := _foe()
	await CoreActivation.run_dangerous(_main, u, 3)
	assert_array(_legs()).is_equal(["dangerous"])


func _pre_lines() -> Array:
	return _lines("acts.jsonl").filter(func(l: Variant) -> bool: return str((l as Dictionary).get("kind", "")) == "pre")


func _caster() -> GameUnit:
	var c := Boot.make_unit(_main, 1, "Mystic", [Vector3.ZERO])
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	opr.weapons = ws
	c.source_type = "opr"
	c.source_data = opr
	_main.opr_army_manager.game_units[c.unit_id] = c
	return c


## The activation's act line + header, written the way the planner pick writes them (live capture).
func _open_act(caster: GameUnit) -> void:
	var state: Dictionary = _main.solo_controller.capture_board()
	var pending := AiActRecorder.begin(state, 1, [caster], Callable())
	AiActRecorder.finish(pending, {"used": true, "unit_key": caster.unit_id,
		"action": {"unit": caster.unit_id, "kind": 0, "dest": [0.0, 0.0, 0.0]}})


## A five-model, two-wound unit of the caster's side: the shooter whose own dangerous-terrain test the gates cut.
func _shooter() -> GameUnit:
	var positions: Array = []
	for i in range(5):
		positions.append(Vector3(0.0, 0, 0.03 * i))
	var u := Boot.make_unit(_main, 1, "Runners", positions)
	var opr := OPRApiClient.OPRUnit.new()
	var ws: Array[OPRApiClient.OPRWeapon] = []
	opr.weapons = ws
	u.source_type = "opr"
	u.source_data = opr
	for m in u.models:
		(m as ModelInstance).wounds_max = 2
		(m as ModelInstance).wounds_current = 2
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _wounds_of(u: GameUnit) -> Array:
	return u.get_alive_models().map(func(m: Variant) -> int: return (m as ModelInstance).wounds_current)


func _wounds_total(u: GameUnit) -> int:
	return _wounds_of(u).reduce(func(a: int, b: int) -> int: return a + b, 0)


const BREATH_OF_CHANGE := {"kind": "buff", "grants_rule": "Bane when Shooting", "duration": "once"}


## AI-G4 row H-DANG-CUT (rules 3.6, EPOCH_73_V36): when a cast follows the dangerous-terrain test the gates cut BOTH
## legs, so the shooter's own losses from that test must come from the pre block - and a snapshot taken AFTER the test
## never shows them. The activation takes the snapshot before the test and hands it to the cast leg
## (`_solo_act_flags`); the unit's wounds ride along (a Tough model that survived at half Tough is the morale
## trigger). Live path: the real dangerous resolver over a real five-model unit, then the cast leg's tail
## (`CoreActivation._casts_tail`, the reader of the hand-over where the core resolves no cast).
func test_the_pre_block_carries_the_shooters_own_dangerous_terrain_losses() -> void:
	var runner := _shooter()
	_foe()
	_open_act(runner)
	var start: Dictionary = SoloHarness.unit_flags(_main)   # what the activation takes before the dangerous test
	_main.seed_tray_rng(1)
	var tries := 0
	while _wounds_total(runner) == 10 and tries < 30:
		await CoreActivation.run_dangerous(_main, runner, 6)
		tries += 1
	assert_int(_wounds_total(runner)).override_failure_message("fixture broken: the dangerous test must wound the runners").is_less(10)
	SoloHarness.hand_over_flags(_main, start)   # the activation's hand-over to the cast leg
	CoreActivation._casts_tail(_main)
	assert_int(SoloHarness.flags_handed_over(_main)).override_failure_message("the hand-over is used once").is_equal(0)
	var pre := _pre_lines()
	assert_int(pre.size()).override_failure_message("one pre line per cast leg").is_equal(1)
	if pre.is_empty():
		return
	var units: Dictionary = (pre[0] as Dictionary).get("units", {})
	assert_bool(units.has(runner.unit_id)).override_failure_message("the shooter is not in pre: %s" % str(pre[0])).is_true()
	var rec: Dictionary = units.get(runner.unit_id, {})
	assert_int(int(rec.get("alive", -1))).is_equal(runner.get_alive_count())
	var wounds: Array = (rec.get("wounds", []) as Array).map(func(v: Variant) -> int: return int(v))   # JSON numbers are floats
	assert_array(wounds).override_failure_message("pre: %s" % str(rec)).is_equal(_wounds_of(runner))


## AI-G4 row C-GRANTED-RANGE, the pre half: a cast that grants a unit shooting reach ("+8 inches" from Lust Boon's
## Enhanced Lustbound) is a change of the unit the core cannot read from its static rules, so the pre block names it:
## `reach` = the growth of the unit's shooting-range bonus over the cast leg, inches. Live path: the real token
## stamp (`_solo_refresh_spell_stamps`, the one every volley and range ring reads) and the real pre writer.
func test_the_pre_block_carries_a_spell_granted_reach() -> void:
	var caster := _caster()
	_open_act(caster)
	var start: Dictionary = SoloHarness.unit_flags(_main)
	SoloHarness.grant_reach(_main, caster, 8)
	assert_int(CoreActivation.boardless_range_bonus_in(caster)).override_failure_message("fixture broken: the stamp must reach the range read").is_equal(8)
	SoloHarness.record_pre_leg(_main, start)
	var pre := _pre_lines()
	assert_int(pre.size()).is_equal(1)
	if pre.is_empty():
		return
	var units: Dictionary = (pre[0] as Dictionary).get("units", {})
	assert_bool(units.has(caster.unit_id)).override_failure_message("pre: %s" % str(pre[0])).is_true()
	assert_int(int((units.get(caster.unit_id, {}) as Dictionary).get("reach", 0))).is_equal(8)


## AI-G4 round 5, row R6 F-PRE-TOKENS: a grant that was already on the unit when the cast leg began is in the act line's
## ledger: pre names only the grants the leg ADDED (one, though the unit now holds two), so the gate never stacks a token
## the state already carries. Live path: the real token placement (the one the door's landing calls) and the real pre writer.
func test_pre_names_only_the_grants_the_cast_leg_added() -> void:
	var caster := _caster()
	SoloHarness.place_spell_tokens(_main, "Breath of Change", [caster], BREATH_OF_CHANGE)
	_open_act(caster)
	var start: Dictionary = SoloHarness.unit_flags(_main)
	SoloHarness.place_spell_tokens(_main, "Breath of Change", [caster], BREATH_OF_CHANGE)   # the cast leg's own grant
	SoloHarness.record_pre_leg(_main, start)
	var units: Dictionary = (_pre_lines()[0] as Dictionary).get("units", {})
	assert_array((units.get(caster.unit_id, {}) as Dictionary).get("grants", [])) \
		.override_failure_message("pre: %s" % str(units)).is_equal(["Bane when Shooting"])
	assert_int(SoloHarness.spell_mods_of(_main, caster).size()).is_equal(2)


## CONTROL: a cast leg that grants no rule (a damage spell's casualties) leaves no `grants` key on anyone.
func test_a_cast_that_grants_nothing_writes_no_grants_key() -> void:
	var caster := _caster()
	var foe := _foe()
	_open_act(caster)
	var start: Dictionary = SoloHarness.unit_flags(_main)
	(foe.models[1] as ModelInstance).is_alive = false   # the leg's casualty
	SoloHarness.record_pre_leg(_main, start)
	var units: Dictionary = (_pre_lines()[0] as Dictionary).get("units", {})
	assert_bool(units.has(foe.unit_id)).override_failure_message("the changed unit is not listed: %s" % str(units)).is_true()
	for uid in units:
		assert_bool((units[uid] as Dictionary).has("grants")).override_failure_message("pre: %s" % str(units)).is_false()


## Below EPOCH_73_V36 nothing new is written: no leg on a tray roll and no pre line, neither from the pre writer nor
## from the cast leg's tail, though the same changes are on the table (a casualty, a grant, a Dangerous test).
func test_below_epoch_73_nothing_new_is_written() -> void:
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36 - 1
	var caster := _caster()
	var foe := _foe()
	_open_act(caster)
	var start: Dictionary = SoloHarness.unit_flags(_main)
	await CoreActivation.run_dangerous(_main, foe, 3)
	(foe.models[1] as ModelInstance).is_alive = false
	SoloHarness.place_spell_tokens(_main, "Breath of Change", [caster], BREATH_OF_CHANGE)
	SoloHarness.record_pre_leg(_main, start)
	SoloHarness.hand_over_flags(_main, start)
	CoreActivation._casts_tail(_main)
	assert_array(_legs().filter(func(l: Variant) -> bool: return l != "<none>")).is_empty()
	assert_array(_pre_lines()).is_empty()
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36   # CONTROL: the same writer at 73 writes the line
	SoloHarness.record_pre_leg(_main, start)
	assert_int(_pre_lines().size()).override_failure_message("control: the writer is silent at 73 too").is_equal(1)
