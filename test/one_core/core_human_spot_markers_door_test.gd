extends GdUnitTestSuite
## A human attacker at the door picks how many Precision Spotter markers to remove from its target, with the table's own marker
## dialog (`_solo_ask_spot_markers`), and the core removes that many (NeedChoice `spot_markers:<shooter>:<target>`, options
## "0".."N"; no answer takes them all, as the AI does). Before, only the table's `_solo_offer_spot_markers` asked - removing the
## table's volley would have taken the choice away from the player.
## Real: the main scene, NmlCore, the door's driver and choice plumbing, the table's dialog. Constructed: a 3-model gf rifle unit and
## a 5-model foe 12" away carrying 3 spot markers.
## RED (on main): no `spot_markers` probe for the human shooter, and the owner's answer path returns "" without a dialog.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")
const SIDE := {"quality": 4, "defense": 4, "tough": 1, "z_step_in": 1.5, "game_system": "gf",
	"faction_folder": "battle_brothers", "rules": []}
const RIFLE := {"name": "Rifle", "range_in": 24, "attacks": 2, "count": 3, "rules": []}
const BLADE := {"name": "Blade", "range_in": 0, "attacks": 2, "count": 3, "rules": []}
const MARKERS := 3
const RecordingNet := preload("res://test/e2e/recording_net.gd")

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
	SoloHarness.instant(_main)


func after_test() -> void:
	SoloHarness.instant(_main)
	CoreActivation.reset_all(_main)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _pair(player: int, markers: int = MARKERS, pool: String = "spot_markers") -> Array:
	var att := ParityTable._make_unit(_main, SIDE.merged({"player": player, "name": "Gunners", "models": 3, "x_in": 0.0}, true), RIFLE)
	var foe := ParityTable._make_unit(_main, SIDE.merged({"player": 3 - player, "name": "Foe", "models": 5, "x_in": 12.0}, true), {})
	foe.unit_properties[pool] = markers
	return [att, foe]


func _intent(units: Array) -> Array:
	return [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.HOLD, "shoot": (units[1] as GameUnit).unit_id}]


func _free(units: Array) -> void:
	for u in units:
		_main.opr_army_manager.game_units.erase((u as GameUnit).unit_id)
		for m in (u as GameUnit).models:
			if (m as ModelInstance).node != null and is_instance_valid((m as ModelInstance).node):
				(m as ModelInstance).node.free()
	CoreActivation.reset_all(_main)


func test_the_door_probes_the_markers_of_a_human_shooter_only() -> void:
	var human := _pair(1)
	var id := "spot_markers:%s:%s" % [(human[0] as GameUnit).unit_id, (human[1] as GameUnit).unit_id]
	assert_array(CoreActivation.pending_choices(_main, human[0], _intent(human))).override_failure_message("the human attacker is asked") \
		.contains([id])
	_free(human)
	var bare := _pair(1, 0)
	assert_bool(CoreActivation.pending_choices(_main, bare[0], _intent(bare)).any(func(x: String) -> bool: return x.begins_with("spot_markers:"))) \
		.override_failure_message("a target without markers asks nothing").is_false()
	_free(bare)
	var ai := _pair(2)
	assert_bool(CoreActivation.pending_choices(_main, ai[0], _intent(ai)).any(func(x: String) -> bool: return x.begins_with("spot_markers:"))) \
		.override_failure_message("an AI attacker keeps the core's take-all").is_false()


