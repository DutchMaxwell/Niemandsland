class_name HouseStyle
extends RefCounted
## The in-game house style (maintainer decision 23.09.2026): ONE place for the design tokens and
## the small style builder every in-game window uses. The values are the approved HUD mockup's
## (2026-09-22); the dice window is the first consumer and
## the prototype the later windows copy.
##
## How a window uses it:
##   HouseStyle.apply(panel)                       once, on the window's root PanelContainer
##   HouseStyle.panel_header("DICE ROLLER")        eyebrow title + collapse control
##   HouseStyle.button(text, HouseStyle.PIP)       buttons by variant (BUTTON/SEGMENT/PIP/PRIMARY/ICON)
##   HouseStyle.set_selected(btn, true)            the selected state (gold segment / accent pip)
##   HouseStyle.field_row / stepper / card / label  rows, steppers, sunken cards, text roles
## A window never sets a colour, radius, border or font size itself — it picks a variant. The looks
## live in theme() as type variations, so hover / pressed / disabled come from the theme, not code.
## HudTokens stays for the windows that are not migrated yet.

const FONT_PATH := "res://assets/ui_glassmorphism/fonts/Inter.ttf"
const FONT_MONO_PATH := "res://assets/ui_glassmorphism/fonts/SourceCodePro.ttf"   # technical facts (stage lines)
const FONT_WORDMARK_PATH := "res://assets/ui_glassmorphism/fonts/Orbitron.ttf"    # the wordmark only
const DUR_SCREEN_IN := 0.20   # a full screen fading in (the loading screen)

# ===== Palette (mockup :root) =====
const INK := Color("e9e9df")          # text
const MUTED := Color("a7b0b6")        # captions, secondary text
const ACCENT := Color("87babc")       # eyebrow titles, hover rims, selected pips (mockup --cyan)
const GOLD := Color("d9bd83")         # the primary action, selected segments, key values
const ON_GOLD := Color("1a1408")      # text on a gold fill
const ON_ACCENT := Color("dff2f2")    # text on a selected pip
const PANEL := Color(0.047, 0.075, 0.098, 0.92)   # rgba(12,19,25): .86 in the mockup, denser in-game (no backdrop blur)
const LINE := Color("334047")         # control rims
const CHECK_RIM := Color("6f8087")    # empty check box and off switch rim: LINE lifted to 3:1 on every menu ground (WCAG 1.4.11)
const LINE_SOFT := Color(0.529, 0.729, 0.737, 0.22)   # window rim (accent at 22 %)
const FILL := Color(1, 1, 1, 0.03)    # a resting control
const ROW_HOVER := Color(0.529, 0.729, 0.737, 0.10)   # a menu row under the pointer or focus (accent at 10 %)
const ROW_PRESS := Color(0.529, 0.729, 0.737, 0.22)   # a menu row held down (accent at 22 %)
const CARD_CHOSEN := Color("253035")  # the chosen choice card's fill (sheet 03b .w.on)
const FILL_RAISED := Color(1, 1, 1, 0.05)   # icon buttons
const WELL := Color(0, 0, 0, 0.30)    # sunken cards: counter, result, log
const OUTLINE := Color(0, 0, 0, 0.85) # the rim of a readout drawn straight onto the table
# State colours: always paired with a label or glyph, never hue alone.
const OK := Color("5fbf8a")
const WARN := Color("e0a34a")
const DANGER := Color("c0563f")
# Interaction alphas over ACCENT / GOLD (mockup hover .12-.16, selected pip .20, primary hover brightness 1.08).
const HOVER_ALPHA := 0.12
const PRESS_ALPHA := 0.22
const SELECTED_ALPHA := 0.20
const GOLD_HOVER_LIGHTEN := 0.08
const GOLD_PRESS_DARKEN := 0.12
const DISABLED_ALPHA := 0.40
const TAG_RIM_ALPHA := 0.55     # the rim of a mono chip (sheet 04 .tag: system, rules, a recent list's system)
const DANGER_INK_LIFT := 0.15   # danger text lifted to ~5:1 on a panel (DANGER itself reads ~4.1:1 at 14 px)

# ===== Geometry (px at the 1920x1080 base; the canvas_items stretch scales the rest) =====
const BORDER := 1
const RADIUS_PANEL := 8
const RADIUS_CARD := 6
const RADIUS_CONTROL := 5
const PAD_PANEL := 14
const PAD_CARD_X := 10
const PAD_CARD_Y := 8
const PAD_BUTTON_X := 6
const GAP_SECTION := 10     # between a window's sections
const GAP_ROW := 8          # between rows inside a section
const GAP_CONTROL := 4      # between controls in a row
const CAPTION_W := 72       # the label column of a field row
const H_SEGMENT := 32
const H_PIP := 30
const H_ACTION := 40
const W_DIALOG_BUTTON := 120  # the least width of a window's own buttons (OK, Back, Close)
const H_CHIP := 28
const ICON_BUTTON := 28
const W_RAIL := 54          # a tool-rail button (mockup .rail-btn in a 66 px rail)
const H_RAIL := 56
const PAD_RAIL := 6
const RAIL_ICON := 22       # drawn size of a rail icon
const H_KEYCAP := 24
const RADIUS_KEYCAP := 3
const BRACKET_LEG := 14      # a gold corner bracket (house.css .brackets): 14 px legs, a 4 px bend, a 1 px line ON the frame
const BRACKET_BEND := 4
const BRACKET_LINE := 1.0
const RADIUS_SHEET := 10
const PAD_SHEET := 22
const SHEET_FILL := Color("0e161c")                    # an overlay sheet (mockup --panel-solid)
const SCRIM := Color(0.016, 0.027, 0.039, 0.66)        # behind an overlay sheet (mockup rgba(4,7,10,.66))
const KEYCAP_FILL := Color("1b262d")                   # a key cap (mockup kbd)
const H_BAR := 32           # a top-bar item (mockup chips 34 / buttons 38 on a 60 px bar; here no bar behind)
const BAR_TOP := 12         # the top bar's row
const PAD_CHIP_X := 10
const PAD_BAR_PRIMARY_X := 14
const DOT := 8              # the side dot of a turn chip
const RADIUS_PILL := 13     # a status pill on a unit card (mockup .pill)
const PAD_PILL_X := 7
## Tones of a card's pills and links.
const TONE_GOLD := &"gold"       # activated
const TONE_WARN := &"warn"       # fatigued, shaken, wounds
const TONE_ACCENT := &"accent"   # caster, revive, rule links
const TONE_MUTED := &"muted"     # weapon rule links, offline
const TONE_OK := &"ok"           # online, reconnected
const TONE_DANGER := &"danger"   # failed, refused, lost for good

# ===== Type =====
const FONT_BODY := 14
const FONT_ACTION := 15
const FONT_CAPTION := 13
const FONT_SMALL := 12
const FONT_EYEBROW := 12
const FONT_VALUE := 22
const EYEBROW_SPACING := 2   # extra px per glyph (mockup letter-spacing .12em)
const RULE_H := 2            # the signature rule: 2 px high ...
const RULE_TICK_W := 28      # ... its gold tick 28 px wide, then the accent fading out
const FONT_RAIL := 11        # a rail button's label
const FONT_EYEBROW_LARGE := 14   # the eyebrow of a full screen (the loading screen)
const FONT_DISPLAY := 56         # the one big title of a full screen (the table being prepared)
const FONT_WORDMARK_SMALL := 28  # the wordmark in a screen's corner
const PAD_SCREEN := 96           # a full screen's text column from the left edge (the menu's masthead)

