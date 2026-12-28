extends GdUnitTestSuite
## E2E - MP (online co-op, #673): the AI's Piercing Tag markers have to reach the other table.
##
## THE DEFECT. In an online co-op room two humans face one AI seat and the AI's activation "resolves
## on whichever machine's activation it answered" (see e2e_coop_ai_cast_interference_test.gd). The
## Piercing Tag family keeps its pool in `unit_properties["piercing_tag_markers"]` (plus
## `piercing_tag_source`, which decides spend-whole vs. stands-while-it-lives), and every write was a
## plain local one with no key on NetworkManager's allow-list. A tag the AI placed while answering
## player 1 therefore did not exist on player 2's machine: when the AI answered player 2 later, its
## volley spent nothing (no +AP), and a spend made there never reached the first machine either.
##
## The suite drives the REAL main.tscn placement / spend and records what main hands to
## NetworkManager (the FakeNet seam of e2e_mp_hidden_counters_test.gd), then replays those exact
## arguments into the REAL receiver on a "second machine" whose copy of the unit starts empty.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254
const MARKERS := "piercing_tag_markers"
const SOURCE := "piercing_tag_source"


## Stands in for NetworkManager at main's seam: a live session that records every outbound hidden
## state delta in the order main sent them.
class FakeNet extends "res://test/support/presence_stub_net.gd":
	var is_host := true
	var active: bool = true
	var sent: Array = []
	func is_multiplayer_active() -> bool:
		return active
	func slot_has_human_peer(_slot: int) -> bool:
		return false
	func broadcast_unit_property(gu: GameUnit, key: String, value: Variant) -> void:
		sent.append({"unit": gu.unit_id, "key": key, "value": value})

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _fake: FakeNet
var _real_net: Node
var _epoch0: int


func before_test() -> void:
	_epoch0 = AiActRecorder.rules_epoch
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	SoloHarness.instant(_main)   # no dialogs, no physics tray, no floating text in a headless sweep
	_real_net = _main.network_manager   # kept for the receive-side proof (its handler is call_remote)
	_fake = auto_free(FakeNet.new())
	_main.network_manager = _fake
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_73_V36


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch0   # statics leak across gdUnit tests
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_fake = null
	_real_net = null


func _reg(u: GameUnit) -> GameUnit:
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


## The AI's tagger: alien_hives prints the plain Piercing Tag, custodian_brothers the Piercing Target.
func _tagger(rule: String, faction: String) -> GameUnit:
	var u := _reg(E2EBoot.make_unit(_main, 2, "Marksman", [Vector3.ZERO]))
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = faction
	u.unit_properties["special_rules"] = [rule]
	return u


## A human unit in reach; `models` 2 makes it the tougher pick when two are in reach.
func _foe(unit_name: String, pos: Vector3, models: int) -> GameUnit:
	var positions: Array = []
	for i in range(models):
		positions.append(pos + Vector3(0.02 * INCH * i, 0, 0))
	return _reg(E2EBoot.make_unit(_main, 1, unit_name, positions))


func _rows(key: String) -> Array:
	var out: Array = []
	for e in _fake.sent:
		if str((e as Dictionary)["key"]) == key:
			out.append(e)
	return out


func _values(key: String) -> Array:
	var out: Array = []
	for e in _rows(key):
		out.append((e as Dictionary)["value"])
	return out


## Read defensively: with no frame at all every assertion must still FAIL cleanly - an out-of-bounds
## index takes gdUnit's -d run into the debugger and the whole headless process down.
func _first(key: String) -> Dictionary:
	var rows := _rows(key)
	return (rows[0] as Dictionary) if not rows.is_empty() else {}


## The second machine: it never saw the placement, so its copy of the unit starts without the keys;
## it then receives exactly the frames this machine sent, through the REAL receiver.
func _replay_on_the_other_table(unit: GameUnit) -> void:
	unit.unit_properties.erase(MARKERS)
	unit.unit_properties.erase(SOURCE)
	for e in _fake.sent:
		var d := e as Dictionary
		_real_net.sync_unit_property(str(d["unit"]), str(d["key"]), d["value"])


# === 1. Placement ================================================================================

## The allow-list is still a boundary: the new keys are listed, ownership still is not.
func test_the_receiver_takes_the_piercing_keys_and_still_refuses_ownership(timeout := 120000) -> void:
	var alpha := _foe("Alpha", Vector3(10.0 * INCH, 0, 0), 1)

	_real_net.sync_unit_property(alpha.unit_id, "player_id", 2)
	assert_int(int(alpha.unit_properties.get("player_id", 0))).is_equal(1)

	_real_net.sync_unit_property(alpha.unit_id, MARKERS, 3)
	_real_net.sync_unit_property(alpha.unit_id, SOURCE, "Piercing Tag")
	assert_int(int(alpha.unit_properties.get(MARKERS, 0))).is_equal(3)
	assert_str(str(alpha.unit_properties.get(SOURCE, ""))).is_equal("Piercing Tag")
