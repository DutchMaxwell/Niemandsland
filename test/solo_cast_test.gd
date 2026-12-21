extends GdUnitTestSuite
## Solo-AI wave 6 — the Caster(X) cast phase wired into the real SoloController: the official Solo
## v3.5.0 procedure (cast after moving; spell picked by D3+X over the BOOK-ORDERED faction list;
## cycle to the first valid spell, else hold), legality (threshold/tokens/range/side — never an
## illegal cast), the deterministic token economy (boost from OTHER friendly casters in 18" LoS;
## auto-interference by the defending AI in native both-AI mode), decision records, and a both-AI
## arena smoke where a Caster faction actually casts. Uses the REAL committed spell maps
## (aofs / high_elves — the design-doc reference faction; all four 3.6.1 maps follow the books,
## so these pick-order pins keep their book).

const IN2M := 0.0254


func _unit(pid: int, positions: Array, uid: String, rules: Array = [],
		system: String = "aofs", faction: String = "high_elves") -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"special_rules": rules, "game_system": system, "faction_folder": faction}
	for p in positions:
		var m := ModelInstance.new()
		m.is_alive = true
		var n := Node3D.new()
		add_child(n)
		n.global_position = p
		m.node = n
		u.models.append(m)
	return u


func _army(units: Array) -> OPRArmyManager:
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	var gu := {}
	for u in units:
		gu[(u as GameUnit).unit_id] = u
	army.game_units = gu
	army.current_round = 1
	return army


func _controller(units: Array, ai_slot: int = 2) -> SoloController:
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(_army(units), null, null, (1 if ai_slot == 2 else 2), ai_slot)
	return solo


## Pre-draw the D3 the plan will roll (same seed ⇒ same die), then reset the seed so the plan
## replays it — the deterministic-replay pattern of the difficulty knobs.
func _predraw_d3(solo: SoloController, seed_value: int) -> int:
	solo._rng.seed = seed_value
	var d3: int = solo._rng.randi_range(1, 3)
	solo._rng.seed = seed_value
	return d3


## Find (deterministically) a seed whose first D3 draw is `want`, and leave the RNG seeded with it —
## pins the official die so a test can assert the cycle's outcome unconditionally.
func _seed_for_d3(solo: SoloController, want: int) -> void:
	for s in range(1, 64):
		if _predraw_d3(solo, s) == want:
			return
	fail("no seed in 1..63 rolls a D3 of %d" % want)


# === The official D3+X pick over the real committed list (aofs/high_elves, 3.6.1 book order:
#     Path to Glory(1) · Arcane Blast(1) · Eagle-Eyed Focus(2) · High Tempest(2) ·
#     Magical Surge(3) · Magic Arrows(3)) ===

func test_official_d3x_pick_is_deterministic_and_legal() -> void:
	# Caster(2) with 2 tokens, one enemy squad ~8" away: Path to Glory (friendly self 12"), Arcane
	# Blast and Eagle-Eyed Focus (enemy 18") and High Tempest (enemy 9") are valid; the 3-token spells
	# are NOT (tokens). The plan must take the FIRST valid spell of the D3+2 cycle — never an
	# unaffordable or out-of-range one.
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)", "Hero", "Tough(3)"])
	caster.initialize_caster_points()   # casts_per_round = 2, casts_current = 2
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, enemy])
	var d3 := _predraw_d3(solo, 42)
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_false()
	# Replicate the official cycle on the known list to derive the expected pick.
	var names := ["Path to Glory", "Arcane Blast", "Eagle-Eyed Focus", "High Tempest",
		"Magical Surge", "Magic Arrows"]
	var valid := [true, true, true, true, false, false]   # 3-token spells unaffordable
	var expected := ""
	for idx in AiSpell.official_pick_order(6, d3, 2):
		if valid[idx]:
			expected = names[idx]
			break
	assert_str(str(plan.get("name", ""))).is_equal(expected)
	# The attempt's cost is SPENT at plan time (v3.5.1: spend, then roll — one try per spell), plus
	# whatever the caster then put on the roll itself: with no helper in the aura its OWN leftover
	# token is the boost pool (v3.5.1 "may spend any number of spell tokens"), and a lone caster on
	# a 4+ now buys that token rather than re-rolling the coin flip.
	assert_int(caster.casts_current).is_equal(2 - int(plan.get("threshold", 0)) - int(plan.get("boost", 0)))
	assert_int(caster.casts_current).is_greater_equal(0)
	assert_int(int(plan.get("target_num", 0))).is_between(2, 6)
	# The decision is recorded with the official citation and the candidate list.
	var rec := _last_record(solo, "cast")
	assert_bool(rec.is_empty()).is_false()
	assert_str(str(rec.get("chosen", ""))).is_equal(expected)
	assert_int((rec.get("candidates", []) as Array).size()).is_greater(0)


