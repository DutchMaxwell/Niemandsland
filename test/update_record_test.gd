extends GdUnitTestSuite
## The record of an update on disk, and the lock that lets one copy of the game at a time install or remove.

const HOME := "/nowhere/My table.app"
const PLACES := {HOME: {"new": {"/a": "1"}, "old": {}}}

var _record: UpdateRecord


func before_test() -> void:
	UpdateRecord.lock_port = _free_port()
	_close_all()
	_record = UpdateRecord.new(HOME)


func after_test() -> void:
	UpdateRecord.free_lock()
	_close_all()


func test_a_record_is_known_to_every_copy_of_this_game_only() -> void:
	assert_str(_record.state()).is_empty()
	assert_dict(_record.read()).is_empty()
	assert_bool(_record.begin("1.0", PLACES)).is_true()
	var other := UpdateRecord.new(HOME)
	assert_str(other.id).is_equal(_record.id).is_not_empty()
	assert_str(other.state()).is_equal(UpdateRecord.OPEN)
	assert_dict(other.read()).is_equal({"version": "1.0", "places": PLACES})
	assert_str(UpdateRecord.new("/nowhere/Niemandsland.app").id).is_empty()
	_record.close()
	assert_str(UpdateRecord.new(HOME).id).is_empty()


func test_every_try_has_a_number_of_its_own() -> void:
	_record.begin("1.0", PLACES)
	var first := _record.id
	_record.close()
	_record.begin("1.0", PLACES)
	assert_str(_record.id).is_not_equal(first)


func test_of_two_games_only_one_decides(first: String, second: String, test_parameters := [["started", "back"], ["back", "started"]]) -> void:
	_record.begin("1.0", PLACES)
	var other := UpdateRecord.new(HOME)
	assert_bool(other.change(first)).is_true()
	assert_bool(_record.change(second)).is_false()
	assert_str(_record.state()).is_equal(first)
	assert_str(other.state()).is_equal(first)
	assert_dict(_record.read().places).is_equal(PLACES)


func test_a_record_that_cannot_be_read_names_nothing(text: String, test_parameters := [[""], ["{"], ["[1]"], ["{}"]]) -> void:
	_record.begin("1.0", PLACES)
	FileAccess.open(_record._path(UpdateRecord.OPEN), FileAccess.WRITE).store_string(text)
	assert_str(_record.state()).is_equal(UpdateRecord.OPEN)
	assert_dict(_record.read()).is_empty()


func test_the_lock_is_held_by_one_program_at_a_time() -> void:
	var other := TCPServer.new()
	assert_int(other.listen(UpdateRecord.lock_port, "127.0.0.1")).is_equal(OK)
	assert_bool(UpdateRecord.take_lock()).is_false()
	other.stop()
	assert_bool(UpdateRecord.take_lock()).is_true()
	assert_bool(UpdateRecord.take_lock()).override_failure_message("its holder asks again").is_true()
	assert_int(other.listen(UpdateRecord.lock_port, "127.0.0.1")).is_not_equal(OK)
	UpdateRecord.free_lock()
	assert_int(other.listen(UpdateRecord.lock_port, "127.0.0.1")).is_equal(OK)
	other.stop()


# A port that is open to the network can bring up the question of a firewall.
func test_the_lock_is_open_to_this_computer_only() -> void:
	UpdateRecord.take_lock()
	var other := TCPServer.new()
	assert_int(other.listen(UpdateRecord.lock_port, "127.0.0.2")).is_equal(OK)
	other.stop()


func _close_all() -> void:
	for left in 9:
		UpdateRecord.new(HOME).close()


func _free_port() -> int:
	var server := TCPServer.new()
	server.listen(0, "127.0.0.1")
	var port := server.get_local_port()
	server.stop()
	return port
