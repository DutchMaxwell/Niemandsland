class_name LessonChecks
extends RefCounted
## Pure, stateless completion checks a Game School lesson step can name. Every check compares the
## CURRENT game-state snapshot (`now`) against the snapshot taken when the step began (`base`) —
## a state check, never a gesture. See scripts/spielschule_lessons.gd for the step data that uses
## these, and scripts/lesson_facts.gd for how `now`/`base` snapshots are built.

## Names of every check this file implements. `passes()` fails (and warns) on anything else so an
## unrecognised check can never silently mark a lesson complete.
const KNOWN := [
	"camera_turned",
	"camera_zoomed",
	"camera_panned",
	"counter_grew",
	"counter_at_least",
	"flag",
	"at_least",
	"value_changed",
	"value_is",
	"unit_selected_whole",
	"unit_moved",
	"tag_flag",
	"gap_at_most",
	"tag_terrain_is",
	"obj_within",
	"marker_result",
	"practice",
]


## True when every entry of `step["all"]` (Array of `{check: String, args: Dictionary}`) passes.
static func passes(step: Dictionary, now: Dictionary, base: Dictionary) -> bool:
	var entries: Array = step.get("all", [])
	if entries.is_empty():
		return false
	for entry in entries:
		var check_name := String(entry.get("check", ""))
		var args: Dictionary = entry.get("args", {})
		if not KNOWN.has(check_name):
			push_warning("LessonChecks: unknown check '%s'" % check_name)
			return false
		if not _passes_one(check_name, args, now, base):
			return false
	return true


static func _passes_one(check_name: String, args: Dictionary, now: Dictionary, base: Dictionary) -> bool:
	match check_name:
		"camera_turned":
			var base_yaw := float(base.get("yaw", 0.0))
			var now_yaw := float(now.get("yaw", 0.0))
			return absf(angle_difference(base_yaw, now_yaw)) >= deg_to_rad(float(args.get("deg", 0.0)))
		"camera_zoomed":
			var base_dist := float(base.get("cam_dist", 0.0))
			var now_dist := float(now.get("cam_dist", 0.0))
			return absf(now_dist - base_dist) / maxf(base_dist, 0.001) >= float(args.get("ratio", 0.0))
		"camera_panned":
			var now_pivot: Vector3 = now.get("pivot", Vector3.ZERO)
			var base_pivot: Vector3 = base.get("pivot", Vector3.ZERO)
			return now_pivot.distance_to(base_pivot) >= float(args.get("m", 0.0))
		"counter_grew":
			var key := String(args.get("key", ""))
			var now_counters: Dictionary = now.get("counters", {})
			var base_counters: Dictionary = base.get("counters", {})
			return int(now_counters.get(key, 0)) > int(base_counters.get(key, 0))
		"counter_at_least":
			var key_abs := String(args.get("key", ""))
			var now_abs: Dictionary = now.get("counters", {})
			return int(now_abs.get(key_abs, 0)) >= int(args.get("n", 1))
		"flag":
			return bool(now.get(String(args.get("key", "")), false))
		"at_least":
			return int(now.get(String(args.get("key", "")), 0)) >= int(args.get("n", 0))
		"value_changed":
			var key2 := String(args.get("key", ""))
			return now.get(key2) != base.get(key2)
		"value_is":
			return now.get(String(args.get("key", ""))) == args.get("value")
		"unit_selected_whole":
			var tag := String(args.get("tag", ""))
			var now_tags: Dictionary = now.get("tags", {})
			if not now_tags.has(tag):
				return false
			return bool(now_tags[tag].get("selected_whole", false))
		"unit_moved":
			var tag2 := String(args.get("tag", ""))
			var now_tags2: Dictionary = now.get("tags", {})
			var base_tags2: Dictionary = base.get("tags", {})
			if not now_tags2.has(tag2) or not base_tags2.has(tag2):
				return false
			var now_centroid: Vector2 = now_tags2[tag2].get("centroid_in", Vector2.ZERO)
			var base_centroid: Vector2 = base_tags2[tag2].get("centroid_in", Vector2.ZERO)
			var moved := now_centroid.distance_to(base_centroid)
			var limit := float(args.get("inches", 0.0))
			return moved > limit if args.get("exclusive", false) else moved >= limit
		"tag_flag":
			var tag3 := String(args.get("tag", ""))
			var now_tags3: Dictionary = now.get("tags", {})
			if not now_tags3.has(tag3):
				return false
			return now_tags3[tag3].get(String(args.get("key", "")), null) == args.get("value")
		"gap_at_most":
			var tag4 := String(args.get("tag", ""))
			var now_tags4: Dictionary = now.get("tags", {})
			if not now_tags4.has(tag4):
				return false
			return float(now_tags4[tag4].get("enemy_gap_in", INF)) <= float(args.get("inches", 0.0))
		"tag_terrain_is":
			var tag5 := String(args.get("tag", ""))
			var now_tags5: Dictionary = now.get("tags", {})
			if not now_tags5.has(tag5):
				return false
			return int(now_tags5[tag5].get("terrain", 0)) == int(args.get("type", 0))
		"marker_result":
			return _marker_result(args, now.get("last_score", {}), base.get("last_score", {}))
		"practice":
			return _practice(args.stage, args.step, now, base)
		"obj_within":
			var tag6 := String(args.get("tag", ""))
			var now_tags6: Dictionary = now.get("tags", {})
			if not now_tags6.has(tag6):
				return false
			var dists: Array = now_tags6[tag6].get("obj_dist_in", [])
			var idx := int(args.get("index", 0))
			if idx < 0 or idx >= dists.size():
				return false
			return float(dists[idx]) <= float(args.get("inches", 0.0))
	return false


