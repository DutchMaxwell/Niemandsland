class_name TransportState
extends RefCounted
## Transport(X) — thin adapter over the Rust rules core (`NmlCore.transport_*`).
## GF Core Rules v3.6.1 p.2 & GF Advanced Rulebook v3.6.0 p.15: capacity parsing, Tough rating
## parsing, per-model and unit space counts, and the fit check all ask `CoreActivation.rules_core()`.

const UNTRANSPORTABLE := -1   # spaces_of() sentinel: this model may never embark


static func _pack_models(models: Array) -> PackedInt64Array:
	var packed := PackedInt64Array()
	packed.resize(models.size() * 2)
	for i in models.size():
		var md: Dictionary = models[i] if models[i] is Dictionary else {}
		packed[i * 2] = 1 if bool(md.get("hero", false)) else 0
		packed[i * 2 + 1] = int(md.get("tough", 0))
	return packed


## Spaces one model occupies inside a transport, or UNTRANSPORTABLE.
static func spaces_of(hero: bool, tough: int) -> int:
	return int(CoreActivation.rules_core().transport_model_spaces(hero, tough))


## Total spaces a model list occupies, or UNTRANSPORTABLE if ANY model can never embark.
## models = [{"hero": bool, "tough": int}, ...]
static func spaces_of_models(models: Array) -> int:
	return int(CoreActivation.rules_core().transport_unit_spaces(_pack_models(models)))


## Whether a unit (as model dicts) fits into `capacity` spaces of which `used` are already taken.
static func fits(models: Array, capacity: int, used: int = 0) -> bool:
	return bool(CoreActivation.rules_core().transport_fits(_pack_models(models), capacity, used))


## Parse the X of a "Transport(X)" rule list; 0 when the unit is no transport.
static func capacity_of_rules(rules: Array) -> int:
	return int(CoreActivation.rules_core().transport_capacity(rules))


## Parse a model's Tough rating out of its special_rules-style list ("Tough(3)" -> 3; 0 without).
static func tough_of_rules(rules: Array) -> int:
	return int(CoreActivation.rules_core().transport_tough(rules))
