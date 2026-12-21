extends GdUnitTestSuite
## The deployment roll-off as a player-triggered step (maintainer 03.12.): the roll keeps the solo flow's draw order,
## online each player presses for their own die while the host draws every number once and every table applies the same result.


## Two tables joined by a wire: frames sent by one are delivered to the other, as the relay's command channel does.
class Table extends RefCounted:
	var peer := 1
	var host := true
	var other: Table
	var sent: Array = []
	var applied: Array = []
	var wire: DeploymentRollOffFlow

	func _init(p: int) -> void:
		peer = p
		host = p == 1
		wire = DeploymentRollOffFlow.new(_send, func() -> bool: return host, func(r: Dictionary) -> void: applied.append(r))

	func _send(type: String, payload: Dictionary, to: int) -> bool:
		sent.append({"t": type, "to": to})
		if other != null and (to == 0 or to == other.peer):
			other.wire.on_command(type, JSON.parse_string(JSON.stringify(payload)), peer)   # the wire carries JSON
		return true


## A live net stub that offers only the active test and host flag (no slot method).
class NoSlotNet extends Node:
	var is_host: bool = true
	func is_multiplayer_active() -> bool:
		return true


## The real manager out of the tree: `multiplayer` is null there.
class OutOfTreeNet extends "res://scripts/network_manager.gd":
	func is_multiplayer_active() -> bool:
		return true


func _pair() -> Array:
	var h := Table.new(1)
	var g := Table.new(2)
	h.other = g
	g.other = h
	return [h, g]


## The solo flow's roll before 03.12., verbatim: one die each, both again on a tie.
func _old_roll(seed_value: int) -> Array:
	var ro := RandomNumberGenerator.new()
	ro.seed = seed_value
	var you_roll := ro.randi_range(1, 6)
	var ai_roll := ro.randi_range(1, 6)
	while you_roll == ai_roll:
		you_roll = ro.randi_range(1, 6)
		ai_roll = ro.randi_range(1, 6)
	return [you_roll, ai_roll]


## One-core-deploy P-1: the roll-off door seeds its own stream from the bare seed (`NmlCore.roll_off_seeded`, what
## `DeploymentRollOff.from_seed` asks). For every seed it rolls exactly the dice the table's own generator drew
## (`_old_roll`, the solo flow before 03.12., ties included) and names the higher die the winner. RED before the door.
func test_the_seeded_door_rolls_the_old_table_stream() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var tied_seeds := 0
	for s in 400:
		var d: Variant = core.call("roll_off_seeded", s + 7)
		var ok := d is Dictionary and not (d as Dictionary).is_empty()
		assert_bool(ok).override_failure_message("seed %d: the door gave no answer" % s).is_true()
		if not ok:
			return
		var flat: PackedInt64Array = d["attempts"]
		var old := _old_roll(s + 7)
		assert_array([int(flat[flat.size() - 2]), int(flat[flat.size() - 1])]) \
			.override_failure_message("seed %d" % s).is_equal(old)
		assert_int(int(d["winner"])).override_failure_message("seed %d" % s).is_equal(1 if old[0] > old[1] else 2)
		tied_seeds += 1 if flat.size() > 2 else 0
	assert_int(tied_seeds).override_failure_message("no seed rolled a tie: the tie path is untested").is_greater(0)


func test_a_guest_press_asks_the_host_and_both_tables_apply_one_result() -> void:
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	h.wire.seed_with(7)
	h.wire.press()
	g.wire.press()
	assert_array(g.sent).is_equal([{"t": DeploymentRollOff.CMD_REQUEST, "to": 1}])
	assert_int(h.applied.size()).is_equal(1)
	assert_int(g.applied.size()).is_equal(1)
	for k: String in ["p1", "p2", "winner"]:
		assert_int(int(g.applied[0][k])).override_failure_message(k).is_equal(int(h.applied[0][k]))
	assert_int(h.sent.filter(func(f: Dictionary) -> bool: return f["t"] == DeploymentRollOff.CMD_DIE).size()).is_equal(2)
	assert_int(h.sent.filter(func(f: Dictionary) -> bool: return f["t"] == DeploymentRollOff.CMD_RESULT).size()).is_equal(1)
	var res: Dictionary = h.applied[0]
	assert_int(int(res["winner"])).is_equal(1 if int(res["p1"]) > int(res["p2"]) else 2)


func test_a_second_press_on_either_table_is_ignored() -> void:
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	h.wire.seed_with(9)
	h.wire.press()
	h.wire.press()
	assert_int(h.sent.filter(func(f: Dictionary) -> bool: return f["t"] == DeploymentRollOff.CMD_RESULT).size()).is_equal(0)
	g.wire.press()
	assert_int(h.sent.filter(func(f: Dictionary) -> bool: return f["t"] == DeploymentRollOff.CMD_RESULT).size()).is_equal(1)
	var sends_before := g.sent.size()
	h.wire.press()
	g.wire.press()
	assert_int(g.sent.size()).override_failure_message("a guest asked after the result").is_equal(sends_before)
	assert_int(h.applied.size()).is_equal(1)
	assert_int(g.applied.size()).is_equal(1)