## Only a new round-end result counts. The rules core already decided who holds the marker.
static func _marker_result(args: Dictionary, score: Dictionary, base: Dictionary) -> bool:
	var number := int(score.get("round", 0))
	if number <= int(base.get("round", 0)):
		return false
	var unit: Dictionary = score.get("tags", {}).get(args.get("tag", ""), {})
	var index := int(args.get("index", -1))
	var distances: Array = unit.get("obj_dist_in", [])
	var previous: Array = score.get("previous", [])
	var owners: Array = score.get("owners", [])
	if index < 0 or index >= distances.size() or index >= previous.size() or index >= owners.size():
		return false
	if bool(unit.get("shaken", true)) or float(distances[index]) > float(args.get("inches", -1.0)):
		return false
	if previous[index] != args.get("from") or owners[index] != args.get("to"):
		return false
	var arrival := int(unit.get("arrival_round", 0))
	match args.get("when"):
		"opening":
			return number == 1 and arrival == 0
		"arrival":
			return number == arrival
		"later":
			return arrival > 0 and number == arrival + 1
	return false


# GF and AoF Core Rules 3.6.1 p.1 Mission. Use the same tagged base and marker as
# the round-end observation. Deployment and reserve legality come from the core.
const MARKER_RANGE_IN := 3.0


static func _practice(stage: String, step: String, now: Dictionary, base: Dictionary) -> bool:
	var turn: Dictionary = now.get("placement_turn", {})
	var placed: Dictionary = now.get("placements", {})
	var result: Dictionary = placed.get("special", {})
	var unit: Dictionary = now.get("tags", {}).get("special", {})
	var score: Dictionary = now.get("last_score", {})
	var confirmed: bool = result.get("stage") == stage and result.get("slot") == 1
	match step:
		"reserve":
			var eligible: bool = unit.get("scout" if stage == "scout" else "reserve", false)
			return turn.get("stage") == "main" and unit.get("on_tray", false) and eligible
		"ordinary":
			if not placed.get("line", {}).get("accepted", false):
				return false
			return result.is_empty() and placed.get("line", {}).get("stage") == "main" \
				and placed.get("enemy_line", {}).get("stage") == "main"
		"opening":
			return score.get("round") == 1
		"offer":
			return turn.get("stage") == stage and turn.get("slot") == 1 and unit.get("ready", false)
		"order":
			return turn.get("stage") == "scout" and turn.get("slot") == 1
		"warning":
			return confirmed
		"formation":
			return result.accepted if confirmed else unit.get("scout_clear", false)
		"enemy":
			return confirmed and result.accepted
		"scoring":
			if not confirmed or not result.accepted:
				return false
			for i in score.get("owners", []).size():
				var args := {"index": i, "tag": "special", "inches": MARKER_RANGE_IN,
					"from": 0, "to": 1, "when": "opening"}
				if _marker_result(args, score, base.get("last_score", {})):
					return true
		"landing":
			if not confirmed or not result.accepted or unit.get("arrival_round") != result.round:
				return false
			var distances: Array = unit.get("obj_dist_in", [])
			for i in distances.size():
				if distances[i] <= MARKER_RANGE_IN and now.get("objective_owner_%d" % i) == 0:
					return true
		"arrival", "later", "contest", "enemy_seized":
			return _ambush_score(step, score, base)
	return false


static func _ambush_score(step: String, score: Dictionary, base: Dictionary) -> bool:
	var previous: Dictionary = base.get("last_score", {})
	var landed: Array = base.get("tags", {}).get("special", {}).get("obj_dist_in", [])
	var later := step in ["later", "contest"]
	var arrival := previous if later else score
	for i in arrival.get("owners", []).size():
		if step == "arrival" and (i >= landed.size() or landed[i] > MARKER_RANGE_IN):
			continue
		var owner: int = arrival.owners[i]
		if owner not in [0, 2]:
			continue
		if step == "later" and owner != 0:
			continue
		if step in ["enemy_seized", "contest"] and owner != 2:
			continue
		var args := {"index": i, "tag": "special", "inches": MARKER_RANGE_IN,
			"from": 0, "to": owner, "when": "arrival"}
		if not _marker_result(args, arrival, {} if later else previous):
			continue
		if not later:
			return true
		args.merge({"from": owner, "to": 1 if owner == 0 else 0, "when": "later"}, true)
		if _marker_result(args, score, previous):
			return true
	return false
