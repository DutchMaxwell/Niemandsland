extends GdUnitTestSuite
## The host-owned room state: the yes dictionary and the one decision.

const AUTO := RulesAutomation.Level.AUTOMATIC
const MANUAL := RulesAutomation.Level.MANUAL


func _room() -> RulesRoom:
	var room := RulesRoom.new()
	room.open_room("h", false)
	return room


func test_room_opens_with_the_host_yes_only_when_the_table_was_automatic() -> void:
	var room := _room()
	assert_dict(room.yes).is_empty()
	room.open_room("h", true)
	assert_bool(room.wants("h")).is_true()
	room.open_room("h", false)
	assert_bool(room.wants("h")).is_false()


func test_automatic_needs_every_person_in_the_room_and_no_at_least_two() -> void:
	var room := _room()
	room.yes["h"] = true
	assert_int(room.decide(["h"], false, MANUAL)).is_equal(AUTO)
	assert_int(room.decide(["h", "g"], false, MANUAL)).is_equal(MANUAL)
	room.yes["g"] = true
	assert_int(room.decide(["h", "g"], false, MANUAL)).is_equal(AUTO)
	assert_int(room.decide(["h", "g", "n"], false, AUTO)).is_equal(MANUAL)
	assert_int(room.decide(["h", "g"], false, MANUAL)).is_equal(AUTO)


func test_a_computer_seat_keeps_the_stored_level() -> void:
	var room := _room()
	room.yes["h"] = true
	room.yes["g"] = true
	assert_int(room.decide(["h", "g"], true, MANUAL)).is_equal(MANUAL)
	assert_int(room.decide(["h", "g"], true, AUTO)).is_equal(AUTO)


func test_an_empty_token_or_empty_room_stays_manual() -> void:
	var room := _room()
	room.yes[""] = true
	assert_int(room.decide([""], false, AUTO)).is_equal(MANUAL)
	assert_int(room.decide([], false, AUTO)).is_equal(MANUAL)
