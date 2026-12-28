class_name AutosaveController
extends Node
## Autosave (ROADMAP "Now": the leading follow-up after 0.3.9.0) — periodic + round-start snapshots
## into the STANDARD save directory as a small rotating slot set, so the menu's CONTINUE entry and the
## load dialog pick them up with zero extra UI. Design rules:
##  - Saves rotate over `autosave_1.nml` … `autosave_<SLOTS>.nml`, always overwriting the OLDEST slot —
##    a corrupted latest autosave never costs the previous ones.
##  - In a multiplayer session only the HOST autosaves (host-authoritative state; a guest's view is a
##    replica). Offline / solo always autosaves.
##  - Never on an empty table, and at most once per MIN_GAP_SEC (a fast round-advance click run must not
##    burst-write).
##  - Never while a table or an army is being built (the restore lock) or a choice of the mission set-up is open: one that is
##    due then is written afterwards. In the middle of an activation, or of what its End has left to do, it waits for a quiet
##    moment, at the longest until the next one is due. A replaced table takes it with it.
##  - Never into the player's slots from a test table (harness mode, or a run without a window).
##  - Writes reuse SaveManager.save_game unchanged — the versioned-migration chain (#119) covers
##    autosaves exactly like manual saves.
## The timer tick and the round hook both funnel through ONE `_try_autosave` gate, so every rule above
## holds for both triggers. Pure decision/slot helpers are static for gdUnit tests.

signal autosaved(path: String)

const INTERVAL_SEC := 300.0        # periodic tick (5 min)
const MIN_GAP_SEC := 30.0          # debounce between ANY two autosaves
const SLOTS := 3
const SLOT_PREFIX := "autosave_"

var _save_manager: Node = null
var _army_manager: Node = null
var _object_manager: Node = null
var _network_manager: Node = null
var _last_autosave_msec: int = -1
var _timer: Timer = null
## Paused for the whole duration of a lesson or the guided tutorial: such a table must NEVER autosave into
## the player's real rotating save slots (that would overwrite their game). The restore lock only
## covers the brief begin/end_restore window, not the lesson lifetime — so this is a separate gate.
var _lesson_paused: bool = false
## Test seam: a suite about the autosave itself names its own folder and writes its slots there. Without it a
## test table writes nothing; with it the player's folder is never the target.
var test_slot_dir := ""
## Set by main: true while a choice of the mission set-up is open on the table: a save would keep it half made.
var hold: Callable = Callable()
## Set by main: true while an activation, a guest's too, or what follows its End is open. A state that is never taken back must not
## cost the rest of the game its autosaves, so this one holds an autosave only until the next is due.
var in_play: Callable = Callable()
var _held := ""   # the reason of the autosave that waits for one of them, "" = none waits


func setup(save_manager: Node, army_manager: Node, object_manager: Node, network_manager: Node) -> void:
	_save_manager = save_manager
	_army_manager = army_manager
	_object_manager = object_manager
	_network_manager = network_manager
	if army_manager != null and army_manager.has_signal("round_advanced"):
		army_manager.round_advanced.connect(_on_round_advanced)
	_timer = Timer.new()
	_timer.wait_time = INTERVAL_SEC
	_timer.one_shot = false
	_timer.autostart = true
	_timer.timeout.connect(_on_timer_tick)
	add_child(_timer)


## PURE: which slot index (1-based) to write next — the EMPTY slot first, else the OLDEST.
## `slot_times` = modified-unix per existing slot index (missing key = slot file absent).
static func pick_slot(slot_times: Dictionary, slots: int = SLOTS) -> int:
	var best_slot := 1
	var best_time := 9223372036854775807
	for i in range(1, slots + 1):
		if not slot_times.has(i):
			return i
		var t := int(slot_times[i])
		if t < best_time:
			best_time = t
			best_slot = i
	return best_slot


## Pause/resume autosave for a lesson or the guided tutorial. Also stops the periodic timer so a tick can't
## even attempt a write mid-lesson (the round-advance hook is gated by `_lesson_paused` too).
func set_lesson_paused(paused: bool) -> void:
	_lesson_paused = paused
	if _timer != null:
		if paused:
			_timer.stop()
		elif is_inside_tree():
			_timer.start()


