extends "res://tools/arena_match.gd"
## Time from the arena request (before the unit peek) through intent commit.
## The interactive timer alone starts after the peek. Exclude combat resolution.


class TurnClock:
	extends Logger
	var start := 0
	var stream: FileAccess

	func _log_message(message: String, _error: bool) -> void:
		if message.begins_with("[ARENA] R") and message.strip_edges().ends_with(" …"):
			start = Time.get_ticks_usec()
		elif message.begins_with("[ACT_WALL] interactive "):
			var elapsed := Time.get_ticks_usec() - start
			stream.store_line("%s wall_us=%d" % [message.strip_edges(), elapsed if start else -1])
			stream.flush()
			start = 0


func _initialize() -> void:
	var clock := TurnClock.new()
	var path := OS.get_environment("NML_ACT_DUMP").path_join("turns.txt")
	clock.stream = FileAccess.open(path, FileAccess.WRITE)
	OS.add_logger(clock)
	super()


# The arena calls this on the settled board after each activation, even headless.
# Sample the opening pair, including both players' actual moves and dice.
func _capture_board(main: Node, file_name: String) -> void:
	if file_name.begins_with("act002_"):
		_write_capture_outputs()
		quit(0)
		# Keep the arena from starting a third synchronous activation before quit.
		await process_frame
	else:
		await super(main, file_name)
