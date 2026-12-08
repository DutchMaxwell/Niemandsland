extends GdUnitTestSuite
## NML-1073 M5 BUG-3 — the JOINED-HERO FOLD knob (`hero_fold`, default OFF).
##
## The shipped planner imagines an army with MORE activations than it has: a
## joined hero gets its own turn in every playout (ai_planner.gd:27/:131/:645,
## battle_sim.gd resolve moves `su["positions"]` alone), while the real table
## refuses it — `SoloController.can_activate` (solo_controller.gd:405-419) ends
## on `not u.is_attached()`. With the knob ON the imagination mirrors the table
## in the same four places the Rust `Seams::hero_attach` does: the pool refuses
## the hero (state.rs:414), the host's move carries it (sim.rs:940), the
## host's activation spends it (sim.rs:1122) and a landed charge's ENGAGE test
## measures both sides WITH their heroes (sim.rs:297, NML-1129).
##
## The pool, activation and engage halves of the fold are the core's (core-py test_hero_attach_activation.py, nml-core
## src/tests/sim/mod.rs); this file keeps the capture, the presets, the env door and the header stamps.
## Fixture recipe mirrors test/battle_sim_resolve_test.gd; the knob reset mirrors
## test/battle_sim_cast_phase_test.gd (BattleSim.new().set("_hero_fold_env", -1)).

const IN2M := 0.0254


func before_test() -> void:
	BattleSim.hero_fold = false
	OS.set_environment("NML_HERO_FOLD", "")
	BattleSim.new().set("_hero_fold_env", -1)


func after_test() -> void:
	BattleSim.hero_fold = false
	OS.set_environment("NML_HERO_FOLD", "")
	BattleSim.new().set("_hero_fold_env", -1)


func _unit(pid: int, uid: String, xs: Array) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4,
		"special_rules": []}
	for x in xs:
		var m := ModelInstance.new()
		m.is_alive = true
		m.wounds_current = 1
		m.wounds_max = 1
		m.unit = u
		var n := Node3D.new()
		add_child(n)
		n.global_position = Vector3(float(x) * IN2M, 0, 0)
		m.node = n
		u.models.append(m)
	return u


## Host (2 models) + a HERO joined to it + one far-off enemy, so nothing the
## fold does can be confused with the 1" spacing clamp.
func _state() -> Dictionary:
	var host := _unit(2, "Host", [0.0, 1.0])
	var hero := _unit(2, "Hero", [0.5])
	var foe := _unit(1, "Foe", [40.0])
	host.unit_properties["attached_heroes"] = [hero]
	hero.unit_properties["attached_to"] = host
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"Host": host, "Hero": hero, "Foe": foe}
	return BattleSim.capture(army)


# === the capture and the knob doors ========================================================

## The capture carries the attachment either way — the knob decides what the
## pool does with it, not whether the planner can see it.
func test_the_capture_carries_the_attachment() -> void:
	var state := _state()
	assert_str(str((state["units"]["Hero"] as Dictionary)["attached_to"])).is_equal("Host")
	assert_array((state["units"]["Host"] as Dictionary)["attached"]).contains(["Hero"])


## The preset door: planner_v0_herofold is planner_v0 plus the fold. NML-1073 M5
## (maintainer 27.08., "an der Realität halten"): plain planner_v0 now carries the
## fold ON by default too — not worse on 298 pairs (four-arm A/B).
func test_the_preset_carries_the_knob() -> void:
	assert_bool(SoloDifficulty.for_grade("planner_v0_herofold").hero_fold).is_true()
	assert_bool(SoloDifficulty.for_grade("planner_v0_herofold").planner).is_true()
	assert_bool(SoloDifficulty.for_grade("planner_v0").hero_fold).is_true()


## THE FOUR A/B ARMS. `arena_match.gd` FATALs on a grade that is not in PRESETS (the
## label-bug guard), and `for_grade` silently falls back to nachtmahr for an unknown name —
## so a typo'd arm would play the wrong AI under the right label. Pin all four by name.
## NML-1073 M5 (maintainer 27.08.): the promotion flip made plain planner_v0 resolve like
## planner_v0_both (both knobs on) — the three ARM presets below keep their own explicit,
## unchanged combinations for future A/Bs.
func test_all_four_ab_arms_resolve_with_the_expected_flags() -> void:
	for row in [["planner_v0", true, true], ["planner_v0_herofold", false, true],
			["planner_v0_pool1", true, false], ["planner_v0_both", true, true]]:
		var name: String = row[0]
		assert_bool(SoloDifficulty.PRESETS.has(name)) \
			.override_failure_message("arena_match would FATAL on grade '%s'" % name).is_true()
		var d := SoloDifficulty.for_grade(name)
		assert_str(d.grade_name).is_equal(name)          # no silent nachtmahr fallback
		assert_bool(d.planner).is_true()
		assert_bool(d.pool1_rollout).is_equal(bool(row[1]))
		assert_bool(d.hero_fold).is_equal(bool(row[2]))