## The owner's answer: the table's marker dialog; the stepper's count is one of the core's options.
func test_the_owner_answers_with_the_tables_marker_dialog() -> void:
	for ask: Array in [["", "+1 to hit"], [":ap", "AP(+1)"]]:
		var units := _pair(1)
		var att: GameUnit = units[0]
		SoloHarness.instant(_main, false)   # the dialog is asked as on the table (the headless batch keeps the take-all)
		var out := {}
		var answer := func() -> void: out["option"] = await _main._solo_choice_local(att,
			"spot_markers:%s:%s%s" % [att.unit_id, (units[1] as GameUnit).unit_id, ask[0]], ["0", "1", "2", "3"])
		answer.call()
		var card: PromptCard = null
		for _i in 300:
			for n in _main.get_children():
				if n is InterferenceDialog:
					for c in n.get_children():
						card = c if c is PromptCard and (c as PromptCard).title == "Spotted target!" else card
			if card != null or out.has("option"):
				break
			await get_tree().process_frame
		assert_object(card).override_failure_message("no marker dialog was shown (%s)" % [out]).is_not_null()
		if card == null:
			return
		assert_str(card.ok_button.text).is_equal("Remove 1: %s" % ask[1])
		card.resolve(2)
		for _i in 300:
			if out.has("option"):
				break
			await get_tree().process_frame
		assert_str(str(out.get("option", "still waiting"))).is_equal("2")
		_free(units)
		await get_tree().process_frame


## Piercing Spotter's tokens have their own pool and their own question; the core removes the number the player names, the
## rest stay on the target, and the line names the rule. RED: no such pool on the table, no question, one token removed.
func test_a_player_picks_how_many_piercing_spotter_tokens_to_remove() -> void:
	for take in [0, 2]:
		var units := _pair(1, MARKERS, "piercing_spot_markers")   # a pair per pass: the dice of one volley can wipe the foe
		var att: GameUnit = units[0]
		var foe: GameUnit = units[1]
		var id := "spot_markers:%s:%s:ap" % [att.unit_id, foe.unit_id]
		assert_array(CoreActivation.pending_choices(_main, att, _intent(units))).contains([id])
		assert_str(CoreActivation.choice_purpose(id)).is_equal("Piercing Spotter markers")
		var from: int = _main.battle_log.entries().size()
		_main.seed_tray_rng(5)
		var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att,
			_intent(units) + [{"t": "choice", "id": id, "option": str(take)}], false)
		assert_str(str(r["step"])).override_failure_message("%d: %s" % [take, r]).is_equal("done")
		assert_int(int(foe.unit_properties.get("piercing_spot_markers", -1))).is_equal(MARKERS - take)
		var lines: Array = _main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"]))
		assert_array(lines).contains(["Piercing Spotter: no marker removed (3 stay)" if take == 0
			else "Piercing Spotter: 2 markers removed — AP(+2) this volley (1 remains)"])
		_free(units)
		await get_tree().process_frame
	var ai := _pair(2, MARKERS, "piercing_spot_markers")
	assert_bool(CoreActivation.pending_choices(_main, ai[0], _intent(ai)).any(func(x: String) -> bool: return x.begins_with("spot_markers:"))) \
		.override_failure_message("an AI attacker removes them all, unasked").is_false()


