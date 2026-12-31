extends GdUnitTestSuite
## A unit of the other player is changed by hand while this player's activation is open: moved, wounded, taken off, brought back. Until
## a die is out the activation goes on with the table as it stands; what is rolled stays as measured. In a solo game, at one table and
## online. Real: main.tscn, the drag, the attack doors, the frames of the other table.

const INCH := 0.0254
const GUEST := 2
const RemotePreviewHold := preload("res://test/support/remote_preview_hold.gd")
const SAYS := "Mine goes on with the table as it stands now"
const STOPS := "The table has changed"
const JOINED_MOVEMENT := 248   # core/nml-core/src/pending/joined_movement.rs: every model of a joined unit is judged by its own walk
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 4, "weapon_rules": ["Surge"]}}
const FLOCK := {"name": "Flock Attack", "threshold": 1, "range_in": 12,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 2, "weapon_rules": ["AP(1)", "Surge"]}}

var _t: SkirmishTable
var _mine: GameUnit
var _foe: GameUnit
var _was_enforced: bool


func before_test() -> void:
	_was_enforced = GraphicsSettings.enforce_movement_limit
	GraphicsSettings.enforce_movement_limit = true


func after_test() -> void:
	GraphicsSettings.enforce_movement_limit = _was_enforced
	if _t != null:
		if is_instance_valid(_t.main) and _t.net != null:
			_t.main.object_manager._network_manager = _t.real_net()
		_t.teardown()
	_t = null


## Mine with a 24" rifle at 0, the enemy's two models `at_in` inches away. This player is on turn and pressed Activate.
func _table(seat: String, at_in: float, sys := "gf", models := 1, rules := []) -> void:
	_t = await SkirmishTable.boot(self, seat)
	if seat == "O":
		_t.seat_guest(20.0)
		_t.main.object_manager._network_manager = _t.net
		_t.net.remote_unit_marker_updated.connect(Callable(_t.main, "_on_remote_unit_marker_updated"))   # as main.gd does in _ready
	SoloHarness.instant(_t.main)
	_t.main.opr_army_manager.current_round = 2
	_mine = _t.unit(sys, 1, "Mine", models, 3, 0.0, 0.0, {}, rules)
	_foe = _t.unit(sys, 2, "Foe", 2, 3, at_in, 0.0)
	for u: GameUnit in [_mine, _foe]:
		for m: ModelInstance in u.models:
			m.node.reparent(_t.main.object_manager)
	await _t.runner.simulate_frames(3)


func _start() -> void:
	assert_bool(await _t.start(_mine)).override_failure_message("fixture: the activation did not open: %s" % [_t.lines]).is_true()


func _frame(method: String, args: Array) -> void:
	_t.net._on_raw_command(GUEST, MPCommand.encode("rpc", 1, {"m": method, "a": args}, _t.net.table_number.wire()))


## The enemy unit stands `dx_in` inches further away, and `dz_in` to the side: by a frame of its player's table, or by a hand at this one.
func _shift(dx_in: float, dz_in := 0.0) -> void:
	var batch: Array = []
	for m: ModelInstance in _foe.models:
		var to: Vector3 = m.node.global_position + Vector3(dx_in * INCH, 0.0, dz_in * INCH)
		batch.append_array([int(m.node.get_meta("network_id")), to.x, to.y, to.z])
		if _t.net == null:
			m.node.global_position = to
	if _t.net != null:
		_frame("move_objects_batch_networked", [batch, false])


## The wounds card sets model `i` of the enemy unit to `left` wounds; 0 takes it off, more brings a fallen one back.
func _wounds(i: int, left: int) -> void:
	var m: ModelInstance = _foe.models[i]
	if _t.net != null:
		_frame("sync_model_wounds", [_foe.unit_id, i, left, left > 0])
	elif left > 0 and not m.is_alive:
		_t.main.radial_menu_controller._revive_single_model(m, _foe)
	else:
		m.wounds_current = left
		m.is_alive = left > 0
		_t.main.radial_menu_controller._on_wounds_changed(m, left)


