extends GdUnitTestSuite
## PICK-CHOICE (D-PICK): the owner of a Firefight or Skirmish command group picks up to two friendly units during deployment,
## each pick (or take-back) is one log line and lands in `command_picks`; battle start locks the picks and fills only
## the units the owner left without any (CR3). Real: the main scene, its deployment phase, the unit-property sync door.
## An aura is picked by these clicks below rules epoch 197 only: from it (`EPOCH_197_AURA_PICKS_BEFORE_DEPLOYMENT`) the panel
## asks for it before the first unit deploys, and a click sends the owner there. A command group keeps its clicks.
const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const ParityTable := preload("res://test/parity/parity_table.gd")

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _lines: Array = []
var _epoch_before: int

const AURA_PANEL_EPOCH := 197


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2], 1)
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.DEPLOYMENT)
	_lines = []
	_main.battle_log.entry_added.connect(_tap)


func after_test() -> void:
	CommandPicks.finish(_main)
	AiActRecorder.rules_epoch = _epoch_before
	_main.battle_log.entry_added.disconnect(_tap)
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null


func _tap(e: Dictionary) -> void:
	_lines.append(str(e["text"]))


func _unit(player: int, name: String, x_in: float, rules: Array) -> GameUnit:
	return ParityTable._make_unit(_main, {"player": player, "name": name, "models": 2, "x_in": x_in, "z_step_in": 0.0,
		"quality": 4, "defense": 4, "tough": 1, "game_system": "aofs", "faction_folder": "beastmen", "rules": rules},
		{"name": "Spear", "range_in": 0, "attacks": 1, "count": 2, "rules": []})


func _picks(u: GameUnit) -> Array:
	return u.unit_properties.get("command_picks", [])


func test_the_owner_picks_two_takes_one_back_and_a_third_is_refused() -> void:
	var cmd := _unit(1, "Herd", 0.0, ["Banner"])
	var a := _unit(1, "Alpha", 3.0, [])
	var b := _unit(1, "Beta", 30.0, [])
	var c := _unit(1, "Gamma", 6.0, [])
	var foe := _unit(2, "Raider", 9.0, [])
	CommandPicks.toggle(_main, cmd, a)
	CommandPicks.toggle(_main, cmd, b)
	assert_array(_picks(cmd)).is_equal([a.unit_id, b.unit_id])
	assert_array(_lines).contains(["Command group: Herd's command will reach Alpha and Beta (chosen)"])
	assert_str(CommandPicks.toggle(_main, cmd, c)).override_failure_message("a third pick").is_equal("Herd already reaches two units - take one back first")
	assert_array(_picks(cmd)).is_equal([a.unit_id, b.unit_id])
	CommandPicks.toggle(_main, cmd, a)
	assert_array(_picks(cmd)).override_failure_message("taken back").is_equal([b.unit_id])
	for bad in [foe, cmd]:
		assert_str(CommandPicks.toggle(_main, cmd, bad)).is_equal("Herd's command reaches only another living friendly unit")
	assert_array(_picks(cmd)).is_equal([b.unit_id])
	CommandPicks.toggle(_main, cmd, b)
	assert_bool(cmd.unit_properties.has("command_picks")).override_failure_message("cleared = no key, CR3 fills it").is_false()
	assert_array(_lines).contains(["Command group: Herd's picks cleared - the two nearest at battle start"])