func test_same_seed_same_cast_plan() -> void:
	# Full determinism: two controllers with the same seed and board produce the same pick.
	var picks: Array = []
	for run in range(2):
		var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)"])
		caster.initialize_caster_points()
		var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
		var solo := _controller([caster, enemy])
		solo._rng.seed = 7
		var plan := solo._plan_member_cast(caster, caster)
		picks.append(str(plan.get("name", "")))
	assert_str(str(picks[0])).is_equal(str(picks[1]))


func test_no_valid_spell_holds_tokens() -> void:
	# 1 token, a book with no friendly spell (3.6.1 aofs/dwarves: its 1-token spells are enemy-only,
	# max range 18") and the only enemy 30" out: no valid spell — official: "or else don't cast
	# anything". Tokens stay, a cast_skip record explains why.
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(1)"], "aofs", "dwarves")
	caster.initialize_caster_points()
	var enemy := _unit(1, [Vector3(30.0 * IN2M, 0, 0)], "FarSpears")
	var solo := _controller([caster, enemy])
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_true()
	assert_int(caster.casts_current).is_equal(1)
	assert_bool(_last_record(solo, "cast_skip").is_empty()).is_false()


func test_an_unpriced_cast_still_happens_and_still_buys_its_coin_flip_token() -> void:
	# The D5 audit case, on a real board: the only enemy sits 30" away — out of reach of every
	# enemy spell (max 24") — so the cycle's only valid picks are the two friendly buffs of 3.6.1
	# aofs/chivalrous_kingdoms, whose effects this EV chain cannot price (0.0). The cast must STILL
	# happen (a 0.0 here means "not modelled", not "worthless") — and it must still buy the one
	# token that lifts it off the 4+, which is exactly what the audit found it failing to do.
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(3)"], "aofs", "chivalrous_kingdoms")
	caster.initialize_caster_points()
	var enemy := _unit(1, [Vector3(30.0 * IN2M, 0, 0)], "FarSpears")
	var helper := _unit(2, [Vector3(2.0 * IN2M, 0, 0)], "Adept", ["Caster(2)"])
	helper.initialize_caster_points()
	var solo := _controller([caster, enemy, helper])
	solo.difficulty_seed = 99
	solo.set_difficulty(2, SoloDifficulty.for_grade("kriegsherr", 99))
	solo._rng.seed = 7
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_false()
	assert_float(float(plan.get("ev", -1.0))).is_equal_approx(0.0, 0.0001)   # unpriced, not skipped
	assert_int(int(plan.get("boost", 0))).is_equal(1)                        # off the coin flip …
	assert_int(int(plan.get("target_num", 0))).is_equal(3)                   # … 4+ becomes 3+
	var rec := _last_record(solo, "cast")
	assert_str(str((rec.get("data", {}) as Dictionary).get("boost_why", ""))).contains("unpriced")


func test_unknown_faction_stays_manual() -> void:
	# No committed spell data for the (system, faction) → the honest fallback: no automated cast,
	# tokens held, the gap recorded (casting stays a manual action, exactly as before wave 6).
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)"], "aof", "no_such_faction")
	caster.initialize_caster_points()
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, enemy])
	assert_bool(solo._plan_member_cast(caster, caster).is_empty()).is_true()
	assert_int(caster.casts_current).is_equal(2)


# === Token economy: boost (other friendly casters, 18" LoS) + both-AI auto-interference ===

func test_boost_tokens_come_from_other_friendly_casters() -> void:
	# A helper caster 2" away holds 3 tokens; a 5-model Defense-4 squad sits 8" out. Whatever valid
	# damage/debuff spell the cycle lands on, its EV clears the marginal floor, so the default
	# (sharp) AI boosts to the 2+ ceiling: 2 tokens, drawn from the HELPER (the ±1 comes from OTHER
	# models — the caster's own tokens only pay the spell's value).
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)"])
	caster.initialize_caster_points()
	var helper := _unit(2, [Vector3(2.0 * IN2M, 0, 0)], "Acolyte", ["Caster(3)"])
	helper.initialize_caster_points()   # 3 tokens
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0), Vector3(8.0 * IN2M, 0, 0.05),
		Vector3(8.0 * IN2M, 0, 0.10), Vector3(8.0 * IN2M, 0, 0.15), Vector3(8.0 * IN2M, 0, 0.20)], "Spears")
	var solo := _controller([caster, helper, enemy])
	_seed_for_d3(solo, 2)   # D3=2 + Caster(2) → the cycle starts at High Tempest (a valued damage spell)
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_false()
	assert_str(str(plan.get("name", ""))).is_equal("High Tempest")
	assert_bool(float(plan.get("ev", 0.0)) > 0.3).is_true()
	# The marginal calculus buys the 2+ ceiling: exactly 2 helper tokens (the third buys nothing).
	assert_int(int(plan.get("boost", 0))).is_equal(2)
	assert_int(helper.casts_current).is_equal(1)
	assert_int(int(plan.get("target_num", 0))).is_equal(2)


