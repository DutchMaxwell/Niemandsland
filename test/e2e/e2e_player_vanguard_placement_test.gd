extends GdUnitTestSuite
## A player's Vanguard unit is placed again after it was deployed: anywhere fully within 9" of that spot, over 9" from enemy units
## without the rule (GF / AoF army books v3.6.1, Vanguard; Union Assault, Fanatic and Drakesworn read the same). Every way to
## play: against the computer in a mission with phases, two humans at one table, an online room.
## Real: the main scene, NmlCore, the drop door of a released drag, the hand-over's check mark, the Start button.
## Constructed: a 4 x 4 ft table, one unit a side, base rims at round inches from player 1's edge (z = -24").
## RED before: the phase refused the spot, the Start named it a unit outside its zone, and no line named the rule.

const SoloHarness := preload("res://test/support/solo_harness.gd")
const INCH := 0.0254
const FROM := "vanguard_from"
const RULES := [["gff", "Vanguard"], ["gff", "Union Assault"], ["gff", "Fanatic"], ["aofs", "Drakesworn"]]
const FACTION := {"Vanguard": "dark_brothers", "Union Assault": "worker_unions", "Fanatic": "soul_snatcher_cults", "Drakesworn": "volcanic_dwarves"}

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _boot(seat: String) -> void:
	_t = await SkirmishTable.boot(self, seat)
	await _t.table_feet(Vector2(4, 4))
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT


## A lone model whose far base rim stands `far_in` from player 1's table edge.
func _raider(far_in: float, rule := "Vanguard", sys := "gff") -> GameUnit:
	var u := _t.unit(sys, 1, "Raiders", 1, 3, 0.0, 0.0, {}, [rule] if not rule.is_empty() else [])
	u.unit_properties["faction_folder"] = FACTION.get(rule, "robot_legions")
	_put(u, 0.0, far_in)
	return u


func _put(u: GameUnit, x_in: float, far_in: float) -> void:
	var m := u.models[0] as ModelInstance
	m.node.global_position = Vector3(x_in * INCH, m.node.global_position.y, (far_in - 24.0) * INCH - SoloController.model_base_radius_m(m))


## The player releases a drag that ends there.
func _drop(u: GameUnit, x_in: float, far_in: float) -> void:
	_put(u, x_in, far_in)
	_t.main._on_units_dropped([{"node": (u.models[0] as ModelInstance).node}])


func _text() -> String:
	return "\n".join(_t.lines)


func _radius_in(u: GameUnit) -> float:
	return SoloController.model_base_radius_m(u.models[0] as ModelInstance) / INCH


## Two humans, and online: the far rim at 12" is the deployment, 7" further is the placement. The Start says nothing about the zone.
@warning_ignore('unused_parameter')
func test_the_placement_stands_at_every_table_without_an_opponent_seat(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _boot(seat)
	for row: Array in RULES:
		_t.reset()
		_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.DEPLOYMENT
		_t.main._on_game_phase_changed(OPRArmyManager.GamePhase.DEPLOYMENT)
		var u := _raider(12.0, row[1], row[0])
		_drop(u, 0.0, 12.0)
		assert_str(_t.toast_text()).contains("%s: Raiders may now be dragged anywhere fully within 9\"" % row[1])
		_drop(u, 0.0, 19.0)
		_t.main._table_warn_deployment([u])
		assert_str(_text()).override_failure_message(_text()).contains("%s: Raiders takes its free 9\" placement after deploying" % row[1]).not_contains("⚠")


## A deployment saved between the two drags goes on where it was: the unit keeps its deployed spot, and the battle drops it.
func test_the_deployed_spot_survives_a_save(timeout := 120000) -> void:
	await _boot("H")
	var u := _raider(12.0)
	_drop(u, 0.0, 12.0)
	_drop(u, 0.0, 19.0)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(u.to_dict()))
	u.unit_properties["vanguard_from"] = (saved["unit_properties"] as Dictionary)["vanguard_from"]
	_t.main._on_game_phase_changed(OPRArmyManager.GamePhase.DEPLOYMENT)
	_t.lines.clear()
	_t.main._table_warn_deployment([u])
	assert_array(_t.lines).is_empty()
	_drop(u, 0.0, 26.0)
	_t.main._table_warn_deployment([u])
	assert_str(_text()).contains("⚠ Raiders reaches %.1f\" from where it was deployed" % (14.0 + _radius_in(u)))
	_t.main._on_game_phase_changed(OPRArmyManager.GamePhase.PLAYING)
	assert_bool(u.unit_properties.has("vanguard_from")).is_false()