## THE SHIPPED-GRADE PAIR: nachtmahr_herofold is nachtmahr plus the fold, nothing else — the
## tree-vs-tree A/B the maintainer wants BEFORE any default flip, since ALBTRAUM lookahead
## also runs on BattleSim.
func test_the_nachtmahr_herofold_preset_pairs_with_nachtmahr() -> void:
	assert_bool(SoloDifficulty.PRESETS.has("nachtmahr_herofold")).is_true()
	var d := SoloDifficulty.for_grade("nachtmahr_herofold")
	assert_str(d.grade_name).is_equal("nachtmahr_herofold")   # no silent nachtmahr fallback
	assert_bool(d.planner).is_false()
	assert_bool(d.hero_fold).is_true()
	var paired: Dictionary = (SoloDifficulty.PRESETS["nachtmahr_herofold"] as Dictionary).duplicate()
	paired.erase("hero_fold")
	assert_dict(paired).is_equal(SoloDifficulty.PRESETS["nachtmahr"])


## The env door (headless runs): NML_HERO_FOLD=1 pins the fold process-wide.
func test_the_env_seam_turns_the_fold_on() -> void:
	assert_bool(BattleSim.hero_fold_enabled()).is_false()
	OS.set_environment("NML_HERO_FOLD", "1")
	BattleSim.new().set("_hero_fold_env", -1)
	assert_bool(BattleSim.hero_fold_enabled()).is_true()


## The HEADER door: the Rust seam reads `Seams::hero_attach` out of this key
## (nml-core-godot/src/plain.rs knobs_of), so an NML_CORE=1 game folds with us.
func test_the_header_stamps_hero_attach_for_the_rust_seam() -> void:
	var state := _state()
	var knobs_off: Dictionary = AiActRecorder._header_line(state, Callable())["knobs"]
	assert_bool(bool(knobs_off["hero_attach"])).is_false()
	BattleSim.hero_fold = true
	var knobs_on: Dictionary = AiActRecorder._header_line(state, Callable())["knobs"]
	assert_bool(bool(knobs_on["hero_attach"])).is_true()


## NML-1129 — the ENGAGE half rides the same reading, and the header says so: the Rust twin's
## `engage_fold` (core/nml-core/src/acts.rs:100) is a RED switch that defaults ON, so a corpus
## recorded with the fold OFF must stamp it off or a replay would fold where the table did not.
## `cond_ap` is the constant `true`: since #448 the table's resolution counts conditional AP and
## there is no switch — the key dates the corpus, nothing more (NML-1130).
func test_the_header_stamps_the_engage_fold_and_cond_ap() -> void:
	var state := _state()
	var knobs_off: Dictionary = AiActRecorder._header_line(state, Callable())["knobs"]
	assert_bool(bool(knobs_off["engage_fold"])).is_false()
	assert_bool(bool(knobs_off["cond_ap"])).is_true()
	BattleSim.hero_fold = true
	var knobs_on: Dictionary = AiActRecorder._header_line(state, Callable())["knobs"]
	assert_bool(bool(knobs_on["engage_fold"])).is_true()
	assert_bool(bool(knobs_on["cond_ap"])).is_true()
	# ADDITIVE ONLY: every key the header carried before these two is still there.
	for k in ["top_k", "playout_margin", "playout_rich", "seam_cast",
			"seam_spacing", "hero_attach", "dice"]:
		assert_bool(knobs_on.has(k)) \
			.override_failure_message("header knob '%s' vanished" % k).is_true()


## Tray census side finding (03.10.): the table ALWAYS rolls the p.10 morale test after a
## non-charge activation's dangerous-terrain losses (main.gd:1092-1098), and the Rust twin runs
## it only when this header's `dangerous_end_morale` says so (an absent key reads OFF,
## core/nml-core/src/acts.rs) — so the in-game Rust planner predicted a game without the test.
## The constant `true`: the table has no switch. A corpus recorded before the key replays as it did.
func test_the_header_stamps_the_dangerous_end_morale_the_table_always_rolls() -> void:
	var knobs: Dictionary = AiActRecorder._header_line(_state(), Callable())["knobs"]
	assert_bool(bool(knobs.get("dangerous_end_morale", false))) \
		.override_failure_message("the Rust planner skips the p.10 test the table rolls").is_true()


## The planner's root menu drops a move whose landing the core's move door would refuse, when this header's `legal_roots`
## says so (an absent key reads OFF, core/nml-core/src/acts.rs). The constant `true`: without it the planner picks moves
## the table can only hold ("the rules core refused the move").
func test_the_header_stamps_legal_roots() -> void:
	var knobs: Dictionary = AiActRecorder._header_line(_state(), Callable())["knobs"]
	assert_bool(bool(knobs.get("legal_roots", false))) \
		.override_failure_message("the planner would pick moves the move door refuses").is_true()


## route_root (#1480): the in-game Rust planner always routes its ROOT advance/rush per model around terrain, the
## way this table walks it; that is the core's own search now, so the header no longer stamps the key.
func test_the_header_no_longer_stamps_route_root() -> void:
	var knobs: Dictionary = AiActRecorder._header_line(_state(), Callable())["knobs"]
	assert_bool(knobs.has("route_root")).override_failure_message("route_root is the core's own search now").is_false()
