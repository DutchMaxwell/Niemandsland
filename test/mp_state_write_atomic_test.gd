extends GdUnitTestSuite
## MP-BOARD-DIVERGE: the two-instance harness rewrites its state file every 0.1 s, and run_two_instance.py reads it
## at any moment. A reader must never find the file missing between two writes: read_json() turns a missing file
## into {}, and a one-shot compare then reports "host board None digest None line None" ("the peers hold
## different boards") although both tables are the same.
## Red before the fix: the writer removed the old file before it renamed the new one into place.

const HARNESS := "res://test/mp/mp_two_instance_harness.gd"
const WRITES := 3000

var _path := ""
var _stop := false
var _reads := 0
var _missing := 0


func before_test() -> void:
	_path = OS.get_user_data_dir().path_join("mp_state_write_atomic_%d.json" % OS.get_process_id())
	_stop = false
	_reads = 0
	_missing = 0


func after_test() -> void:
	DirAccess.remove_absolute(_path)


func _reader() -> void:
	while not _stop:
		_reads += 1
		var text := FileAccess.get_file_as_string(_path)   # "" when the file is missing, like read_json's {}
		if text.is_empty():
			_missing += 1


func test_a_reader_never_finds_the_state_file_missing_between_writes() -> void:
	var harness: GDScript = load(HARNESS)
	harness.call("write_json_atomic", _path, {"board": "TW-1-42", "i": -1})
	var thread := Thread.new()
	thread.start(_reader)
	for i in WRITES:
		harness.call("write_json_atomic", _path, {"board": "TW-1-42", "i": i, "pad": "x".repeat(2000)})
	_stop = true
	thread.wait_to_finish()
	assert_int(_reads).override_failure_message("the reader thread never ran").is_greater(0)
	assert_int(_missing).override_failure_message(
		"%d of %d reads found the state file missing between two writes" % [_missing, _reads]).is_equal(0)