## AoF: Regiments, from the epoch that judges a hand-placed block: the placement does not free the block from its inch.
func test_a_placed_regiment_still_keeps_an_inch_from_other_units(timeout := 120000) -> void:
	await _boot("H")
	var epoch0 := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = 203
	var block := _t.unit("aofr", 1, "Block", 10, 1, 0.0, -18.0, {}, ["Vanguard"])
	block.unit_properties.merge({"faction_folder": "high_elves", "regiment_mode": true, "base_size_round": 25, "base_width_mm": 25,
		"base_depth_mm": 25}, true)
	var tray: RegimentTray = _t.main.opr_army_manager.form_regiment(block).tray
	var drop := func(z_in: float) -> void:
		tray.global_position = Vector3(0.0, tray.global_position.y, z_in * INCH)
		_t.main._on_units_dropped([{"node": tray}])
	drop.call(-18.0)
	drop.call(-11.0)
	_t.main._table_warn_deployment([block])
	assert_str(_text()).contains("Vanguard: Block takes its free 9\" placement after deploying").not_contains("⚠")
	var friend := _t.unit("aofr", 1, "Friends", 1, 1, 0.0, 0.0)
	(friend.models[0] as ModelInstance).node.global_position = Vector3(0.0625 + 0.5 * INCH + SoloController.model_base_radius_m(friend.models[0]), 0.0, -11.0 * INCH)
	_t.main._table_warn_deployment([block])
	assert_str(_text()).override_failure_message(_text()).contains("⚠ Block stands 0.5\" from Friends — units keep 1\" from other units")
	AiActRecorder.rules_epoch = epoch0


## A manual table asks nothing, yet it does not call an allowed placement a unit outside its zone.
func test_a_manual_table_is_quiet_and_warns_of_nothing(timeout := 120000) -> void:
	await _boot("H")
	_t.main.opr_army_manager.rules_automation = RulesAutomation.Level.MANUAL
	var u := _raider(12.0)
	_drop(u, 0.0, 12.0)
	assert_str(_t.toast_text()).is_empty()
	_t.main._vanguard.settle([u])
	assert_str(_text()).not_contains("stays where it was deployed")
	_drop(u, 0.0, 19.0)
	_t.main._table_warn_deployment([u])
	assert_str(_text()).override_failure_message(_text()).not_contains("⚠")
	assert_str(_text()).contains("takes its free")   # the one line that says why no warning comes
	_drop(u, 0.0, 26.0)
	assert_str(_t.toast_text()).is_empty()
	_t.main._table_warn_deployment([u])
	assert_str(_text()).contains("⚠ Raiders reaches ")


## An Automatic table where nobody has attacked yet has no controller: the placement works without one.
func test_the_placement_needs_no_controller(timeout := 120000) -> void:
	await _boot("H")
	_t.main.solo_controller.free()
	_t.main.solo_controller = null
	var u := _raider(12.0)
	_drop(u, 0.0, 12.0)
	assert_str(_t.toast_text()).contains("Vanguard: Raiders may now be dragged")
	_drop(u, 0.0, 19.0)
	_t.main._table_warn_deployment([u])
	assert_str(_text()).override_failure_message(_text()).contains("Vanguard: Raiders takes its free 9\" placement after deploying").not_contains("⚠")
	assert_object(_t.main.solo_controller).is_null()


## The first spot past the zone was 6" on; another 6" makes 12" from where it was deployed. RED for a judge that measures from the last drop.
func test_a_second_drag_is_measured_from_the_deployed_spot(timeout := 120000) -> void:
	await _boot("H")
	var u := _raider(12.0)
	_drop(u, 0.0, 12.0)
	_drop(u, 0.0, 18.0)
	_drop(u, 0.0, 24.0)
	var why := "reaches %.1f\" from where it was deployed — Vanguard places it fully within 9\"" % (12.0 + _radius_in(u))
	assert_str(_t.toast_text()).is_equal("Raiders " + why)
	_t.main._table_warn_deployment([u])
	assert_str(_text()).override_failure_message(_text()).contains("⚠ Raiders " + why)
	_drop(u, 0.0, 21.0 - _radius_in(u))   # back to exactly 9" from the deployed spot
	_t.lines.clear()
	_t.main._table_warn_deployment([u])
	assert_str(_text()).is_empty()


## Over 9" from an enemy unit without the rule, no gap to one that has it. An enemy set up close afterwards changes nothing.
func test_the_gap_counts_only_enemies_without_the_rule_and_only_at_the_placement(timeout := 120000) -> void:
	await _boot("H")
	var u := _raider(12.0)
	var foe := _t.unit("gff", 2, "Guards", 1, 3, 0.0, 0.0)
	foe.unit_properties["faction_folder"] = "dark_brothers"
	_put(foe, 0.0, 28.0)
	_drop(u, 0.0, 12.0)
	_drop(u, 0.0, 19.0)
	assert_str(_t.toast_text()).contains("Raiders stands ").contains("\" from Guards — Vanguard keeps it over 9\" from enemy units without Vanguard")
	foe.unit_properties["special_rules"] = ["Vanguard"]
	_drop(u, 0.1, 19.0)
	_t.main._table_warn_deployment([u])
	assert_str(_text()).override_failure_message(_text()).not_contains("⚠")
	foe.unit_properties["special_rules"] = []
	_drop(u, 0.0, 12.0)
	_put(foe, 0.0, 40.0)
	_drop(u, 0.0, 19.0)
	_put(foe, 0.0, 24.0)
	_t.main._table_warn_deployment([u])
	assert_str(_text()).override_failure_message(_text()).not_contains("⚠")