func test_both_ai_auto_interference_spends_enemy_tokens() -> void:
	# Native both-AI: the DEFENDING side's caster (2 tokens, in 18" LoS) auto-interferes against a
	# valued cast — deterministically, no dialogs — driving the target number up (4+ → 6+).
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)"])
	caster.initialize_caster_points()
	var enemy_caster := _unit(1, [Vector3(6.0 * IN2M, 0, 0)], "Witch", ["Caster(2)"])
	enemy_caster.initialize_caster_points()
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0), Vector3(8.0 * IN2M, 0, 0.05),
		Vector3(8.0 * IN2M, 0, 0.10)], "Spears")
	var solo := _controller([caster, enemy_caster, enemy])
	solo.auto_interference = true
	_seed_for_d3(solo, 2)   # D3=2 → High Tempest, a cast worth resisting
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_false()
	assert_bool(bool(plan.get("interference_open", true))).is_false()   # decided at plan time
	assert_bool(float(plan.get("ev", 0.0)) > 0.3).is_true()
	assert_int(int(plan.get("interference", 0))).is_equal(2)
	assert_int(enemy_caster.casts_current).is_equal(0)
	# In human-vs-AI mode the same board leaves the resist choice OPEN for the human prompt.
	var caster2 := _unit(2, [Vector3(0, 0, 0)], "Mage2", ["Caster(2)"])
	caster2.initialize_caster_points()
	var enemy_caster2 := _unit(1, [Vector3(6.0 * IN2M, 0, 0)], "Witch2", ["Caster(2)"])
	enemy_caster2.initialize_caster_points()
	var enemy2 := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears2")
	var solo2 := _controller([caster2, enemy_caster2, enemy2])
	_seed_for_d3(solo2, 2)
	var plan2 := solo2._plan_member_cast(caster2, caster2)
	assert_bool(plan2.is_empty()).is_false()
	assert_int(int(plan2.get("interference", 0))).is_equal(0)
	assert_bool(bool(plan2.get("interference_open", false))).is_true()
	assert_int(enemy_caster2.casts_current).is_equal(2)   # the human's tokens are THEIRS to spend


func test_aura_respects_the_eighteen_inch_range() -> void:
	# A friendly caster 25" away is OUTSIDE the 18" boost aura — no boost, its tokens untouched.
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)"])
	caster.initialize_caster_points()
	var far_helper := _unit(2, [Vector3(25.0 * IN2M, 0, 0)], "FarAcolyte", ["Caster(3)"])
	far_helper.initialize_caster_points()
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, far_helper, enemy])
	_seed_for_d3(solo, 2)   # a valued damage spell — boost WOULD pay if the helper were in range
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_false()
	assert_bool(float(plan.get("ev", 0.0)) > 0.3).is_true()
	assert_int(int(plan.get("boost", 0))).is_equal(0)
	assert_int(far_helper.casts_current).is_equal(3)


# === The both-AI arena smoke: a Caster faction actually casts ===