func test_both_players_press_together_and_still_one_roll_stands() -> void:
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	g.other = null   # the guest's request is still on the wire...
	g.wire.press()
	h.wire.press()   # ...when the host presses: the host rolls
	h.wire.on_command(DeploymentRollOff.CMD_REQUEST, {}, 2)   # the late request arrives
	assert_int(h.applied.size()).is_equal(1)
	assert_int(g.applied.size()).is_equal(1)


func test_only_the_host_may_send_a_result() -> void:
	var g := Table.new(2)
	g.wire.on_command(DeploymentRollOff.CMD_RESULT, {"p1": 6, "p2": 1, "ties": [], "winner": 1}, 3)
	g.wire.on_command(DeploymentRollOff.CMD_RESULT, {"p1": 4, "p2": 4, "ties": [], "winner": 1}, 1)   # a tie never stands
	assert_int(g.applied.size()).is_equal(0)


func test_a_new_deployment_rolls_off_again() -> void:
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	h.wire.seed_with(7)
	h.wire.press()
	g.wire.press()
	h.wire.reset()
	g.wire.reset()
	h.wire.press()
	g.wire.press()
	assert_int(h.applied.size()).is_equal(2)


## The roll-offs of 100 recorded arena games (`pregame_roll_off.json`, dumped by tools/pregame_dump.gd off the real
## harness, which seeds the game stream with the game seed before the roll-off): the core rolls every one of them again,
## die for die, and names the same winner. The switch to the core changes no recorded game.
func test_the_core_rolls_the_recorded_games_roll_offs_unchanged() -> void:
	var games: Array = JSON.parse_string(FileAccess.get_file_as_string("res://core/nml-core/tests/fixtures/pregame_roll_off.json"))
	assert_int(games.size()).is_equal(100)
	var core: Object = ClassDB.instantiate("NmlCore")
	var tied := 0
	for g: Dictionary in games:
		var rng := RandomNumberGenerator.new()
		rng.seed = int(g["seed"])
		var r: Dictionary = core.call("roll_off_stream", rng)
		var want: Array = (g["attempts"] as Array).map(func(p: Array) -> Array: return [int(p[0]), int(p[1])])
		assert_array(r["attempts"]).override_failure_message("seed %d: dice" % int(g["seed"])).is_equal(want)
		assert_int(int(r["winner"])).override_failure_message("seed %d: winner" % int(g["seed"])).is_equal(int(g["opener"]))
		tied += 1 if want.size() > 1 else 0
	assert_int(tied).override_failure_message("no recorded roll-off tied: the tie path is untested").is_greater(0)


## The caller's stream goes on after the core's last die exactly where the table's own dice left it, so every later
## draw of the game (deploy seeds, objective placement) is unchanged.
func test_the_stream_goes_on_where_the_tables_own_dice_left_it() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	for s in 200:
		var rng := RandomNumberGenerator.new()
		rng.seed = s
		var n: int = (core.call("roll_off_stream", rng)["attempts"] as Array).size()
		var ref := RandomNumberGenerator.new()
		ref.seed = s
		for _d in 2 * n:
			ref.randi_range(1, 6)
		assert_int(rng.randi()).override_failure_message("seed %d" % s).is_equal(ref.randi())


## A game may have used its stream before deployment. Roll every pair independently so a missing
## tie cannot shorten both the roll-off and the reference stream by the same two draws.
func test_roll_off_resumes_an_advanced_stream_and_returns_it_after_the_deciding_pair() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var saw_tie := false
	for s in 64:
		var rng := RandomNumberGenerator.new()
		var ref := RandomNumberGenerator.new()
		rng.seed = s
		ref.seed = s
		for _draw in range(1 + s % 7):
			rng.randi()
			ref.randi()
		var incoming := rng.state
		assert_int(incoming).is_equal(ref.state)

		var pairs := []
		var a := 0
		var b := 0
		while a == b:
			a = ref.randi_range(1, 6)
			b = ref.randi_range(1, 6)
			pairs.append([a, b])
		saw_tie = saw_tie or pairs.size() > 1

		var result: Dictionary = core.call("roll_off_stream", rng)
		var context := "seed %d, incoming state %d" % [s, incoming]
		assert_array(result["attempts"]).override_failure_message(context + ": dice").is_equal(pairs)
		assert_int(result["winner"]).override_failure_message(context + ": winner").is_equal(1 if a > b else 2)
		assert_int(rng.state).override_failure_message(context + ": returned state").is_equal(ref.state)
		assert_int(rng.randi()).override_failure_message(context + ": next draw").is_equal(ref.randi())
	assert_bool(saw_tie).override_failure_message("No advanced stream exercised a tie").is_true()