func test_only_the_owner_picks_and_only_at_deployment() -> void:
	var cmd := _unit(1, "Herd", 0.0, ["Banner"])
	var a := _unit(1, "Alpha", 3.0, [])
	var plain := _unit(1, "Plain", 6.0, [])
	var ai_cmd := _unit(2, "Warband", 20.0, ["Musician"])
	var ai_friend := _unit(2, "Raider", 23.0, [])
	assert_str(CommandPicks.toggle(_main, ai_cmd, ai_friend)).override_failure_message("the AI's unit").is_equal("only Warband's owner picks its command")
	assert_str(CommandPicks.toggle(_main, plain, a)).is_equal("only a Firefight or Skirmish command group can pick friendly units")
	CommandPicks.toggle(_main, cmd, a)
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	assert_array(_picks(cmd)).override_failure_message("battle start keeps the owner's pick, adds the nearest") \
		.is_equal([a.unit_id, plain.unit_id])
	assert_bool(_picks(ai_cmd).is_empty()).override_failure_message("CR3 fills the AI's").is_false()
	assert_str(CommandPicks.toggle(_main, cmd, plain)).override_failure_message("locked in play") \
		.is_equal("command picks are chosen at deployment and stay for the battle")
	assert_array(_picks(cmd)).is_equal([a.unit_id, plain.unit_id])


func test_a_single_pick_stands_and_battle_start_adds_the_nearest() -> void:
	var cmd := _unit(1, "Herd", 0.0, ["Banner"])
	var far := _unit(1, "Far", 30.0, [])
	var near := _unit(1, "Near", 4.0, [])
	_unit(1, "Next", 8.0, [])
	CommandPicks.toggle(_main, cmd, far)
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	assert_array(_picks(cmd)).override_failure_message("exactly two: the pick + the nearest").is_equal([far.unit_id, near.unit_id])
	assert_array(_lines).contains(["Command group: Herd's Banner reaches Far (chosen) and Near (nearest)"])


## The presented card's visible button with `text`, or null.
func _card_button(gu: GameUnit, text: String) -> Button:
	_main.unit_dock.present_unit(gu)
	for b in _main.unit_dock.find_children("*", "Button", true, false):
		if (b as Button).text == text and (b as Button).is_visible_in_tree() and not b.is_queued_for_deletion():
			return b
	return null


func _click(gu: GameUnit) -> void:
	_main.object_manager.select_objects([(gu.models[0] as ModelInstance).node])


func test_the_card_arms_a_table_pick_and_clicks_pick_until_done() -> void:
	var cmd := _unit(1, "Herd", 0.0, ["Banner"])
	var a := _unit(1, "Alpha", 3.0, [])
	var b := _unit(1, "Beta", 30.0, [])
	var foe := _unit(2, "Raider", 9.0, [])
	assert_object(_card_button(a, "Command picks")).override_failure_message("no button off a command group").is_null()
	var arm := _card_button(cmd, "Command picks")
	assert_object(arm).override_failure_message("the command group's card offers it at deployment").is_not_null()
	if arm == null:
		return
	arm.pressed.emit()
	assert_object(CommandPicks.picking).is_same(cmd)
	assert_int(CommandPicks._rings.size()).override_failure_message("a ring on each friendly candidate").is_equal(2)
	_click(a)
	_click(b)
	assert_array(_picks(cmd)).override_failure_message("two clicks, two picks").is_equal([a.unit_id, b.unit_id])
	assert_object(_main.unit_dock._presented_unit).override_failure_message("the card stays on the owner").is_same(cmd)
	_click(foe)
	assert_object(CommandPicks.picking).override_failure_message("a foe's click ends the pick").is_null()
	assert_int(CommandPicks._rings.size()).is_equal(0)
	assert_array(_picks(cmd)).is_equal([a.unit_id, b.unit_id])
	_card_button(cmd, "Command picks").pressed.emit()
	_card_button(cmd, "Done picking").pressed.emit()
	assert_object(CommandPicks.picking).override_failure_message("Done picking ends it").is_null()
	_card_button(cmd, "Command picks").pressed.emit()
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	assert_object(CommandPicks.picking).override_failure_message("battle start ends it").is_null()
	assert_str(CommandPicks.refusal(_main, cmd)).override_failure_message("no button in play (the card reads the refusal)").is_not_empty()