## The enemy's card sets a mark on it.
func _mark(shaken: bool) -> void:
	if _t.net != null:
		_frame("sync_unit_marker", [_foe.unit_id, "ShakenMarker" if shaken else "FatiguedMarker", true, Color.WHITE, -1])
	elif shaken:
		_t.main.radial_menu_controller.card_toggle_shaken(_foe)
	else:
		_t.main.radial_menu_controller.card_toggle_fatigued(_foe)
	assert_bool(_foe.is_shaken if shaken else _foe.is_fatigued).override_failure_message("fixture: no mark was set").is_true()


func _session() -> Dictionary:
	return CoreActivation._sessions.get(_mine.unit_id, {})


func _row(unit: GameUnit) -> Dictionary:
	return (_t.main.solo_controller as SoloController)._core_node_ready().plain_of(int(_session()["handle"]))["units"][unit.unit_id]


## The core's row of the enemy unit is what the table shows.
func _board_is_the_table(when: String) -> void:
	var alive := _foe.get_alive_models()
	var row := _row(_foe)
	assert_int(int(row["alive"])).override_failure_message("%s: the board counts %s models, the table %d" % [when, row["alive"], alive.size()]) \
		.is_equal(alive.size())
	assert_array([row["shaken"], row["fatigued"]]).override_failure_message("%s: Shaken, Fatigued on the board: %s" % [when, [row["shaken"], row["fatigued"]]]) \
		.is_equal([_foe.is_shaken, _foe.is_fatigued])
	for i in mini(alive.size(), int(row["alive"])):
		var off: float = BattleSim._vec3_of(row["positions"][i]).distance_to(alive[i].node.global_position) / INCH
		assert_float(off).override_failure_message("%s: the board has a model %.1f\" from its place" % [when, off]).is_less(0.05)
		assert_int(int(row["wounds"][i])).override_failure_message("%s: wounds of model %d" % [when, i]).is_equal(alive[i].wounds_current)


## Between Start and drop. The unit of this player stays on the board as it was at its Start.
func test_a_drop_sees_the_table_as_it_is(seat: String, change: String, test_parameters := [
	["S", "moved"], ["S", "wounded"], ["S", "dead model"], ["S", "back again"],
	["H", "moved"], ["H", "wounded"], ["H", "dead model"], ["H", "back again"],
	["O", "moved"], ["O", "wounded"], ["O", "dead model"], ["O", "back again"],
	["S", "Shaken"], ["H", "Fatigued"], ["O", "Shaken"], ["O", "Fatigued"]]) -> void:
	await _table(seat, 20.0)
	if change == "back again":
		_wounds(1, 0)
	await _start()
	var own := JSON.stringify(_row(_mine))
	match change:
		"moved": _shift(5.0)
		"wounded": _wounds(0, 1)
		"dead model": _wounds(1, 0)
		"back again": _wounds(1, 3)
		"Shaken", "Fatigued": _mark(change == "Shaken")
	await _t.walk(_mine, 0.0, 2.0, CoreActivation.CAP_ADVANCE)
	_board_is_the_table(change)
	assert_int(_t.count(SAYS)).override_failure_message("one line names it: %s" % [_t.lines]).is_equal(1)
	var now := _row(_mine)
	now["los"] = JSON.parse_string(own).get("los", now.get("los"))
	assert_str(JSON.stringify(now)).override_failure_message("the own unit is no longer read as at its Start").is_equal(own)


## Between drop and shot, or without a drop: an enemy that came into range is a target and is shot, one that left it is refused.
func test_a_target_is_measured_where_it_is_now(seat: String, walked: bool, from_in: float, to_in: float, test_parameters := [
	["S", true, 32.0, 20.0], ["H", true, 32.0, 20.0], ["O", true, 32.0, 20.0], ["O", false, 32.0, 20.0],
	["S", true, 20.0, 32.0], ["H", true, 20.0, 32.0], ["O", true, 20.0, 32.0], ["O", false, 20.0, 32.0]]) -> void:
	await _table(seat, from_in)
	await _start()
	if walked:
		await _t.walk(_mine, 0.0, 1.0, CoreActivation.CAP_ADVANCE)
	_shift(to_in - from_in)
	var near := to_in < 24.0
	assert_bool(bool(CoreActivation.shoot_verdict(_t.main, _mine, _foe)["ok"])).override_failure_message("the target question").is_equal(near)
	assert_bool(SkirmishTable.next_dice(_t.main, [1])).is_true()   # a miss: nobody is asked for saves
	await _t.shoot(_mine, _foe)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))) \
		.override_failure_message("%s\" away, from %s\": %s" % [to_in, from_in, _t.lines]).is_equal(2 if near else -1)


