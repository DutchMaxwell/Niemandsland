class_name MenuFit
extends RefCounted
## A menu page fits its window at every UI scale without shrinking (menu/ui-scale-fit): a sheet is capped to the
## window minus a margin, and a two-column box stacks its columns when they do not fit side by side. Pages only call
## cap() and wrap(); no page computes a breakpoint itself. All sizes are UI-scale units (the viewport's visible rect).

const MARGIN := 24.0          # the least room a page keeps to every window edge, UI-scale units
const _DESIGN := &"menu_fit_design"   # meta on a capped sheet: its designed minimum size
const _MARGIN := &"menu_fit_margin"   # meta on a capped sheet: its window margin
const _SCROLL := &"menu_fit_scroll"   # meta on a capped sheet: [its scroll, the scroll's designed minimum height]
const _QUEUED := &"menu_fit_queued"   # meta on a sheet or box: a refit is already queued for the next frame


## Keeps sheet inside its window: its minimum size becomes its designed one (the minimum size it has now), but never
## more than the window minus window_margin (x per side left and right, y top and bottom). scroll, a ScrollContainer in
## the sheet, gives up height from its designed minimum (the one it has now) when the sheet would be taller than that;
## what the content still needs beyond it is the page's to scroll or to wrap. Follows the window's size and the UI
## scale; a second call sets a new design and margin. Cap a sheet before wrapping a box in it.
static func cap(sheet: Control, window_margin := Vector2(MARGIN, MARGIN), scroll: ScrollContainer = null) -> void:
	if sheet == null:
		push_error("MenuFit.cap: no sheet")
		return
	var again := sheet.has_meta(_DESIGN)
	sheet.set_meta(_DESIGN, sheet.custom_minimum_size)
	sheet.set_meta(_MARGIN, window_margin)
	sheet.set_meta(_SCROLL, [scroll, scroll.custom_minimum_size.y] if scroll != null else [])
	if not again:
		_follow(sheet, _window_signal, _refit_sheet.bind(sheet))
		sheet.tree_entered.connect(_refit_sheet.bind(sheet))
	if sheet.is_inside_tree():
		_refit_sheet(sheet)


## Stacks box's children under each other when they do not fit side by side, and puts them back side by side when
## they do. The rule compares the side-by-side need (the children's minimum widths plus the gaps) with the room the
## box has, whatever its orientation, so the box never flips back and forth. box is a plain BoxContainer: an
## HBoxContainer or VBoxContainer keeps its orientation.
static func wrap(box: BoxContainer) -> void:
	if box == null or box is HBoxContainer or box is VBoxContainer:
		push_error("MenuFit.wrap: needs a plain BoxContainer, got %s" % box)
		return
	box.resized.connect(_queue.bind(box, _refit_box.bind(box)))
	box.minimum_size_changed.connect(_queue.bind(box, _refit_box.bind(box)))
	_follow(box, _window_signal, _refit_box.bind(box))
	_follow(box, _page_moved_signal, _refit_box.bind(box))   # a centred page moves after the window's resize
	_queue(box, _refit_box.bind(box))


## Whether box must stack its children in room (UI-scale units): the rule wrap() applies, for a page that knows its
## room itself. The need does not depend on the orientation, so the answer cannot flip.
static func stacks(box: BoxContainer, room: float) -> bool:
	return side_by_side_need(box) > room + 0.5


## The width box's children need side by side, UI-scale units.
static func side_by_side_need(box: BoxContainer) -> float:
	var need := 0.0
	var shown := 0
	for child in box.get_children():
		var control := child as Control
		if control == null or not control.visible or control.top_level:
			continue
		need += control.get_combined_minimum_size().x
		shown += 1
	return need + maxf(shown - 1, 0) * box.get_theme_constant(&"separation")


## The width box may take: its width now plus what its page could still grow before it reaches the window's margins
## (less what the page already overflows them). It is the same side by side and stacked, so the rule cannot flip.
static func room(box: Control) -> float:
	var page := _capped_ancestor(box)
	var margin: float = (page.get_meta(_MARGIN) as Vector2).x if page != null else 0.0
	var inner := box.get_viewport().get_visible_rect().size.x - margin * 2.0
	return box.size.x + inner - (page if page != null else box).size.x


static func _refit_sheet(sheet: Control) -> void:
	if not sheet.is_inside_tree() or not sheet.has_meta(_DESIGN):
		return
	var design: Vector2 = sheet.get_meta(_DESIGN)
	var window := sheet.get_viewport().get_visible_rect().size - (sheet.get_meta(_MARGIN) as Vector2) * 2.0
	sheet.custom_minimum_size = Vector2(minf(design.x, maxf(window.x, 0.0)), minf(design.y, maxf(window.y, 0.0)))
	var scroll: Array = sheet.get_meta(_SCROLL)
	if not scroll.is_empty() and is_instance_valid(scroll[0]):
		var held := scroll[0] as ScrollContainer
		var around := sheet.get_combined_minimum_size().y - held.custom_minimum_size.y   # the sheet without its scroll
		held.custom_minimum_size.y = clampf(window.y - around, 0.0, float(scroll[1]))


static func _refit_box(box: BoxContainer) -> void:
	if not box.is_inside_tree():
		return
	var stacked := stacks(box, room(box))
	if box.vertical != stacked:
		box.vertical = stacked


static func _capped_ancestor(control: Control) -> Control:
	var node := control.get_parent()
	while node != null:
		if node is Control and (node as Control).has_meta(_MARGIN):
			return node as Control
		node = node.get_parent()
	return null


## Runs fit at the start of the next frame, once however often it is asked: by then the containers have laid out
## what changed, so the box's and the page's widths come from the same layout.
static func _queue(owner: Node, fit: Callable) -> void:
	if owner.get_meta(_QUEUED, false) or not owner.is_inside_tree():
		return
	owner.set_meta(_QUEUED, true)
	owner.get_tree().process_frame.connect(func() -> void:
		if is_instance_valid(owner):
			owner.set_meta(_QUEUED, false)
			fit.call(), CONNECT_ONE_SHOT)


static func _window_signal(owner: Node) -> Signal:
	return owner.get_viewport().size_changed


static func _page_moved_signal(owner: Node) -> Signal:
	var page := _capped_ancestor(owner as Control)
	return page.item_rect_changed if page != null else Signal()


## Queues fit whenever the signal source(owner) gives fires, while owner is in the tree: connected on entering it,
## disconnected on leaving it, so no signal outlives owner. A lambda per owner, not _queue.bind: Godot counts every
## bind of one function as the same connection, so only the first page would follow a shared signal.
static func _follow(owner: Node, source: Callable, fit: Callable) -> void:
	var follow := func() -> void: _queue(owner, fit)
	var hook := func() -> void:
		var fired: Signal = source.call(owner)
		if not fired.is_null() and not fired.is_connected(follow):
			fired.connect(follow)
	var unhook := func() -> void:
		var fired: Signal = source.call(owner)
		if not fired.is_null() and fired.is_connected(follow):
			fired.disconnect(follow)
	owner.tree_entered.connect(hook)
	owner.tree_exiting.connect(unhook)
	if owner.is_inside_tree():
		hook.call()
