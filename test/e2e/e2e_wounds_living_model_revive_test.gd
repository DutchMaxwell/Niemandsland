extends GdUnitTestSuite
## E2E — a wound change on a LIVING loose model must not announce a return to the battle.
##
## THE DEFECT. RadialMenuController._on_wounds_changed handles every new_wounds > 0 by calling
## set_loose_model_dead(node, pid, false), and that call is the choke point whose signal the battle log
## turns into "<unit> returns to the battle" and which aborts an open teleport landing ring. The wounds
## dialog emits on EVERY step, so a Tough model that merely lost a wound (alive before, alive after)
## drove both: a false revive line and a closed landing ring. Only a model that was parked before the
## change may be un-parked.
##
## The suite boots the real main.tscn and drives the real wounds dialog and the real landing offer.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const REVIVE_LINE := "returns to the battle"

var _t: SkirmishTable
var _offer_took := true


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func _rmc() -> RadialMenuController:
	return _t.main.radial_menu_controller


func _revive_lines() -> int:
	return _t.lines.filter(func(l: String) -> bool: return l.contains(REVIVE_LINE)).size()


## A living loose Tough(3) model owned by player 1, edited through the real wounds dialog.
func _tough_model(unit_name: String) -> ModelInstance:
	var u := _t.unit("aof", 1, unit_name, 1, 3, 0.0, 0.0)
	var m := u.models[0] as ModelInstance
	m.wounds_max = 3
	m.wounds_current = 3
	m.is_alive = true
	u.unit_properties["special_rules"] = ["Tough(3)"]
	return m


func _open_wounds(m: ModelInstance) -> WoundsDialog:
	var d := _rmc().wounds_dialog
	d.open(m)
	return d


## A wound step on a living Tough model writes no revive line and sends no revive signal; a real
## death and return (0 -> 1) still does both.
func test_a_wound_on_a_living_model_writes_no_revive_line(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "H")
	var m := _tough_model("ToughHero")
	var signals: Array = []
	_t.main.opr_army_manager.loose_model_dead_changed.connect(func(_n: Node3D, dead: bool) -> void: signals.append(dead))
	var d := _open_wounds(m)

	d._on_minus_pressed()
	assert_int(m.wounds_current).override_failure_message("fixture check: the wound must have been applied").is_equal(2)
	assert_bool(m.is_alive).is_true()
	assert_int(_revive_lines()).override_failure_message(
		"a wound on a living model was logged as a revival: %s" % [str(_t.lines)]).is_equal(0)
	assert_array(signals).override_failure_message(
		"a wound on a living model emitted a dead/revive signal: %s" % [str(signals)]).is_empty()

	# Kill and step back up: the real park/revive still reports both.
	d._on_kill_pressed()
	assert_bool(m.is_alive).is_false()
	assert_array(signals).override_failure_message("the real kill must still park the model").is_equal([true])
	d._on_plus_pressed()
	assert_bool(m.is_alive).is_true()
	assert_array(signals).override_failure_message("the real revive must still send its signal").is_equal([true, false])
	assert_int(_revive_lines()).override_failure_message(
		"a real revival must still be logged exactly once: %s" % [str(_t.lines)]).is_equal(1)
	await E2EBoot.settle(get_tree())


## The same wound step keeps an open teleport landing ring: the ring aborts only on a real park.
func test_a_wound_on_a_living_model_leaves_the_landing_ring_open(timeout := 120000) -> void:
	_t = await SkirmishTable.boot(self, "S")
	var u := _t.unit("gff", 1, "Scout", 1, 1, 0.0, 0.0, {}, ["Teleport", "Tough(3)"])
	u.unit_properties["faction_folder"] = "wormhole_daemons_of_change"
	var m := u.models[0] as ModelInstance
	m.wounds_max = 3
	m.wounds_current = 3
	m.is_alive = true
	_t.unit("gff", 2, "Guard", 1, 1, 8.0, 0.0)
	await _t.runner.simulate_frames(5)

	_offer.call_deferred(u)
	var ghost: PlacementGhost = null
	for _i in 12:
		await _t.runner.simulate_frames(1)
		ghost = _t.main.get_node_or_null("TeleportLanding") as PlacementGhost
		if ghost != null:
			break
	assert_object(ghost).override_failure_message("the landing ring did not open").is_not_null()

	var d := _open_wounds(m)
	d._on_minus_pressed()
	assert_int(m.wounds_current).is_equal(2)
	assert_bool(m.is_alive).is_true()
	assert_bool(is_instance_valid(ghost) and not ghost.is_queued_for_deletion()).override_failure_message(
		"a wound on a living model closed the open landing ring").is_true()
	if is_instance_valid(ghost):
		ghost._finish(false)
	for _i in 5:
		await _t.runner.simulate_frames(1)
	assert_bool(_offer_took).is_false()


func _offer(u: GameUnit) -> void:
	_offer_took = await TeleportLanding.offer(_t.main, u, [{"t": "intent", "kind": AiDecision.Action.ADVANCE}], {})
