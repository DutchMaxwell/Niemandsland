extends Control
## The dock owns confirmed marks and the matching card text. A separate instance
## on the modal layer shows only the active player's unfinished choice.

const MARK := preload("res://scenes/aura_picks/mark.tscn")

var sources := {}
var grants := {}
var _marks: Dictionary[GameUnit, Label] = {}


func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE


func refresh(units: Dictionary) -> void:
	sources.clear()
	grants.clear()
	for bearer: GameUnit in units.values():
		if bearer == null:
			continue
		var props := bearer.unit_properties
		for aura: String in props.get("aura_picks_fixed", []):
			var grant := aura.trim_suffix(" Aura") + AuraPicks.MARK
			var ids: Array = props.get("aura_picks", {}).get(aura, [])
			var kept: Variant = AuraPicks.retained_picks(bearer, aura, ids)
			for id in ids:
				var unit := units.get(id) as GameUnit
				if unit == null or unit.get_alive_count() == 0:
					continue
				grants.get_or_add(unit, []).append(grant)
				if kept != null and not id in kept:
					continue
				var line := "◈  %s\nFrom %s" % [grant, AuraPicks.display_name(bearer)]
				if kept == null and not SoloController.unit_in_reserve(unit):
					line += "\nLost if the bearer is killed."
				sources.get_or_add(unit, []).append(line)
	show_picks(sources)


func show_picks(picks: Dictionary) -> void:
	for unit in _marks.keys():
		if not picks.has(unit):
			_marks[unit].hide()
			_marks[unit].queue_free()
			_marks.erase(unit)
	for unit in picks:
		if not _marks.has(unit):
			_marks[unit] = MARK.instantiate()
			add_child(_marks[unit])
		_marks[unit].tooltip_text = "\n".join(picks[unit])
	set_process(not _marks.is_empty())


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	for unit in _marks:
		var mark := _marks[unit]
		var models := unit.get_alive_models()
		var model: Node3D = models[0].node if models else null
		mark.visible = camera != null and is_instance_valid(model) and model.is_inside_tree() \
				and model.is_visible_in_tree() and not camera.is_position_behind(model.global_position)
		if mark.visible:
			var top := model.global_position + Vector3.UP * 0.04   # metres above the miniature base
			mark.global_position = camera.unproject_position(top) - Vector2(mark.size.x / 2, mark.size.y)