# ===== The menu's scale (mockups/css/house.css --t-body, --t-caption, --t-eyebrow, .btn): menu_theme() =====
const MENU_FONT_BODY := 18
const MENU_FONT_CAPTION := 15
const MENU_FONT_EYEBROW := 14
const MENU_FONT_ACTION := 17     # a button's text: weight 500, the gold main action 600 (.btn, .btn.primary)
const MENU_FONT_ACTION_BIG := 19 # the one big gold action of a page (.btn.primary.big)
const MENU_FONT_SEGMENT := 16    # one of a segmented group (.seg span)
const MENU_FONT_MONO := 14       # a technical fact in mono at the menu's scale (house.css --t-mono)
const MENU_PAD_BUTTON_X := 18    # a button's side padding (.btn)
const MENU_PAD_SEGMENT_X := 16
const MENU_H_ACTION := 44
const MENU_H_FIELD := 46         # a text field at the menu's scale (house.css .field)
const MENU_H_SEGMENT := 40       # one of a joined segment group at the menu's scale (house.css .seg span)
const MENU_GAP_SECTION := 24     # between a menu sheet's sections (sheet 04: 22-26 px)
const MENU_PAD_PANEL := 22
const MENU_ICON_BUTTON := 32     # the close box of a menu window
const MENU_CHECK := 22           # the menu's check box (house.css .check)
const MENU_CAP_INSET := 14       # a key cap's distance from its button's right edge, centred on the label
const MENU_BACK_GAP := 10        # the way back: chevron, label and Esc cap 10 px apart (sheets 02, 07 .back gap)
const MENU_BACK_PAD_Y := 6       # the bare way back's frame above and below its label (hover, focus ring)
const MENU_SHEET_CLOSE := 44     # the close box of a full menu sheet (settings, saves): sheets 05 and 09
const MENU_SWITCH := Vector2i(46, 26)   # switch size in px, with an 18 px knob
const TABLE_SWITCH := Vector2i(32, 16)  # keep the table's compact CheckButton footprint in px
const MENU_KNOB := 20            # the menu's slider knob; its groove is 8 px high
const H_PAGE_ROW := 56           # a page row of the settings rail (sheet 05)
const FONT_PAGE_ROW := 19
const ICON_PAGE_ROW := 24
const OPSZ_MIN := 14   # Inter's optical-size axis: text at or under 14 px uses the text cut,
const OPSZ_MAX := 32   # at or over 32 px the display cut (HouseStyle.font with a size)
const FONT_PAGE_TITLE := 30      # "Settings" at the head of the rail

# ===== Variants (theme type variations; pick one per control) =====
const PANEL_VARIANT := &"HsPanel"   # a window root
const CARD := &"HsCard"             # sunken card: counter, result, log
const BUTTON := &"HsButton"         # ghost button: Quick, re-roll chips, stepper steps
const SEGMENT := &"HsSegment"       # one of a segmented group; selected = gold
const PIP := &"HsPip"               # one of a pip row; selected = accent
const PRIMARY := &"HsPrimary"       # the one main action (gold)
const ICON := &"HsIcon"             # close / collapse
const DANGER_BUTTON := &"HsDanger"  # a ghost button that ends something for good (End Battle)
const BODY := &"HsBody"             # plain text / a small value
const CAPTION := &"HsCaption"       # muted field label
const EYEBROW := &"HsEyebrow"       # the window title
const VALUE := &"HsValue"           # a big number (the dice count)
const READOUT := &"HsReadout"       # a big number drawn straight onto the table (the ruler / drag distance)
const BAR_TEXT := &"HsBarText"      # a plain readout in the top bar's row (the FPS line), boxed like its chips
const NOTE := &"HsNote"             # a gold key line (roll purpose, result summary)
const SMALL := &"HsSmall"           # dense readout text (log lines, tally counts)
const STATUS := &"HsStatus"         # a top status line on a small window plate (banners, toasts)
const VOICE := &"HsVoice"           # the AI's own words, large and gold ("NACHTMAHR dreams…")
const HIT := &"HsHit"               # a success count next to its glyph
const RAIL := &"HsRail"             # a tool in the tool rail; the open tool = selected (gold)
const RAIL_PANEL := &"HsRailPanel"  # the rail's own slim frame
const KEYCAP := &"HsKeyCap"         # a key in a shortcut hint (static)
const KEY := &"HsKey"               # a key cap you can click: it presses that key
const TOOL_LINE := &"HsToolLine"    # a row: an action's name left, its keys right (mockup .tool-line)
const SHEET := &"HsSheet"           # an overlay sheet (the controls help)
const BAR_BUTTON := &"HsBarButton"  # a top-bar button: it carries a window's dark fill itself (no bar behind)
const BAR_PRIMARY := &"HsBarPrimary"  # the top bar's one main action (gold): Next Round
const CHIP := &"HsChip"             # a top-bar state chip: the phase (muted)
const CHIP_ROUND := &"HsChipRound"  # the round (gold)
const CHIP_TURN := &"HsChipTurn"    # your turn (accent dot)
const CHIP_ENEMY := &"HsChipEnemy"  # the opponent's turn (danger dot)
const CHIP_ONLINE := &"HsChipOnline"  # the connection: online (green dot)
const CHIP_LINK_WARN := &"HsChipLinkWarn"  # the connection: reconnecting (amber dot)
## A chip's text colour and its dot (transparent = no dot).
const CHIP_INK := {CHIP: MUTED, CHIP_ROUND: GOLD, CHIP_TURN: INK, CHIP_ENEMY: INK, CHIP_ONLINE: INK, CHIP_LINK_WARN: INK}
const CHIP_DOT := {CHIP: Color(0, 0, 0, 0), CHIP_ROUND: Color(0, 0, 0, 0), CHIP_TURN: ACCENT, CHIP_ENEMY: DANGER,
	CHIP_ONLINE: OK, CHIP_LINK_WARN: WARN}
const SELECTED_SUFFIX := "On"
const SEG_ONLY := "Only"   # the place of a segment in a joined group (join_segments): its own variation suffix
const SEG_FIRST := "First"
const SEG_MID := "Mid"
const SEG_LAST := "Last"

# ===== Glyphs (Inter carries each one; the dice-panel inventory test checks has_char) =====
const GLYPH_COLLAPSE := "▼"
const GLYPH_EXPAND := "▲"
const GLYPH_MINUS := "−"
const GLYPH_CLOSE := "×"
const GLYPH_GO := "›"
const GLYPH_BACK := "‹"
const GLYPH_PAUSE := "‖"
const GLYPH_PLAY := "▶"

# ===== Dice =====
## The dice look — ONE switch for the physics dice, their tally icons and the dice log
## (DiceLook: &"classic" ivory, &"house" smoked + gold, &"brass" brass + black enamel).
const DICE_LOOK := &"classic"

const _META_EXPANDED_OFFSET := &"hs_expanded_offset"

static var _theme: Theme = null
static var _menu_theme: Theme = null
static var _fonts: Dictionary = {}
## The menu's sheets blur what stands behind their scrim (mockups 05, 08, 09); the menu turns this on while it stands.
static var backdrop_blur := false
static var _blur: ShaderMaterial = null


# ===== Theme =====

## Source Code Pro at one weight, one pixel of tracking: technical facts, stage lines, codes. The bundled file is a
## variable font whose default instance is ExtraLight (thin and dim), so every mono line asks for its weight.
static func mono(weight: int = 400) -> Font:
	var key := "mono%d" % weight
	if not _fonts.has(key):
		var variation := FontVariation.new()
		variation.base_font = load(FONT_MONO_PATH) as Font
		variation.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
		variation.spacing_glyph = 1
		_fonts[key] = variation
	return _fonts[key]


## Inter at weight 500 with the eyebrow's tracking: a kicker above a title (mockups .eyebrow).
static func eyebrow_font() -> Font:
	if not _fonts.has("eyebrow"):
		var variation := FontVariation.new()
		variation.base_font = font(500)
		variation.spacing_glyph = EYEBROW_SPACING
		_fonts["eyebrow"] = variation
	return _fonts["eyebrow"]


