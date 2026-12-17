extends GdUnitTestSuite
## Limited (GF / AoF 3.6.1 core rules p. 2, Special Rules: "Limited: May only be used once per game.")
## The once-per-game spend is a rules-core fact: the unit's ledger (`unit_properties["limited_used"]`,
## the list the core resolves with) is the only record, and every table caller asks the core whether
## a Limited profile is spent and what the ledger reads after a spend. The AI's choices (which
## profiles to price) stay in GDScript and read the same answer.


## A probe core: answers the Limited questions with planted values and records every request.
class LimitedProbe extends NmlCore:
	var spent_answer := false
	var spend_answer: PackedStringArray = PackedStringArray()
	var asked: Array = []
	@warning_ignore("native_method_override")
	func limited_spent(limited, ledger, weapon_name):
		asked.append(["spent", limited, Array(ledger), weapon_name])
		return spent_answer
	@warning_ignore("native_method_override")
	func limited_spend(ledger, weapon_name):
		asked.append(["spend", Array(ledger), weapon_name])
		return spend_answer


var _real_core: Object


func before_test() -> void:
	_real_core = AiEv.core


func after_test() -> void:
	AiEv.core = _real_core   # statics leak across gdUnit tests


func _unit(unit_id: String) -> GameUnit:
	var u: GameUnit = auto_free(GameUnit.new())
	u.unit_id = unit_id
	u.unit_properties = {"player_id": 2, "name": unit_id, "quality": 4, "defense": 4, "special_rules": []}
	var mi := ModelInstance.new()
	mi.is_alive = true
	u.models.append(mi)
	return u


func _controller() -> SoloController:
	return auto_free(SoloController.new())


## The core is the authority: a planted "spent" answer on an EMPTY ledger is what the table obeys,
## both in the plain question and in the shared pre-filter of the dice path and the EV.
func test_the_table_asks_the_core_whether_a_limited_weapon_is_spent() -> void:
	var sc := _controller()
	var u := _unit("rocketeer")
	var rocket := {"name": "Rocket", "attacks": 1, "limited": true}
	var rifle := {"name": "Rifle", "attacks": 10, "limited": false}
	var probe := LimitedProbe.new()
	probe.spent_answer = true
	AiEv.core = probe
	var spent := sc.is_limited_used(u, rocket)
	var left := sc.filter_limited(u, [rocket, rifle])
	AiEv.core = _real_core
	assert_bool(spent).override_failure_message("is_limited_used must return the core's answer").is_true()
	assert_int(left.size()).override_failure_message("filter_limited must drop what the core calls spent").is_equal(1)
	assert_array(probe.asked).contains([["spent", true, [], "Rocket"]])


## The spend writes the ledger the core returns, nothing of its own.
func test_a_spend_writes_the_ledger_the_core_returns() -> void:
	var sc := _controller()
	var u := _unit("rocketeer")
	var probe := LimitedProbe.new()
	probe.spend_answer = PackedStringArray(["Rocket", "Planted"])
	AiEv.core = probe
	sc.mark_limited_used(u, {"name": "Rocket", "limited": true})
	AiEv.core = _real_core
	assert_array(probe.asked).contains([["spend", [], "Rocket"]])
	assert_array(u.unit_properties.get("limited_used", [])) \
		.override_failure_message("mark_limited_used must store the core's ledger").is_equal(["Rocket", "Planted"])


## Planted disagreement: the ledger the core resolves with no longer names the weapon (a peer's
## authoritative state replaced it), but a table-side session record still does. The table must
## read the same ledger as the core, or the AI prices a volley the core would roll differently.
func test_the_table_and_the_core_read_one_ledger() -> void:
	var sc := _controller()
	var u := _unit("rocketeer")
	var rocket := {"name": "Rocket", "limited": true}
	sc.mark_limited_used(u, rocket)
	assert_array(u.unit_properties.get("limited_used", [])).is_equal(["Rocket"])
	u.unit_properties["limited_used"] = []
	assert_bool(sc.is_limited_used(u, rocket)) \
		.override_failure_message("the core's ledger is empty, so the weapon is not spent; a second record disagreed") \
		.is_false()


## A spent name leaves the ledger as it is; a second weapon is appended in spend order.
func test_the_real_core_keeps_the_ledger_in_spend_order() -> void:
	var sc := _controller()
	var u := _unit("rocketeer")
	sc.mark_limited_used(u, {"name": "Rocket", "limited": true})
	sc.mark_limited_used(u, {"name": "Rocket", "limited": true})
	sc.mark_limited_used(u, {"name": "Torpedo", "limited": true})
	assert_array(u.unit_properties.get("limited_used", [])).is_equal(["Rocket", "Torpedo"])
	assert_bool(sc.is_limited_used(u, {"name": "Torpedo", "limited": true})).is_true()
	assert_bool(sc.is_limited_used(u, {"name": "Rifle", "limited": false})).is_false()


## The Counter check (a unit that cannot strike back never Counters first) reads the same answer.
func test_strikes_back_asks_the_core_about_a_limited_melee_weapon() -> void:
	var u := _unit("defender")
	u.source_type = "opr"
	var data := OPRApiClient.OPRUnit.new()
	var w := OPRApiClient.OPRWeapon.new()
	w.name = "Blade"
	w.range_value = 0
	w.attacks = 1
	w.special_rules.assign(["Limited"])
	var ws: Array[OPRApiClient.OPRWeapon] = [w]
	data.weapons = ws
	u.source_data = data
	assert_bool(SoloController.strikes_back_at_all(u)).is_true()
	var probe := LimitedProbe.new()
	probe.spent_answer = true
	AiEv.core = probe
	var strikes := SoloController.strikes_back_at_all(u)
	AiEv.core = _real_core
	assert_bool(strikes).override_failure_message("strikes_back_at_all must ask the core").is_false()
