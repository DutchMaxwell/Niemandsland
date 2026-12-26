extends GdUnitTestSuite
## D7 (D4) — the Reinforcement judge door (`NmlCore.reinforcement_refusal`, core `deployment::reinforcement_refusal`) and the
## Ambush Re-Deployment return door (`NmlCore.ambush_redeploy_return_round`) against FROZEN copies of the table's own code
## (solo_controller.gd `reinforcement_refusal` with `reinforcement_chain` and `has_exact_rule`; `ambush_redeploy_withdraw`'s
## `round_no + 1` behind `ambush_redeploy_allowed`; origin/main 92cbeadbf). The witness outlives the table code.
## Army books 3.6, Reinforcement: when a unit whose models all carry the rule is Shaken or wiped out, you may take
## it off the table as destroyed and place a fresh copy wholly within 9" of any table edge, over 9" from enemy units, at
## the next round's start once Ambushers are down; the rule does not pass to the new copy.
## Ambush Re-Deployment: once per game, when a unit whose models all carry the rule finishes its activation, you may
## take it off the table there and then and deploy it like Ambush at the start of the next round.

const OWN := [[], ["Reinforcement"], ["Reinforcement Aura"], [" Reinforcement "], ["Fearless", "Reinforcement"],
	[{"name": "Reinforcement"}], [{"name": "Fearless"}]]
const HEROES := [[], [["Reinforcement"]], [["Hero"]], [["Reinforcement"], ["Hero", "Reinforcement Aura"]],
	[[{"name": "Reinforcement"}]]]
const REDEPLOY := "Ambush Re-Deployment"

var _core: Object


func before_test() -> void:
	_core = ClassDB.instantiate("NmlCore") if ClassDB.class_exists("NmlCore") else null


func _unit(name: String, rules: Array, alive: bool) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = name
	u.unit_properties = {"player_id": 1, "name": name, "quality": 4, "defense": 4, "special_rules": rules.duplicate(),
		"game_system": "gf", "faction_folder": "elven_jesters"}
	var m := ModelInstance.new()
	m.is_alive = alive
	u.models.append(m)
	return u


## FROZEN copy of `SoloController.has_exact_rule`.
static func _exact(unit: GameUnit, rule_name: String) -> bool:
	for r in unit.get_special_rules():
		var n := str(r) if r is String else str((r as Dictionary).get("name", ""))
		if n.strip_edges() == rule_name:
			return true
	return false


## FROZEN copy of `SoloController.unit_gone`: at 199 a living joined Hero keeps the carrier on the table.
static func _frozen_gone(unit: GameUnit, epoch: int) -> bool:
	if epoch < AiActRecorder.EPOCH_199_MARK_GRANTS:
		return unit.get_alive_count() <= 0
	for m in unit.models:
		if m != null and m.is_alive:
			return false
	for h in unit.get_attached_heroes():
		var g := h as GameUnit
		if g != null and g != unit:
			for m in g.models:
				if m != null and m.is_alive:
					return false
	return unit.get_alive_count() <= 0


## FROZEN copy of `SoloController.reinforcement_refusal` (its `reinforcement_chain` inlined).
static func _frozen_refusal(unit: GameUnit, epoch: int) -> String:
	if not _exact(unit, "Reinforcement"):
		return "%s does not have Reinforcement" % unit.get_name()
	for h in unit.get_attached_heroes():
		var m := h as GameUnit
		if m != null and m != unit and not _exact(m, "Reinforcement"):
			return "%s is joined to %s, who does not have Reinforcement — \"all models have this rule\" is not met" % [
				unit.get_name(), m.get_name()]
	if int(unit.unit_properties.get("reinforcement_due_round", -1)) > 0:
		return "%s already left the table — its copy is on the way" % unit.get_name()
	if bool(unit.unit_properties.get("reinforcement_spent", false)):
		return "%s has already used Reinforcement" % unit.get_name()
	if not unit.is_shaken and not _frozen_gone(unit, epoch):
		return "%s is neither Shaken nor destroyed" % unit.get_name()
	return ""


func test_the_reinforcement_door_words_the_table_reason_for_every_case() -> void:
	assert_bool(_core != null and _core.has_method("reinforcement_refusal")) \
		.override_failure_message("NmlCore.reinforcement_refusal is missing").is_true()
	var cases := 0
	var diffs: Array = []
	var seen := {}
	for own: Array in OWN:
		for heroes: Array in HEROES:
			for due in [-1, 0, 2]:
				for flags in range(8):
					var u := _unit("Carrier", own, flags & 4 == 0)
					u.is_shaken = flags & 1 != 0
					u.unit_properties["reinforcement_spent"] = flags & 2 != 0
					u.unit_properties["reinforcement_due_round"] = due
					var joined: Array = []
					for i in heroes.size():
						joined.append(_unit("Hero%d" % i, heroes[i], true))
					u.unit_properties["attached_heroes"] = joined
					cases += 1
					var want := _frozen_refusal(u, AiActRecorder.rules_epoch)
					var got := SoloController.reinforcement_refusal(u)
					seen[want.get_slice(" ", 1) + " " + want.get_slice(" ", 2)] = true
					if got != want:
						diffs.append("%s %s due=%d flags=%d: table '%s' door '%s'" % [str(own), str(heroes), due, flags, want, got])
	print("REINFORCEMENT JUDGE SWEEP: %d cases, %d diffs, reasons %s" % [cases, diffs.size(), str(seen.keys())])
	# The sweep must be able to fail: every reason (and the "may fire" answer) is in it.
	assert_int(seen.size()).override_failure_message("reasons seen: %s" % str(seen.keys())).is_equal(6)
	assert_int(diffs.size()).override_failure_message("\n".join(diffs.slice(0, 20))).is_equal(0)