## A sent place comes back rounded a little differently: nobody moved, no board is read and nothing is said.
func test_a_rounded_place_is_no_change() -> void:
	await _table("O", 20.0)
	await _start()
	var h := int(_session()["handle"])
	_shift(0.02)
	await _t.walk(_mine, 0.0, 2.0, CoreActivation.CAP_ADVANCE)
	assert_bool(bool(CoreActivation.shoot_verdict(_t.main, _mine, _foe)["ok"])).is_true()
	assert_int(int(_session()["handle"])).override_failure_message("the board was read anew").is_equal(h)
	assert_int(_t.count(SAYS)).is_equal(0)


## The enemy is put onto the place this unit has walked to. The walk of loose models stands, the core only names the distance, and the
## shot is taken at the enemy where it is now.
func test_an_enemy_put_beside_the_walked_unit_is_shot() -> void:
	await _table("O", 20.0)
	await _start()
	await _t.walk(_mine, 5.0, 0.0, CoreActivation.CAP_ADVANCE)
	var walked: Vector3 = (_mine.models[0] as ModelInstance).node.global_position
	_shift(-15.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [1])).is_true()   # a miss: the guest is asked for no saves
	await _t.shoot(_mine, _foe)
	assert_int(_t.count(SAYS)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_t.count("Mine ends its move within 1\" of Foe")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(_t.count("Mine fires at Foe")).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_vector((_mine.models[0] as ModelInstance).node.global_position).is_equal_approx(walked, Vector3.ONE * 0.001)


## A block of Mine that walked 5" ahead, in the rules that judge a block as one body. Before them it is judged like loose models.
func _walked_block(seat: String, at_in := 20.0, rules := []) -> void:
	await _table(seat, at_in, "aofr", 1, rules)
	if not rules.is_empty():
		_caster_behind_dangerous_terrain("beastmen", 1)
	_t.need_epoch(AiActRecorder.EPOCH_AOFR_BLOCK_MOVE)
	_mine.unit_properties.merge({"regiment_mode": true, "base_width_mm": 25, "base_depth_mm": 25}, true)
	var tray := ModelInstance.new()   # what the hand holds of a block
	tray.node = _t.main.opr_army_manager.form_regiment(_mine).tray
	await _start()
	await _t.walk(_mine, 0.0, 5.0, CoreActivation.CAP_ADVANCE, [tray])
	assert_float(tray.node.global_position.z / INCH).override_failure_message("fixture: the block did not walk: %s" % [_t.lines]).is_greater(4.0)


## Dangerous Terrain 2.5" ahead: whoever walks 5" owes a test, whose dice come before a spell. Or `x_in` to the side, on the way to the enemy.
func _dangerous_ahead(x_in := 0.0, z_in := 2.5) -> void:
	var ground: Node3D = _t.main.terrain_overlay
	ground.grid_cells[ground.world_to_cell(Vector3(x_in, 0.0, z_in) * INCH)] = TerrainRules.TerrainType.DANGEROUS


## Mine has the tokens and the spells of its list before it starts.
func _caster_behind_dangerous_terrain(faction: String, tokens: int) -> void:
	_mine.unit_properties["faction_folder"] = faction
	_mine.casts_current = tokens
	_dangerous_ahead()


## The enemy's card gives it a mark as soon as Mine's Auto button has said where it goes, so while it is on its way.
func _mark_on_the_way() -> void:
	var on_entry := func(e: Dictionary) -> void:
		if not _foe.is_fatigued and str(e["text"]).begins_with("Auto: Mine "):
			_mark(false)
	_t.main.battle_log.entry_added.connect(on_entry)


## The enemy is put onto the place a block has walked to: its walk no longer fits the table, so nothing is shot from there. The
## sentence says why, the board stays as it was, and End is open.
func test_a_block_whose_walk_no_longer_fits_does_not_shoot(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _walked_block(seat)
	var h := int(_session()["handle"])
	_shift(-20.0, 5.0)
	assert_str(str(CoreActivation.shoot_verdict(_t.main, _mine, _foe).get("refused"))).contains(STOPS)
	await _t.shoot(_mine, _foe)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).override_failure_message("it was shot: %s" % [_t.lines]).is_equal(-1)
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_greater_equal(1)
	assert_int(_t.count(SAYS)).is_equal(0)
	assert_int(int(_session().get("handle", -1))).override_failure_message("the board was changed").is_equal(h)
	await _t.end(_mine)
	assert_int(_t.count("Mine activated")).override_failure_message("End was held up: %s" % [_t.lines]).is_equal(1)


## The enemy is moved to where it is in nobody's way: the block's walk stands and it shoots at the enemy where it is now.
func test_a_block_whose_walk_still_fits_shoots(seat: String, test_parameters := [["H"], ["O"]]) -> void:
	await _walked_block(seat)
	_shift(-5.0)
	assert_bool(SkirmishTable.next_dice(_t.main, [1])).is_true()   # a miss: nobody is asked for saves
	await _t.shoot(_mine, _foe)
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(_t.count(SAYS)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).override_failure_message("not shot: %s" % [_t.lines]).is_equal(2)


## A caster with just the tokens of its spell, behind Dangerous Terrain. The table is read before the test is rolled and the tokens are paid:
## a mark that another unit was given meanwhile does not cost the cast. With an enemy put onto the place of a block the cast is refused,
## nothing is rolled and nothing is spent; when that one is gone it is cast.
func test_a_cast_reads_the_table_before_it_pays(seat: String, refused: bool, test_parameters := [["S", false], ["H", false], ["O", false],
		["H", true], ["O", true]]) -> void:
	var spell := FLOCK if refused else TEMPEST
	if refused:
		await _walked_block(seat, 10.0, ["Caster(1)"])
	else:
		await _table(seat, 10.0, "gff", 1, ["Caster(2)"])
		_caster_behind_dangerous_terrain("human_inquisition", 2)
		await _start()
		await _t.walk(_mine, 0.0, 5.0, CoreActivation.CAP_ADVANCE)
	if refused:
		_shift(-10.0, 5.0)
		await SoloHarness.cast(_t.main, _mine, spell, [_foe])
		assert_int(_mine.casts_current).override_failure_message("tokens were spent: %s" % [_t.lines]).is_equal(1)
		assert_int(_casts()).override_failure_message("%s" % [_t.lines]).is_equal(0)
		assert_int(_tests()).override_failure_message("the ground was rolled: %s" % [_t.lines]).is_equal(0)
		assert_int(_t.count(STOPS)).override_failure_message("nothing said why: %s" % [_t.lines]).is_equal(1)
		_shift(10.0, 0.0)
	else:
		_mark(false)
	assert_bool(SkirmishTable.next_dice(_t.main, [6, 6, 6, 1])).is_true()   # the ground does nothing, the cast fails: nobody is asked for saves
	await SoloHarness.cast(_t.main, _mine, spell, [_foe])
	assert_int(_casts()).override_failure_message("not cast: %s" % [_t.lines]).is_equal(1)
	assert_int(_mine.casts_current).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(_tests()).override_failure_message("the ground was not rolled once: %s" % [_t.lines]).is_equal(1)
	assert_int(_t.count(SAYS)).override_failure_message("the board stood before the table was read: %s" % [_t.lines]).is_equal(1)


func _casts() -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains("casting attempt")).size()


