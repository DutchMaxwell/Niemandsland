extends GdUnitTestSuite
## The AI's official activation overlay (solo rules p.57: Counter units activate after the section's non-Counter units)
## reads the joined unit's Counter the way the rules core's strike phase does: a living attached hero's Counter weapon
## makes the whole unit a Counter unit (GF / AoF 3.6.1 p.2 Counter). Planted case: a plain host with such a hero.
## The overlay is a 3.5 rule: rules epoch 188 (`EPOCH_188_AI_ACTIVATION_SECTIONS`) ends it, so it plays below 188 only.
## Constructed: bare units, no board.

const IN2M := 0.0254
const SECTIONS_EPOCH := 188

var _epoch_before: int


func before_test() -> void:
	_epoch_before = AiActRecorder.rules_epoch


func after_test() -> void:
	AiActRecorder.rules_epoch = _epoch_before


func _unit(pid: int, uid: String, x_in: float, weapon_rules: Array, rules := []) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = uid
	u.unit_properties = {"player_id": pid, "name": uid, "quality": 4, "defense": 4, "special_rules": rules,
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
	ow.name = "Spear"
	ow.range_value = 0
	ow.attacks = 2
	ow.count = 1
	ow.special_rules.assign(weapon_rules)
	opr.weapons.append(ow)
	u.source_type = "opr"
	u.source_data = opr
	return u


## Two AI units in one table section: a plain one and a plain host joined by a hero with a Counter spear. How often in
## 16 seeds the joined unit is drawn first at `epoch`.
func _joined_first(epoch: int) -> int:
	AiActRecorder.rules_epoch = epoch
	var plain := _unit(2, "Plain", 10.0, [])
	var joined := _unit(2, "Joined", 20.0, [])
	var hero := _unit(2, "Hero", 20.0, ["Counter"], ["Hero"])
	joined.unit_properties["attached_heroes"] = [hero]
	var army: OPRArmyManager = auto_free(OPRArmyManager.new())
	army.game_units = {"Plain": plain, "Joined": joined}
	army.current_round = 1
	var sc: SoloController = auto_free(SoloController.new())
	add_child(sc)
	sc.setup(army, null, null, 1, 2)
	var drawn_joined := 0
	for seed in 16:
		sc._rng.seed = seed
		if sc._select_ai_unit([joined, plain]) == joined:
			drawn_joined += 1
	return drawn_joined


## Below 188 the plain unit always activates first; on a host-only reading the joined unit is drawn about half the time.
func test_a_unit_whose_joined_hero_carries_counter_activates_after_the_plain_one_below_188() -> void:
	var drawn := _joined_first(SECTIONS_EPOCH - 1)
	assert_int(drawn).override_failure_message(
		"the joined unit was drawn first in %d of 16 seeds: its hero's Counter was not read" % drawn).is_equal(0)


## From 188 no book holds a Counter unit back: the joined unit is drawn first in some seeds and the plain one in others.
func test_from_188_a_counter_unit_is_drawn_like_any_other() -> void:
	assert_int(_joined_first(SECTIONS_EPOCH)).is_between(1, 15)
