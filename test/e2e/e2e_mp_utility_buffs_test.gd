extends GdUnitTestSuite
## E2E — NML-929: the Utility-Buff giver family works in multiplayer.
##
## THE STARTING POINT. Wave 4 opened the whole buff-GIVER family (Precision Shooter Buff, Furious
## Buff, Entrenched Buff, No Retreat Buff, …) to human players — but with an explicit guard: in a
## live multiplayer game _solo_apply_utility_buffs bailed out. The reason was honest. The effect
## lands as an F4 once-mod RECORD (the same machinery spell tokens use), and those records did not
## ride the wire, so applying one would have put a modifier on ONE client's dice and not the other's.
## A silently one-sided modifier is worse than a rule that does nothing.
##
## Whose dice actually read a record decides this: the buffed unit's own attacks are rolled by its
## owner, but a defense record and an attackers-beneficiary record are read by the OPPONENT rolling
## into that unit — and the granted-rule overlay (grants_rule → special_rules) is read by every rule
## check on both sides.
##
## THE FIX UNDER TEST. The record list travels: main._broadcast_spell_mods pushes a unit's FULL list
## through NetworkManager.broadcast_spell_mods on every record, every consumption and every expiry —
## the same command channel NML-927's hidden-state deltas use, one more handler name in the existing
## envelope. With that in place the guard is gone.
##
## Full replace rather than add/remove deltas: the lists are tiny, one exchange can spend several
## records at once, and a replace is idempotent — a duplicated frame cannot leave the two tables
## holding different modifiers.

const E2EBoot := preload("res://test/e2e/e2e_boot.gd")
const INCH := 0.0254


## Stands in for NetworkManager at main's seam: a live session that records every outbound frame.
## Both senders are here because the buff path produces both — the record list (this wave) and the
## hidden-state stamps (NML-927), and the suite has to be able to tell them apart.
class FakeNet extends "res://test/support/presence_stub_net.gd":
	var active: bool = true
	var sent: Array = []
	func is_multiplayer_active() -> bool:
		return active
	func slot_has_human_peer(_slot: int) -> bool:
		return false
	func broadcast_unit_property(gu: GameUnit, key: String, value: Variant) -> void:
		sent.append({"kind": "property", "unit": gu.unit_id, "key": key, "value": value})
	func broadcast_spell_mods(gu: GameUnit, records: Array) -> void:
		sent.append({"kind": "mods", "unit": gu.unit_id, "records": records})

var _runner: GdUnitSceneRunner
var _main: Node
var _root_before: Array
var _fake: FakeNet


func before_test() -> void:
	E2EBoot.arm_harness_mode()
	_root_before = E2EBoot.root_children(get_tree())
	_runner = scene_runner(E2EBoot.MAIN_SCENE)
	_main = _runner.scene()
	await _runner.simulate_frames(4)
	# Slot 2 is NACHTMAHR's, slot 1 is the human's — the configuration the guard was written for:
	# a live session that ALSO has an AI army (co-op / an AI-held slot in a room).
	SoloHarness.start(_main, [2])
	_main.opr_army_manager.game_phase = OPRArmyManager.GamePhase.PLAYING
	_main.opr_army_manager.current_round = 1
	SoloHarness.instant(_main)
	_fake = auto_free(FakeNet.new())
	_main.network_manager = _fake


func after_test() -> void:
	E2EBoot.free_stray_root_nodes(get_tree(), _root_before)
	_main = null
	_runner = null
	_fake = null


func _at(inches_x: float) -> Vector3:
	return Vector3(inches_x * INCH, 0.0, 0.0)


## A three-model line: the buff's value proxy picks the BIGGEST unit, so a receiver has to out-value
## the one-model Hero that is buffing (a hero may legally buff itself).
func _line(inches_x: float) -> Array:
	return [_at(inches_x), _at(inches_x + 1.2), _at(inches_x + 2.4)]