## Passing a null generator fails closed: returns an empty dictionary and records a clear error.
func test_roll_off_stream_null_rng_fails_closed() -> void:
	var core: Object = ClassDB.instantiate("NmlCore")
	var result: Dictionary = core.call("roll_off_stream", null)
	assert_bool(result.is_empty()).is_true()
	assert_str(str(core.call("last_error"))).contains("null")


# === Per-die roll-off: each player presses for their own single die, in turn ======================

func _shown(t: Table) -> Array:
	var v: Variant = t.wire.get("shown")
	return v if v is Array else []


func _seed_host(h: Table, seed_value: int) -> bool:
	if not h.wire.has_method("seed_with"):
		return false
	h.wire.call("seed_with", seed_value)
	return true


func _find_seed(want_tie: bool) -> int:
	for s in range(1, 500):
		var r := DeploymentRollOff.from_seed(s)
		if ((r["ties"] as Array).size() > 0) == want_tie:
			return s
	return -1


func _pairs_of(r: Dictionary) -> Array:
	var pairs: Array = (r["ties"] as Array).duplicate(true)
	pairs.append([int(r["a"]), int(r["b"])])
	return pairs


func test_host_reveals_one_die_per_press_in_seeded_order_and_the_guest_sees_each_die() -> void:
	var seed_value := _find_seed(false)
	var want: Dictionary = DeploymentRollOff.from_seed(seed_value)
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	if not _seed_host(h, seed_value):
		fail("DeploymentRollOff has no per-die host step")
		return
	h.wire.press()
	assert_array(_shown(h)).override_failure_message("host did not reveal player 1's die first").is_equal(
		[{"side": 1, "die": int(want["a"])}])
	assert_bool(h.wire.result.is_empty()).override_failure_message("one press finished the roll-off").is_true()
	assert_array(_shown(g)).override_failure_message("the guest did not receive player 1's die").is_equal(
		[{"side": 1, "die": int(want["a"])}])
	assert_bool(g.wire.result.is_empty()).override_failure_message("the guest finished the roll-off on one die").is_true()
	assert_int(h.applied.size()).is_equal(0)
	var sent_after_one := h.sent.size()
	h.wire.press()   # the host pressed again out of turn
	assert_int(h.sent.size()).override_failure_message("an out-of-turn press rolled a die").is_equal(sent_after_one)
	g.wire.press()   # now player 2 presses their own die
	assert_array(_shown(h)).override_failure_message("host did not reveal player 2's die on the guest's press").is_equal(
		[{"side": 1, "die": int(want["a"])}, {"side": 2, "die": int(want["b"])}])
	assert_array(_shown(g)).override_failure_message("guest did not see player 2's die").is_equal(_shown(h))
	assert_int(h.applied.size()).is_equal(1)
	assert_int(g.applied.size()).is_equal(1)
	var res: Dictionary = h.wire.result
	assert_int(int(res.get("p1", 0))).override_failure_message("p1").is_equal(int(want["a"]))
	assert_int(int(res.get("p2", 0))).override_failure_message("p2").is_equal(int(want["b"]))
	assert_int(int(res.get("winner", 0))).override_failure_message("winner").is_equal(int(want["winner"]))
	assert_array(res.get("ties", [])).override_failure_message("ties").is_equal(want["ties"])
	assert_int(int(res["winner"])).is_equal(1 if int(want["a"]) > int(want["b"]) else 2)
	var core: Object = ClassDB.instantiate("NmlCore")
	assert_int(int(res["winner"])).is_equal(int(core.call("roll_off_winner", int(want["a"]), int(want["b"]))))


