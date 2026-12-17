class_name ChatDock
extends RefCounted
## Where the in-game chat panel sits along the bottom edge of the HUD: in the bottom-left corner while
## the side menu is closed, right of the menu while it is open, and never under the dice window.
## The chat, the menu column and the dice window share one parent (the HUD); every value is in that
## parent's canvas units (px at UI scale 1.0).

## The HUD panels' outer margin, and the gap between the chat and its neighbours.
const MARGIN := 10.0
const GAP := 10.0
## The chat's width when the bottom edge has room for it.
const WIDTH := 340.0

var _chat: Control
var _menu: Control
var _dice: Control
var _open := false


## Docks `chat` for a closed menu and keeps it docked when the menu or the dice window changes size
## (a window resize, a new UI scale).
func _init(chat: Control, menu: Control, dice: Control) -> void:
	_chat = chat
	_menu = menu
	_dice = dice
	if _chat == null or _menu == null:
		push_error("ChatDock: needs the chat panel and the side menu column")
		return
	_place()
	_menu.item_rect_changed.connect(_place)
	if _dice != null:
		_dice.item_rect_changed.connect(_place)


## Slides the chat to its place for a menu that is now `open`, as part of `tween` (the menu's own fade,
## so both move in step and a reversal stops both), over `seconds`.
func slide(tween: Tween, open: bool, seconds: float) -> void:
	_open = open
	if _chat == null or _menu == null:
		return
	var span := _span()
	tween.parallel().tween_property(_chat, ^"offset_left", span.x, seconds)
	tween.parallel().tween_property(_chat, ^"offset_right", span.y, seconds)


func _place() -> void:
	var span := _span()
	_chat.offset_left = span.x
	_chat.offset_right = span.y


## The chat's left and right edges: from the corner (menu closed) or the menu's right edge plus the gap
## (open), WIDTH wide, but ending a gap before the dice window.
func _span() -> Vector2:
	var left := _menu.get_rect().end.x + GAP if _open else MARGIN
	var right := left + WIDTH
	if _dice != null:
		right = minf(right, _dice.get_rect().position.x - GAP)
	return Vector2(left, right)
