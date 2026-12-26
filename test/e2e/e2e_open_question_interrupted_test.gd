extends GdUnitTestSuite
## Online the other seat can move the round on while a question of the ending round is still open. The question belongs to
## that round: its card closes as declined, and the End that waited for the answer books nothing in the new round.
## The same holds for the table: when the host's whole table arrives at a guest, every open question, pick, activation and
## placement lock of the table it replaces ends.

const Reserve := preload("res://test/support/reserve_facade.gd")
const ROUND := 2

var t: SkirmishTable
var bearer: GameUnit


func after_test() -> void:
	if t != null:
		t.teardown()


func _setup(host: bool, rule := "Ambush Re-Deployment") -> void:
	t = await SkirmishTable.boot(self, "O")
	SoloHarness.instant(t.main, false)
	t.net.is_host = host
	t.net.peer_to_slot[2] = 2
	t.main.opr_army_manager.current_round = ROUND
	bearer = t.unit("gff", 1, "Leader", 1, 1, -6, 0, {}, [rule])
	bearer.unit_properties["faction_folder"] = "human_defense_force" if rule == "Coordinate" else "elven_jesters"
	t.unit("gff", 1, "Scout", 1, 1, -2, 5)
	t.unit("gff", 2, "Enemy", 1, 1, 12, 0)
	t.unit("gff", 2, "Rearguard", 1, 1, 12, 6)


func _card() -> PromptCard:
	for c in t.main.get_children():
		if c is PromptCard and not c.is_queued_for_deletion():
			return c
	return null


func test_the_round_ends_under_an_open_withdrawal_card(host: bool, clicked: bool, test_parameters := [
		[true, false], [false, false], [true, true]]) -> void:
	await _setup(host)
	var ended := [0]
	t.main.radial_menu_controller.unit_activated.connect(func(_gu: GameUnit) -> void: ended[0] += 1)
	await t.start(bearer)
	t.end(bearer)
	await t.runner.simulate_frames(4)
	assert_object(_card()).override_failure_message("the owner is asked").is_not_null()
	t.net.wire.clear()
	if clicked:   # "Withdraw" is pressed, the card is still closing when the round moves on
		_card().resolve(true)
	if host:
		t.net.command_received.emit("request_next_round", {}, 2)   # the guest presses Next Round
	else:
		t.net.sync_round_advance()   # the host pressed it
	await t.runner.simulate_frames(6)
	assert_int(t.main.opr_army_manager.current_round).is_equal(ROUND + 1)
	assert_object(_card()).override_failure_message("the card of the last round still stands").is_null()
	if _card() != null:   # what the player would click next
		_card().resolve(true)
		await t.runner.simulate_frames(6)
	assert_bool(SoloController.unit_in_reserve(bearer)).override_failure_message("a late yes withdraws in the new round").is_false()
	assert_bool(bearer.is_activated).is_false()
	assert_int(t.count("Ambush Re-Deployment: Leader stays on the table — its once-per-game use is still open")).is_equal(1)
	assert_int(ended[0]).override_failure_message("the old End reaches the new round").is_zero()
	assert_str(t.main.hotseat_turn_refusal(1)).override_failure_message("the turn moved on although nobody acted").is_empty()
	assert_bool(t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_unit_activation")) \
		.override_failure_message("the old End is sent to the other table").is_false()
	assert_bool(await t.start(bearer)).override_failure_message("the unit acts in the new round").is_true()


## The host's table as it stands now. The units first stand as spawned ones do: only such models are saved and sent.
func _host_table() -> Dictionary:
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		for m: ModelInstance in unit.models:
			m.node.reparent(t.main.object_manager)
			m.node.add_to_group("selectable")
			m.node.add_to_group("opr_unit")
	var state: Dictionary = t.main.save_manager.serialize_game_state()
	state["_host_version"] = t.net.get_game_version()
	state["turn_state"] = 1
	return state


## The host's push of its whole table (its load, or this guest's rejoin), through the guest's own receive door.
func _host_pushes_table(state: Dictionary) -> void:
	t.net.command_received.emit("sync_game_state", {"state": JSON.parse_string(JSON.stringify(state))}, 1)
	for i in 600:   # the guest tells the room when its table is rebuilt
		if t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "rpc" and f.p.m == "sync_peer_busy" and f.p.a == [false]):
			break
		await get_tree().process_frame
	await t.runner.simulate_frames(6)


## The guest tells the host nothing about a unit or a rule of the table that was replaced.
func _assert_silent_since(sent: int) -> void:
	var after: Array = t.net.wire.slice(sent).filter(func(f: Dictionary) -> bool:
		return f.t == "rpc" and f.p.m in ["sync_unit_activation", "sync_unit_visible", "sync_log_event"])
	assert_array(after).override_failure_message("the old table still speaks to the host: %s" % [after]).is_empty()


## The unit that stands on the table now under the bearer's id.
func _now() -> GameUnit:
	return t.main.opr_army_manager.get_game_unit_by_id(bearer.unit_id)


func test_a_whole_table_arrives_under_an_open_end(rule: String, test_parameters := [
		["Ambush Re-Deployment"], ["Coordinate"], ["none"]]) -> void:
	await _setup(false, rule)
	var host_table := _host_table()   # the host has not heard of this activation: the guest sends it when it has ended
	await t.start(bearer)
	if rule != "none":   # "none": the activation itself is still open
		t.end(bearer)
		await t.runner.simulate_frames(4)
	assert_bool(_card() != null or SoloHarness.targeting_unit(t.main) != null or CoreActivation.session_open(bearer.unit_id)).is_true()
	var sent: int = t.net.wire.size()
	await _host_pushes_table(host_table)
	assert_object(_now()).override_failure_message("the pushed table stands").is_not_null().is_not_same(bearer)
	assert_object(_card()).override_failure_message("the card of the old table still stands").is_null()
	assert_object(SoloHarness.targeting_unit(t.main)).override_failure_message("the pick of the old table is still open").is_null()
	assert_bool(CoreActivation.session_open(bearer.unit_id)).override_failure_message("the activation of the old table is still open").is_false()
	if _card() != null:
		_card().resolve(true)
		await t.runner.simulate_frames(6)
	_assert_silent_since(sent)
	assert_int(t.count("Ambush Re-Deployment: Leader stays on the table")).override_failure_message("nobody declined").is_zero()
	t.main.opr_army_manager.rules_automation = RulesAutomation.Level.AUTOMATIC   # the host sends the agreed level after its table
	assert_bool(await t.start(_now())).override_failure_message("the unit acts again on the new table").is_true()


## The Ambush arrival locks the table to the reserve's models. The lock goes with that table, or the guest can move nothing.
func test_the_arrival_lock_goes_with_the_guests_old_table() -> void:
	await _setup(false)
	bearer.unit_properties["ambush_reserve"] = true
	Reserve.open_human_ambush_prompt(t.main, ROUND, [bearer])
	await t.runner.simulate_frames(4)
	assert_str(Reserve.prompt_text(t.main)).contains("place ONE reserve unit")
	var sent: int = t.net.wire.size()
	await _host_pushes_table(_host_table())
	_assert_silent_since(sent)
	assert_int(t.main.opr_army_manager.get_all_game_units().size()).is_equal(4)
	for unit: GameUnit in t.main.opr_army_manager.get_all_game_units():
		assert_bool(t.main.object_manager.is_object_locked((unit.models[0] as ModelInstance).node)) \
			.override_failure_message("%s cannot be moved on the new table" % unit.get_name()).is_false()