## PURE: the full gate — every reason NOT to autosave in one testable place.
## `in_mp_session` = a live multiplayer session exists; `is_host` only matters then.
## `paused` = a lesson or the guided tutorial is running (its table must never hit the real save slots).
static func should_autosave(in_mp_session: bool, is_host: bool, restore_in_flight: bool,
		has_content: bool, msec_since_last: int, paused: bool = false) -> bool:
	if paused:
		return false
	if restore_in_flight or not has_content:
		return false
	if in_mp_session and not is_host:
		return false
	if msec_since_last >= 0 and msec_since_last < int(MIN_GAP_SEC * 1000.0):
		return false
	return true


## PURE: a table no player sits at - the test harness, or a run without a window (`display` = the
## DisplayServer name). Its boards must never overwrite a player's slots.
static func is_test_table(harness_mode: bool, display: String) -> bool:
	return harness_mode or display == "headless"


## The slot path the NEXT autosave writes (scans the real save dir for the slot files' ages).
static func next_slot_path(dir_path: String) -> String:
	var times: Dictionary = {}
	for i in range(1, SLOTS + 1):
		var p := dir_path.path_join("%s%d.nml" % [SLOT_PREFIX, i])
		if FileAccess.file_exists(p):
			times[i] = FileAccess.get_modified_time(p)
	return dir_path.path_join("%s%d.nml" % [SLOT_PREFIX, pick_slot(times)])


## The held autosave runs once, as soon as the choice is made and no restore is building the table.
func _process(_delta: float) -> void:
	if not _held.is_empty() and not bool(hold.call()):
		_try_autosave(_held)


## A replaced table: the save that waited was the old one's.
func forget_held() -> void:
	_held = ""


func _on_timer_tick() -> void:
	_try_autosave("periodic", _held.is_empty())


func _on_round_advanced(_round_number: int) -> void:
	_try_autosave("round", _held.is_empty())


func _try_autosave(reason: String, patient := true) -> void:
	if _save_manager == null or (test_slot_dir.is_empty() and is_test_table(
			bool(ProjectSettings.get_setting("niemandsland/harness_mode", false)), DisplayServer.get_name())):
		return
	var since: int = -1 if _last_autosave_msec < 0 else (Time.get_ticks_msec() - _last_autosave_msec)
	var building := _restore_in_flight()   # the table may be empty for that long
	if not should_autosave(_in_mp_session(), _is_host(), false, building or _has_content(), since, _lesson_paused):
		return
	if building or hold.is_valid() and bool(hold.call()) or patient and in_play.is_valid() and bool(in_play.call()):
		_held = reason
		return
	_held = ""   # this save is tried now; a tick the gates turned away stays held
	var path := next_slot_path(SaveManager.get_default_save_dir() if test_slot_dir.is_empty() else test_slot_dir)
	var _prof_as_t0 := PhaseTimer.start()   # NML-1072: disk write cost of an autosave
	var err: Error = _save_manager.save_game(path)
	PhaseTimer.mark("autosave", _prof_as_t0)
	if err != OK:
		push_warning("[Autosave] save failed (%s): %s" % [reason, error_string(err)])
		return
	_last_autosave_msec = Time.get_ticks_msec()
	autosaved.emit(path)


func _in_mp_session() -> bool:
	var mp := get_tree().get_multiplayer()
	return mp != null and mp.has_multiplayer_peer() and mp.get_peers().size() > 0


func _is_host() -> bool:
	return _network_manager != null and bool(_network_manager.get("is_host"))


func _restore_in_flight() -> bool:
	return _save_manager != null and _save_manager.has_method("is_restore_in_flight") \
		and bool(_save_manager.is_restore_in_flight())


## Anything worth saving on the table: any placed selectable object (the same collection
## SaveManager._serialize_objects walks) or any imported army unit.
func _has_content() -> bool:
	if _object_manager != null:
		for child in _object_manager.get_children():
			if child is Node3D and (child as Node3D).is_in_group("selectable"):
				return true
	if _army_manager != null and _army_manager.has_method("get_all_game_units"):
		return not (_army_manager.get_all_game_units() as Array).is_empty()
	return false
