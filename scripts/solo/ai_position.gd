class_name AiPosition
extends RefCounted

# ---- Location-channel weights (few + blunt, plan §3: "1–2 weights per context"). Kept on a wounds-like
# scale so the veto threshold (0) reads naturally: exposure and cover cancel, objective/approach add. ----
const EXPOSURE_PENALTY := 2.0      # ending in the open within a live enemy threat range
const COVER_BONUS := 2.0           # resting in cover (worth more when actually threatened)
const OBJECTIVE_PULL := 3.0        # per-context pull toward an uncontrolled marker (strong in the last round)
const APPROACH_WEIGHT := 1.0       # fallback ranking: progress toward the intended goal (per inch closed)
const THREAT_APPROACH_IN := 6.0    # an enemy this much beyond its own range can still reach us next turn
const EV_EPS := 0.05               # EVs within this are a genuine tie (float noise floor)


# ---- Evaluate ONE candidate: its best shot (target channel) + its location score (location channel). ----
static func _evaluate(pt: Vector2, from: Vector2, toward: Vector2, in_per_m: float, advance_m: float,
		is_shooter: bool, our_profiles: Array, our_ctx: Dictionary, shoot_range_in: float, targets: Array,
		threats: Array, objective: Dictionary, los: Callable, cover_at: Callable, blocks_friend: Callable) -> Dictionary:
	var travel_in := from.distance_to(pt) * in_per_m
	# Target channel — the best expected-wounds shot available FROM this spot (joint with the position).
	var best_ev := 0.0
	var best_t := -1
	if is_shooter:
		for i in range(targets.size()):
			var t := targets[i] as Dictionary
			var tc: Vector2 = t["centre"]
			var d_in := pt.distance_to(tc) * in_per_m + float(t.get("range_penalty_in", 0.0))
			if d_in > shoot_range_in:
				continue
			if not bool(los.call(pt, tc)):
				continue
			var ev := AiEv.shoot_ev(our_profiles, our_ctx, t.get("def_ctx", {}), d_in)
			if ev > best_ev + EV_EPS:
				best_ev = ev
				best_t = i
	var can_shoot := best_t >= 0 and best_ev > 0.0
	# Location channel.
	var cover := cover_at.is_valid() and bool(cover_at.call(pt))
	var threatened := _threatened(pt, threats, los, in_per_m)
	var blocks := blocks_friend.is_valid() and bool(blocks_friend.call(pt))
	var loc := 0.0
	if threatened and not cover:
		loc -= EXPOSURE_PENALTY
	if cover:
		loc += COVER_BONUS if threatened else COVER_BONUS * 0.4
	var obj_gap_in := INF
	if objective.has("pos"):
		obj_gap_in = pt.distance_to(objective["pos"]) * in_per_m
		if bool(objective.get("to_objective", false)):
			var seize_in := _seize_in(objective, in_per_m)
			var pull := clampf(1.0 - obj_gap_in / maxf(seize_in * 6.0, 1.0), 0.0, 1.0)
			loc += OBJECTIVE_PULL * pull * (1.5 if bool(objective.get("final_round", false)) else 1.0)
	# Fallback ranking key (used only when NOTHING can shoot): approach toward the intended goal + cover,
	# minus exposure. Progress is the dominant term so a shot-less unit still advances sensibly.
	var goal_gap_in := pt.distance_to(toward) * in_per_m
	var loc_fallback := loc - APPROACH_WEIGHT * goal_gap_in
	return {
		"pos": pt, "travel_in": travel_in, "ev": best_ev, "target_index": best_t, "can_shoot": can_shoot,
		"cover": cover, "threatened": threatened, "blocks_friend": blocks, "loc": loc,
		"obj_gap_in": obj_gap_in, "loc_fallback": loc_fallback,
	}


static func _threatened(pt: Vector2, threats: Array, los: Callable, in_per_m: float) -> bool:
	for th in threats:
		var t := th as Dictionary
		var tc: Vector2 = t["centre"]
		if pt.distance_to(tc) * in_per_m <= float(t.get("range_in", 0.0)) + THREAT_APPROACH_IN \
				and bool(los.call(pt, tc)):
			return true
	return false


static func _seize_in(objective: Dictionary, in_per_m: float) -> float:
	return float(objective.get("seize_ring_m", 3.0 / in_per_m)) * in_per_m
