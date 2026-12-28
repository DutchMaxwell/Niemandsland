extends GdUnitTestSuite
## The number of an online room's table: an identity by chance and the host's count, and the attempts to build it.


func _room() -> TableNumber:
	var number := TableNumber.new()
	number.open_room()
	return number


## Neither the clock nor the random seed decides the identity: the same second and the same seed give another room.
func test_two_rooms_never_share_an_identity() -> void:
	var seen: Dictionary = {}
	for i in 50:
		seed(42)
		seen[_room().wire()[0]] = true
	assert_int(seen.size()).is_equal(50)
	var again := _room()
	var first: String = again.wire()[0]
	again.leave_room()
	assert_array(again.wire()).is_empty()
	again.open_room()
	assert_str(again.wire()[0]).override_failure_message("a new room of the same player kept the identity").is_not_equal(first)


func test_a_room_that_is_returned_to_keeps_its_number() -> void:
	var number := _room()
	number.raise()
	var before := number.wire()
	number.open_room()
	assert_array(number.wire()).is_equal(before)


func test_a_guest_sees_another_table_by_count_or_by_room() -> void:
	var host := _room()
	var guest := TableNumber.new()
	assert_bool(guest.take_over(host.wire())).override_failure_message("the first number replaces no table").is_false()
	assert_bool(guest.take_over(host.wire())).override_failure_message("the same number is the same table").is_false()
	host.raise()
	assert_bool(guest.take_over(host.wire())).is_true()
	assert_array(guest.wire()).is_equal(host.wire())
	assert_bool(guest.take_over(["another", host.wire()[1]])).is_true()


## A message without a number, or with something else in its place, leaves the number that stands.
func test_what_names_no_table_changes_nothing(number: Array, test_parameters := [[[]], [[7]], [["a", "b"]], [[3, 4]]]) -> void:
	var guest := TableNumber.new()
	guest.take_over(["a room", 3])
	assert_bool(guest.take_over(number)).is_false()
	assert_array(guest.wire()).is_equal(["a room", 3])


func test_only_the_newest_attempt_counts_as_standing_and_only_once() -> void:
	var number := _room()
	var first := number.sent_to([2, 3])
	var second := number.sent_to([2])
	assert_bool(number.stands(2, first)).override_failure_message("the overtaken attempt counted").is_false()
	assert_bool(number.stands(2, second)).is_true()
	assert_bool(number.stands(2, second)).override_failure_message("one report counted twice").is_false()
	assert_bool(number.stands(3, first)).override_failure_message("a table sent to one guest overtook the other's").is_true()
	assert_bool(number.stands(4, 0)).override_failure_message("a peer that was sent nothing counted").is_false()


## Within a room the count and the attempts only grow. The table of another room starts anew (the host has started the game
## again), a clear of another room does not count at a guest that knows its room.
## The host's own link breaks: a report from before it says nothing, and the old wait gives nobody up. One who was given up
## before stays it, and the next table has its own wait.
func test_the_hosts_loss_ends_every_open_wait() -> void:
	var number := _room()
	var late := number.sent_to([2])
	number.give_up(2, late)
	var first := number.sent_to([3])
	number.host_lost()
	assert_bool(number.give_up(3, first)).is_false()
	assert_bool(number.stands(3, first)).is_false()
	assert_bool(number.builds(3)).is_true()
	assert_bool(number.given_up(2)).is_true()
	var next := number.sent_to([3])
	assert_bool(number.give_up(3, next)).is_true()


func test_a_table_arrives_once_and_never_late() -> void:
	var guest := TableNumber.new()
	assert_bool(guest.arrives(["a room", 5], 11)).is_true()
	for late: Array in [[4, 10], [4, 12], [5, 10], [5, 11]]:
		assert_bool(guest.arrives(["a room", late[0]], late[1])).override_failure_message("%s arrived" % [late]).is_false()
	assert_bool(guest.arrives(["a room", 5], 12)).override_failure_message("the same table after a lost link").is_true()
	assert_bool(guest.arrives(["a room", 6], 13)).is_true()
	guest.take_over(["a room", 6])
	assert_bool(guest.arrives(["another", 7])).override_failure_message("a clear of another room").is_false()
	assert_bool(guest.arrives(["another", 1], 1)).override_failure_message("the first table of another room").is_true()
	assert_bool(guest.arrives([], 0)).override_failure_message("a table without a number").is_false()


## A clear counts like a table of its number: once, and not after a full table that holds it already.
func test_a_clear_arrives_once_and_before_the_table_that_holds_it() -> void:
	var guest := TableNumber.new()
	guest.arrives(["a room", 5], 11)
	assert_bool(guest.arrives(["a room", 5])).override_failure_message("the table of this count holds the clear").is_false()
	assert_bool(guest.arrives(["a room", 6])).is_true()
	assert_bool(guest.arrives(["a room", 6])).override_failure_message("a second copy of the clear").is_false()
	assert_bool(guest.arrives(["a room", 5], 12)).override_failure_message("a table from before the clear").is_false()
	assert_bool(guest.arrives(["a room", 6], 13)).override_failure_message("the table after the clear").is_true()