func _tests() -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains("Dangerous terrain test")).size()


## A 6" unit under a speed spell advances 7" to a point by its Auto button, and an enemy is given a mark while it is on its way. What the
## walk has spent stays the walk's: the core takes it, and the shot that is picked then is the core's.
func test_an_auto_advance_keeps_what_it_had_at_its_start() -> void:
	await _table("O", 20.0)
	var spell: Dictionary = SpellsRegistry.entry_for("gf", "human_inquisition", "Shock Speed")
	_t.record_spell(_mine, "Shock Speed", spell["effect"])
	await _start()
	var from: Vector3 = _mine.models[0].node.global_position
	_mark_on_the_way()
	await _t.main.solo_begin_auto(_mine, AiDecision.Action.ADVANCE)
	var goal := from + Vector3(7.0 * INCH, 0.0, 0.0)
	await SoloHarness.click_auto_point(_t.main, goal)   # shows where it ends
	await _t.runner.simulate_frames(1)
	await SoloHarness.click_auto_point(_t.main, goal)
	assert_bool(SkirmishTable.next_dice(_t.main, [1])).is_true()   # a miss: nobody is asked for saves
	await _t.prepare_pick(_foe)
	assert_bool(await SoloHarness.click_target(_t.main, _foe)).override_failure_message("fixture: no pick: %s" % [_t.lines]).is_true()
	await _t.runner.simulate_frames(5)
	assert_bool(_foe.is_fatigued).override_failure_message("fixture: no mark on the way: %s" % [_t.lines]).is_true()
	assert_float(_mine.models[0].node.global_position.distance_to(from) / INCH).override_failure_message("%s" % [_t.lines]).is_equal_approx(7.0, 0.1)
	assert_bool(_t.lines.any(func(l: String) -> bool: return l.contains("the core refused"))).override_failure_message("%s" % [_t.lines]).is_false()
	assert_str(CoreActivation.auto_refused).override_failure_message("%s" % [_t.lines]).is_empty()
	assert_int(_t.count(SAYS)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).override_failure_message("not shot: %s" % [_t.lines]).is_equal(2)


