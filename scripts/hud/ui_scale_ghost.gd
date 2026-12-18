class_name UiScaleGhost
extends CanvasLayer
## The UI Scale ghost (#5085): a semi-transparent picture of the UI laid out at the slider's scale (UiScaleCapture, the
## real new layout without the board), drawn over the live UI while the player decides. It fades in, follows the
## slider at most every REMAKE_SECONDS and lets input pass through; the live scale and the saved value never change.
## Scales are content scale factors (1.0 = 100 %).

## Under UiScaleConfirm (125) and above every table and menu layer.
const LAYER := 124
## The ghost's opacity (faint, so the live UI under it stays easy to read) and its fade time, in seconds.
const OPACITY := 0.25
const FADE_SECONDS := 0.4
## The ghost is remade at most this often while the slider moves, in seconds (a remake lays the whole UI out twice).
const REMAKE_SECONDS := 0.15

var _sheet: Control
var _picture: TextureRect
var _timer: Timer
var _tween: Tween
var _wanted := -1.0     # the scale the ghost should show, -1 = none
var _shown := -1.0      # the scale the picture shows, -1 = none
var _busy := false      # a remake is drawing
var _last_ms := -1000000


func _init(sheet: Control) -> void:
	_sheet = sheet
	name = "UiScaleGhost"
	layer = LAYER
	_picture = UiScaleCapture.full_screen(self, null)
	_picture.modulate.a = 0.0
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.timeout.connect(_remake)
	add_child(_timer)


## Show the UI at `value`: fades in, then follows; the last value always lands. Never changes the live scale.
func follow(value: float) -> void:
	_wanted = value
	_schedule()


## Fade the ghost out (Cancel, Apply, back at the live scale).
func fade_out() -> void:
	_wanted = -1.0
	_shown = -1.0
	_timer.stop()
	_fade(0.0)


## True while the ghost shows or fades in (its target opacity is above zero).
func showing() -> bool:
	return _wanted > 0.0


func _schedule() -> void:
	if _busy or _wanted <= 0.0 or is_equal_approx(_wanted, _shown) or not _timer.is_stopped() or not is_inside_tree():
		return
	# Always from the timer: the switch then happens in the process step, never inside an input handler.
	_timer.start(maxf(0.001, REMAKE_SECONDS - (Time.get_ticks_msec() - _last_ms) / 1000.0))


func _remake() -> void:
	if _wanted <= 0.0 or not is_inside_tree():
		return
	_busy = true
	_last_ms = Time.get_ticks_msec()
	# Keep the entire live sheet readable. Measure it in window pixels before the temporary scale change.
	var root := get_tree().root
	var live_sheet := root.get_final_transform() * _sheet.get_global_rect()
	UiScaleCapture.make(root, _wanted, [self], _made.bind(_wanted), Rect2i(live_sheet.grow(1.0)))


func _made(picture: Texture2D, value: float) -> void:
	_busy = false
	if _wanted <= 0.0:
		return
	_picture.texture = picture
	_shown = value
	_fade(OPACITY)
	_schedule()


func _fade(alpha: float) -> void:
	if _tween:
		_tween.kill()
	_tween = create_tween()
	_tween.tween_property(_picture, "modulate:a", alpha, FADE_SECONDS * absf(alpha - _picture.modulate.a) / OPACITY)