## Precision Tag and Piercing Tag (books: "may remove one token"): the player decides with the Spotter's question, 0 or 1;
## the computer keeps spending. RED: no question, the first friendly attack takes the token.
func test_a_player_decides_whether_a_tag_token_is_removed() -> void:
	for tag: Array in [["tag_markers", ":tag", "Precision Tag", "+1 to hit"], ["piercing_tag_markers", ":tag:ap", "Piercing Tag", "AP(+1)"]]:
		for take in [0, 1]:
			var pass_units := _pair(1, 2, tag[0])   # a pair per pass, as above
			var att: GameUnit = pass_units[0]
			var foe: GameUnit = pass_units[1]
			var id := "spot_markers:%s:%s%s" % [att.unit_id, foe.unit_id, tag[1]]
			assert_array(CoreActivation.pending_choices(_main, att, _intent(pass_units))).contains([id])
			assert_str(CoreActivation.choice_purpose(id)).is_equal("%s marker" % tag[2])
			var from: int = _main.battle_log.entries().size()
			_main.seed_tray_rng(5)
			var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att,
				_intent(pass_units) + [{"t": "choice", "id": id, "option": str(take)}], false)
			assert_str(str(r["step"])).override_failure_message("%s %d: %s" % [tag[2], take, r]).is_equal("done")
			assert_int(int(foe.unit_properties.get(tag[0], -1))).override_failure_message("%s: %d removed" % [tag[2], take]) \
				.is_equal(2 - take)
			if take == 0:
				var lines: Array = _main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"]))
				assert_array(lines).contains(["%s: no marker removed (2 stay)" % tag[2]])
			_free(pass_units)
			await get_tree().process_frame
		var units := _pair(1, 2, tag[0])
		var att: GameUnit = units[0]
		var id := "spot_markers:%s:%s%s" % [att.unit_id, (units[1] as GameUnit).unit_id, tag[1]]
		SoloHarness.instant(_main, false)   # the owner's answer: the Spotter's dialog, one token at most
		var out := {}
		var answer := func() -> void: out["option"] = await SoloHarness.choice_local(_main, att, id, ["0", "1"])
		answer.call()
		var card: PromptCard = null
		for _i in 300:
			for n in _main.get_children():
				if n is InterferenceDialog:
					for c in n.get_children():
						card = c if c is PromptCard and (c as PromptCard).title == "Spotted target!" else card
			if card != null or out.has("option"):
				break
			await get_tree().process_frame
		assert_object(card).override_failure_message("%s: no marker dialog (%s)" % [tag[2], out]).is_not_null()
		if card == null:
			return
		assert_str(card.ok_button.text).is_equal("Remove 1: %s" % tag[3])
		card.resolve(1)
		for _i in 300:
			if out.has("option"):
				break
			await get_tree().process_frame
		assert_str(str(out.get("option", "still waiting"))).is_equal("1")
		SoloHarness.instant(_main)
		_free(units)
		await get_tree().process_frame
		var ai := _pair(2, 2, tag[0])
		SoloHarness.auto_saves(_main)   # the human's saves roll without the "Incoming fire!" card
		assert_bool(CoreActivation.pending_choices(_main, ai[0], _intent(ai)).any(func(x: String) -> bool: return x.begins_with("spot_markers:"))) \
			.override_failure_message("the computer is not asked").is_false()
		_main.seed_tray_rng(5)
		var r_ai: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), ai[0], _intent(ai), false)
		assert_str(str(r_ai["step"])).is_equal("done")
		assert_int(int((ai[1] as GameUnit).unit_properties.get(tag[0], -1))).override_failure_message("the computer spends it").is_equal(1)
		SoloHarness.auto_saves(_main, false)
		_free(ai)


## A melee asks the human owner of each attack: the charger's for its strike, the defender's for the strike-back. The AI's
## unit is never asked. RED: a melee asks nothing and every token stays.
func test_a_melee_asks_the_human_owner_of_a_charge_and_of_a_strike_back() -> void:
	SoloHarness.auto_saves(_main, true)   # the player's saves roll without their dialog
	for charger: int in [1, 2]:
		var units: Array = [charger, 3 - charger].map(func(player: int) -> GameUnit: return ParityTable._make_unit(_main,
			SIDE.merged({"player": player, "name": "P%d" % player, "models": 3, "tough": 3, "x_in": 0.0 if player == charger else 8.0}, true), BLADE))
		var mine: GameUnit = units[0 if charger == 1 else 1]
		var theirs: GameUnit = units[1 if charger == 1 else 0]
		for u: GameUnit in units:
			u.unit_properties.merge({"spot_markers": MARKERS, "piercing_spot_markers": MARKERS}, true)
		var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": (units[1] as GameUnit).unit_id}]
		var id := "spot_markers:%s:%s" % [mine.unit_id, theirs.unit_id]
		assert_array(CoreActivation.pending_choices(_main, units[0], intent).filter(func(x: String) -> bool: return x.begins_with("spot_markers:"))) \
			.contains_exactly_in_any_order([id, id + ":ap"])
		var from: int = _main.battle_log.entries().size()
		_main.seed_tray_rng(5)
		var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), units[0],
			intent + [{"t": "choice", "id": id, "option": "1"}, {"t": "choice", "id": id + ":ap", "option": "2"}], false)
		assert_str(str(r["step"])).override_failure_message(str(r)).is_equal("done")
		assert_array(["spot_markers", "piercing_spot_markers"].map(func(p: String) -> int: return int(theirs.unit_properties.get(p, -1)))).is_equal([2, 1])
		var lines: Array = _main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"]))
		assert_array(lines).contains(["Precision Spotter: 1 marker removed — +1 to hit this attack (2 remain)",
			"Piercing Spotter: 2 markers removed — AP(+2) this attack (1 remains)"])
		_free(units)


