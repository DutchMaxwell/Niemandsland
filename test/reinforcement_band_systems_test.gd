extends GdUnitTestSuite
## Reinforcement's landing band in every game system that fields the rule. Army books 3.6.1 (gf, gff, aof, aofs; AoF
## Regiments plays the AoF army books): "place a new copy of it fully within 9" of any table edge, over 9" away from
## enemy units". The Skirmish and Regiments rules maps still carried the 3.5 band (12"); the table reads the band from
## the map through the rules core (SoloController.reinforcement_zone_of) for the arrival strip and every player text.

const IN2M := 0.0254
## [system, faction folder] for every map entry of the rule (assets/solo/rules_mechanics_<system>.json).
const CARRIERS := [["gf", "ratmen_clans"], ["gf", "soul_snatcher_cults"], ["gff", "ratmen_clans"],
	["gff", "soul_snatcher_cults"], ["gff", "worker_unions"], ["aof", "ratmen"], ["aof", "volcanic_dwarves"],
	["aofs", "ratmen"], ["aofs", "merchant_unions"], ["aofs", "volcanic_dwarves"], ["aofr", "ratmen"],
	["aofr", "volcanic_dwarves"]]


func _carrier(system: String, faction: String) -> GameUnit:
	var u := GameUnit.new()
	u.unit_id = "%s_%s" % [system, faction]
	u.unit_properties = {"player_id": 1, "name": "Carrier", "game_system": system, "faction_folder": faction,
		"special_rules": ["Reinforcement"]}
	return u


func test_every_system_lands_the_copy_within_9_inches() -> void:
	for c in CARRIERS:
		var u := _carrier(str(c[0]), str(c[1]))
		assert_float(float(SoloController.reinforcement_zone_of(u)["edge_m"]) / IN2M) \
			.override_failure_message("%s %s: the band is not 9 in" % [c[0], c[1]]).is_equal_approx(9.0, 1e-6)
		assert_str(SoloController.reinforcement_zone_text(SoloController.reinforcement_zone_of(u))) \
			.override_failure_message("%s %s: the player text" % [c[0], c[1]]).starts_with("fully within 9\" of a table edge")
