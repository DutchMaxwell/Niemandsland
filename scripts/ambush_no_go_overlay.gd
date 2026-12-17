class_name AmbushNoGoOverlay
extends RefCounted
## The Ambush no-go areas while the local player places a reserve unit (deploy-zone-overlays): around every enemy unit
## the rules core names as casting an arrival ring (`NmlCore.arrival_projection`), a contour at the larger of the pool's
## own arrival ring (`NmlCore.arrival_rings` ring_m: Ambush 9", Infiltrate 3", an alias's own) and that unit's Repel
## Ambushers ring (repel_m), measured from the true base edge - the edge the arrival warning measures
## (`CoreActivation.melee_gap_in`). The Ambush prompt draws it for its own side only (solo, hotseat seat, online
## owner) and the table unlock clears it. Display only: it changes no warning. GF / AoF Core Rules v3.6.1 p.2, Ambush.

const TerrainOverlayScript := preload("res://scripts/terrain_overlay.gd")


## Draw the no-go areas for an arrival from `pool` against `controller.ai_slot`'s units (the prompt points the slots at
## the arriving side). Returns the own ring drawn, metres; 0 = nothing drawn (no core answer, an empty pool).
static func show(overlay: Node, controller: SoloController, pool: Array) -> float:
	if overlay == null or controller == null or not overlay.has_method("show_ambush_no_go"):
		return 0.0
	var own_m := 0.0
	for u in pool:
		var rings: Dictionary = SoloController.arrival_rings_of(u as GameUnit)
		if not rings.has("ring_m"):
			push_error("Ambush no-go: the rules core gave no arrival ring for %s - nothing drawn" % (u as GameUnit).get_name())
			clear(overlay)
			return 0.0
		own_m = maxf(own_m, float(rings["ring_m"]))
	if own_m <= 0.0:
		clear(overlay)
		return 0.0
	var contours: Array = []
	for e in controller.arrival_projection_of(controller.ai_slot)["enemy_units"]:
		var eu := e as GameUnit
		var ring_m := maxf(own_m, float(SoloController.arrival_rings_of(eu).get("repel_m", 0.0)))
		for m in eu.get_alive_models():
			var shape := SeparationChecker.shape_for_model(m as ModelInstance)
			if shape != null:
				contours.append(TerrainOverlayScript.exclusion_contour_for_shape(shape, ring_m))
	overlay.show_ambush_no_go(contours)
	return own_m


static func clear(overlay: Node) -> void:
	if overlay != null and overlay.has_method("clear_placement_layer"):
		overlay.clear_placement_layer(TerrainOverlayScript.PLACEMENT_AMBUSH_NO_GO)
