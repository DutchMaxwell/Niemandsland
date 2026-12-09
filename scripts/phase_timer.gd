class_name PhaseTimer
## NML-1072 (arena/main.gd phases): a start stamp (0 when profiling is off, so the call site pays
## one cached bool check and nothing else) and the matching accumulate-into-`BattleSim.profile`
## call, used by the LIVE-game phases (capture, search, move, sight, attack, autosave, round,
## deploy) that live outside BattleSim. A profiling timer reads the clock and decides no rule, so
## it lives outside the AI layer: counted table code may call it without using the AI.


static func start() -> int:
	return Time.get_ticks_usec() if BattleSim.profile_enabled() else 0


static func mark(key: String, t0: int) -> void:
	if BattleSim.profile_enabled():
		BattleSim.profile[key] = int(BattleSim.profile.get(key, 0)) + (Time.get_ticks_usec() - t0)
		BattleSim.profile[key + "_n"] = int(BattleSim.profile.get(key + "_n", 0)) + 1