## The signature of the tactical layer under a wordmark (mockups .sig): a 2 px rule, 28 px of gold, then the accent
## fading from 85 % to 10 % over the rest of `width`.
static func signature_rule(width: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "SignatureRule"
	row.add_theme_constant_override(&"separation", 0)
	row.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var tick := ColorRect.new()
	tick.color = GOLD
	tick.custom_minimum_size = Vector2(RULE_TICK_W, RULE_H)
	row.add_child(tick)
	var gradient := Gradient.new()
	gradient.set_color(0, _alpha(ACCENT, 0.85))
	gradient.set_color(1, _alpha(ACCENT, 0.10))
	var texture := GradientTexture1D.new()
	texture.gradient = gradient
	texture.width = maxi(width - RULE_TICK_W, 1)
	var fade := TextureRect.new()
	fade.texture = texture
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.stretch_mode = TextureRect.STRETCH_SCALE
	fade.custom_minimum_size = Vector2(texture.width, RULE_H)
	row.add_child(fade)
	return row


## The shared Theme: every variant above as a type variation. Built once, reused by every window.
## Inter at one weight (the bundled font carries the whole weight axis): a cached FontVariation, so a title can
## stand at 500 and a main action at 600 without a new colour. With `px`, the optical size follows the text size as a
## browser sets it (font-optical-sizing: auto, the mockups): Inter's display cut from 32 px up, tighter and finer; the
## engine leaves the axis at its 14 px default otherwise.
static func font(weight: int, px: int = 0) -> Font:
	var key: Variant = weight if px <= 0 else "%d@%d" % [weight, clampi(px, OPSZ_MIN, OPSZ_MAX)]
	if not _fonts.has(key):
		var server := TextServerManager.get_primary_interface()
		var variation := FontVariation.new()
		variation.base_font = load(FONT_PATH) as Font
		var axes := {server.name_to_tag("wght"): weight}
		if px > 0:
			axes[server.name_to_tag("opsz")] = clampi(px, OPSZ_MIN, OPSZ_MAX)
		variation.variation_opentype = axes
		_fonts[key] = variation
	return _fonts[key]


## `theme()` at the menu's scale (type sizes, action height, window padding of the mockups); the windows of the
## table keep `theme()`.
static func menu_theme() -> Theme:
	if _menu_theme != null:
		return _menu_theme
	var t := Theme.new()
	t.merge_with(theme())
	t.default_font = theme().default_font
	t.default_font_size = MENU_FONT_BODY
	for v: StringName in [BODY, HIT]:
		t.set_font_size(&"font_size", v, MENU_FONT_BODY)
	for v: StringName in [CAPTION, NOTE, SMALL]:
		t.set_font_size(&"font_size", v, MENU_FONT_CAPTION)
	t.set_font_size(&"font_size", EYEBROW, MENU_FONT_EYEBROW)
	for v: StringName in t.get_type_list():
		if t.get_type_variation_base(v) == &"Button":
			t.set_font_size(&"font_size", v, MENU_FONT_ACTION)
	# The labelled buttons at the mockups' scale (.btn, .btn.primary, .seg): weight, size and side padding; icon
	# buttons, key caps, the rail and the top bar keep theme()'s boxes.
	var by_role := {BUTTON: [MENU_FONT_ACTION, MENU_PAD_BUTTON_X, 500], DANGER_BUTTON: [MENU_FONT_ACTION, MENU_PAD_BUTTON_X,
		500], PRIMARY: [MENU_FONT_ACTION, MENU_PAD_BUTTON_X, 600], SEGMENT: [MENU_FONT_SEGMENT, MENU_PAD_SEGMENT_X, 400],
		PIP: [MENU_FONT_SEGMENT, MENU_PAD_SEGMENT_X, 400]}
	for v: StringName in [BUTTON, _on(BUTTON), DANGER_BUTTON, PRIMARY, SEGMENT, _on(SEGMENT), PIP, _on(PIP)]:
		var size_pad_weight: Array = by_role[StringName(String(v).trim_suffix(SELECTED_SUFFIX))]
		t.set_font_size(&"font_size", v, size_pad_weight[0])
		t.set_font(&"font", v, font(size_pad_weight[2]))
		for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
			t.set_stylebox(state, v, _pad_x(t.get_stylebox(state, v), size_pad_weight[1]))
	t.set_constant(&"buttons_min_height", &"AcceptDialog", MENU_H_ACTION)
	# A dropdown's arrow is the mockups' thin chevron (.dd: 10.5 x 5 px drawn), not the engine's bold arrow; it fills its
	# 13 px box as the sheets draw it (it was a 6.5 px mark), 14 px from the edge.
	var chevron := svg_icon("<svg xmlns='http://www.w3.org/2000/svg' width='13' height='13' viewBox='0 0 24 24' fill='none' "
		+ "stroke='#a7b0b6' stroke-width='2.4' stroke-linecap='round' stroke-linejoin='round'><path d='M2 7.5l10 10 10-10'/>"
		+ "</svg>")
	for v: StringName in [&"OptionButton", BUTTON]:
		t.set_icon(&"arrow", v, chevron)
		t.set_constant(&"arrow_margin", v, 14)
	t.set_stylebox(&"panel", PANEL_VARIANT, _box(PANEL, LINE_SOFT, RADIUS_PANEL, MENU_PAD_PANEL, MENU_PAD_PANEL))
	_set_switches(t, MENU_SWITCH)
	# The menu's check box (sheet 02 .check): 22 px, radius 4, a well with the sheet's fine 1 px rim (maintainer 29.11.,
	# sheets 02, 04, 08), in CHECK_RIM so the empty box keeps 3:1 (maintainer 03.12.); checked = gold, dark tick.
	for pair: Array in [[&"unchecked", false], [&"checked", true]]:
		var box := _menu_check(pair[1])
		t.set_icon(pair[0], &"CheckBox", box)
		t.set_icon(StringName(String(pair[0]) + "_disabled"), &"CheckBox", _dimmed(box, DISABLED_ALPHA))
	t.set_constant(&"h_separation", &"CheckBox", GAP_SECTION)   # the sheet's 10 px between the box and its words
	var menu_groove := _box(WELL, LINE, 4, 0, 0)
	menu_groove.content_margin_top = 3
	menu_groove.content_margin_bottom = 3
	t.set_stylebox(&"slider", &"HSlider", menu_groove)
	for icon_name: StringName in [&"grabber", &"grabber_highlight", &"grabber_disabled"]:
		t.set_icon(icon_name, &"HSlider", _knob(GOLD if icon_name != &"grabber_disabled" else LINE, MENU_KNOB))
	_add_joined_segments(t)
	_menu_theme = t
	return t


static func theme() -> Theme:
	if _theme != null:
		return _theme
	var t := Theme.new()
	t.default_font = load(FONT_PATH) as Font
	t.default_font_size = FONT_BODY

	t.set_type_variation(PANEL_VARIANT, &"PanelContainer")
	t.set_stylebox(&"panel", PANEL_VARIANT, _box(PANEL, LINE_SOFT, RADIUS_PANEL, PAD_PANEL, PAD_PANEL))
	t.set_type_variation(CARD, &"PanelContainer")
	t.set_stylebox(&"panel", CARD, _box(WELL, LINE, RADIUS_CARD, PAD_CARD_X, PAD_CARD_Y))

	var hover := _box(_alpha(ACCENT, HOVER_ALPHA), ACCENT, RADIUS_CONTROL, PAD_BUTTON_X, 0)
	var press := _box(_alpha(ACCENT, PRESS_ALPHA), ACCENT, RADIUS_CONTROL, PAD_BUTTON_X, 0)
	var off := _box(_alpha(FILL, 0.5), _alpha(LINE, 0.5), RADIUS_CONTROL, PAD_BUTTON_X, 0)
	var rest := _box(FILL, LINE, RADIUS_CONTROL, PAD_BUTTON_X, 0)
	for v: StringName in [BUTTON, SEGMENT, PIP]:
		_button_variant(t, v, rest, hover, press, off, INK, FONT_BODY)
	var gold := _box(GOLD, GOLD, RADIUS_CONTROL, PAD_BUTTON_X, 0)
	var gold_hover := _box(GOLD.lightened(GOLD_HOVER_LIGHTEN), GOLD.lightened(GOLD_HOVER_LIGHTEN), RADIUS_CONTROL, PAD_BUTTON_X, 0)
	var gold_press := _box(GOLD.darkened(GOLD_PRESS_DARKEN), GOLD.darkened(GOLD_PRESS_DARKEN), RADIUS_CONTROL, PAD_BUTTON_X, 0)
	var gold_off := _box(_alpha(GOLD, DISABLED_ALPHA), _alpha(GOLD, DISABLED_ALPHA), RADIUS_CONTROL, PAD_BUTTON_X, 0)
	gold_off.set_border_width_all(0)   # one flat fill: a rim of the same translucent gold drew a light seam (sheet 04)
	_button_variant(t, _on(SEGMENT), gold, gold_hover, gold_press, gold_off, ON_GOLD, FONT_BODY)
	var pip_on := _box(_alpha(ACCENT, SELECTED_ALPHA), ACCENT, RADIUS_CONTROL, PAD_BUTTON_X, 0)
	var pip_on_hover := _box(_alpha(ACCENT, SELECTED_ALPHA + HOVER_ALPHA), ACCENT, RADIUS_CONTROL, PAD_BUTTON_X, 0)
	_button_variant(t, _on(PIP), pip_on, pip_on_hover, press, off, ON_ACCENT, FONT_BODY)
	var primary := [_radius(gold, RADIUS_CARD), _radius(gold_hover, RADIUS_CARD),
		_radius(gold_press, RADIUS_CARD), _radius(gold_off, RADIUS_CARD)]
	_button_variant(t, PRIMARY, primary[0], primary[1], primary[2], primary[3], ON_GOLD, FONT_ACTION)
	t.set_color(&"font_disabled_color", PRIMARY, _alpha(ON_GOLD, 0.7))
	_button_variant(t, ICON, _box(FILL_RAISED, LINE, RADIUS_CARD, 0, 0),
		_box(_alpha(ACCENT, HOVER_ALPHA + 0.04), ACCENT, RADIUS_CARD, 0, 0),
		_box(_alpha(ACCENT, PRESS_ALPHA), ACCENT, RADIUS_CARD, 0, 0), off, INK, FONT_BODY)
	# Quick and the other ghost actions keep the calmer ghost rim radius of the mockup (6).
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
		t.set_stylebox(state, BUTTON, _radius(t.get_stylebox(state, BUTTON) as StyleBoxFlat, RADIUS_CARD))
	# A switched-on action line (Terrain mode, zones shown): the accent of a selected pip.
	_button_variant(t, _on(BUTTON), _radius(pip_on, RADIUS_CARD), _radius(pip_on_hover, RADIUS_CARD),
		_radius(press, RADIUS_CARD), _radius(off, RADIUS_CARD), ON_ACCENT, FONT_BODY)
	# End Battle: a ghost button in danger ink with a danger rim, filling red under the pointer.
	_button_variant(t, DANGER_BUTTON, _box(FILL, _alpha(DANGER, 0.55), RADIUS_CARD, PAD_BUTTON_X, 0),
		_box(_alpha(DANGER, HOVER_ALPHA), DANGER, RADIUS_CARD, PAD_BUTTON_X, 0),
		_box(_alpha(DANGER, PRESS_ALPHA), DANGER, RADIUS_CARD, PAD_BUTTON_X, 0), _radius(off, RADIUS_CARD),
		tone_ink(TONE_DANGER), FONT_BODY)

	# Privacy window: sunken read-only text, light ink on the toggles.
	t.set_stylebox(&"normal", &"TextEdit", _box(WELL, LINE, RADIUS_CARD, PAD_CARD_X, PAD_CARD_Y))
	t.set_stylebox(&"read_only", &"TextEdit", _box(WELL, LINE, RADIUS_CARD, PAD_CARD_X, PAD_CARD_Y))
	t.set_color(&"font_color", &"TextEdit", INK)
	t.set_color(&"font_readonly_color", &"TextEdit", INK)
	for c: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color"]:
		t.set_color(c, &"CheckButton", INK)

	_set_switches(t, TABLE_SWITCH)

	# Sliders (Settings): a sunken track, the filled part in gold.
	t.set_stylebox(&"slider", &"HSlider", _box(WELL, LINE, RADIUS_CONTROL, 0, 2))
	t.set_stylebox(&"grabber_area", &"HSlider", _box(_alpha(GOLD, 0.6), _alpha(GOLD, 0.6), RADIUS_CONTROL, 0, 2))
	t.set_stylebox(&"grabber_area_highlight", &"HSlider", _box(GOLD, GOLD, RADIUS_CONTROL, 0, 2))

	# Text fields (online dialogs): a sunken well, an accent rim while typing.
	t.set_stylebox(&"normal", &"LineEdit", _box(WELL, LINE, RADIUS_CONTROL, PAD_CARD_X, PAD_CARD_Y))
	t.set_stylebox(&"focus", &"LineEdit", _box(WELL, ACCENT, RADIUS_CONTROL, PAD_CARD_X, PAD_CARD_Y))
	t.set_color(&"font_color", &"LineEdit", INK)
	t.set_color(&"font_placeholder_color", &"LineEdit", _alpha(MUTED, 0.7))

	# Tool rail: quiet buttons until hovered, the open tool in gold (mockup .rail-btn / .active).
	var none := _box(Color(0, 0, 0, 0), Color(0, 0, 0, 0), RADIUS_CARD, 2, PAD_RAIL)
	var rail_hover := _box(FILL_RAISED, Color(0, 0, 0, 0), RADIUS_CARD, 2, PAD_RAIL)
	var rail_press := _box(_alpha(ACCENT, HOVER_ALPHA), Color(0, 0, 0, 0), RADIUS_CARD, 2, PAD_RAIL)
	_button_variant(t, RAIL, none, rail_hover, rail_press, none, MUTED, FONT_RAIL)
	t.set_color(&"font_hover_color", RAIL, INK)
	var rail_on := _box(_alpha(GOLD, 0.10), _alpha(GOLD, 0.5), RADIUS_CARD, 2, PAD_RAIL)
	var rail_on_hover := _box(_alpha(GOLD, 0.16), _alpha(GOLD, 0.7), RADIUS_CARD, 2, PAD_RAIL)
	_button_variant(t, _on(RAIL), rail_on, rail_on_hover, rail_on_hover, rail_on, GOLD, FONT_RAIL)
	for v: StringName in [RAIL, _on(RAIL)]:
		var ink: Color = t.get_color(&"font_color", v)
		for c: StringName in [&"icon_normal_color", &"icon_pressed_color", &"icon_focus_color", &"icon_hover_pressed_color"]:
			t.set_color(c, v, ink)
		t.set_color(&"icon_hover_color", v, t.get_color(&"font_hover_color", v))
		t.set_constant(&"icon_max_width", v, RAIL_ICON)
		t.set_constant(&"h_separation", v, 2)
	t.set_type_variation(RAIL_PANEL, &"PanelContainer")
	t.set_stylebox(&"panel", RAIL_PANEL, _box(PANEL, LINE_SOFT, RADIUS_PANEL, PAD_RAIL, PAD_RAIL))

	# Keys: a static cap for hints, a clickable cap that presses its key (hover rim in accent).
	var cap := _box(KEYCAP_FILL, LINE, RADIUS_KEYCAP, 6, 1)
	_label_variant(t, KEYCAP, INK, FONT_SMALL)
	t.set_stylebox(&"normal", KEYCAP, cap)
	# A cap you can click wears a faint accent rim at rest, so it reads apart from a hint cap.
	var key_rest := _box(KEYCAP_FILL, _alpha(ACCENT, 0.45), RADIUS_KEYCAP, 6, 1)
	_button_variant(t, KEY, key_rest, _box(_alpha(ACCENT, HOVER_ALPHA + 0.04), ACCENT, RADIUS_KEYCAP, 6, 1),
		_box(_alpha(ACCENT, PRESS_ALPHA), ACCENT, RADIUS_KEYCAP, 6, 1), key_rest, INK, FONT_SMALL)
	t.set_type_variation(TOOL_LINE, &"PanelContainer")
	t.set_stylebox(&"panel", TOOL_LINE, _box(FILL, LINE, RADIUS_CARD, 12, 4))
	t.set_type_variation(SHEET, &"PanelContainer")
	t.set_stylebox(&"panel", SHEET, _box(SHEET_FILL, LINE_SOFT, RADIUS_SHEET, PAD_SHEET, PAD_SHEET))

	# Top bar: no strip behind the items — each carries the window's dark fill itself, so the table
	# shows between them and the bar covers no more of it than the items it replaced.
	var bar_rest := _box(PANEL, LINE, RADIUS_CARD, PAD_CHIP_X, 0)
	var bar_hover := _box(PANEL.blend(_alpha(ACCENT, HOVER_ALPHA)), ACCENT, RADIUS_CARD, PAD_CHIP_X, 0)
	var bar_press := _box(PANEL.blend(_alpha(ACCENT, PRESS_ALPHA)), ACCENT, RADIUS_CARD, PAD_CHIP_X, 0)
	_button_variant(t, BAR_BUTTON, bar_rest, bar_hover, bar_press, bar_rest, INK, FONT_BODY)
	var bar_on := _box(PANEL.blend(_alpha(ACCENT, SELECTED_ALPHA)), ACCENT, RADIUS_CARD, PAD_CHIP_X, 0)
	_button_variant(t, _on(BAR_BUTTON), bar_on, bar_hover, bar_press, bar_on, ON_ACCENT, FONT_BODY)
	_button_variant(t, BAR_PRIMARY, _pad_x(primary[0], PAD_BAR_PRIMARY_X), _pad_x(primary[1], PAD_BAR_PRIMARY_X),
		_pad_x(primary[2], PAD_BAR_PRIMARY_X), _pad_x(primary[3], PAD_BAR_PRIMARY_X), ON_GOLD, FONT_ACTION)
	t.set_color(&"font_disabled_color", BAR_PRIMARY, _alpha(ON_GOLD, 0.7))
	for v: StringName in [CHIP, CHIP_ROUND, CHIP_TURN, CHIP_ENEMY, CHIP_ONLINE, CHIP_LINK_WARN]:
		var tint: Color = {CHIP: LINE, CHIP_ROUND: GOLD, CHIP_TURN: ACCENT, CHIP_ENEMY: DANGER,
			CHIP_ONLINE: OK, CHIP_LINK_WARN: WARN}[v]
		t.set_type_variation(v, &"PanelContainer")
		t.set_stylebox(&"panel", v, _box(PANEL.blend(_alpha(tint, 0.10 if v != CHIP else 0.0)),
			tint if v == CHIP else _alpha(tint, 0.55), RADIUS_CARD, PAD_CHIP_X, 0))

	_label_variant(t, BODY, INK, FONT_BODY)
	_label_variant(t, CAPTION, MUTED, FONT_CAPTION)
	_label_variant(t, EYEBROW, ACCENT, FONT_EYEBROW)
	var spaced := FontVariation.new()
	spaced.base_font = t.default_font
	spaced.spacing_glyph = EYEBROW_SPACING
	t.set_font(&"font", EYEBROW, spaced)
	_label_variant(t, VALUE, INK, FONT_VALUE)
	# A readout sits on the table itself and is often empty, so no plate hangs in the air: gold with a rim.
	_label_variant(t, READOUT, GOLD, FONT_VALUE)
	t.set_color(&"font_outline_color", READOUT, OUTLINE)
	t.set_constant(&"outline_size", READOUT, 3)
	_label_variant(t, BAR_TEXT, INK, FONT_SMALL)
	t.set_stylebox(&"normal", BAR_TEXT, _box(PANEL, LINE, RADIUS_CARD, PAD_CHIP_X, 2))
	_label_variant(t, NOTE, GOLD, FONT_CAPTION)
	_label_variant(t, SMALL, INK, FONT_SMALL)
	_label_variant(t, HIT, ACCENT, FONT_BODY)
	# A status line carries its own plate: readable over the table without an outline.
	_label_variant(t, STATUS, INK, FONT_ACTION)
	t.set_stylebox(&"normal", STATUS, _box(PANEL, LINE_SOFT, RADIUS_CARD, PAD_CHIP_X, 4))
	_label_variant(t, VOICE, GOLD, FONT_VALUE)
	t.set_color(&"font_color", &"Label", INK)

	# Native dialogs of the menu scene (MenuDialog): the sheet box, light text on it.
	t.set_stylebox(&"panel", &"AcceptDialog", _box(SHEET_FILL, LINE_SOFT, RADIUS_SHEET, PAD_SHEET, PAD_SHEET))
	# The dialog ignores a script minimum size for its buttons (19 px tall); only these constants reach them.
	t.set_constant(&"buttons_min_height", &"AcceptDialog", H_ACTION)
	t.set_constant(&"buttons_min_width", &"AcceptDialog", W_DIALOG_BUTTON)
	t.set_color(&"default_color", &"RichTextLabel", INK)
	for c: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_focus_color"]:
		t.set_color(c, &"CheckBox", INK)
	# Check boxes (maintainer 03.10., D1 = b): the ☰ menu's bold square and filled tick for EVERY house box. Without
	# them a box outside the menu fell back to Godot's own, whose empty square draws at ~1:1 on the house panels;
	# a disabled box shows the same pair at 40 %.
	for pair: Array in [[&"unchecked", "square-bold.svg"], [&"checked", "check-square-fill.svg"]]:
		var icon := load("res://assets/ui_glassmorphism/icons/" + String(pair[1])) as Texture2D
		t.set_icon(pair[0], &"CheckBox", icon)
		t.set_icon(StringName(String(pair[0]) + "_disabled"), &"CheckBox", _dimmed(icon, 0.4))

	# A slim scrollbar for sunken lists (the dice log).
	var grab := _box(LINE, LINE, RADIUS_CONTROL, 0, 0)
	var grab_hot := _box(ACCENT, ACCENT, RADIUS_CONTROL, 0, 0)
	var track := StyleBoxEmpty.new()
	track.content_margin_left = 3
	track.content_margin_right = 3
	t.set_stylebox(&"scroll", &"VScrollBar", track)
	t.set_stylebox(&"grabber", &"VScrollBar", grab)
	t.set_stylebox(&"grabber_highlight", &"VScrollBar", grab_hot)
	t.set_stylebox(&"grabber_pressed", &"VScrollBar", grab_hot)
	# Progress bars (the model download): a sunken track, the fill in the accent.
	t.set_stylebox(&"background", &"ProgressBar", _box(WELL, LINE, RADIUS_CONTROL, 0, 0))
	t.set_stylebox(&"fill", &"ProgressBar", _box(ACCENT, ACCENT, RADIUS_CONTROL, 0, 0))

	# A slim slider (the Map editor's rotation): a sunken groove, an accent fill, a gold knob.
	var groove := _box(WELL, LINE, 3, 0, 0)
	groove.content_margin_top = 3
	groove.content_margin_bottom = 3
	t.set_stylebox(&"slider", &"HSlider", groove)
	t.set_stylebox(&"grabber_area", &"HSlider", _box(_alpha(ACCENT, 0.55), _alpha(ACCENT, 0.55), 3, 0, 0))
	t.set_stylebox(&"grabber_area_highlight", &"HSlider", _box(ACCENT, ACCENT, 3, 0, 0))
	for icon_name: StringName in [&"grabber", &"grabber_highlight", &"grabber_disabled"]:
		t.set_icon(icon_name, &"HSlider", _knob(GOLD if icon_name != &"grabber_disabled" else LINE))
	_add_joined_segments(t)
	_theme = t
	return t


## Draw the same switch at each theme's native size in pixels so the rim stays one pixel wide.
static func _set_switches(t: Theme, size: Vector2i) -> void:
	for pair: Array in [[&"unchecked", false, 1.0], [&"checked", true, 1.0], [&"unchecked_disabled", false, 0.4],
			[&"checked_disabled", true, 0.4]]:
		var icon := _switch(pair[1], pair[2], size)
		t.set_icon(pair[0], &"CheckButton", icon)
		t.set_icon(StringName(String(pair[0]) + "_mirrored"), &"CheckButton", icon)


static func _switch(on: bool, alpha: float, size: Vector2i) -> ImageTexture:
	var img := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
	var radius := size.y * 0.5
	var knob_radius := roundf(radius * 0.7)
	var fill := _alpha(GOLD, 0.25) if on else WELL
	var rim := GOLD if on else CHECK_RIM
	var knob_at := Vector2(size.x - radius if on else radius, radius)
	var knob_colour := GOLD if on else MUTED
	for y in size.y:
		for x in size.x:
			var p := Vector2(x + 0.5, y + 0.5)
			var along := clampf(p.x, radius, size.x - radius)
			var d := p.distance_to(Vector2(along, radius)) - radius   # the pill's signed distance
			var colour := Color(0, 0, 0, 0)
			var cover := clampf(0.5 - d, 0.0, 1.0)
			if cover > 0.0:
				var edge := clampf(d + 1.5, 0.0, 1.0)   # the outer pixel of the pill is its rim
				colour = fill.lerp(rim, edge)
				colour.a *= cover
			var knob := clampf(0.5 - (p.distance_to(knob_at) - knob_radius), 0.0, 1.0)
			if knob > 0.0:
				colour = colour.blend(Color(knob_colour, knob))
			img.set_pixel(x, y, Color(colour.r, colour.g, colour.b, colour.a * alpha))
	return ImageTexture.create_from_image(img)


## A round knob texture (slider grabber) in `color`.
static func _knob(color: Color, d: int = 16) -> ImageTexture:
	var img := Image.create(d, d, false, Image.FORMAT_RGBA8)
	for y in d:
		for x in d:
			var dist := Vector2(x + 0.5, y + 0.5).distance_to(Vector2(d / 2.0, d / 2.0))
			img.set_pixel(x, y, Color(color.r, color.g, color.b, clampf(d / 2.0 - dist, 0.0, 1.0)))
	return ImageTexture.create_from_image(img)


## The menu's check box, MENU_CHECK square: off a well with a 1 px CHECK_RIM rim, on gold with the dark tick.
static func _menu_check(on: bool) -> ImageTexture:
	var tick := ("<path d='M6 11.5l3.3 3.3L16 8' fill='none' stroke='#%s' stroke-width='2.2' stroke-linecap='round' "
		+ "stroke-linejoin='round'/>") % ON_GOLD.to_html(false) if on else ""
	var fill := GOLD if on else WELL
	var svg := ("<svg xmlns='http://www.w3.org/2000/svg' width='%d' height='%d' viewBox='0 0 22 22'><rect x='0.5' y='0.5' "
		+ "width='21' height='21' rx='4' fill='#%s' fill-opacity='%.2f' stroke='#%s' stroke-width='1'/>%s</svg>") % [
		MENU_CHECK, MENU_CHECK, fill.to_html(false), fill.a, (GOLD if on else CHECK_RIM).to_html(false), tick]
	var img := Image.new()
	img.load_svg_from_string(svg)
	return ImageTexture.create_from_image(img)


## A key cap at the right of `button`, centred on its label's line (sheets 02-04 .key): one placement for every cap.
static func place_key_cap(button: Button, cap: Label) -> Label:
	cap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.set_anchors_preset(Control.PRESET_CENTER_RIGHT)
	cap.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	cap.grow_vertical = Control.GROW_DIRECTION_BOTH
	cap.offset_left = -MENU_CAP_INSET
	cap.offset_right = -MENU_CAP_INSET
	button.add_child(cap)
	return cap


## The way back of a menu page or of the setup (sheets 02, 03, 07 .back): the chevron, the whole `text` and the Esc cap
## in ONE frame that hugs them - the boxes' right padding is the cap's room, so the button's minimum width comes from its
## own content and the label is never clipped. `framed` rests in the bordered button box (the setup); the bare page
## way back shows its frame on hover only. The accent ring is the keyboard's: openers focus it with grab_focus(true).
static func back_button(text: String, framed: bool) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.set_meta(UiMotion.META_FLAT, true)   # no hover / focus pop: at a page's edge the grown frame was clipped
	b.icon = svg_icon("<svg xmlns='http://www.w3.org/2000/svg' width='48' height='48' viewBox='0 0 24 24' fill='none' "
		+ "stroke='#fff' stroke-width='1.75' stroke-linecap='round' stroke-linejoin='round'><path d='M15 5l-7 7 7 7'/></svg>")
	b.add_theme_constant_override(&"icon_max_width", 16)
	b.add_theme_constant_override(&"h_separation", MENU_BACK_GAP)
	if framed:
		b.theme_type_variation = BUTTON
		b.custom_minimum_size.y = MENU_H_ACTION
	else:
		b.add_theme_font_size_override(&"font_size", 16)
		b.add_theme_color_override(&"font_color", MUTED)
		b.add_theme_color_override(&"font_focus_color", MUTED)
		for c: StringName in [&"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color"]:
			b.add_theme_color_override(c, INK)
	var cap := place_key_cap(b, key_cap("Esc"))
	var fit := func() -> void: _back_boxes(b, framed, MENU_CAP_INSET + cap.size.x + MENU_BACK_GAP)
	fit.call()
	cap.resized.connect(fit)   # the cap's width is known once the theme reaches it
	return b


## Every state of the way back pads the same, the cap's room on the right; the focus box is a bare accent ring.
static func _back_boxes(b: Button, framed: bool, room: float) -> void:
	var pad_x := MENU_PAD_BUTTON_X if framed else MENU_CAP_INSET
	var pad_y := 0 if framed else MENU_BACK_PAD_Y
	var press := _box(_alpha(ACCENT, PRESS_ALPHA), ACCENT, RADIUS_CONTROL, 0, 0)
	var rest: StyleBox = _box(FILL, LINE, RADIUS_CONTROL, 0, 0) if framed else StyleBoxEmpty.new()
	var boxes := {&"normal": rest, &"hover": _box(_alpha(ACCENT, HOVER_ALPHA), ACCENT, RADIUS_CONTROL, 0, 0),
		&"pressed": press, &"hover_pressed": press, &"disabled": rest.duplicate(),
		&"focus": _box(Color(0, 0, 0, 0), ACCENT, RADIUS_CONTROL, 0, 0)}
	for state: StringName in boxes:
		var s: StyleBox = boxes[state]
		s.content_margin_left = pad_x
		s.content_margin_right = room
		s.content_margin_top = pad_y
		s.content_margin_bottom = pad_y
		b.add_theme_stylebox_override(state, s)


## `icon` at `alpha` of its own opacity (a disabled check box).
static func _dimmed(icon: Texture2D, alpha: float) -> ImageTexture:
	var img := Image.new()
	img.copy_from(icon.get_image())   # a copy: an imported texture hands out its own cached image (measured)
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			img.set_pixel(x, y, Color(c.r, c.g, c.b, c.a * alpha))
	return ImageTexture.create_from_image(img)


# ===== Builder =====

## Styles a window root: its whole subtree resolves the variants from theme().
static func apply(root: Control) -> void:
	root.theme = theme()
	if root is PanelContainer:
		root.theme_type_variation = PANEL_VARIANT


## A focus-less button of `variant`, filling its row. `height` < 0 takes the variant's default.
static func button(text: String, variant: StringName = BUTTON, height: int = -1) -> Button:
	var b := Button.new()
	b.text = text
	b.theme_type_variation = variant
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.custom_minimum_size = Vector2(0, height if height >= 0 else _default_height(variant))
	return b


## Marks a SEGMENT / PIP button selected (gold segment, accent pip) or back to resting.
static func set_selected(b: Button, selected: bool) -> void:
	var base := String(b.theme_type_variation).trim_suffix(SELECTED_SUFFIX)
	b.theme_type_variation = StringName(base + SELECTED_SUFFIX) if selected else StringName(base)


static func is_selected(b: Button) -> bool:
	return String(b.theme_type_variation).ends_with(SELECTED_SUFFIX)


## A window that scrolls down only. The bar's space is always kept free, so the width of its lines never hangs on the bar. Where a bar takes
## its space only while it shows, a line wraps beside it, the lines no longer fit, without the bar they fit again, and so on: within one
## frame without end, until the engine's message queue is full and the game ends. A scene writes it as `vertical_scroll_mode = 4`.
static func scroll_down(scroll: ScrollContainer) -> void:
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE


## The width that stays free beside the lines of such a window, in px: where the content has an edge to keep, it comes out of the padding.
static func bar_space(scroll: ScrollContainer) -> int:
	return int(scroll.get_v_scroll_bar().get_minimum_size().x) + scroll.get_theme_constant(&"scrollbar_h_separation")


## A label in one of the text roles (BODY, CAPTION, EYEBROW, VALUE, NOTE, SMALL, HIT).
static func label(text: String, variant: StringName = CAPTION) -> Label:
	var l := Label.new()
	l.text = text
	l.theme_type_variation = variant
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l


## A row of equal buttons — a segmented group (SEGMENT) or a pip row (PIP). The buttons are the
## row's children, in `texts` order.
static func button_row(texts: Array, variant: StringName, height: int = -1) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", GAP_CONTROL)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for text: Variant in texts:
		row.add_child(button(str(text), variant, height))
	return row


## "Caption  [content]": a muted label column, then the content filling the rest.
static func field_row(caption: String, content: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", GAP_SECTION)
	var l := label(caption, CAPTION)
	l.custom_minimum_size = Vector2(CAPTION_W, 0)
	row.add_child(l)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(content)
	return row


## A stepper: one ghost button per delta (negatives left of `middle`, positives right), each
## pressing on_step(delta). Buttons are named "<name_prefix><delta>" ("Modifier+1"). `sign_only`
## labels a single-step stepper "−" / "+" so the steps never read like the value between them.
static func stepper(deltas: Array, middle: Control, on_step: Callable, name_prefix: String = "Step",
		sign_only: bool = false) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", GAP_CONTROL)
	middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var placed_middle := false
	for d: Variant in deltas:
		var delta := int(d)
		if delta > 0 and not placed_middle:
			row.add_child(middle)
			placed_middle = true
		var b := button(step_text(delta, sign_only), BUTTON, H_PIP)
		b.name = "%s%+d" % [name_prefix, delta]
		b.pressed.connect(on_step.bind(delta))
		row.add_child(b)
	if not placed_middle:
		row.add_child(middle)
	return row


## "−10" / "+5" (or just "−" / "+" with `sign_only`): a step label with the typographic minus.
static func step_text(delta: int, sign_only: bool = false) -> String:
	if sign_only:
		return "+" if delta > 0 else GLYPH_MINUS
	return ("+%d" % delta) if delta > 0 else (GLYPH_MINUS + str(absi(delta)))


## A sunken card (counter, result, log) holding `child`.
static func card(child: Control = null) -> PanelContainer:
	var c := PanelContainer.new()
	c.theme_type_variation = CARD
	if child != null:
		c.add_child(child)
	return c


## The window header: eyebrow title left, its control right — a collapse control ("CollapseButton")
## or, for a window that lives in the tool rail or over the table, a close control ("CloseButton", ×).
static func panel_header(title: String, closes: bool = false) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "Header"
	row.add_theme_constant_override(&"separation", GAP_ROW)
	var t := label(title.to_upper(), EYEBROW)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(t)
	var b := button(GLYPH_CLOSE if closes else GLYPH_COLLAPSE, ICON, ICON_BUTTON)
	b.name = "CloseButton" if closes else "CollapseButton"
	b.tooltip_text = "Close" if closes else "Collapse"
	b.custom_minimum_size = Vector2(ICON_BUTTON, ICON_BUTTON)
	b.size_flags_horizontal = Control.SIZE_SHRINK_END
	row.add_child(b)
	return row


## A full menu sheet's close box (sheets 05, 09): 44 px with a framed rim and a thin drawn cross in place of the glyph.
static func sheet_close_box(b: Button) -> void:
	b.text = ""
	b.icon = svg_icon("<svg xmlns='http://www.w3.org/2000/svg' width='48' height='48' viewBox='0 0 24 24' fill='none' "
		+ "stroke='#fff' stroke-width='1.5' stroke-linecap='round'><path d='M6 6l12 12M18 6L6 18'/></svg>")
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.expand_icon = false
	b.add_theme_constant_override(&"icon_max_width", 18)
	b.custom_minimum_size = Vector2(MENU_SHEET_CLOSE, MENU_SHEET_CLOSE)


## A key of a shortcut hint ("Shift", "G") — a label, not a button.
static func key_cap(text: String) -> Label:
	var l := label(text, KEYCAP)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l


## A key cap on a gold row or button (mockup .key.on-gold): the dark ink at 16 % as fill and 35 % as rim, mono 14 px (the menu view's 14 px floor).
static func key_cap_on_gold(text: String) -> Label:
	var l := label(text, KEYCAP)
	l.add_theme_font_override(&"font", mono())
	l.add_theme_font_size_override(&"font_size", 14)
	l.add_theme_color_override(&"font_color", ON_GOLD)
	l.add_theme_stylebox_override(&"normal", _box(_alpha(ON_GOLD, 0.16), _alpha(ON_GOLD, 0.35), RADIUS_KEYCAP, 6, 1))
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return l


## A key cap you can click: pressing it does what pressing that key does (the caller wires it).
static func key_button(text: String, tooltip: String) -> Button:
	var b := button(text, KEY, H_KEYCAP)
	b.tooltip_text = tooltip
	b.size_flags_horizontal = Control.SIZE_SHRINK_END
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return b


## A tool line (mockup .tool-line): the action's name left, then its keys — key_cap hints and / or
## key_button actions — right. The line itself is a frame, not a button.
static func tool_line(text: String, keys: Array) -> PanelContainer:
	var line := PanelContainer.new()
	line.theme_type_variation = TOOL_LINE
	line.custom_minimum_size = Vector2(0, H_ACTION)
	line.mouse_filter = Control.MOUSE_FILTER_STOP
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", GAP_CONTROL)
	var l := label(text, BODY)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	for k: Variant in keys:
		row.add_child(k as Control)
	line.add_child(row)
	return line


## An action line: a full-width ghost button, its name left and an optional hint glyph right
## (GLYPH_GO for "opens something"). A switch line shows its state with set_selected.
static func action_line(text: String, trailing: String = "") -> Button:
	var b := button(text, BUTTON, H_ACTION)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.add_theme_constant_override(&"h_separation", GAP_ROW)
	if trailing != "":
		var t := label(trailing, HIT)
		t.name = "Trailing"
		t.mouse_filter = Control.MOUSE_FILTER_IGNORE
		t.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		t.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		t.offset_right = -PAD_CARD_X - 2
		b.add_child(t)
	return b


## A tool-rail button: its icon above a small label; the open tool is set_selected (gold).
static func rail_button(text: String, icon: Texture2D) -> Button:
	var b := button(text, RAIL, H_RAIL)
	b.icon = icon
	b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	b.custom_minimum_size = Vector2(W_RAIL, H_RAIL)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	return b


## A top-bar state chip (mockup .chip): spaced capitals in the variant's tint, a side dot for a turn.
## It paints, so it owns its pixels (STOP).
static func chip(text: String, variant: StringName = CHIP) -> PanelContainer:
	var c := PanelContainer.new()
	c.custom_minimum_size = Vector2(0, H_BAR)
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	var row := HBoxContainer.new()
	row.name = "Row"
	row.add_theme_constant_override(&"separation", GAP_ROW - 2)
	c.add_child(row)
	var dot := Panel.new()
	dot.name = "Dot"
	dot.custom_minimum_size = Vector2(DOT, DOT)
	dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(dot)
	var l := label(text, EYEBROW)
	l.name = "Text"
	row.add_child(l)
	set_chip(c, text, variant)
	return c


## Sets a chip's text and tint (the turn chip turns from yours to the opponent's).
static func set_chip(c: PanelContainer, text: String, variant: StringName) -> void:
	c.theme_type_variation = variant
	var l := c.get_node("Row/Text") as Label
	l.text = text
	l.add_theme_color_override(&"font_color", CHIP_INK[variant])
	var dot := c.get_node("Row/Dot") as Panel
	dot.visible = (CHIP_DOT[variant] as Color).a > 0.0
	if dot.visible:
		var s := _box(CHIP_DOT[variant], CHIP_DOT[variant], int(DOT * 0.5), 0, 0)
		s.set_border_width_all(0)
		dot.add_theme_stylebox_override(&"panel", s)


## The colour of a pill / link tone.
static func tone_color(tone: StringName) -> Color:
	match tone:
		TONE_GOLD:
			return GOLD
		TONE_WARN:
			return WARN
		TONE_MUTED:
			return MUTED
		TONE_OK:
			return OK
		TONE_DANGER:
			return DANGER
		_:
			return ACCENT


## A tone as text on a panel: its colour, the danger red lifted so it stays readable at 14 px.
static func tone_ink(tone: StringName) -> Color:
	return DANGER.lightened(DANGER_INK_LIFT) if tone == TONE_DANGER else tone_color(tone)


## A status pill's box (mockup .pill): lit = the tone (gold solid, the others a tint), unlit = a ghost;
## hovered = the tone's rim.
static func pill_box(tone: StringName, lit: bool, hovered: bool = false) -> StyleBoxFlat:
	var c := tone_color(tone)
	var fill := FILL
	var rim := LINE
	if lit:
		fill = c if tone == TONE_GOLD else _alpha(c, SELECTED_ALPHA)
		rim = c
		if hovered:
			fill = c.lightened(GOLD_HOVER_LIGHTEN) if tone == TONE_GOLD else _alpha(c, SELECTED_ALPHA + HOVER_ALPHA)
	elif hovered:
		fill = _alpha(c, HOVER_ALPHA)
		rim = c
	return _box(fill, rim, RADIUS_PILL, PAD_PILL_X, 3)


## A pill's text colour: dark on gold, the tone on a tint, muted when off.
static func pill_ink(tone: StringName, lit: bool) -> Color:
	if not lit:
		return MUTED
	return ON_GOLD if tone == TONE_GOLD else tone_color(tone)


## A rule / spell link's box (mockup .rule-link): no fill, a soft underline rule in the tone.
static func link_box(tone: StringName, hovered: bool = false) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0, 0, 0, 0)
	s.border_width_bottom = BORDER
	s.border_color = tone_color(tone) if hovered else _alpha(tone_color(tone), 0.45)
	s.content_margin_bottom = 1
	return s


## A hover tooltip's box (rule descriptions): the sheet fill with the window rim.
static func tooltip_box() -> StyleBoxFlat:
	return _box(SHEET_FILL, LINE_SOFT, RADIUS_CARD, PAD_CARD_X, PAD_CARD_Y)


## A warning strip's box (coherency): a warn tint with a warn rim.
static func warning_box() -> StyleBoxFlat:
	return _box(_alpha(WARN, 0.12), _alpha(WARN, 0.55), RADIUS_CARD, PAD_CARD_X, PAD_CARD_Y)


## Dresses a button that must keep its own font (the ☰ menu button: Inter has no ☰) in a variant's
## boxes, without the variant's side padding.
static func borrow_look(b: Button, variant: StringName) -> void:
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled", &"focus"]:
		b.add_theme_stylebox_override(state, _pad_x(theme().get_stylebox(state, variant), 0))


## The two gold corner brackets of a chosen block (sheets 02, 02b, 07 .brackets): top left and bottom right, drawn on the
## block's own frame line with a rounded bend - one drawing for every menu block that carries them.
static func draw_corner_brackets(block: Control) -> void:
	var gold := _alpha(GOLD, 0.9)
	var bend := float(BRACKET_BEND)
	for corner: Array in [[Vector2(0.5, 0.5), Vector2.ONE, PI], [block.size - Vector2(0.5, 0.5), -Vector2.ONE, 0.0]]:
		var at: Vector2 = corner[0]
		var way: Vector2 = corner[1]
		block.draw_arc(at + way * bend, bend, corner[2], corner[2] + PI / 2.0, 6, gold, BRACKET_LINE, true)
		block.draw_line(at + Vector2(bend * way.x, 0), at + Vector2(BRACKET_LEG * way.x, 0), gold, BRACKET_LINE, true)
		block.draw_line(at + Vector2(0, bend * way.y), at + Vector2(0, BRACKET_LEG * way.y), gold, BRACKET_LINE, true)


## A crisp, state-tinted icon from an inline SVG (white strokes on transparent, 48 x 48 view box);
## drawn at RAIL_ICON, rendered at twice that so it stays sharp at 2560 x 1440.
static func svg_icon(svg: String) -> ImageTexture:
	var img := Image.new()
	img.load_svg_from_string(svg, RAIL_ICON * 2 / 48.0)
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## Gives `scrim` the blur of the menu's sheets while backdrop_blur is on; its colour's alpha still fades it.
static func blur_behind(scrim: ColorRect) -> void:
	if not backdrop_blur:
		return
	if _blur == null:
		_blur = ShaderMaterial.new()
		_blur.shader = load("res://shaders/sheet_blur.gdshader")
		_blur.set_shader_parameter(&"scrim_alpha", SCRIM.a)
	scrim.material = _blur


## A modal sheet over a dimmed screen (mockup .overlay / .sheet): {"root": the full-screen holder,
## "sheet": the centred PanelContainer, "body": its content VBox, "close": the × button}.
static func overlay_sheet(title: String, width: int) -> Dictionary:
	var root := Control.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.theme = theme()
	var scrim := ColorRect.new()
	scrim.name = "Scrim"
	scrim.color = SCRIM
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	blur_behind(scrim)
	root.add_child(scrim)
	var centre := CenterContainer.new()
	centre.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(centre)
	var sheet := PanelContainer.new()
	sheet.name = "Sheet"
	sheet.theme_type_variation = SHEET
	sheet.custom_minimum_size = Vector2(width, 0)
	centre.add_child(sheet)
	var body := VBoxContainer.new()
	body.add_theme_constant_override(&"separation", GAP_SECTION)
	sheet.add_child(body)
	var header := panel_header(title, true)
	body.add_child(header)
	return {"root": root, "sheet": sheet, "body": body, "close": header.get_node("CloseButton")}


## A unit dialog's frame (Wounds, Caster points): `dialog` fills the screen over the scrim and
## owns every click; a centred house panel holds the VBox it returns, headed by the eyebrow `title`. The
## node names are the dialogs' scene paths (Panel/Margin/VBox), which the dialogs and the table look up.
static func dialog_frame(dialog: Control, title: String, min_size: Vector2) -> VBoxContainer:
	dialog.theme = theme()
	dialog.set_anchors_preset(Control.PRESET_FULL_RECT)
	dialog.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = SCRIM
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	dialog.add_child(bg)
	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.theme_type_variation = PANEL_VARIANT
	panel.custom_minimum_size = min_size
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	dialog.add_child(panel)
	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.mouse_filter = Control.MOUSE_FILTER_PASS
	panel.add_child(margin)
	var vbox := VBoxContainer.new()
	vbox.name = "VBox"
	vbox.add_theme_constant_override(&"separation", GAP_ROW)
	vbox.mouse_filter = Control.MOUSE_FILTER_PASS
	margin.add_child(vbox)
	vbox.add_child(label(title, EYEBROW))
	return vbox


## A dialog's "−  value  +" row (the dice window's stepper): the steps are named MinusButton / PlusButton
## and press on_step(-1) / on_step(+1).
static func step_row(row_name: String, value: Label, on_step: Callable) -> HBoxContainer:
	var row := stepper([-1, 1], value, on_step, "Step", true)
	row.name = row_name
	row.get_node("Step-1").name = "MinusButton"
	row.get_node("Step+1").name = "PlusButton"
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	return row


## Folds a window to its header or unfolds it: hides / shows `body`, flips the collapse glyph and
## lets the window shrink toward its anchored edge (a bottom-anchored window keeps its bottom edge,
## a top-anchored one its top edge), restoring the expanded rect on unfold.
static func set_collapsed(panel: Control, body: Array, collapse_button: Button, collapsed: bool) -> void:
	for node: Variant in body:
		(node as CanvasItem).visible = not collapsed
	collapse_button.text = GLYPH_EXPAND if collapsed else GLYPH_COLLAPSE
	collapse_button.tooltip_text = "Expand" if collapsed else "Collapse"
	var grows_up := panel.grow_vertical == Control.GROW_DIRECTION_BEGIN
	if collapsed:
		if not panel.has_meta(_META_EXPANDED_OFFSET):
			panel.set_meta(_META_EXPANDED_OFFSET, panel.offset_top if grows_up else panel.offset_bottom)
		# A zero-height rect: the minimum size re-grows it away from the anchored edge.
		if grows_up:
			panel.offset_top = panel.offset_bottom
		else:
			panel.offset_bottom = panel.offset_top
	elif panel.has_meta(_META_EXPANDED_OFFSET):
		if grows_up:
			panel.offset_top = panel.get_meta(_META_EXPANDED_OFFSET)
		else:
			panel.offset_bottom = panel.get_meta(_META_EXPANDED_OFFSET)
		panel.remove_meta(_META_EXPANDED_OFFSET)


# ===== Internals =====

static func _default_height(variant: StringName) -> int:
	match StringName(String(variant).trim_suffix(SELECTED_SUFFIX)):
		SEGMENT:
			return H_SEGMENT
		PRIMARY:
			return H_ACTION
		ICON:
			return ICON_BUTTON
		BAR_BUTTON, BAR_PRIMARY:
			return H_BAR
		_:
			return H_PIP


## A segment group drawn as one control (house.css .seg): the first and the last segment keep their outer corners, every
## inner corner is square and neighbours share one rim line. Each child keeps its selection (set_selected).
static func join_segments(row: BoxContainer) -> void:
	row.add_theme_constant_override(&"separation", 0)
	var shown := row.get_children().filter(func(n: Node) -> bool: return n is Button and (n as Button).visible)
	for i in shown.size():
		var b := shown[i] as Button
		var place := SEG_ONLY if shown.size() == 1 else SEG_FIRST if i == 0 else SEG_LAST if i == shown.size() - 1 else SEG_MID
		var on := is_selected(b)
		b.theme_type_variation = StringName(String(SEGMENT) + place)
		set_selected(b, on)


## The joined variants of SEGMENT (and its selected look) in `t`: copies with square inner corners, no left rim after
## the first.
static func _add_joined_segments(t: Theme) -> void:
	for place: String in [SEG_ONLY, SEG_FIRST, SEG_MID, SEG_LAST]:
		for from: StringName in [SEGMENT, _on(SEGMENT)]:
			var to := StringName(String(SEGMENT) + place + (SELECTED_SUFFIX if from != SEGMENT else ""))
			t.set_type_variation(to, &"Button")
			for kind: int in [Theme.DATA_TYPE_COLOR, Theme.DATA_TYPE_CONSTANT, Theme.DATA_TYPE_FONT, Theme.DATA_TYPE_FONT_SIZE]:
				for item: StringName in t.get_theme_item_list(kind, from):
					t.set_theme_item(kind, item, to, t.get_theme_item(kind, item, from))
			for item: StringName in t.get_stylebox_list(from):
				var box := t.get_stylebox(item, from).duplicate() as StyleBox
				if box is StyleBoxFlat:
					var flat := box as StyleBoxFlat
					if place in [SEG_MID, SEG_LAST]:
						flat.corner_radius_top_left = 0
						flat.corner_radius_bottom_left = 0
						flat.border_width_left = 0
					if place in [SEG_FIRST, SEG_MID]:
						flat.corner_radius_top_right = 0
						flat.corner_radius_bottom_right = 0
				t.set_stylebox(item, to, box)


static func _on(variant: StringName) -> StringName:
	return StringName(String(variant) + SELECTED_SUFFIX)


static func _alpha(c: Color, a: float) -> Color:
	return Color(c.r, c.g, c.b, c.a * a if c.a < 1.0 else a)


static func _box(fill: Color, rim: Color, radius: int, pad_x: int, pad_y: int) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = fill
	s.border_color = rim
	s.set_border_width_all(BORDER)
	s.set_corner_radius_all(radius)
	s.anti_aliasing = true
	s.content_margin_left = pad_x
	s.content_margin_right = pad_x
	s.content_margin_top = pad_y
	s.content_margin_bottom = pad_y
	return s


static func _radius(s: StyleBoxFlat, radius: int) -> StyleBoxFlat:
	var copy := s.duplicate() as StyleBoxFlat
	copy.set_corner_radius_all(radius)
	return copy


static func _pad_x(s: StyleBox, pad_x: int) -> StyleBox:
	var copy := s.duplicate() as StyleBox
	copy.content_margin_left = pad_x
	copy.content_margin_right = pad_x
	return copy


static func _button_variant(t: Theme, v: StringName, rest: StyleBox, hover: StyleBox, press: StyleBox,
		off: StyleBox, ink: Color, font_size: int) -> void:
	t.set_type_variation(v, &"Button")
	t.set_stylebox(&"normal", v, rest)
	t.set_stylebox(&"hover", v, hover)
	t.set_stylebox(&"pressed", v, press)
	t.set_stylebox(&"hover_pressed", v, press)
	t.set_stylebox(&"disabled", v, off)
	t.set_stylebox(&"focus", v, StyleBoxEmpty.new())
	for c: StringName in [&"font_color", &"font_hover_color", &"font_pressed_color", &"font_hover_pressed_color", &"font_focus_color"]:
		t.set_color(c, v, ink)
	t.set_color(&"font_disabled_color", v, _alpha(MUTED, DISABLED_ALPHA + 0.1))
	t.set_font_size(&"font_size", v, font_size)


static func _label_variant(t: Theme, v: StringName, ink: Color, font_size: int) -> void:
	t.set_type_variation(v, &"Label")
	t.set_color(&"font_color", v, ink)
	t.set_font_size(&"font_size", v, font_size)