func test_a_tie_rolls_both_again_in_turn_with_the_cores_seeded_values() -> void:
	var seed_value := _find_seed(true)
	assert_int(seed_value).override_failure_message("no seed below 500 ties").is_greater(0)
	var want: Dictionary = DeploymentRollOff.from_seed(seed_value)
	var pairs := _pairs_of(want)
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	if not _seed_host(h, seed_value):
		fail("DeploymentRollOff has no per-die host step")
		return
	var shown_want: Array = []
	var core: Object = ClassDB.instantiate("NmlCore")
	for i in pairs.size():
		var pair: Array = pairs[i]
		h.wire.press()
		shown_want.append({"side": 1, "die": int(pair[0])})
		assert_array(_shown(h)).override_failure_message("pair %d: player 1 die" % i).is_equal(shown_want)
		g.wire.press()
		shown_want.append({"side": 2, "die": int(pair[1])})
		assert_array(_shown(h)).override_failure_message("pair %d: player 2 die" % i).is_equal(shown_want)
		assert_array(_shown(g)).override_failure_message("pair %d: guest dice" % i).is_equal(shown_want)
		var winner := int(core.call("roll_off_winner", int(pair[0]), int(pair[1])))
		if i < pairs.size() - 1:
			assert_bool(h.wire.result.is_empty()).override_failure_message(
				"pair %d tied: the roll-off finished early" % i).is_true()
		else:
			assert_int(h.applied.size()).is_equal(1)
			assert_int(int(h.wire.result["p1"])).is_equal(int(pair[0]))
			assert_int(int(h.wire.result["p2"])).is_equal(int(pair[1]))
			assert_int(int(h.wire.result["winner"])).is_equal(winner if winner != 0 else 1)
			assert_array(h.wire.result["ties"]).is_equal(want["ties"])
	assert_int(winner_of_last(pairs)).is_not_equal(0)


func winner_of_last(pairs: Array) -> int:
	var core: Object = ClassDB.instantiate("NmlCore")
	var last: Array = pairs.back()
	return int(core.call("roll_off_winner", int(last[0]), int(last[1])))


func test_a_guest_that_gets_an_unknown_command_does_not_hang_and_still_applies_the_result() -> void:
	var seed_value := _find_seed(false)
	var want: Dictionary = DeploymentRollOff.from_seed(seed_value)
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	if not _seed_host(h, seed_value):
		fail("DeploymentRollOff has no per-die host step")
		return
	h.wire.press()
	g.wire.on_command("roll_off_from_a_newer_guest", {"x": 1}, 1)
	g.wire.on_command("roll_off_something_unknown", {}, 2)
	assert_bool(g.wire.result.is_empty()).override_failure_message("an unknown command applied a result").is_true()
	g.wire.press()
	assert_int(g.applied.size()).is_equal(1)
	assert_int(int(g.wire.result["p1"])).is_equal(int(want["a"]))
	assert_int(int(g.wire.result["p2"])).is_equal(int(want["b"]))
	assert_int(int(g.wire.result["winner"])).is_equal(int(want["winner"]))


## Solo ties on the core's last pair (its 100-pair cap) take the core's fallback winner, as online does.
func test_solo_last_pair_tie_uses_the_cores_fallback_winner() -> void:
	var one := {"pairs": [[4, 4]], "winner": 2}
	var capped := DeploymentRollOffTable.outcome(one["pairs"], int(one["winner"]), 0)
	assert_bool(capped["tie"]).override_failure_message("a tie on the last pair asked for another roll").is_false()
	assert_int(int(capped["winner"])).override_failure_message("not the core fallback winner").is_equal(2)
	var more := {"pairs": [[4, 4], [5, 3]], "winner": 1}
	var tied := DeploymentRollOffTable.outcome(more["pairs"], int(more["winner"]), 0)
	assert_bool(tied["tie"]).is_true()
	assert_int(int(tied["winner"])).is_equal(0)
	assert_int(int(tied["attempt"])).is_equal(0)
	var last: Dictionary = DeploymentRollOffTable.outcome(more["pairs"], int(more["winner"]), 99)
	assert_bool(last["tie"]).is_false()
	assert_int(int(last["winner"])).is_equal(1)
	assert_int(int(last["attempt"])).is_equal(1)


## The winner's score comes first in the table's roll-off result line (P2 wins 5 to 4, not 4 to 5).
func test_the_table_result_line_puts_the_winners_roll_first() -> void:
	var lines: Array = []
	var table := DeploymentRollOffTable.new(func() -> bool: return true,
		func(_faces: Array, _purpose: String) -> void: pass,
		func(text: String, _is_ai: bool) -> void: lines.append(text),
		func() -> String: return "cite", func(_side: int) -> void: pass, func() -> void: pass)
	table.result_applied({"p1": 4, "p2": 5, "winner": 2})
	assert_array(lines).contains("Deployment roll-off: P2 wins 5 to 4. It picks a table edge and deploys first (cite)")


## The slot lookup is defensive: a FakeNet without `get_my_player_slot` and an out-of-tree manager (null
## `multiplayer`) both name a side without a script error.
func test_the_slot_lookup_survives_a_net_stub_without_the_slot_method() -> void:
	var stub := NoSlotNet.new()
	assert_int(DeploymentRollOffTable.my_slot(stub)).is_equal(1)
	stub.free()
	var real := OutOfTreeNet.new()
	assert_int(real.get_my_player_slot()).override_failure_message("get_my_player_slot on a null multiplayer").is_equal(0)
	var slot: int = DeploymentRollOffTable.my_slot(real)
	assert_bool(slot == 1 or slot == 2).override_failure_message("slot %d" % slot).is_true()
	real.free()