## A unit without the rule stays bound to its zone, and one with it that stays put says so once.
func test_a_plain_unit_is_warned_and_a_declined_placement_is_named(timeout := 120000) -> void:
	await _boot("H")
	var plain := _raider(12.0, "")
	_drop(plain, 0.0, 12.0)
	_drop(plain, 0.0, 19.0)
	_t.main._table_warn_deployment([plain])
	assert_str(_text()).contains("⚠ Raiders stands 19\" from P1's table edge")
	_t.lines.clear()
	var u := _raider(12.0)
	_drop(u, 8.0, 12.0)
	_t.main._vanguard.settle([u])
	_t.main._vanguard.settle([u])
	assert_array(_t.lines).is_equal(["Vanguard: Raiders stays where it was deployed"])
	# Ready taken back: the placement is still open, and the log follows each change of mind
	_t.lines.clear()
	_drop(u, 8.0, 19.0)
	_drop(u, 8.0, 18.0)
	assert_int(_t.lines.size()).is_equal(1)
	assert_str(_text()).contains("Vanguard: Raiders takes its free 9\" placement after deploying")
	_drop(u, 8.0, 12.0)
	_t.main._vanguard.settle([u])
	assert_int(_t.lines.size()).is_equal(2)
	assert_str(_text()).contains("stays where it was deployed")


## Against the computer in a phase with a marked zone: the check mark takes the placement, and refuses one that reaches too far.
func test_a_phase_takes_the_placement_and_refuses_one_too_far(timeout := 120000) -> void:
	await _boot("S")
	var roles0 := SoloController.mission_roles
	SoloController.mission_roles = {"attacker": 1, "defender": 2}
	var u := _raider(12.0)
	_t.main._solo_deploy_fsm = {"phase": "main", "human_turn": true, "human_out": false, "human_placed": {}, "objectives": [], "seed": 5,
		"phases": [["attacker", "all", "edge_band_12"]], "phase_i": 0, "phase_left": 2, "phase_placed": {}, "phase_done": 0, "phase_gates": {}}
	_drop(u, 0.0, 12.0)
	_drop(u, 0.0, 26.0)
	assert_bool(await _t.deploy_done(u)).is_false()
	assert_str(_text()).override_failure_message(_text()).contains("Deployment: Raiders is refused - it reaches ")
	_drop(u, 0.0, 19.0)
	assert_bool(await _t.deploy_done(u)).override_failure_message(_text()).is_true()
	assert_str(_text()).contains("Vanguard: Raiders takes its free 9\" placement after deploying")
	SoloController.mission_roles = roles0


## The other tables of the room hear `spots` for `u` from `peer`, as the relay hands it out.
func _says(peer: int, u: GameUnit, spots: Variant) -> void:
	_t.net._deliver(peer, {"t": "rpc", "p": {"m": "sync_unit_property", "a": [u.unit_id, FROM, spots]}})


## What this table told the room about where `u` was deployed: [spots, receiver], 0 = everybody.
func _told(u: GameUnit) -> Array:
	var out := []
	for f: Dictionary in _t.net.wire:
		if f.p is Dictionary and f.p.get("m") == "sync_unit_property" and f.p.a[0] == u.unit_id and f.p.a[1] == FROM:
			out.append([f.p.a[2], f.to])
	return out


func _stands(u: GameUnit) -> Array:
	var at := (u.models[0] as ModelInstance).node.global_position
	return [[at.x, at.z]]


## The host's table with a guest on seat 2, whose unit stands with its far rim at 12" from the near edge. `computer`: seat 3 is the
## computer's, and a phase of the mission deploys within 12" of a table edge.
func _room(computer: bool) -> GameUnit:
	await _boot("O")
	_t.seat_guest(5.0)
	if computer:
		_t.main.solo_ai_slots = {3: true}
		_t.main.solo_coop_table = true
		_t.main._solo_deploy_fsm = {"phase": "main", "human_turn": true, "human_out": false, "human_placed": {}, "objectives": [],
			"seed": 5, "phases": [["attacker", "all", "edge_band_12"]], "phase_i": 0, "phase_left": 2, "phase_placed": {}, "phase_done": 0, "phase_gates": {}}
	var u := _raider(12.0)
	u.unit_properties["player_id"] = 2
	_t.net.wire.clear()
	return u


## A guest's table says its unit has been deployed and names any spot. The host writes the one where the unit stands on its own
## table and tells everybody. Between two people the guest may have picked the near edge on its own screen: nothing is refused.
@warning_ignore('unused_parameter')
func test_the_host_writes_where_the_unit_stands_on_its_table(computer: bool, test_parameters := [[true], [false]]) -> void:
	var u := await _room(computer)
	if not computer:   # a third person dragged it: that table did not judge by this player's edge
		_says(3, u, _stands(u))
		assert_bool(u.unit_properties.has(FROM)).override_failure_message("the word of a third person counted").is_false()
		_t.net.wire.clear()
	_says(2, u, [[0.0, 18.0 * INCH]])
	assert_array(u.unit_properties.get(FROM, [])).override_failure_message("stored: %s" % [u.unit_properties.get(FROM)]).is_equal(_stands(u))
	assert_array(_told(u)).is_equal([[_stands(u), 0]])
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "deploy_refused")).is_empty()
	if computer:   # 1" outside the zone at the far edge, and within 9" of the spot the guest named: no Vanguard placement from where it stood
		_put(u, 0.0, 35.0)
		assert_str(_t.main._solo_phase_zone_violation(u)).contains("from where it was deployed")