func test_both_ai_arena_smoke_casters_actually_cast() -> void:
	# Two graded AI sides, BOTH fielding a High-Elves caster + a line squad, driven through the real
	# alternation loop (the native both-AI driver's core, sans dice tray). Proves end-to-end: the
	# cast phase runs inside real activations, at least one cast is PLANNED with spent tokens, the
	# report carries it for main's tray resolution, and every cast decision is recorded + legal.
	var p1_mage := _unit(1, [Vector3(-10.0 * IN2M, 0, 0)], "P1Mage", ["Caster(2)"])
	p1_mage.initialize_caster_points()
	var p1_line := _unit(1, [Vector3(-8.0 * IN2M, 0, 0.1)], "P1Line")
	var p2_mage := _unit(2, [Vector3(10.0 * IN2M, 0, 0)], "P2Mage", ["Caster(2)"])
	p2_mage.initialize_caster_points()
	var p2_line := _unit(2, [Vector3(8.0 * IN2M, 0, 0.1)], "P2Line")
	var army := _army([p1_mage, p1_line, p2_mage, p2_line])
	var solo: SoloController = auto_free(SoloController.new())
	add_child(solo)
	solo.setup(army, null, null, 1, 2)
	solo.auto_interference = true   # native both-AI: the defending AI auto-resists
	solo.difficulty_seed = 99
	solo.set_difficulty(1, SoloDifficulty.for_grade("kriegsherr", 99))
	solo.set_difficulty(2, SoloDifficulty.for_grade("kriegsherr", 99))
	solo._rng.seed = 99
	var cast_reports := 0
	var tokens_spent := 0
	const ROUNDS := 2
	for round_no in range(1, ROUNDS + 1):
		for u in [p1_mage, p1_line, p2_mage, p2_line]:
			(u as GameUnit).is_activated = false
		army.current_round = round_no
		var side := 1
		var guard := 0
		while guard < 40:
			guard += 1
			var other := 2 if side == 1 else 1
			solo.ai_slot = side
			solo.human_slot = other
			if solo.eligible_ai_units().is_empty():
				solo.ai_slot = other
				solo.human_slot = side
				if solo.eligible_ai_units().is_empty():
					break
			var unit: GameUnit = solo.activate_next_ai_unit()
			if unit != null and solo.last_report.has("casts"):
				for c in solo.last_report["casts"]:
					cast_reports += 1
					var cast := c as Dictionary
					tokens_spent += int(cast.get("tokens_before", 0)) - int(cast.get("tokens_after", 0))
					# LEGALITY: the spend equals the spell's threshold, never more than held.
					assert_int(int(cast.get("tokens_before", 0)) - int(cast.get("tokens_after", 0))) \
						.is_equal(int(cast.get("threshold", 0)))
					assert_int(int(cast.get("tokens_after", 0))).is_greater_equal(0)
					assert_bool((cast.get("targets", []) as Array).is_empty()).is_false()
			side = 2 if side == 1 else 1
		# Round bookkeeping: casters accumulate tokens (capped at 6) like the real round advance.
		for u in [p1_mage, p2_mage]:
			(u as GameUnit).add_round_caster_points()
	assert_int(cast_reports).override_failure_message(
		"no caster ever cast in the both-AI smoke").is_greater(0)
	assert_int(tokens_spent).is_greater(0)
	# Every cast decision carries the official citation and reproducible data.
	var cast_recs := 0
	for rec in solo.decision_log:
		if str((rec as Dictionary).get("kind", "")) == "cast":
			cast_recs += 1
			var data: Dictionary = (rec as Dictionary).get("data", {})
			assert_bool(data.has("d3") and data.has("boost") and data.has("interference") \
				and data.has("p_cast") and data.has("tokens_before")).is_true()
			# Every cast states WHY it took (or left) the boost — the decision log is the AI's
			# explanation seam (an AI policy, not a rule: no battle-log line is owed here).
			assert_str(str(data.get("boost_why", ""))).is_not_empty()
	assert_int(cast_recs).is_greater(0)


func _last_record(solo: SoloController, kind: String) -> Dictionary:
	for i in range(solo.decision_log.size() - 1, -1, -1):
		var rec := solo.decision_log[i] as Dictionary
		if str(rec.get("kind", "")) == kind:
			return rec
	return {}


# === #320 — a HOLDING caster surfaces its reason as a rule note (battle log), not only telemetry ===
# Community playtest 2026-08-05: a full 4-round game with ZERO AI cast lines reads as "the AI
# cannot cast" — whether the truth was "no caster in the list", "no tokens", or "no valid target".
# The hold note makes the three cases distinguishable from a real dead branch in every future log.


func test_holding_caster_with_no_tokens_writes_a_rule_note() -> void:
	var caster := _unit(2, [Vector3.ZERO], "Mage", ["Caster(2)", "Hero", "Tough(3)"])
	caster.initialize_caster_points()
	caster.casts_current = 0   # manually drained — the silent hold path of the community game
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, enemy])
	var report := {"rule_notes": []}
	assert_array(solo._plan_casts(caster, report)).is_empty()
	var texts := PackedStringArray()
	for n in report["rule_notes"]:
		texts.append(str((n as Dictionary).get("text", "")))
	assert_str("\n".join(texts)).contains("Mage holds its spell tokens")
	assert_str("\n".join(texts)).contains("no spell tokens")


func test_holding_caster_without_spell_data_writes_a_rule_note() -> void:
	# A faction with no committed spell map (hold case 2): the note names the manual-casting gap.
	var caster := _unit(2, [Vector3.ZERO], "Shaman", ["Caster(1)", "Hero", "Tough(3)"],
		"gf", "no_such_faction")
	caster.initialize_caster_points()
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, enemy])
	var report := {"rule_notes": []}
	assert_array(solo._plan_casts(caster, report)).is_empty()
	var texts := PackedStringArray()
	for n in report["rule_notes"]:
		texts.append(str((n as Dictionary).get("text", "")))
	assert_str("\n".join(texts)).contains("Shaman holds its spell tokens")
	assert_str("\n".join(texts)).contains("no spell data")


