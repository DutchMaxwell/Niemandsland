class_name ChargeBandProbe
## Test support: the core's charge band against `target` (`CoreActivation.charge_band_vs`, the door every table charge
## read asks) for a plain charger of the target's own book, on a throwaway army at `round_no`. Models without a node get
## one under `host` (the capture reads positions). Frees what it builds.


static func band(host: Node, target: GameUnit, band_in: float, round_no := 2) -> float:
	return float(answer(host, target, band_in, round_no)["charge_band"])


static func answer(host: Node, target: GameUnit, band_in: float, round_no := 2) -> Dictionary:
	var built: Array[ModelInstance] = []
	var foe := int(target.unit_properties.get("player_id", 2))
	var charger := GameUnit.new()
	charger.unit_id = "probe_charger"
	charger.unit_properties = {"player_id": 1 if foe != 1 else 2, "name": "Charger", "quality": 4, "defense": 4,
		"special_rules": [], "game_system": str(target.unit_properties.get("game_system", "gf")),
		"faction_folder": str(target.unit_properties.get("faction_folder", ""))}
	var cm := ModelInstance.new()
	cm.is_alive = true
	cm.unit = charger
	charger.models.append(cm)
	for u: GameUnit in [charger, target] + Array(target.unit_properties.get("attached_heroes", [])):
		for mi in u.models:
			var m := mi as ModelInstance
			if m.node == null:
				var node := Node3D.new()
				host.add_child(node)
				node.global_position = Vector3(-1.0 if u == charger else 0.0, 0.0, 0.0)
				m.node = node
				built.append(m)
			if m.unit == null:
				m.unit = u
	var army := OPRArmyManager.new()
	army.game_units[charger.unit_id] = charger
	army.game_units[target.unit_id] = target
	army.current_round = round_no
	var sc := SoloController.new()
	host.add_child(sc)
	sc.setup(army, null, null, foe, int(charger.unit_properties["player_id"]))
	var out := CoreActivation.charge_band_vs(sc, charger, target, band_in)
	sc.free()
	army.free()
	for m: ModelInstance in built:
		m.node.free()
		m.node = null
	return out