@warning_ignore('unused_parameter')
func test_a_guest_takes_back_the_first_deployment_to_the_tray(
		computer: bool, test_parameters := [[true], [false]]) -> void:
	var u := await _room(computer)
	u.unit_properties[FROM] = _stands(u)   # a loaded deployment with no record of an empty origin
	_says(2, u, null)   # an unknown origin is measured on the host's table
	assert_array(u.unit_properties.get(FROM, [])).is_equal(_stands(u))
	_t.net.wire.clear()
	_put(u, 32.0, 12.0)
	_says(2, u, null)
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "deploy_refused")).is_empty()
	assert_bool(u.unit_properties.has(FROM)).is_false()
	assert_array(_told(u)).is_equal([[null, 0]])


## After advancing 6" from A, deploy again at B. Taking back B returns the figure to its advance, still measured from A.
@warning_ignore('unused_parameter')
func test_a_guest_takes_back_a_second_deployment_after_advancing(
		computer: bool, reload: bool, test_parameters := [[true, false], [false, false], [true, true], [false, true]]) -> void:
	var u := await _room(computer)
	_says(2, u, _stands(u))
	var a: Array = _told(u).back()[0]
	_put(u, 0.0, 18.0)
	var advanced := _stands(u)
	if reload:   # load a new unit at the same figure, with the saved origin and no previous messages
		var figure: Node3D = u.models[0].node
		u = GameUnit.from_dict(JSON.parse_string(JSON.stringify(u.to_dict())))
		_t.main.opr_army_manager.game_units[u.unit_id] = u
		u.models[0].node = figure
		figure.set_meta("game_unit", u)
		figure.set_meta("model_instance", u.models[0])
		a = u.unit_properties[FROM]
	_put(u, 8.0, 12.0)
	_says(2, u, _stands(u))
	assert_array(u.unit_properties[FROM]).is_equal(_stands(u))
	_t.net.wire.clear()
	_put(u, 0.0, 18.0)
	_says(2, u, a.duplicate(true))
	assert_array(_stands(u)).is_equal(advanced)
	assert_array(u.unit_properties.get(FROM, [])).is_equal(a)
	assert_array(_told(u)).is_equal([[a, 0]])
	assert_array(_t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "deploy_refused")).is_empty()
	var reply: Variant = _told(u).back()[0]
	_t.net.is_host = false
	_t.net.my_slot = 2
	u.unit_properties.erase(FROM)
	_says(1, u, reply)
	assert_array(u.unit_properties.get(FROM, [])).is_equal(a)
	_put(u, 0.0, 24.0)
	assert_str(VanguardPlacement.new(_t.main).verdict(u, "outside")).contains(
		"reaches %.1f\" from where it was deployed" % (12.0 + _radius_in(u)))


@warning_ignore('unused_parameter')
func test_a_guest_takes_back_two_deployments_then_deploys_at_the_same_spot(
		computer: bool, test_parameters := [[true], [false]]) -> void:
	var u := await _room(computer)
	var a := _stands(u)
	_says(2, u, a)
	_put(u, 8.0, 12.0)
	_says(2, u, _stands(u))
	_put(u, 0.0, 12.0)
	_says(2, u, a)
	assert_array(u.unit_properties[FROM]).is_equal(a)
	_put(u, 32.0, 12.0)
	_says(2, u, null)
	assert_bool(u.unit_properties.has(FROM)).is_false()
	_t.net.wire.clear()
	_put(u, 0.0, 12.0)
	_says(2, u, _stands(u))
	assert_array(u.unit_properties[FROM]).is_equal(a)
	assert_array(_told(u)).is_equal([[a, 0]])


## Even the initial empty origin counts. Sort Table, a fresh guide and battle start all end that history.
@warning_ignore('unused_parameter')
func test_a_guest_can_only_restore_origins_from_this_deployment(
		reset: String, test_parameters := [["sort"], ["forget"], ["battle"]]) -> void:
	var u := await _room(true)
	var a := _stands(u)
	_says(2, u, a)
	_says(2, u, null)
	assert_bool(u.unit_properties.has(FROM)).is_false()
	_says(2, u, a)
	assert_array(u.unit_properties.get(FROM, [])).is_equal(a)
	match reset:
		"sort": u.reset_to_import_state()
		"forget": VanguardPlacement.new(_t.main).forget()
		"battle": VanguardPlacement.new(_t.main).close()
	_drop(u, 8.0, 12.0)   # the host establishes a fresh origin
	assert_array(u.unit_properties[FROM]).is_equal(_stands(u))
	_says(2, u, a)
	assert_array(u.unit_properties.get(FROM, [])).is_equal(_stands(u))
	_says(2, u, null)
	assert_array(u.unit_properties.get(FROM, [])).is_equal(_stands(u))


## Even in shared zones a guest cannot name an earlier origin for the host's unit.
@warning_ignore('unused_parameter')
func test_a_guest_cannot_take_back_the_hosts_deployment(computer: bool, test_parameters := [[true], [false]]) -> void:
	var u := await _room(computer)
	u.unit_properties["player_id"] = 1
	_t.net.broadcast_unit_property(u, FROM, null)
	_drop(u, 0.0, 12.0)
	var a: Array = _told(u).back()[0]
	_drop(u, 8.0, 12.0)
	var b: Array = _told(u).back()[0]
	assert_array(b).is_not_equal(a)
	_t.net.wire.clear()
	_says(2, u, a)
	assert_array(u.unit_properties.get(FROM, [])).is_equal(b)
	_says(2, u, null)
	assert_array(u.unit_properties.get(FROM, [])).is_equal(b)
	assert_array(_told(u)).is_equal([[b, 0], [b, 0]])