## Tokens lie on a unit, and its joined Hero is the unit once the other models are gone (GF v3.6.1 p. 2, Hero): the player is asked
## for the tokens on the unit when it shoots at the Hero, and when its own Hero alone strikes back. RED: no question, the tokens stay.
func test_the_tokens_of_a_unit_are_asked_for_when_only_a_hero_is_left() -> void:
	for pool: Array in [["spot_markers", ""], ["piercing_spot_markers", ":ap"], ["tag_markers", ":tag"], ["piercing_tag_markers", ":tag:ap"]]:
		var units := _pair(1, 2, pool[0])   # two tokens on the unit, none on the Hero
		var hero := _hero_alone(units[1])
		assert_array(await _left_after_one(units[0], _intent(units), "spot_markers:%s:%s%s" % [units[0].unit_id, hero.unit_id, pool[1]], [units[1], hero], pool[0])) \
			.override_failure_message("%s: one is gone, the other lies on the Hero" % pool[0]).is_equal([0, 1])
		_free(units + [hero])
		await get_tree().process_frame


## The unit is back (Reanimation) and the tokens lie on its Hero: the player is asked for them when it shoots at the unit.
func test_the_tokens_its_hero_kept_are_asked_for_when_the_unit_is_back() -> void:
	for pool: Array in [["spot_markers", ""], ["piercing_spot_markers", ":ap"], ["tag_markers", ":tag"], ["piercing_tag_markers", ":tag:ap"]]:
		var units := _pair(1, 0, pool[0])
		var hero := _hero_alone(units[1])
		for m: ModelInstance in units[1].models:
			m.is_alive = true
		hero.unit_properties[pool[0]] = 2
		assert_array(await _left_after_one(units[0], _intent(units), "spot_markers:%s:%s%s" % [units[0].unit_id, units[1].unit_id, pool[1]], [units[1], hero], pool[0])) \
			.override_failure_message("%s: one is gone, the other lies on the unit" % pool[0]).is_equal([1, 0])
		_free(units + [hero])
		await get_tree().process_frame


func test_a_hero_alone_that_strikes_back_is_asked() -> void:
	SoloHarness.auto_saves(_main, true)
	var units: Array = [2, 1].map(func(player: int) -> GameUnit: return ParityTable._make_unit(_main,
		SIDE.merged({"player": player, "name": "P%d" % player, "models": 3, "tough": 6, "x_in": 0.0 if player == 2 else 6.0}, true), BLADE))
	var hero := _hero_alone(units[1])
	units[0].unit_properties["spot_markers"] = 2
	var intent := [{"t": "begin"}, {"t": "intent", "kind": AiDecision.Action.CHARGE, "charge": (units[1] as GameUnit).unit_id}]
	assert_array(await _left_after_one(units[0], intent, "spot_markers:%s:%s" % [hero.unit_id, units[0].unit_id], [units[0]], "spot_markers")).is_equal([1])
	SoloHarness.auto_saves(_main, false)
	_free(units + [hero])