func test_casting_caster_writes_no_hold_note() -> void:
	# Spam guard: a caster that DOES cast must not also claim to hold.
	var caster := _unit(2, [Vector3.ZERO], "Mage", ["Caster(2)", "Hero", "Tough(3)"])
	caster.initialize_caster_points()
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, enemy])
	solo._rng.seed = 42
	var report := {"rule_notes": []}
	assert_array(solo._plan_casts(caster, report)).is_not_empty()
	for n in report["rule_notes"]:
		assert_str(str((n as Dictionary).get("text", ""))).not_contains("holds its spell tokens")


# === CC-10a: the plan carries what the core's cast input needs (the payer lists, the conduit,
#     the foe pools) so the table side can build it without re-planning. Nothing sends them yet. ===

func test_the_plan_carries_the_boost_payers_and_the_foe_pools() -> void:
	# The plan already drew the boost from the helper; it must also RETURN who paid what (in draw
	# order) and the foe slot's eligible interferers — the cast input's `boost_sources` / `pools`.
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)"])
	caster.initialize_caster_points()
	var helper := _unit(2, [Vector3(2.0 * IN2M, 0, 0)], "Acolyte", ["Caster(3)"])
	helper.initialize_caster_points()
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, helper, enemy])
	_seed_for_d3(solo, 2)
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_false()
	var srcs: Array = plan.get("boost_sources", [])
	assert_int(srcs.size()).is_equal(1)
	if srcs.size() == 1:
		assert_bool(srcs[0]["unit"] == helper).is_true()
		assert_int(int(srcs[0]["tokens"])).is_equal(int(plan.get("boost", 0)))
	assert_int(int(plan.get("boost", 0))).is_equal(2)
	assert_array(plan.get("interference_sources", [])).is_empty()
	assert_bool(plan.get("conduit") == null).is_true()
	assert_array(plan.get("conduit_shaken", [])).is_empty()
	var pools: Array = plan.get("pools", [])
	assert_int(pools.size()).is_equal(1)
	if pools.size() == 1:
		assert_int(int((pools[0] as Array)[0])).is_equal(1)
		assert_array((pools[0] as Array)[1]).is_empty()


func test_the_plan_lists_the_foe_pool_that_may_interfere() -> void:
	# Human-vs-AI: the resist choice stays OPEN for the human, so the plan hands the core its pool
	# (the foe slot's casters with tokens, nearest first) instead of spending it.
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)"])
	caster.initialize_caster_points()
	var enemy_caster := _unit(1, [Vector3(6.0 * IN2M, 0, 0)], "Witch", ["Caster(2)"])
	enemy_caster.initialize_caster_points()
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, enemy_caster, enemy])
	_seed_for_d3(solo, 2)
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_false()
	assert_bool(bool(plan.get("interference_open", false))).is_true()
	assert_array(plan.get("interference_sources", [])).is_empty()
	var pools: Array = plan.get("pools", [])
	assert_int(pools.size()).is_equal(1)
	if pools.size() == 1:
		assert_int(int((pools[0] as Array)[0])).is_equal(1)
		var rows: Array = (pools[0] as Array)[1]
		assert_int(rows.size()).is_equal(1)
		if rows.size() == 1:
			assert_bool(rows[0]["unit"] == enemy_caster).is_true()
			assert_int(int(rows[0]["tokens"])).is_equal(2)


func test_the_plan_names_the_conduit_it_cast_through() -> void:
	# The table casts through the first friendly Spell Conduit in army order; the plan must name THAT
	# unit so the core takes the mod from its statics instead of searching itself.
	var caster := _unit(2, [Vector3(0, 0, 0)], "Mage", ["Caster(2)"])
	caster.initialize_caster_points()
	var relay := _unit(2, [Vector3(2.0 * IN2M, 0, 0)], "Relay", ["Spell Conduit"])
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0)], "Spears")
	var solo := _controller([caster, relay, enemy])
	_seed_for_d3(solo, 2)
	var plan := solo._plan_member_cast(caster, caster)
	assert_bool(plan.is_empty()).is_false()
	assert_bool(plan.get("conduit") == relay).is_true()
	assert_array(plan.get("conduit_shaken", [])).is_empty()
	# A Shaken conduit cannot relay: it is named in `conduit_shaken` (the log's line) and no unit.
	relay.is_shaken = true
	caster.casts_current = 2
	_seed_for_d3(solo, 2)
	var plan2 := solo._plan_member_cast(caster, caster)
	assert_bool(plan2.is_empty()).is_false()
	assert_bool(plan2.get("conduit") == null).is_true()
	var shaken: Array = plan2.get("conduit_shaken", [])
	assert_int(shaken.size()).is_equal(1)
	if shaken.size() == 1:
		assert_bool(shaken[0]["unit"] == relay).is_true()