## A roster's rule list can be a typed Array[String] (CI 10.12.: the door refused the conversion, a script error in
## every e2e Reinforcement path). RED: hand the door the typed list as it is.
func test_typed_rule_lists_reach_the_door() -> void:
	var own: Array[String] = ["Tough(1)", "Reinforcement"]
	var plain: Array[String] = ["Hero"]
	var u := _unit("Carrier", [], false)
	u.unit_properties["special_rules"] = own
	u.unit_properties["attached_heroes"] = [_unit("Hero0", [], true)]
	u.unit_properties["attached_heroes"][0].unit_properties["special_rules"] = plain
	assert_str(SoloController.reinforcement_refusal(u)).is_equal(_frozen_refusal(u, AiActRecorder.rules_epoch))
	assert_str(SoloController.reinforcement_refusal(u)).contains("who does not have Reinforcement")
	u.unit_properties["attached_heroes"] = []
	assert_str(SoloController.reinforcement_refusal(u)).is_equal("")


## Point 11: a carrier whose own models are gone but whose joined Hero lives is gone below 199, not from 199.
func test_reinforcement_carrier_with_a_living_joined_hero_at_each_epoch() -> void:
	var before := AiActRecorder.rules_epoch
	var u := _unit("Carrier", ["Reinforcement"], false)
	u.unit_properties["attached_heroes"] = [_unit("Hero", ["Hero", "Reinforcement"], true)]
	AiActRecorder.rules_epoch = 198
	assert_str(SoloController.reinforcement_refusal(u)).is_equal("")
	AiActRecorder.rules_epoch = AiActRecorder.EPOCH_199_MARK_GRANTS
	assert_str(SoloController.reinforcement_refusal(u)).contains("neither Shaken nor destroyed")
	assert_str(SoloController.reinforcement_refusal(u)).is_equal(_frozen_refusal(u, AiActRecorder.rules_epoch))
	AiActRecorder.rules_epoch = before


func test_the_redeploy_door_returns_the_table_round_for_every_case() -> void:
	assert_bool(_core != null and _core.has_method("ambush_redeploy_return_round")) \
		.override_failure_message("NmlCore.ambush_redeploy_return_round is missing").is_true()
	var cases := 0
	var diffs: Array = []
	var allowed := 0
	for own: Array in [[REDEPLOY], ["Ambush"], []]:
		for hero: Array in [[], [REDEPLOY], ["Hero"]]:
			for flags in range(8):
				var u := _unit("Jesters", own, flags & 4 == 0)
				u.unit_properties["ambush_redeploy_used"] = flags & 1 != 0
				u.unit_properties["ambush_reserve"] = flags & 2 != 0
				if not hero.is_empty():
					u.unit_properties["attached_heroes"] = [_unit("Hero", hero, true)]
				for round_no in [1, 3]:
					cases += 1
					var query := SoloController._ambush_redeploy_query(u)
					var want: int = round_no + 1 if bool(_core.callv("may_ambush_redeploy", query)) else 0
					var got := int(_core.callv("ambush_redeploy_return_round", query + [round_no]))
					allowed += 1 if want > 0 else 0
					if got != want:
						diffs.append("%s %s flags=%d round %d: table %d door %d" % [str(own), str(hero), flags, round_no, want, got])
	print("REDEPLOY RETURN SWEEP: %d cases, %d allowed, %d diffs" % [cases, allowed, diffs.size()])
	assert_int(allowed).is_greater(0)
	assert_int(allowed).is_less(cases)
	assert_int(diffs.size()).override_failure_message("\n".join(diffs.slice(0, 20))).is_equal(0)


func test_the_withdrawal_applies_the_door_round() -> void:
	var sc: SoloController = auto_free(SoloController.new())
	var u := _unit("Jesters", [REDEPLOY], true)
	assert_int(sc.ambush_redeploy_withdraw(u, 2)).is_equal(3)
	assert_bool(bool(u.unit_properties["ambush_redeploy_used"])).is_true()
	assert_int(int(u.unit_properties["ambush_return_round"])).is_equal(3)
	assert_int(sc.ambush_redeploy_withdraw(u, 3)).override_failure_message("once per game").is_equal(0)