## A skirmish aura picks its OWN two units, beside the command group's (one list per rule), from the skirmish catalogue
## epoch; "same units as above" copies the list above it. The aura row is the committed aofs Beastmen one (aura_expand +
## max_picks 3). RED: CommandPicks keyed on one list -> the aura's pick lands in command_picks.
func test_an_aura_picks_its_own_two_beside_the_command_and_copies_on_request() -> void:
	var was := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 111   # the skirmish catalogue epoch (EPOCH_111_SKIRMISH_CATALOGUE)
	var cmd := _unit(1, "Herd", 0.0, ["Banner", "Piercing Assault Aura"])
	var a := _unit(1, "Alpha", 3.0, [])
	var b := _unit(1, "Beta", 30.0, [])
	assert_array(CommandPicks.picking_auras(cmd)).is_equal(["Piercing Assault Aura"])
	CommandPicks.toggle(_main, cmd, a)
	CommandPicks.toggle(_main, cmd, b, "Piercing Assault Aura")
	assert_array(_picks(cmd)).is_equal([a.unit_id])
	assert_array(CommandPicks.list_of(cmd, "Piercing Assault Aura")).is_equal([b.unit_id])
	assert_array(_lines).contains(["Piercing Assault Aura: Herd's aura will reach Beta (chosen)"])
	CommandPicks.copy_previous(_main, cmd, "Piercing Assault Aura")
	assert_array(CommandPicks.list_of(cmd, "Piercing Assault Aura")).is_equal([a.unit_id])
	AiActRecorder.rules_epoch = was


func test_below_the_skirmish_catalogue_epoch_an_aura_does_not_pick() -> void:
	var was := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 110   # the army-book edition's epoch, one below the skirmish catalogue
	var cmd := _unit(1, "Herd", 0.0, ["Piercing Assault Aura"])
	var a := _unit(1, "Alpha", 3.0, [])
	assert_str(CommandPicks.toggle(_main, cmd, a, "Piercing Assault Aura")).is_equal("Piercing Assault Aura does not pick the units it reaches")
	assert_dict(cmd.unit_properties.get("aura_picks", {})).is_empty()
	AiActRecorder.rules_epoch = was


func test_deployment_owner_and_aura_only_click_below_197() -> void:
	AiActRecorder.rules_epoch = AURA_PANEL_EPOCH - 1
	var aura := "Piercing Charge Aura"
	var bearer := _unit(1, "Leader", 0.0, [aura])
	var friend := _unit(1, "Scout", 3.0, [])
	var cmd := _unit(1, "Herd", 5.0, ["Banner", aura])
	var ai := _unit(2, "Guest", 8.0, ["Musician"])
	assert_str(CommandPicks.refusal(_main, ai)).is_equal("only Guest's owner picks its command")
	var network = _main.network_manager
	var peer = auto_free(preload("res://test/e2e/recording_net.gd").new())
	peer.my_slot = 2
	_main.network_manager = peer
	assert_str(CommandPicks.refusal(_main, cmd)).is_equal("only Herd's owner picks its command")
	assert_str(CommandPicks.refusal(_main, bearer, aura)).is_equal("only Leader's owner picks its command")
	_main.network_manager = network
	assert_str(CommandPicks.refusal(_main, bearer, aura)).is_empty()
	CommandPicks.begin(_main, bearer, aura)
	assert_object(CommandPicks.picking).is_same(bearer)
	assert_bool(CommandPicks.take_click(_main, friend)).is_true()
	assert_array(CommandPicks.list_of(bearer, aura)).is_equal([friend.unit_id])
	assert_bool(CommandPicks.take_click(_main, cmd)).is_true()
	assert_array(CommandPicks.list_of(bearer, aura)).is_equal([friend.unit_id, cmd.unit_id])
	assert_array(_lines).contains(["Piercing Charge Aura: Leader's aura will reach Scout and Herd (chosen)"])
	var third := _unit(1, "Guard", 10.0, [])
	assert_bool(CommandPicks.take_click(_main, third)).is_true()
	var reason := "Leader already reaches two units - take one back first"
	assert_bool(_main.get_node("UI").get_children().any(func(n): return n is Label and n.text == reason)).is_true()
	assert_array(CommandPicks.list_of(bearer, aura)).is_equal([friend.unit_id, cmd.unit_id])
	assert_array(_picks(bearer)).is_empty()
	assert_bool(CommandPicks.take_click(_main, friend)).is_true()
	assert_array(CommandPicks.list_of(bearer, aura)).is_equal([cmd.unit_id])
	CommandPicks.begin(_main, cmd, aura)
	assert_bool(CommandPicks.take_click(_main, friend)).is_true()
	assert_object(CommandPicks.picking).is_same(cmd)
	assert_array(CommandPicks.list_of(cmd, aura)).is_equal([friend.unit_id])
	assert_bool(CommandPicks.take_click(_main, cmd)).is_false()
	assert_object(CommandPicks.picking).is_null()
	_main.opr_army_manager.set_game_phase(OPRArmyManager.GamePhase.PLAYING)
	assert_str(CommandPicks.refusal(_main, ai)).is_equal("command picks are chosen at deployment and stay for the battle")