## Real GF Eternal Dynasty list. With one token and no enemy in reach, Spirit Power is
## the only affordable spell. The helper is inside boost range but outside spell range.
func _spirit_cast(grade: String, records: Array, extra: GameUnit = null, text := "") -> Dictionary:
	var caster := _unit(2, [Vector3.ZERO], "Mage", ["Caster(1)"], "gf", "eternal_dynasty")
	var helper := _unit(2, [Vector3(16 * IN2M, 0, 0)], "Helper", ["Caster(1)"])
	caster.initialize_caster_points()
	helper.initialize_caster_points()
	caster.unit_properties["spell_records"] = records
	var units := [caster, helper]
	if extra != null:
		units.append(extra)
	var solo := _controller(units)
	if not text.is_empty():
		solo.army_manager.merge_player_spells({2: [{"name": "Spirit Power", "effect": text}]})
	if not grade.is_empty():
		solo.set_difficulty(2, SoloDifficulty.for_grade(grade))
	var report := solo.execute_intent({"unit": caster, "action": AiDecision.Action.HOLD}, {"rule_notes": []})
	return {"casts": report.get("casts", []), "caster": caster.casts_current, "helper": helper.casts_current,
		"notes": report["rule_notes"]}


func _spirit_record() -> Dictionary:
	return {"spell": "Spirit Power", "hit_mod": 0, "def_mod": 0, "casting_mod": 0, "morale_mod": 0,
		"range_in": 0, "advance_in": 0, "rush_in": 0, "grants_rule": "Flying", "scope": "",
		"beneficiary": "", "duration": "once", "granted_to": ["Mage"]}


func test_graded_casts_hold_both_tokens_when_the_fallback_changes_nothing() -> void:
	for grade in ["nachtmahr", "planner_v0"]:
		var active := _spirit_record()
		var result := _spirit_cast(grade, [active])
		assert_array(result.casts).is_empty()
		assert_int(result.caster).is_equal(1)
		assert_int(result.helper).is_equal(1)
		assert_str(str(result.notes)).contains("already active")
		assert_dict(active).is_equal(_spirit_record())


func test_the_official_cycle_still_casts_and_boosts_spirit_power() -> void:
	var result := _spirit_cast("", [_spirit_record()])
	assert_str(result.casts[0].name).is_equal("Spirit Power")
	assert_int(result.caster).is_zero()
	assert_int(result.helper).is_zero()


func test_a_fresh_ally_or_a_damage_spell_remains_available() -> void:
	var ally := _unit(2, [Vector3(4 * IN2M, 0, 0)], "Warriors")
	var buff := _spirit_cast("planner_v0", [_spirit_record()], ally)
	assert_array(buff.casts[0].targets).is_equal([ally])
	var enemy := _unit(1, [Vector3(4 * IN2M, 0, 0)], "Foe")
	var attack := _spirit_cast("nachtmahr", [_spirit_record()], enemy)
	assert_str(attack.casts[0].name).is_equal("Dragon Breath")
	assert_array(attack.casts[0].targets).is_equal([enemy])


func test_spent_and_changed_effects_can_be_cast_again() -> void:
	for records in [[], [_spirit_record().merged({"used": true})],
			[_spirit_record().merged({"duration": "round"}, true)],
			[_spirit_record().merged({"grants_rule": "Fast"}, true)]]:
		var result := _spirit_cast("planner_v0", records)
		assert_str(result.casts[0].name).is_equal("Spirit Power")
		assert_int(result.caster).is_zero()
		assert_int(result.helper).is_zero()


func test_conflicting_army_text_does_not_override_map_duration() -> void:
	var result := _spirit_cast("planner_v0", [_spirit_record()], null, "Synthetic until the end of the round.")
	assert_array(result.casts).is_empty()
	assert_int(result.caster).is_equal(1)
	assert_int(result.helper).is_equal(1)
	assert_str(str(result.notes)).contains("already active")


func test_a_two_target_spell_keeps_both_fresh_targets() -> void:
	var caster := _unit(2, [Vector3.ZERO], "Mage", ["Caster(2)"], "gf", "blessed_sisters")
	caster.initialize_caster_points()
	var active := _spirit_record().merged({"spell": "Holy Rage", "grants_rule": "Piercing Marksman"}, true)
	caster.unit_properties["spell_records"] = [active]
	var a := _unit(2, [Vector3(3 * IN2M, 0, 0)], "A")
	var b := _unit(2, [Vector3(6 * IN2M, 0, 0)], "B")
	var solo := _controller([caster, a, b])
	solo.set_difficulty(2, SoloDifficulty.for_grade("planner_v0"))
	var report := solo.execute_intent({"unit": caster, "action": AiDecision.Action.HOLD}, {"rule_notes": []})
	assert_str(report.casts[0].name).is_equal("Holy Rage")
	assert_array(report.casts[0].targets).contains_exactly_in_any_order([a, b])




