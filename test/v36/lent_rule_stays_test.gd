extends GdUnitTestSuite
## A spell lends a unit Shielded or Fortified once (Power Field, Jackals; Dark Shielding, Havoc Warriors; GF/AoF 3.6.1: "next
## time the effect would apply"). The unit's own volley changes neither, so the spell stays; the enemy's volley uses it up.
## Real: the main scene, the card's Activate, the table's cast, both players' shots, the shipped spell entries.
## RED before: the unit's own volley said `"Power Field" on Seer is consumed`, and the enemy met it without the rule.

var _t: SkirmishTable


func after_test() -> void:
	if _t != null:
		_t.teardown()
	_t = null


func test_the_own_volley_keeps_the_rule_and_the_enemy_volley_uses_it_up(seat: String, sys: String, book: String, spell: String,
		rule: String, test_parameters := [["H", "gf", "jackals", "Power Field", "Shielded"], ["H", "aof", "havoc_warriors", "Dark Shielding", "Fortified"],
		["S", "gff", "jackals", "Power Field", "Shielded"], ["O", "aofs", "havoc_warriors", "Dark Shielding", "Fortified"]]) -> void:
	_t = await SkirmishTable.boot(self, seat)
	var rifle := {"name": "Rifle", "range_in": 24, "attacks": 6, "count": 1, "rules": ["AP(1)"]}
	var foe := _t.unit(sys, 2, "Guard", 5, 1, 12.0, 0.0, rifle)
	var seer := _t.unit(sys, 1, "Seer", 1, 9, 0.0, 0.0, rifle, ["Caster(2)"])
	seer.unit_properties["faction_folder"] = book
	seer.casts_current = 2   # the spell's cost: no token left, so no boost question
	assert_bool(await _t.start(seer)).is_true()
	_t.main.seed_tray_rng(1)
	await SoloHarness.cast(_t.main, seer, SpellsRegistry.entry_for(sys, book, spell), [seer])
	await _t.shoot(seer, foe)
	var used := "\"%s\" on Seer is consumed" % spell
	# In solo the computer answers at once: its volley is after the line that ends the unit's own activation.
	var said := "\n".join(_t.lines).get_slice("\nSeer activated", 0)
	assert_str(said).override_failure_message("the spell:\n" + said).contains("grants " + rule)
	assert_str(said).override_failure_message("the own shot:\n" + said).contains("Seer fires at Guard")
	assert_str(said).override_failure_message("the own shot keeps it:\n" + said).not_contains(used)
	if seat != "H":
		return
	await _t.end(seer)
	_t.lines.clear()
	assert_bool(await _t.start(foe)).is_true()
	await _t.shoot(foe, seer)
	said = "\n".join(_t.lines)
	assert_str(said).override_failure_message("the enemy's shot meets the rule:\n" + said).contains(rule)
	assert_str(said).override_failure_message("the enemy's shot uses it up:\n" + said).contains(used)
