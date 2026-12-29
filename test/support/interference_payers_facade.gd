extends RefCounted
## Test facade for Request 1 (C6-core + NeedChoice.payers + _land_interference).


static func plan_casts(sc: SoloController, unit: GameUnit) -> Array:
	return sc._plan_casts(unit)