func _payment_board(caster_x := 2) -> Array:
	var caster := _unit(2, [Vector3.ZERO], "Mage", ["Caster(%d)" % caster_x])
	caster.initialize_caster_points()
	var helper := _unit(2, [Vector3(2.0 * IN2M, 0, 0)], "Acolyte", ["Caster(3)"])
	helper.initialize_caster_points()
	var witch := _unit(1, [Vector3(6.0 * IN2M, 0, 0)], "Witch", ["Caster(2)"])
	witch.initialize_caster_points()
	var enemy := _unit(1, [Vector3(8.0 * IN2M, 0, 0), Vector3(8.0 * IN2M, 0, 0.05),
		Vector3(8.0 * IN2M, 0, 0.10)], "Spears")
	return [caster, helper, witch, enemy]
func _payment_request(plan: Dictionary, member: GameUnit, units: Array, before: Dictionary,
		cost: int, threshold: int) -> Dictionary:
	var sources := func(key: String) -> Array:
		var out := []
		for s in plan.get(key, []):
			out.append([(s["unit"] as GameUnit).unit_id, int(s["tokens"])])
		return out
	return {"cost": cost, "spell": str(plan.get("name", "")), "caster": member.unit_id,
		"threshold": threshold, "boost": int(plan.get("boost", 0)), "boost_sources": sources.call("boost_sources"),
		"interference": int(plan.get("interference", 0)), "interference_sources": sources.call("interference_sources"),
		"tokens": units.map(func(u: GameUnit) -> Array: return [u.unit_id, int(before.get(u.unit_id, 0))])}
func _live_payment(plan: Dictionary, member: GameUnit) -> Array:
	var n := int(plan.get("threshold", 0))
	var out := [[member.unit_id, n]] if n > 0 else []
	for key in ["boost_sources", "interference_sources"]:
		for s in plan.get(key, []):
			out.append([(s["unit"] as GameUnit).unit_id, int(s["tokens"])])
	return out
func test_caster_payment_matches_the_live_plan_in_order_and_keeps_pick_and_d3() -> void:
	var units := _payment_board()
	var caster := units[0] as GameUnit
	var solo := _controller(units)
	solo.auto_interference = true
	_seed_for_d3(solo, 2)
	var before := {}
	for u: GameUnit in units:
		before[u.unit_id] = u.casts_current
	var plan := solo._plan_member_cast(caster, caster)
	assert_str(str(plan.get("name", ""))).is_equal("High Tempest")
	assert_array(_live_payment(plan, caster)).is_equal([["Mage", 2], ["Acolyte", 2], ["Witch", 2]])
	assert_int((units[1] as GameUnit).casts_current).is_equal(1)
	var rec := _last_record(solo, "cast")
	assert_int(int((rec.get("data", {}) as Dictionary).get("d3", 0))).is_equal(2)
	var answer: Dictionary = AiEv.core.cast_payment(_payment_request(plan, caster, units, before, 2, 2))
	assert_bool(bool(answer.get("ok", false))).override_failure_message(str(answer)).is_true()
	assert_array(answer.get("debits", [])).is_equal([["Mage", 2], ["Acolyte", 2], ["Witch", 2]])
	assert_str(str(_last_record(solo, "cast").get("chosen", ""))).is_equal("High Tempest")
func test_caster_payment_keeps_a_caster_that_pays_threshold_and_own_boost() -> void:
	var board := _payment_board(3)
	var caster := board[0] as GameUnit
	var units := [caster, board[3]]
	var solo := _controller(units)
	_seed_for_d3(solo, 1)
	var plan := solo._plan_member_cast(caster, caster)
	assert_str(str(plan.get("name", ""))).is_equal("High Tempest")
	assert_array(_live_payment(plan, caster)).is_equal([["Mage", 2], ["Mage", 1]])
	var answer: Dictionary = AiEv.core.cast_payment(
		_payment_request(plan, caster, units, {"Mage": 3, "Spears": 0}, 2, 2))
	assert_bool(bool(answer.get("ok", false))).override_failure_message(str(answer)).is_true()
	assert_array(answer.get("debits", [])).is_equal([["Mage", 2], ["Mage", 1]])