## `u`'s own models are gone; the Hero that is left of it, six wounds, a Blade.
func _hero_alone(u: GameUnit) -> GameUnit:
	var at: Vector3 = (u.models[0] as ModelInstance).node.global_position
	var hero := ParityTable._make_unit(_main, SIDE.merged({"player": u.unit_properties["player_id"], "name": "Hero", "models": 1,
		"tough": 6, "x_in": 0.0, "rules": ["Hero"]}, true), BLADE)
	(hero.models[0] as ModelInstance).node.global_position = at
	EquipmentDistributor.attach_hero_to_unit(hero, u)
	for m: ModelInstance in u.models:
		m.is_alive = false
	return hero


## `id` is asked and answered with one token; how many of `pool` are left on each of `on`.
func _left_after_one(actor: GameUnit, intent: Array, id: String, on: Array, pool: String) -> Array:
	assert_array(CoreActivation.pending_choices(_main, actor, intent)).override_failure_message("the player is asked: %s" % id).contains([id])
	_main.seed_tray_rng(5)
	var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), actor, intent + [{"t": "choice", "id": id, "option": "1"}], false)
	assert_str(str(r["step"])).override_failure_message(str(r)).is_equal("done")
	return on.map(func(u: GameUnit) -> int: return int(u.unit_properties.get(pool, 0)))


## Online: the volley sends the count that is left, and the other player's table takes it (the receiver's allow-list).
func test_the_other_players_table_hears_how_many_piercing_spotter_tokens_are_left() -> void:
	var units := _pair(1, MARKERS, "piercing_spot_markers")
	var foe: GameUnit = units[1]
	var real: Node = _main.network_manager
	var net: RecordingNet = auto_free(RecordingNet.new())   # the real sender with only the wire swapped out
	net.army_manager = _main.opr_army_manager
	_main.network_manager = net
	_main.seed_tray_rng(5)
	await CoreActivation.drive(_main, CoreActivation.capture(_main), units[0], _intent(units)
		+ [{"t": "choice", "id": "spot_markers:%s:%s:ap" % [units[0].unit_id, foe.unit_id], "option": "2"}], false)
	_main.network_manager = real
	foe.unit_properties["piercing_spot_markers"] = MARKERS   # the other table still shows all of them
	for frame: Dictionary in net.sent.filter(func(f: Dictionary) -> bool: return f["m"] == "sync_unit_property"):
		real.callv("sync_unit_property", frame["a"])
	assert_int(int(foe.unit_properties["piercing_spot_markers"])).is_equal(MARKERS - 2)
	_free(units)


## The core removes the count the player picked; the rest stay on the target.
func test_the_core_removes_the_markers_the_player_picked() -> void:
	for take in [0, 2]:
		var units := _pair(1)
		var att: GameUnit = units[0]
		var foe: GameUnit = units[1]
		_main.seed_tray_rng(5)
		var from: int = _main.battle_log.entries().size()
		var t: Array = _intent(units) + [{"t": "choice", "id": "spot_markers:%s:%s" % [att.unit_id, foe.unit_id], "option": str(take)}]
		var r: Dictionary = await CoreActivation.drive(_main, CoreActivation.capture(_main), att, t, false)
		assert_str(str(r["step"])).override_failure_message("%d: %s" % [take, r]).is_equal("done")
		assert_int(int(foe.unit_properties.get("spot_markers", -1))).override_failure_message("%d removed: markers left" % take) \
			.is_equal(MARKERS - take)
		var lines: Array = _main.battle_log.entries().slice(from).map(func(e: Dictionary) -> String: return str(e["text"]))
		var said: int = lines.filter(func(l: String) -> bool: return l.begins_with("Precision Spotter: %d marker" % take)).size()
		assert_int(said).override_failure_message("%d: the removal line (%s)" % [take, lines]).is_equal(1 if take > 0 else 0)
		_free(units)
