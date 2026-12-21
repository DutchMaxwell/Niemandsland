extends GdUnitTestSuite
## The solo opponent's official activation pick (_select_ai_unit, its ordinary branch), pinned as it plays today: the
## table is split at global x = 0 into two halves, a D6 picks the half (1-3 the -x half), an empty half passes to the
## other, then a die picks the unit. A later rules epoch replaces this with the 3.6 books' three deployment-edge
## sections; every game recorded below that epoch must keep exactly these draws, so the seeded pick, the draws it
## traces and the next face of the stream are frozen here as literals. The fast paths that decide without the official
## pick (one eligible unit, the lookahead grade) draw nothing from the stream.
## Constructed: bare one-model units at fixed x positions (inches), no board; the controller and its seeded stream are
## real.

const IN2M := 0.0254
## Four AI units along the x axis, inches: one in each outer third of a 72" table, two in the middle third on either
## side of x = 0 (the legacy halves split them, three equal sections would not).
const XS_IN := {"OuterNeg": -20.0, "MidNeg": -2.0, "MidPos": 2.0, "OuterPos": 20.0}
const ORDER := ["OuterNeg", "MidNeg", "MidPos", "OuterPos"]
## The pinned seed and what the legacy pick does with it: the D6 shows 4 (the +x half: MidPos, OuterPos), the die 0.
## Seed 1 is the first seed in 1..256 where three sections would pick differently on the same stream (a D3 of 1 picks
## the AI's left third, OuterNeg), so the later epoch's change is visible on exactly this setup.
const SEED := 1
const LEGACY_DEPLOY_SIDE := 4
const LEGACY_SECTION_PICK := 0
const LEGACY_ID := "MidPos"
const NEXT_FACE := 2033395789

## The replay boundary: every game stamped below the sections epoch (188, pending) replays this pick. The suite plays
## at the last stamp below it, so the pins keep holding once the new branch is gated in.
const BELOW_SECTIONS_EPOCH := 187

## The pending rules epoch from which the core's three-section pick plays, and the stream's next face after it at SEED.
const SECTIONS_EPOCH := 188
const SECTIONS_NEXT_FACE := 683407368

var _rng_records: Array = []
var _saved_epoch: int


func before_test() -> void:
	_saved_epoch = AiActRecorder.rules_epoch
	AiActRecorder.rules_epoch = BELOW_SECTIONS_EPOCH


func after_test() -> void:
	AiActRecorder.rules_epoch = _saved_epoch
	SoloController.ai_deploy_edge = ""


func _unit(uid: String, x_in: float) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": 2, "name": uid, "quality": 4, "defense": 4, "special_rules": [],
		"game_system": "gf", "faction_folder": "battle_brothers"}
	var m := ModelInstance.new()
	m.is_alive = true
	m.wounds_current = 1
	m.unit = u
	var n := Node3D.new()
	add_child(n)
	n.global_position = Vector3(x_in * IN2M, 0, 0)
	m.node = n
	u.models.append(m)
	var opr := OPRApiClient.OPRUnit.new()
	var ow := OPRApiClient.OPRWeapon.new()
	ow.name = "Rifle"
	ow.range_value = 24
	ow.attacks = 1
	ow.count = 1
	opr.weapons.append(ow)
	u.source_type = "opr"
	u.source_data = opr
	return u


## A controller with the AI on slot 2 over the four units, tracing on, its rng records collected.
func _controller() -> Array:
	var units := {}
	for uid: String in ORDER:
		units[uid] = _unit(uid, XS_IN[uid])
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = units
	army.current_round = 1
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)
	sc._rng_trace_enabled = true
	_rng_records = []
	sc.decision_sink = func(rec: Dictionary) -> void:
		if str(rec.get("kind", "")) == "rng":
			_rng_records.append([str(rec["tag"]), int(rec["value"])])
	return [sc, ORDER.map(func(uid: String) -> GameUnit: return units[uid])]


func test_seeded_legacy_pick() -> void:
	var made := _controller()
	var sc: SoloController = made[0]
	sc._rng.seed = SEED
	var picked := sc._select_ai_unit(made[1])
	assert_array(_rng_records).override_failure_message("the legacy draws moved: %s" % [_rng_records]) \
		.is_equal([["deploy_side", LEGACY_DEPLOY_SIDE], ["section_pick", LEGACY_SECTION_PICK]])
	assert_str(picked.unit_id).override_failure_message("the legacy pick moved").is_equal(LEGACY_ID)
	assert_int(sc._rng.randi()).override_failure_message("the stream after the pick moved").is_equal(NEXT_FACE)


## One eligible unit: returned above every draw, the stream untouched.
func test_one_eligible_unit_draws_nothing() -> void:
	var made := _controller()
	var sc: SoloController = made[0]
	sc._rng.seed = SEED
	var state := sc._rng.state
	var only: GameUnit = made[1][1]
	assert_object(sc._select_ai_unit([only])).is_same(only)
	assert_int(sc._rng.state).override_failure_message("a one-unit pool drew from the stream: %s" % [
		_rng_records]).is_equal(state)
	assert_array(_rng_records).is_empty()


## The lookahead grade decides by its activation values (its own seeded noise), not by the official pick: the stream
## is untouched.
func test_the_lookahead_grade_draws_nothing() -> void:
	var made := _controller()
	var sc: SoloController = made[0]
	sc.set_difficulty(2, SoloDifficulty.for_grade("nachtmahr"))
	sc._rng.seed = SEED
	var state := sc._rng.state
	sc._select_ai_unit(made[1])
	assert_int(sc._rng.state).override_failure_message("the lookahead pick drew from the stream: %s" % [
		_rng_records]).is_equal(state)
	assert_array(_rng_records.filter(func(r: Array) -> bool: return r[0] in ["deploy_side", "section_pick"])).is_empty()


## From the sections epoch the same seed plays the 3.6 books' pick (the rules core's): the D3 shows 1, the AI's left
## third as it faces the table from +z (the -x third: OuterNeg alone), the die over one unit shows 0, and the battle
## log names the rule. Same draws as before (a D3 and a die), so the stream moves on to the next face of that order.
func test_the_sections_epoch_picks_by_a_d3_section() -> void:
	var made := _controller()
	var sc: SoloController = made[0]
	var lines: Array = []
	sc.activation_log = func(line: String) -> void: lines.append(line)
	SoloController.ai_deploy_edge = "pos_z"
	AiActRecorder.rules_epoch = SECTIONS_EPOCH
	sc._rng.seed = SEED
	var picked := sc._select_ai_unit(made[1])
	assert_array(_rng_records).override_failure_message("the section draws: %s" % [_rng_records]) \
		.is_equal([["deploy_side", 1], ["section_pick", 0]])
	assert_str(picked.unit_id).override_failure_message("the D3 section pick").is_equal("OuterNeg")
	assert_int(sc._rng.randi()).override_failure_message("the stream after the pick").is_equal(SECTIONS_NEXT_FACE)
	assert_array(lines).override_failure_message("the pick wrote no battle-log line: %s" % [lines]).has_size(1)
	assert_str(str(lines[0]) if not lines.is_empty() else "").is_equal(
		"Activation Order: D3 rolls section 1 of 3 along NACHTMAHR's table edge (1/2/1 eligible); the die picks OuterNeg")
	assert_str(str(lines[0]) if not lines.is_empty() else "").override_failure_message("an internal edge id reached the " +
		"battle log").not_contains("pos_z")