func test_caster_payment_refuses_over_budget_interference_and_a_free_attempt() -> void:
	var units := _payment_board()
	var caster := units[0] as GameUnit
	var solo := _controller(units)
	solo.auto_interference = true
	_seed_for_d3(solo, 2)
	var plan := solo._plan_member_cast(caster, caster)
	var req := _payment_request(plan, caster, units, {"Mage": 2, "Acolyte": 3, "Witch": 2, "Spears": 0}, 2, 2)
	for pair in req.tokens:
		if str(pair[0]) == "Witch":
			pair[1] = 1
	var over: Dictionary = AiEv.core.cast_payment(req)
	assert_bool(bool(over.get("ok", true))).is_false()
	assert_array(over.get("debits", [])).is_empty()
	assert_str(str(over.get("why", ""))).contains("Witch holds 1 token(s) but High Tempest asks 2 of it")
	var free_plan := plan.duplicate()
	free_plan.merge({"boost": 0, "boost_sources": [], "interference": 0, "interference_sources": []}, true)
	const EPOCH_160_CAST_UNDERPAID := 160
	var attempt := _payment_request(free_plan, caster, units, {"Mage": 2, "Spears": 0}, 2, 0)
	attempt.rules_epoch = EPOCH_160_CAST_UNDERPAID - 1
	var earlier: Dictionary = AiEv.core.cast_payment(attempt)
	assert_bool(bool(earlier.get("ok", false))).is_true()
	assert_array(earlier.get("debits", [])).is_empty()
	attempt.rules_epoch = EPOCH_160_CAST_UNDERPAID
	var free: Dictionary = AiEv.core.cast_payment(attempt)
	assert_bool(bool(free.get("ok", true))).is_false()
	assert_str(str(free.get("why", ""))).contains("High Tempest costs 2 token(s) but the plan asks 0")
	attempt.rules_epoch = AiActRecorder.rules_epoch
	var live_free: Dictionary = AiEv.core.cast_payment(attempt)
	assert_bool(bool(live_free.get("ok", true))) \
		.override_failure_message("live epoch (%d) must refuse an underpaid cast" % AiActRecorder.rules_epoch) \
		.is_false()

class PaymentProbe extends NmlCore:
	var answer: Dictionary = {}
	var requests: Array = []
	@warning_ignore("native_method_override")
	func cast_payment(request):
		requests.append(request.duplicate(true))
		return answer
func test_caller_asks_the_core_and_applies_its_payment_debits() -> void:
	var units := _payment_board()
	var caster := units[0] as GameUnit
	var solo := _controller(units)
	solo.auto_interference = true
	_seed_for_d3(solo, 2)
	var probe := PaymentProbe.new()
	probe.answer = {"ok": true, "debits": [["Mage", 2], ["Acolyte", 1], ["Witch", 1]], "why": ""}
	var real := AiEv.core
	AiEv.core = probe
	var plan := solo._plan_member_cast(caster, caster)
	AiEv.core = real
	assert_str(str(plan.get("name", ""))).is_equal("High Tempest")
	assert_array(probe.requests).has_size(1)
	if probe.requests.is_empty():
		return
	var req: Dictionary = probe.requests[0]
	assert_int(int(req.get("cost", 0))).is_equal(2)
	assert_str(str(req.get("spell", ""))).is_equal("High Tempest")
	assert_str(str(req.get("caster", ""))).is_equal("Mage")
	assert_int(int(req.get("threshold", 0))).is_equal(2)
	assert_int(int(req.get("boost", 0))).is_equal(2)
	assert_array(req.get("boost_sources", [])).is_equal([["Acolyte", 2]])
	assert_int(int(req.get("interference", 0))).is_equal(2)
	assert_array(req.get("interference_sources", [])).is_equal([["Witch", 2]])
	assert_array(req.get("tokens", [])).is_equal([["Mage", 2], ["Acolyte", 3], ["Witch", 2]])
	assert_int(int(req.get("rules_epoch", 0))).is_equal(AiActRecorder.rules_epoch)
	assert_int(caster.casts_current).is_zero()
	assert_int((units[1] as GameUnit).casts_current).is_equal(2)
	assert_int((units[2] as GameUnit).casts_current).is_equal(1)
func test_caller_holds_tokens_when_the_core_refuses_the_payment() -> void:
	var units := _payment_board()
	var caster := units[0] as GameUnit
	var solo := _controller(units)
	solo.auto_interference = true
	_seed_for_d3(solo, 2)
	var probe := PaymentProbe.new()
	probe.answer = {"ok": false, "debits": [], "why": "Witch holds 1 token(s) but High Tempest asks 2 of it"}
	var real := AiEv.core
	AiEv.core = probe
	var hold: Array = []
	var plan := solo._plan_member_cast(caster, caster, hold)
	AiEv.core = real
	assert_bool(plan.is_empty()).is_true()
	assert_array(probe.requests).has_size(1)
	assert_int(caster.casts_current).is_equal(2)
	assert_int((units[1] as GameUnit).casts_current).is_equal(3)
	assert_int((units[2] as GameUnit).casts_current).is_equal(2)
	assert_array(hold).is_equal(["cast payment refused: Witch holds 1 token(s) but High Tempest asks 2 of it"])
	var rec := _last_record(solo, "cast_skip")
	assert_str(str(rec.get("why", ""))).is_equal("Witch holds 1 token(s) but High Tempest asks 2 of it")