## Somebody drags the unit of another person. In a room with a computer seat the zones are the room's, and it counts. Between two people
## this table knows its own player's edge alone, so it writes no spot and says none.
@warning_ignore('unused_parameter')
func test_a_drop_of_another_persons_unit_counts_only_with_common_zones(who: String, computer: bool,
		test_parameters := [["host", true], ["host", false], ["guest", false]]) -> void:
	var u := await _room(computer)
	if who == "guest":
		_t.net.is_host = false
		_t.net.my_slot = 2
		u.unit_properties["player_id"] = 1
	_drop(u, 0.0, 12.0 if computer or who == "guest" else 36.5 + 2.0 * _radius_in(u))   # the edge its player has on this screen
	assert_str(_t.main.deploy_spot_break(u)).override_failure_message("fixture: outside its zone on this screen").is_empty()
	assert_array(_told(u)).is_equal([[_stands(u), 0]] if computer else [])
	assert_bool(u.unit_properties.has(FROM)).is_equal(computer)


## The unit stood in its placement once. It is deployed anew, after the start of the guide or by hand, and an enemy stands near that
## placement by now: the same spot is a new placement, and too close.
@warning_ignore('unused_parameter')
func test_the_placement_after_a_new_deployment_keeps_its_gap(seat: String, test_parameters := [["S"], ["H"]]) -> void:
	await _boot(seat)
	var u := _raider(12.0)
	_drop(u, 0.0, 12.0)
	_drop(u, 0.0, 19.0)
	assert_str(_text()).contains("Vanguard: Raiders takes its free")
	if seat == "S":
		_t.main._on_solo_deploy_pressed()
	_drop(u, 0.0, 12.0)
	var foe := _t.unit("gff", 2, "Guards", 1, 3, 0.0, 0.0)
	foe.unit_properties["faction_folder"] = "dark_brothers"
	_put(foe, 0.0, 28.0)
	_drop(u, 0.0, 19.0)
	assert_str(_t.toast_text()).contains("Raiders stands ").contains("\" from Guards — Vanguard keeps it over 9\" from enemy units without Vanguard")


## The host's table finds the spot outside the zone. The deployed spot of before stays, or none; everybody hears that, and the
## player of the unit reads why.
func test_a_refused_spot_changes_nothing_and_its_player_reads_why(timeout := 120000) -> void:
	var u := await _room(true)
	_put(u, 0.0, 19.0)
	_says(2, u, _stands(u))
	assert_bool(u.unit_properties.has(FROM)).override_failure_message("stored").is_false()
	assert_array(_told(u)).is_equal([[null, 0]])
	_put(u, 0.0, 12.0)
	_says(2, u, _stands(u))
	var before := _stands(u)
	_put(u, 0.0, 19.0)
	_t.net.wire.clear()
	_says(2, u, _stands(u))
	assert_array(u.unit_properties.get(FROM, [])).is_equal(before)
	assert_array(_told(u)).is_equal([[before, 0]])
	var why: Array = _t.net.wire.filter(func(f: Dictionary) -> bool: return f.t == "deploy_refused")
	assert_array(why.map(func(f: Dictionary) -> Array: return [f.to, f.p["why"]])).is_equal([[2, "Raiders must be placed fully inside the marked zone"]])


## At a guest's table only the host's word counts for the spot, and its reason is shown.
func test_a_guest_takes_the_spot_and_the_reason_from_the_host_alone(timeout := 120000) -> void:
	var u := await _room(false)
	_t.net.is_host = false
	_t.net.my_slot = 2
	_drop(u, 0.0, 36.5 + 2.0 * _radius_in(u))   # its own zone, at the far edge
	var own := _stands(u)
	assert_array(_told(u)).is_equal([[own, 0]])
	_says(3, u, [[0.0, 0.0]])
	assert_array(u.unit_properties[FROM]).override_failure_message("another guest's word counted").is_equal(own)
	_t.net.command_received.emit("deploy_refused", {"why": "another guest's reason"}, 3)
	assert_str(_t.toast_text()).contains("may now be dragged")
	_says(1, u, null)
	_t.net.command_received.emit("deploy_refused", {"why": "Raiders must be placed fully inside the marked zone"}, 1)
	assert_bool(u.unit_properties.has(FROM)).is_false()
	assert_str(_t.toast_text()).is_equal("Raiders must be placed fully inside the marked zone")


## The battle has begun while a guest's word was on its way: no table keeps the spot any more.
func test_a_late_word_after_the_start_of_the_battle_is_nothing(timeout := 120000) -> void:
	var u := await _room(false)
	_t.main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_says(2, u, _stands(u))
	assert_bool(u.unit_properties.has(FROM)).is_false()
	assert_array(_told(u)).is_empty()