## From 197 the click on an aura names the panel and arms nothing, while the same unit's command group is still picked by
## click. The panel itself is what a drag of a deploying unit opens.
func test_from_197_the_panel_picks_the_aura_and_a_click_still_picks_the_command() -> void:
	AiActRecorder.rules_epoch = AURA_PANEL_EPOCH
	var aura := "Piercing Charge Aura"
	var cmd := _unit(1, "Herd", 0.0, ["Banner", aura])
	var friend := _unit(1, "Scout", 3.0, [])
	assert_str(CommandPicks.refusal(_main, cmd, aura)).is_equal("Choose Piercing Charge Aura in the roster before deployment")
	CommandPicks.begin(_main, cmd, aura)
	assert_object(CommandPicks.picking).is_null()
	assert_str(CommandPicks.refusal(_main, cmd)).is_empty()
	CommandPicks.begin(_main, cmd)
	assert_bool(CommandPicks.take_click(_main, friend)).is_true()
	assert_array(_picks(cmd)).is_equal([friend.unit_id])
	assert_dict(cmd.unit_properties.get("aura_picks", {})).is_empty()
	CommandPicks.finish(_main)
	assert_object(_main.get_node_or_null("AuraPickPanel")).is_null()
	assert_bool(_main.core_drag_blocked(friend, true)).is_true()
	assert_object(_main.get_node_or_null("AuraPickPanel")).is_not_null()


## The command group at the live epoch, the aura one below its panel.
func test_recipient_order_reaches_the_peer_and_survives_reload() -> void:
	var aura := "Piercing Charge Aura"
	var cmd := _unit(1, "Herd", 0.0, ["Banner", aura])
	var a := _unit(1, "Alpha", 3.0, [])
	var b := _unit(1, "Beta", 6.0, [])
	var c := _unit(1, "Gamma", 9.0, [])
	var dead := _unit(1, "Lost", 12.0, [])
	for model in dead.models:
		model.is_alive = false
	var network = _main.network_manager
	var net = auto_free(preload("res://test/e2e/recording_net.gd").new())
	_main.network_manager = net
	net.army_manager = auto_free(OPRArmyManager.new())
	var peer := GameUnit.from_dict(cmd.to_dict())
	net.army_manager.game_units[peer.unit_id] = peer
	for rule in ["", aura]:
		var key := "command_picks" if rule == "" else "aura_picks"
		AiActRecorder.rules_epoch = _epoch_before if rule == "" else AURA_PANEL_EPOCH - 1
		for row in [[cmd, null], [dead, null], [a, [a.unit_id]], [b, [a.unit_id, b.unit_id]],
				[c, null], [a, [b.unit_id]], [a, [b.unit_id, a.unit_id]]]:
			net.sent.clear()
			_lines.clear()
			var line := CommandPicks.toggle(_main, cmd, row[0], rule)
			var frames: Array = net.sent.filter(func(f): return f.m == "sync_unit_property")
			if row[1] == null:
				assert_array(frames).is_empty()
				assert_array(_lines).is_empty()
				assert_str(line).contains("already reaches two" if row[0] == c else "only another living friendly")
			else:
				assert_int(frames.size()).is_equal(1)
				assert_array(_lines).is_equal([line])
				assert_array(CommandPicks.list_of(cmd, rule)).is_equal(row[1])
				for f in frames:
					assert_str(f.a[1]).is_equal(key)
					net.sync_unit_property.callv(f.a)
			assert_array(CommandPicks.list_of(peer, rule)).is_equal(CommandPicks.list_of(cmd, rule))
		var loaded := GameUnit.from_dict(JSON.parse_string(JSON.stringify(cmd.to_dict())))
		assert_array(CommandPicks.list_of(loaded, rule)).is_equal([b.unit_id, a.unit_id])
	_main.network_manager = network