## A squad and its Hero charge by the Auto button, over open ground or over Dangerous Terrain, and the enemy is given a mark on their way:
## the table is read before the dice of the ground, and the charge is made.
func test_an_auto_charge_sees_a_mark_set_on_its_way(rough: bool, test_parameters := [[false], [true]]) -> void:
	await _table("H", 10.0, "gf", 2)
	_join_a_captain()
	if rough:
		_dangerous_ahead(5.0, 0.0)
	await _start()
	_mark_on_the_way()
	await SoloHarness.auto_verb(_t.main, _mine, AiDecision.Action.CHARGE, _foe)
	assert_bool(_foe.is_fatigued).override_failure_message("fixture: no mark on the way: %s" % [_t.lines]).is_true()
	assert_int(_tests()).override_failure_message("fixture: %s" % [_t.lines]).is_equal(1 if rough else 0)
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(_t.count(SAYS)).override_failure_message("the board stood before the table was read: %s" % [_t.lines]).is_equal(1)
	assert_bool(_mine.is_activated).override_failure_message("no charge was made: %s" % [_t.lines]).is_true()


## With nothing changed the table read anew is the board of the open activation, field for field: with a joined Hero who casts, of a block
## that has walked, and of a unit that has left its transport since its Start.
func test_a_board_taken_again_is_the_same(what: String, test_parameters := [["a squad with a Hero"], ["a block"], ["out of a transport"]]) -> void:
	if what == "a block":
		await _walked_block("H")
	else:
		await _table("H", 20.0, "gf", 2)
		if what == "a squad with a Hero":
			_join_a_captain(["Caster(2)"])
			await _start()
		else:
			var truck := _t.unit("gf", 1, "Truck", 1, 6, -5.0, 0.0, {}, ["Transport(11)"])
			assert_bool(_t.main.opr_army_manager.set_unit_embarked(_mine, truck, true)).is_true()
			await _start()
			_t.disembark(_mine)
	var core: Object = (_t.main.solo_controller as SoloController)._core_node_ready()
	var h := int(_session()["handle"])
	var form: Dictionary = _t.main.object_manager.read_at_rest(TableWatch._form_now.bind(_t.main, _mine, _session(), core))
	var again := int(core.capture_plain(form))
	assert_int(again).override_failure_message(str(core.last_error())).is_not_equal(0)
	assert_str(JSON.stringify(core.plain_of(again), "", true)).is_equal(JSON.stringify(core.plain_of(h), "", true))
	core.release(again)