## A unit set down before the guided deployment, or before its roll-off gave the sides, was not deployed there. The player takes
## the other edge: the unit on the old one is named. Its next deployment is a new one, and the placement after it is said again.
@warning_ignore('unused_parameter')
func test_a_spot_from_before_the_sides_does_not_count(seat: String, test_parameters := [["S"], ["O"]]) -> void:
	await _boot(seat)
	if seat == "O":
		_t.seat_guest(5.0)
		_t.main.solo_ai_slots = {3: true}
		_t.main.solo_coop_table = true
	var u := _raider(12.0)
	_drop(u, 0.0, 12.0)
	_drop(u, 0.0, 19.0)
	assert_bool(u.unit_properties.has(FROM)).is_true()
	_t.main._on_solo_deploy_pressed()
	assert_bool(u.unit_properties.has(FROM)).override_failure_message("kept at the start of the guide").is_false()
	_drop(u, 0.0, 12.0)
	_drop(u, 0.0, 19.0)
	assert_int(_t.count("Vanguard: Raiders takes its free")).override_failure_message(_text()).is_equal(2)
	_drop(u, 0.0, 12.0)
	await _t.main._solo_deploy_pick_side(true)
	assert_bool(u.unit_properties.has(FROM)).override_failure_message("kept after the sides were given").is_false()
	_t.lines.clear()
	_t.main._table_warn_deployment([u])
	assert_str(_text()).override_failure_message(_text()).contains("⚠ Raiders stands ").contains("from P1's table edge")
	if seat == "O":
		assert_array(_told(u).filter(func(row: Array) -> bool: return row[0] == null)).is_equal([[null, 0], [null, 0]])


## A joined unit from the epoch where each member answers for itself: only the member with the rule moves. The other one
## stays where it was deployed, the unit hangs together, and the log says who stays and by which missing rule.
@warning_ignore('unused_parameter')
func test_only_the_joined_member_with_the_rule_moves(who: String, test_parameters := [["Captain"], ["Raiders"]]) -> void:
	await _boot("H")
	var epoch0 := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_JOINED_EXTRA_MOVES
	var squad := _t.unit("gf", 1, "Raiders", 3, 1, 0.0, 0.0, {}, ["Vanguard"] if who == "Raiders" else [])
	var hero := _t.unit("gf", 1, "Captain", 1, 3, 0.0, 0.0, {}, ["Vanguard"] if who == "Captain" else [])
	for u: GameUnit in [squad, hero]:
		u.unit_properties["faction_folder"] = "dark_brothers"
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	var models: Array = hero.models + squad.models   # a row, 2" from centre to centre: Captain, then the three Raiders
	for i in models.size():
		_in_row(models[i], i * 2.0, 12.0)
	var drop := func() -> void:
		_t.main._on_units_dropped(models.map(func(m: ModelInstance) -> Dictionary: return {"node": m.node}))
	drop.call()
	var mover: Array = hero.models if who == "Captain" else squad.models
	var stayer: ModelInstance = (squad if who == "Captain" else hero).models[0]
	var stays := "Captain" if who == "Raiders" else "Raiders"
	for i in mover.size():   # past the zone and round the fixed end of the row, so the unit still hangs together
		_in_row(mover[i], 7.5 if who == "Captain" else -5.5 + i * 2.0, 13.2)
	drop.call()
	_t.main._table_warn_deployment([squad])
	assert_str(_text()).override_failure_message(_text()).contains("Vanguard: Raiders takes its free 9\" placement after deploying; %s stays where it was deployed (no Vanguard)" % stays).not_contains("⚠")
	var at: Vector3 = stayer.node.global_position
	stayer.node.global_position += Vector3(0.0, 0.0, 1.5 * INCH)   # no drop: what stands off its spot at the hand-over is named
	_t.main._table_warn_deployment([squad])
	assert_str(_text()).contains("has no Vanguard on %s — that model stays where it was deployed" % stays)
	stayer.node.global_position = at
	for i in mover.size():   # within reach of its own spot, but away from the fixed part
		_in_row(mover[i], 3.0 if who == "Captain" else -1.0 + i * 2.0, 17.0)
	_t.main._table_warn_deployment([squad])
	assert_str(_text()).contains("would fall out of coherency")
	AiActRecorder.rules_epoch = epoch0


## The real drag. The whole row 2" right and 0.30" past the zone carries the Raiders, who lack the rule: every model goes
## back to where it was picked up, the preview said so, and no drop is recorded.
func test_a_drag_that_takes_a_member_without_the_rule_past_the_zone_goes_back_whole(timeout := 120000) -> void:
	var t := await _joined(["Vanguard"], [])
	var models: Array = t[2]
	var at := _places(models)
	var drops: Array = []
	_t.main.object_manager.selection_dropped.connect(func(moves: Array) -> void: drops.append(moves))
	var om: Node3D = _t.main.object_manager
	var from: Vector3 = (models[0] as ModelInstance).node.global_position
	_grab(models)
	om._update_drag(_t.main.get_viewport().get_camera_3d().unproject_position(Vector3(from.x + 2.0 * INCH, 0.0, from.z + 0.3 * INCH)))
	await _t.runner.simulate_frames(1)
	var ring := _t.main.get_node_or_null("VanguardRing") as MeshInstance3D
	assert_object(ring).is_not_null()
	assert_that((ring.material_override as StandardMaterial3D).albedo_color).is_equal(PlacementGhost.placement_color(false))
	om._stop_dragging()
	await _t.runner.simulate_frames(3)
	assert_array(_places(models)).is_equal(at)
	assert_array(drops).is_empty()
	assert_str(_text()).override_failure_message(_text()).contains("Vanguard: only the Captain has it. Drag them on their own.").not_contains("placement after deploying")
	AiActRecorder.rules_epoch = t[4]