func _daemon(player: int, label: String, x: float, rules: Array) -> GameUnit:
	return ParityTable._make_unit(
		_main,
		{
			"player": player,
			"name": label,
			"models": 1,
			"x_in": x,
			"z_step_in": 0.0,
			"quality": 4,
			"defense": 4,
			"tough": 1,
			"game_system": "gff",
			"faction_folder": "daemons_of_war",
			"rules": rules
		},
		{"name": "Sword", "range_in": 0, "attacks": 1, "count": 1, "rules": []}
	)


func test_firefight_owner_picks_sync_and_reload(
	upgrade: String, test_parameters := [["Banner"], ["Musician"]]
) -> void:
	var cmd := _daemon(1, "Blood Warrior", 0.0, [upgrade])
	var near := _daemon(1, "Blood Whipper", 3.0, [])
	var far := _daemon(1, "War Furies", 12.0, [])
	var network = _main.network_manager
	var net = auto_free(preload("res://test/e2e/recording_net.gd").new())
	_main.network_manager = net
	net.army_manager = auto_free(OPRArmyManager.new())
	var peer := GameUnit.from_dict(cmd.to_dict())
	net.army_manager.game_units[peer.unit_id] = peer
	AiActRecorder.rules_epoch = 198
	assert_bool(BattleSim.carries_command(cmd)).is_false()
	AiActRecorder.rules_epoch = 199
	CommandPicks.toggle(_main, cmd, far)
	CommandPicks.toggle(_main, cmd, near)
	for frame in net.sent:
		if frame.m == "sync_unit_property":
			net.sync_unit_property.callv(frame.a)
	_main.network_manager = network
	var expected := [far.unit_id, near.unit_id]
	assert_array(_picks(cmd)).is_equal(expected)
	assert_array(_picks(peer)).is_equal(expected)
	var loaded := GameUnit.from_dict(JSON.parse_string(JSON.stringify(cmd.to_dict())))
	assert_array(_picks(loaded)).is_equal(expected)
	assert_array(BattleSim._unit_profile(cmd).get("command_picks", [])).is_equal(expected)
	assert_array(_lines).contains(
		["Command group: Blood Warrior's command will reach War Furies and Blood Whipper (chosen)"]
	)


func test_firefight_computer_picks_two_nearest_friends(
	upgrade: String, test_parameters := [["Banner"], ["Musician"]]
) -> void:
	var cmd := _daemon(2, "Blood Warrior", 0.0, [upgrade])
	_daemon(1, "Enemy", 1.0, [])
	_daemon(2, "War Furies", 12.0, [])
	var mid := _daemon(2, "Blood Whipper", 6.0, [])
	var near := _daemon(2, "Blood Hounds", 3.0, [])
	var army: OPRArmyManager = _main.opr_army_manager
	AiActRecorder.rules_epoch = 198
	assert_array(BattleSim.default_command_picks(army)).is_empty()
	AiActRecorder.rules_epoch = 199
	var lines := BattleSim.default_command_picks(army)
	assert_array(_picks(cmd)).is_equal([near.unit_id, mid.unit_id])
	assert_array(lines).contains(
		["Command group: Blood Warrior's %s reaches Blood Hounds and Blood Whipper" % upgrade]
	)
