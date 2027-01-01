extends GdUnitTestSuite

const RollLog := preload("res://test/support/roll_log_facade.gd")
## A player's spell waits for its dice (GF / AoF / GFF / AoFS Core Rules v3.6.1, Caster(X)). An End or a Next Round pressed
## meanwhile waits for it, as it waits for an attack: it took the spell's dice from the tray, or closed the activation under it,
## and the paid spell was lost. When the rules core stops inside an action, the battle log says so.
## Real: the main scene, the card's Activate / End, the Next Round button, the real drag, the table's cast and rolling dice.

const INCH := 0.0254
const HELD := "Finish the spell first."
const TEMPEST := {"name": "Electric Tempest", "threshold": 2, "range_in": 12, "needs_los": true,
	"target": {"side": "enemy", "count": 1, "kind": "unit"}, "effect": {"kind": "damage", "hits": 4, "weapon_rules": ["Surge"]}}

var _t: SkirmishTable
var _seer: GameUnit
var _foe: GameUnit
var _done := false
var _rolling := false


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


## A Caster(2) with an open activation, an enemy with 12 wounds in range, and the spell cast with rolling dice.
## `across` = it walked over a Dangerous cell first, so its End needs dice too.
## `counter` = the opposing unit is a caster with a token within 18 in, so its player is asked first.
func _cast(seat: String, across := false, counter := false) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var o: Node3D = _t.main.terrain_overlay
	o.grid_cells[o.world_to_cell(Vector3(-7.0 * INCH, 0, 0))] = TerrainRules.TerrainType.DANGEROUS
	_foe = _t.unit("gff", 2, "Near", 1, 12, 3.0 if across else 0.0, 0.0, {}, ["Caster(1)"] if counter else [])
	_foe.casts_current = 1 if counter else 0
	if counter:
		_t.seat_guest(120.0)   # the game's own limit
	_t.unit("gff", 2, "Far", 1, 1, 10.0, 30.0)
	_seer = _t.unit("gff", 1, "Seer", 1, 3, -11.0, 0.0, {}, ["Caster(2)"])
	_seer.unit_properties["faction_folder"] = "human_inquisition"
	_seer.casts_current = 2
	assert_bool(await _t.start(_seer)).is_true()
	if across:
		await _t.walk(_seer, 6.0, 0.0, CoreActivation.CAP_ADVANCE)
		# The Dangerous die is physical: fix its faces so three 1s cannot kill the Tough(3) caster.
		_t.main.dice_roller_control.roll_started.connect(
			func() -> void: RollLog.lay.call_deferred(_t.main, [6, 6, 6]), CONNECT_ONE_SHOT)
	SoloHarness.instant(_t.main, false)
	_t.main.dice_roller_control.roll_started.connect(func() -> void: _rolling = true)
	_rolling = false
	_done = false
	(func() -> void:
		await SoloHarness.cast(_t.main, _seer, TEMPEST, [_foe])
		_done = true).call()


func _wait_until(true_at_last: Callable, limit_s := 60) -> void:
	var until := Time.get_ticks_msec() + limit_s * 1000
	while not true_at_last.call() and Time.get_ticks_msec() < until:
		await get_tree().process_frame


func _spell_over(limit_s := 60) -> void:
	await _wait_until(func() -> bool: return _done, limit_s)
	assert_bool(_done).override_failure_message("the spell never ended:\n" + _log()).is_true()
	SoloHarness.instant(_t.main)


func _count(needle: String) -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(needle)).size()


func _log() -> String:
	return "\n".join(_t.lines)


func test_an_end_waits_for_the_spell(seat: String, across: bool,
		test_parameters := [["H", false], ["S", false], ["O", false], ["H", true]]) -> void:
	await _cast(seat, across)
	await _t.end(_seer)
	assert_bool(_seer.is_activated).override_failure_message("the End closed the activation under the spell:\n" + _log()).is_false()
	assert_bool(_t.toast_shows(HELD)).is_true()
	await _spell_over()
	assert_int(_count("cast roll ")).override_failure_message("the spell resolves:\n" + _log()).is_equal(1)
	assert_int(_count("cut short")).override_failure_message(_log()).is_equal(0)
	await _t.end(_seer)
	assert_int(_count("Seer activated")).override_failure_message(_log()).is_equal(1)
	var own_tests := _t.lines.filter(func(l: String) -> bool: return l.ends_with("(each 1)") and not l.begins_with("AI")).size()
	assert_int(own_tests).override_failure_message("the terrain test rolls its own dice:\n" + _log()).is_equal(1 if across else 0)


func test_a_next_round_waits_for_the_spell() -> void:
	await _cast("H")
	var round_no: int = _t.main.opr_army_manager.current_round
	_t.main.next_round_btn.pressed.emit()
	await _t.runner.simulate_frames(2)
	SoloHarness.action_confirm(_t.main).resolve(true)
	await _spell_over()
	assert_int(_t.main.opr_army_manager.current_round).override_failure_message(_log()).is_equal(round_no)
	assert_int(_count("cast roll ")).override_failure_message("the spell resolves:\n" + _log()).is_equal(1)
	assert_int(_count("cut short")).override_failure_message(_log()).is_equal(0)


## Online the opposing player is asked for a counter and leaves the table: the wait ends, and the End with it.
func test_the_wait_ends_when_the_opposing_player_leaves() -> void:
	await _cast("O", false, true)
	var asked := func() -> bool: return _t.net.wire.any(func(f: Dictionary) -> bool: return f.t == "request_roll")
	await _wait_until(asked)
	assert_bool(asked.call()).override_failure_message(_log()).is_true()
	await _t.end(_seer)
	assert_bool(_seer.is_activated).is_false()
	assert_bool(_t.toast_shows(HELD)).is_true()
	_t.guest_leaves()
	await _spell_over(20)
	assert_int(_count("no interference")).override_failure_message(_log()).is_equal(1)
	assert_int(_count("cast roll ")).override_failure_message(_log()).is_equal(1)
	await _t.end(_seer)
	assert_int(_count("Seer activated")).override_failure_message(_log()).is_equal(1)


## Another roll finishes on the tray while the spell waits: three dice for its one. The core refuses them and the log says it.
func test_a_spell_the_core_stops_is_said_in_the_log() -> void:
	await _cast("H")
	await _wait_until(func() -> bool: return _rolling)
	await get_tree().process_frame
	RollLog.lay(_t.main, [2, 3, 4])
	_t.main.dice_roller_control.roll_finnished.emit(9)
	await _spell_over()
	assert_int(_count("Seer: resolve this spell by hand (the rules core stopped: ")).override_failure_message(_log()).is_equal(1)
	assert_int(_seer.casts_current).is_equal(0)
