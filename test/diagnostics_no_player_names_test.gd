extends GdUnitTestSuite
## "Report a problem" ships the recent log, scrubbed only of the names the live roster still holds.
## A guest who ended its session is already gone from that roster, so its name must never reach the
## log: the leave line logs the peer id and slot, the name stays in the battle log and the toast.
## Red before: "[Network] Peer 2 ended its session: <name> left the table" went into the log.

const Reporter := preload("res://scripts/diagnostics_reporter.gd")
const NetworkManagerScript := preload("res://scripts/network_manager.gd")
## The calls that write to the log file.
const LOG_CALL := "\\b(print|print_rich|printerr|printraw|print_debug|print_verbose|push_warning|push_error)\\("
## Where a player's name comes from.
const NAME_SOURCE := "display_name\\(|_local_player_name|player_names\\[|player_names\\.get\\("


## Collects every message Godot logs (print included) while it is registered with OS.add_logger.
class LineLogger extends Logger:
	var lines: PackedStringArray = PackedStringArray()

	func _log_message(message: String, _error: bool) -> void:
		lines.append(message.strip_edges())


## main.gd with the toast recorded instead of drawn.
class Probe extends "res://scripts/main.gd":
	var toasts: Array = []

	func _solo_show_toast(text: String, _auto_hide_s: float = 0.0, _explain: bool = false) -> void:
		toasts.append(text)


func test_a_leavers_name_stays_out_of_the_report() -> void:
	# Unique per run: the report also reads this machine's earlier logs.
	var who := "TestPlayer%08x" % randi()
	var net: Node = auto_free(NetworkManagerScript.new())
	net.player_names = {2: who}
	net.peer_to_slot = {2: 2}
	var probe: Probe = auto_free(Probe.new())
	probe.network_manager = net
	var logger := LineLogger.new()
	OS.add_logger(logger)
	await probe._on_peer_session_ended(2, who)
	OS.remove_logger(logger)
	assert_array(probe.toasts).override_failure_message("the leave toast lost the name").is_equal(["%s left the table" % who])
	var printed := "\n".join(logger.lines)
	assert_str(printed).override_failure_message("no leave line was logged at all").contains("[Network] Peer 2")
	# build_report scrubs its extra lines and the log tail in one pass: the captured print rides in
	# `extra` exactly as the log file holds it, with no names known (the roster already dropped them).
	var report := Reporter.build_report([], "", {"leave_print": printed})
	assert_str(report).contains("[Network] Peer 2")
	assert_str(report).override_failure_message("the anonymised report carries the leaver's name:\n%s" % printed).not_contains(who)


func test_no_log_call_formats_a_player_name() -> void:
	var offenders := _log_calls_with_names("res://scripts")
	assert_array(offenders).override_failure_message("these log calls write a player name into the log file (it ships in Report a problem):\n%s" % "\n".join(offenders)).is_empty()


func test_the_scan_catches_a_name_through_a_variable() -> void:
	# The scan must be able to fail: a name held in a variable (with a line continuation) and logged later.
	var src := "func f(p: int) -> void:\n\tvar text := \"x\" if p == 1 \\\n\t\telse \"%s left\" % _peer_display_name(p)\n\tprint(\"Peer %d: %s\" % [p, text])\n"
	assert_array(_offenders_in("probe.gd", src)).has_size(1)
	assert_array(_offenders_in("probe.gd", "func f(p: int) -> void:\n\tprint(\"Peer %d\" % p)\n")).is_empty()


## Every log call in `dir` (recursive) whose arguments carry a player name, directly or through a
## variable assigned from one earlier in the same function.
func _log_calls_with_names(dir: String) -> Array:
	var out: Array = []
	for file: String in DirAccess.get_files_at(dir):
		if file.ends_with(".gd"):
			out.append_array(_offenders_in(dir.path_join(file), FileAccess.get_file_as_string(dir.path_join(file))))
	for sub: String in DirAccess.get_directories_at(dir):
		out.append_array(_log_calls_with_names(dir.path_join(sub)))
	return out


func _offenders_in(path: String, text: String) -> Array:
	var log_call := RegEx.create_from_string(LOG_CALL)
	var source := RegEx.create_from_string(NAME_SOURCE)
	var assign := RegEx.create_from_string("^\\s*(?:var\\s+)?([A-Za-z_]\\w*)\\s*(?::\\s*\\w+\\s*)?:?=(?!=)(.*)$")
	var out: Array = []
	var tainted: Array = []
	var joined := ""
	var n := 0
	for raw: String in text.split("\n"):
		n += 1
		if raw.strip_edges(false, true).ends_with("\\"):
			joined += raw.strip_edges(false, true).trim_suffix("\\") + " "
			continue
		var line := joined + raw
		joined = ""
		var s := line.strip_edges()
		if s.begins_with("func ") or s.begins_with("static func "):
			tainted.clear()
		if s.begins_with("#"):
			continue
		var m := assign.search(line)
		if m != null and _carries_name(m.get_string(2), source, tainted):
			tainted.append(m.get_string(1))
		var hit := log_call.search(line)
		if hit != null and _carries_name(line.substr(hit.get_start()), source, tainted):
			out.append("%s:%d: %s" % [path, n, s])
	return out


func _carries_name(expr: String, source: RegEx, tainted: Array) -> bool:
	if source.search(expr) != null:
		return true
	for v: String in tainted:
		if RegEx.create_from_string("\\b%s\\b" % v).search(expr) != null:
			return true
	return false