## The Captain alone goes 4" forward and stays there; the row dragged afterwards goes back whole and the Captain keeps his
## place.
func test_the_bearer_keeps_his_place_when_the_row_goes_back(timeout := 120000) -> void:
	var t := await _joined(["Vanguard"], [])
	var models: Array = t[2]
	await _t.walk(t[0], 0.0, 4.0, CoreActivation.CAP_ADVANCE, [models[0]])
	var at := _places(models)
	assert_float((at[0] as Vector3).z - (at[1] as Vector3).z).is_equal_approx(4.0 * INCH, 0.1 * INCH)
	await _t.walk(t[0], 2.0, 0.3, CoreActivation.CAP_ADVANCE, models)
	assert_array(_places(models)).is_equal(at)
	AiActRecorder.rules_epoch = t[4]


## Two of three members have the rule: both are named, and together they may be dragged.
func test_two_bearers_of_three_members_are_both_named(timeout := 120000) -> void:
	var t := await _joined(["Vanguard"], [])
	var seer := _t.unit("gf", 1, "Seer", 1, 3, 0.0, 0.0, {}, ["Vanguard"])
	seer.unit_properties["faction_folder"] = "dark_brothers"
	EquipmentDistributor.attach_hero_to_unit(seer, t[0])
	var models: Array = (t[0] as GameUnit).get_alive_models_with_attached()
	_in_row(seer.models[0], 8.0, 12.0)
	_t.main._on_units_dropped(models.map(func(m: ModelInstance) -> Dictionary: return {"node": m.node}))
	var at := _places(models)
	await _t.walk(t[0], 2.0, 0.3, CoreActivation.CAP_ADVANCE, models)
	assert_array(_places(models)).is_equal(at)
	assert_str(_text()).override_failure_message(_text()).contains("only the Captain and the Seer have it")
	var bearers: Array = [models.filter(func(m: ModelInstance) -> bool: return m.unit.get_name() == "Captain")[0], seer.models[0]]
	var before := _places(bearers)
	await _t.walk(t[0], 0.0, 4.0, CoreActivation.CAP_ADVANCE, bearers)   # the two of them alone may go
	for i in bearers.size():
		assert_float((bearers[i] as ModelInstance).node.global_position.z - (before[i] as Vector3).z).is_equal_approx(4.0 * INCH, 0.1 * INCH)
	AiActRecorder.rules_epoch = t[4]


## Two faults at once: the row ends past the Scout band of 21" and 8" from an enemy. The distance to the enemy must not hide
## the edge: it goes back whole.
func test_a_spacing_fault_does_not_hide_that_the_zone_was_crossed(timeout := 120000) -> void:
	var t := await _joined(["Vanguard"], ["Scout"])
	var models: Array = t[2]
	var foe := _t.unit("gf", 2, "Foe", 1, 1, 0.0, 0.0)
	var m := foe.models[0] as ModelInstance
	m.node.global_position = Vector3(2.0 * INCH, m.node.global_position.y, (36.0 - 24.0) * INCH + SoloController.model_base_radius_m(m))
	var at := _places(models)
	var drops: Array = []
	_t.main.object_manager.selection_dropped.connect(func(moves: Array) -> void: drops.append(moves))
	await _t.walk(t[0], 0.0, 16.0, CoreActivation.CAP_ADVANCE, models)
	assert_array(_places(models)).is_equal(at)
	assert_array(drops).is_empty()
	assert_str(_text()).override_failure_message(_text()).contains("only the Captain has it")
	AiActRecorder.rules_epoch = t[4]


func _places(models: Array) -> Array:
	return models.map(func(m: ModelInstance) -> Vector3: return m.node.global_position)


## The mouse takes these models up.
func _grab(models: Array) -> void:
	var om: Node3D = _t.main.object_manager
	om._deselect_all()
	for m: ModelInstance in models:
		om._add_to_selection(m.node)
	var a: Vector3 = (models[0] as ModelInstance).node.global_position
	om._start_dragging(_t.main.get_viewport().get_camera_3d().unproject_position(Vector3(a.x, 0.0, a.z)))


## Both members have the rule: the joined unit still has to hang together.
func test_a_joined_unit_whose_members_all_have_the_rule_must_hang_together(timeout := 120000) -> void:
	var t := await _joined(["Vanguard"], ["Vanguard"])
	_in_row((t[2] as Array)[0], -4.0, 17.0)   # the Captain alone, away from the row
	(t[3] as Callable).call()
	_t.main._table_warn_deployment([t[0]])
	assert_str(_text()).override_failure_message(_text()).contains("would fall out of coherency")
	AiActRecorder.rules_epoch = t[4]