func _join_a_captain(rules := []) -> GameUnit:
	var hero := _t.unit("gf", 1, "Captain", 1, 3, -1.5, 0.0, {}, rules)
	hero.models[0].node.reparent(_t.main.object_manager)
	EquipmentDistributor.attach_hero_to_unit(hero, _mine)
	return hero


## This player's unit has walked, another unit was given a mark, and the other player holds a figure of the walked unit in the hand, its
## Hero who walked with it, or its block. The walk that was accepted stands, and the unit shoots. The read leaves it in the hand, and it rests where its walk ended.
func test_a_walked_unit_in_the_other_hand_shoots(what: String, test_parameters := [["one of two"], ["the block"], ["a figure of the block"], ["its Hero"]]) -> void:
	var held: Node3D
	if what in ["one of two", "its Hero"]:
		await _table("O", 20.0, "gf", 2)
		if what == "its Hero":
			_t.need_epoch(JOINED_MOVEMENT)
			held = _join_a_captain().models[0].node
		await _start()
		await _t.walk(_mine, 0.0, 2.0, CoreActivation.CAP_ADVANCE, _mine.get_alive_models_with_attached())
	else:
		await _walked_block("O")
	if held == null:
		held = _mine.models[0].node
	if what == "the block":
		held = RegimentTray.host_tray(held)
	_mark(false)
	var walked_to := held.global_position
	var to := walked_to + Vector3(0.0, 0.0, 8.0 * INCH)
	_frame("move_objects_batch_networked", [[int(held.get_meta("network_id")), to.x, to.y, to.z], true])
	assert_float(held.global_position.distance_to(to)).override_failure_message("fixture: no preview").is_less(0.001)
	var hold := RemotePreviewHold.start(_t.main.object_manager, [held], GUEST)
	assert_str(str(CoreActivation.shoot_verdict(_t.main, _mine, _foe).get("refused", ""))).is_empty()
	assert_float(held.global_position.distance_to(to)).override_failure_message("the read moved it out of the hand").is_less(0.001)
	assert_bool(SkirmishTable.next_dice(_t.main, [1, 1, 1])).is_true()   # misses: nobody is asked for saves
	await _t.shoot(_mine, _foe)
	assert_int(_t.count(STOPS)).override_failure_message("%s" % [_t.lines]).is_equal(0)
	assert_int(_t.count(SAYS)).override_failure_message("%s" % [_t.lines]).is_equal(1)
	assert_int(int(_mine.unit_properties.get("shot_round", -1))).override_failure_message("not shot: %s" % [_t.lines]).is_equal(2)
	assert_float(_t.main.object_manager.rest_of(held).distance_to(walked_to)).override_failure_message("it rests elsewhere").is_less(0.001)
	hold.stop()


## The board of a move's start, on which a rule like Instinctive looks around: a figure that the other player holds stands at that start,
## not where its walk ended.
func test_the_board_of_a_moves_start_has_a_held_figure_there() -> void:
	await _table("O", 20.0)
	var m: ModelInstance = _mine.models[0]
	var from := m.node.global_position
	await _start()
	await _t.walk(_mine, 0.0, 5.0, CoreActivation.CAP_ADVANCE)
	var shown := Vector3(0.0, from.y, 12.0 * INCH)
	_frame("move_objects_batch_networked", [[int(m.node.get_meta("network_id")), shown.x, shown.y, shown.z], true])
	var core: Object = (_t.main.solo_controller as SoloController)._core_node_ready()
	var h := CoreActivation._capture_standing_on(_t.main.solo_controller, {m: from})
	var at: Vector3 = BattleSim._vec3_of(core.plain_of(h)["units"][_mine.unit_id]["positions"][0])
	core.release(h)
	assert_float(at.distance_to(from) / INCH).override_failure_message("the board has it at %s, its start is %s" % [at, from]).is_less(0.05)
	assert_float(m.node.global_position.distance_to(shown)).override_failure_message("the read moved it out of the hand").is_less(0.001)
