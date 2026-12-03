extends GdUnitTestSuite
## The deployment roll-off as a player-triggered step (maintainer 03.12.): the roll keeps the solo flow's draw order,
## online the host rolls once for both players and every table applies that one result, a second press is ignored.


## Two tables joined by a wire: frames sent by one are delivered to the other, as the relay's command channel does.
class Table extends RefCounted:
	var peer := 1
	var host := true
	var other: Table
	var sent: Array = []
	var applied: Array = []
	var wire: DeploymentRollOff

	func _init(p: int) -> void:
		peer = p
		host = p == 1
		wire = DeploymentRollOff.new(_send, func() -> bool: return host, func(r: Dictionary) -> void: applied.append(r))

	func _send(type: String, payload: Dictionary, to: int) -> bool:
		sent.append({"t": type, "to": to})
		if other != null and (to == 0 or to == other.peer):
			other.wire.on_command(type, JSON.parse_string(JSON.stringify(payload)), peer)   # the wire carries JSON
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


func test_the_roll_keeps_the_solo_draw_order() -> void:
	var tied_seeds := 0
	for s in 400:
		var rng := RandomNumberGenerator.new()
		rng.seed = s + 7
		var r := DeploymentRollOff.roll(rng)
		assert_array([r["a"], r["b"]]).override_failure_message("seed %d" % s).is_equal(_old_roll(s + 7))
		tied_seeds += 1 if not (r["ties"] as Array).is_empty() else 0
	assert_int(tied_seeds).override_failure_message("no seed rolled a tie: the tie path is untested").is_greater(0)


func test_a_guest_press_asks_the_host_and_both_tables_apply_one_result() -> void:
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	g.wire.press()
	assert_array(g.sent).is_equal([{"t": DeploymentRollOff.CMD_REQUEST, "to": 1}])
	assert_int(h.applied.size()).is_equal(1)
	assert_int(g.applied.size()).is_equal(1)
	for k: String in ["p1", "p2", "winner"]:
		assert_int(int(g.applied[0][k])).override_failure_message(k).is_equal(int(h.applied[0][k]))
	var res: Dictionary = h.applied[0]
	assert_int(int(res["winner"])).is_equal(1 if int(res["p1"]) > int(res["p2"]) else 2)


func test_a_second_press_on_either_table_is_ignored() -> void:
	var t := _pair()
	var h: Table = t[0]
	var g: Table = t[1]
	h.wire.press()
	h.wire.press()
	g.wire.press()
	assert_int(h.sent.filter(func(f: Dictionary) -> bool: return f["t"] == DeploymentRollOff.CMD_RESULT).size()).is_equal(1)
	assert_int(g.sent.size()).override_failure_message("a guest asked after the result").is_equal(0)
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
	var h: Table = _pair()[0]
	h.wire.press()
	h.wire.reset()
	h.wire.press()
	assert_int(h.applied.size()).is_equal(2)