## With the whole host dead the joined Hero still gets the last warning.
func test_a_hero_left_alone_gets_the_last_warning(timeout := 120000) -> void:
	var t := await _joined(["Vanguard"], [])
	for m: ModelInstance in (t[0] as GameUnit).models:
		m.is_alive = false
	_in_row((t[2] as Array)[0], 0.0, 25.0)
	_t.lines.clear()
	_t.main._table_warn_deployment([t[0]])
	assert_str(_text()).override_failure_message(_text()).contains("⚠ Raiders ")
	AiActRecorder.rules_epoch = t[4]


## A Captain joined to three Raiders of seat 1, deployed in a row 2" from centre to centre with their far rims on 12":
## [host, Hero, the models Captain first, the drop of all of them, the epoch to put back].
func _joined(captain: Array, raiders: Array) -> Array:
	await _boot("H")
	SoloHarness.instant(_t.main, false)   # a player sits at it: the release asks whether the drop may stand
	var epoch0 := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_JOINED_EXTRA_MOVES
	var squad := _t.unit("gf", 1, "Raiders", 3, 1, 0.0, 0.0, {}, raiders)
	var hero := _t.unit("gf", 1, "Captain", 1, 3, 0.0, 0.0, {}, captain)
	for u: GameUnit in [squad, hero]:
		u.unit_properties["faction_folder"] = "dark_brothers"
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	var models: Array = hero.models + squad.models
	for i in models.size():
		_in_row(models[i], i * 2.0, 12.0)
	var drop := func() -> void:
		_t.main._on_units_dropped(models.map(func(m: ModelInstance) -> Dictionary: return {"node": m.node}))
	drop.call()
	return [squad, hero, models, drop, epoch0]


## The computer moves a joined unit only as one: with a member without the rule the unit stays, and the log says why.
func test_the_computer_leaves_a_mixed_joined_unit_where_it_was_deployed(timeout := 120000) -> void:
	await _boot("H")
	var epoch0 := AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_JOINED_EXTRA_MOVES
	var squad := _t.unit("gf", 2, "Raiders", 3, 1, 0.0, 0.0, {}, ["Vanguard"])
	var hero := _t.unit("gf", 2, "Captain", 1, 3, 0.0, 0.0, {}, [])
	for u: GameUnit in [squad, hero]:
		u.unit_properties["faction_folder"] = "dark_brothers"
	EquipmentDistributor.attach_hero_to_unit(hero, squad)
	var solo: SoloController = auto_free(SoloController.new())
	_t.main.add_child(solo)
	solo.setup(_t.main.opr_army_manager, null, null, 1, 2)
	var no_block := func(_p: Vector2) -> bool: return false
	solo.deploy_begin(Rect2(Vector2(-0.4, 0.3), Vector2(0.8, 0.3)), [Vector2(0.0, 0.0)], no_block, no_block, 7)
	assert_object(solo.deploy_next_one()).is_same(squad)
	assert_array(solo.vanguard_notes).contains_exactly(["Vanguard: Raiders stays where it was deployed (no Vanguard on Captain)"])
	AiActRecorder.rules_epoch = epoch0


func _in_row(m: ModelInstance, x_in: float, far_in: float) -> void:
	m.node.global_position = Vector3(x_in * INCH, m.node.global_position.y, (far_in - 24.0) * INCH - SoloController.model_base_radius_m(m))


## Co-op, a partner's Scout: the partner beside it is no enemy, the computer's unit is. The Scout stage's band marks the same.
func test_in_coop_a_partners_scout_is_kept_from_the_computer_and_not_from_the_partner(timeout := 120000) -> void:
	var u := await _room(true)
	u.unit_properties["special_rules"] = ["Scout"]
	_t.main._solo_deploy_fsm.erase("phases")
	var partner := _t.unit("gff", 1, "Partner", 1, 3, 0.0, 0.0)
	_put(partner, 0.0, 26.0)
	_put(u, 0.0, 19.0)
	assert_str(_t.main.table_deploy_break(u)).override_failure_message("beside the partner").not_contains("from Partner")
	var enemy := _t.unit("gff", 3, "Enemy", 1, 3, 0.0, 0.0)
	_put(enemy, 5.0, 26.0)
	assert_str(_t.main.table_deploy_break(u)).contains("from Enemy — Scouts deploy over")
	_t.main._solo_deploy_fsm["phase"] = "scout"
	_t.main.solo_controller.human_slot = 2
	_t.main.sync_scout_phase_overlay()
	var marked: Array = _t.main.terrain_overlay._scout_overlay_state.get("_raw_shapes", [])
	assert_int(marked.size()).override_failure_message("the band marks the computer's one model").is_equal(1)


## Co-op, a partner's Vanguard placement: the same two units, the same answer.
func test_in_coop_a_partners_vanguard_unit_is_kept_from_the_computer_and_not_from_the_partner(timeout := 120000) -> void:
	var u := await _room(true)
	var partner := _t.unit("gff", 1, "Partner", 1, 3, 0.0, 0.0)
	_put(partner, 0.0, 28.0)
	_drop(u, 0.0, 12.0)
	_drop(u, 0.0, 19.0)
	assert_str(_t.toast_text()).override_failure_message("beside the partner").not_contains("from Partner")
	var enemy := _t.unit("gff", 3, "Enemy", 1, 3, 0.0, 0.0)
	_put(enemy, 4.0, 26.0)
	_drop(u, 0.1, 19.0)
	assert_str(_t.toast_text()).contains("\" from Enemy — Vanguard keeps it over 9\"")