## Register a fixture unit and stamp the book that actually FIELDS these rules — the registry gate
## is system-scoped, so an unstamped unit resolves no primitive at all.
func _reg(pid: int, unit_name: String, positions: Array, rules: Array) -> GameUnit:
	var u := E2EBoot.make_unit(_main, pid, unit_name, positions)
	u.unit_properties["game_system"] = "gf"
	u.unit_properties["faction_folder"] = "human_defense_force"
	u.unit_properties["special_rules"] = rules
	_main.opr_army_manager.game_units[u.unit_id] = u
	return u


func _mods_on(u: GameUnit) -> Array:
	return _main._solo_spell_mods.get(u.get_instance_id(), [])


## Outbound record-list frames only (the NML-927 stamp deltas share the recorder).
func _mod_frames(u: GameUnit = null) -> Array:
	var out: Array = []
	for e in _fake.sent:
		var d := e as Dictionary
		if str(d["kind"]) != "mods":
			continue
		if u != null and str(d["unit"]) != u.unit_id:
			continue
		out.append(d)
	return out


## Read defensively: with no frame at all every assertion must still FAIL cleanly rather than break
## the -d run into the debugger (which takes the whole headless process down).
func _last_records(u: GameUnit) -> Array:
	var frames := _mod_frames(u)
	return (frames[frames.size() - 1] as Dictionary).get("records", []) if not frames.is_empty() else []


## Adopting a peer's frame must not send anything back. The adoption runs the ordinary local writers
## (grant overlay, props stamps), and those broadcast — unguarded the frame bounces at its sender.
func test_adopting_a_frame_does_not_echo_it_back(timeout := 120000) -> void:
	var target := _reg(1, "Riflemen", _line(6.0), [])
	var wire: Array = [{
		"spell": "Quicken", "hit_mod": 0, "def_mod": 0, "casting_mod": 0, "morale_mod": 0,
		"range_in": 6, "advance_in": 4, "rush_in": 4, "grants_rule": "Fast",
		"scope": "", "beneficiary": "", "duration": "round",
	}]

	_main._on_remote_spell_mods_updated(target, wire)

	# The adoption really did do work — the stamps are there…
	assert_dict(target.unit_properties.get("spell_move_mod", {})).is_equal({"advance": 4, "rush": 4})
	assert_int(int(target.unit_properties.get("spell_range_mod", 0))).is_equal(6)
	# …and none of it went back out.
	assert_array(_fake.sent) \
		.override_failure_message("adopted state was echoed back at its sender") \
		.is_empty()


## The payload is untrusted wire data. Each record is rebuilt field by field, so a peer cannot
## smuggle extra keys into the record dictionaries, and junk entries are dropped.
func test_a_received_frame_is_normalised(timeout := 120000) -> void:
	var target := _reg(1, "Riflemen", _line(6.0), [])
	var wire: Array = [
		"not a record",
		{"spell": "Blessing", "hit_mod": 1, "duration": "once", "trespass": "arbitrary payload"},
	]

	_main._on_remote_spell_mods_updated(target, wire)

	assert_int(_mods_on(target).size()) \
		.override_failure_message("the junk entry was installed as a record") \
		.is_equal(1)
	var rec: Dictionary = (_mods_on(target)[0] as Dictionary) if not _mods_on(target).is_empty() else {}
	assert_bool(rec.has("trespass")) \
		.override_failure_message("an arbitrary key from the wire landed inside a record the rules read") \
		.is_false()
	# The known fields survive, defaults fill the rest.
	assert_int(int(rec.get("hit_mod", 0))).is_equal(1)
	assert_str(str(rec.get("spell", ""))).is_equal("Blessing")
	assert_int(int(rec.get("def_mod", -1))).is_equal(0)
	# …and the normalised record is LIVE: the peer's own to-hit seam reads it.
	assert_int(int(_main._solo_spell_hit_mod(target, false).get("mod", 0))) \
		.override_failure_message("the adopted record is inert — the peer's dice do not read it") \
		.is_equal(1)


# === 5. Counter-proofs ===========================================================================
