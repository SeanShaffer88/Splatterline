extends RefCounted
class_name UITheme
## Charcoal + crimson tactical theme, built in code so every screen shares it.

static var _theme: Theme = null

static func get_theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	var font := load("res://assets/fonts/AtkinsonHyperlegibleNext.ttf") as Font
	if font:
		t.default_font = font
	t.default_font_size = 17

	var panel := _box(GameState.UI_PANEL, 0, Color(0, 0, 0, 0))
	panel.content_margin_left = 12
	panel.content_margin_right = 12
	panel.content_margin_top = 10
	panel.content_margin_bottom = 10
	t.set_stylebox("panel", "PanelContainer", panel)
	t.set_stylebox("panel", "Panel", panel)

	var btn := _box(GameState.UI_PANEL_HI, 3, Color("#2F333B"))
	var btn_hover := _box(Color("#2C3038"), 3, GameState.UI_ACCENT)
	var btn_pressed := _box(GameState.UI_ACCENT, 3, GameState.UI_ACCENT)
	var btn_disabled := _box(Color("#191B1F"), 3, Color("#22252B"))
	for s in [btn, btn_hover, btn_pressed, btn_disabled]:
		(s as StyleBoxFlat).content_margin_left = 14
		(s as StyleBoxFlat).content_margin_right = 14
		(s as StyleBoxFlat).content_margin_top = 7
		(s as StyleBoxFlat).content_margin_bottom = 7
	for cls in ["Button", "OptionButton", "CheckButton", "CheckBox"]:
		t.set_stylebox("normal", cls, btn)
		t.set_stylebox("hover", cls, btn_hover)
		t.set_stylebox("pressed", cls, btn_pressed)
		t.set_stylebox("hover_pressed", cls, btn_pressed)
		t.set_stylebox("disabled", cls, btn_disabled)
		t.set_stylebox("focus", cls, StyleBoxEmpty.new())
		t.set_color("font_color", cls, GameState.UI_TEXT)
		t.set_color("font_hover_color", cls, Color.WHITE)
		t.set_color("font_pressed_color", cls, Color.WHITE)
		t.set_color("font_disabled_color", cls, GameState.UI_MUTED)
	t.set_color("font_color", "Label", GameState.UI_TEXT)
	t.set_color("default_color", "RichTextLabel", GameState.UI_TEXT)

	var popup := _box(Color("#1E2026"), 2, Color("#33363E"))
	t.set_stylebox("panel", "PopupMenu", popup)
	t.set_stylebox("hover", "PopupMenu", _box(GameState.UI_ACCENT, 0, Color(0, 0, 0, 0)))

	var slider := _box(Color("#2A2D34"), 2, Color(0, 0, 0, 0))
	slider.content_margin_top = 3
	slider.content_margin_bottom = 3
	t.set_stylebox("slider", "HSlider", slider)
	t.set_stylebox("grabber_area", "HSlider", _box(GameState.UI_ACCENT, 2, Color(0, 0, 0, 0)))
	t.set_stylebox("grabber_area_highlight", "HSlider", _box(GameState.UI_ACCENT.lightened(0.2), 2, Color(0, 0, 0, 0)))

	var tip := _box(Color("#0E0F12"), 3, GameState.UI_ACCENT)
	tip.content_margin_left = 8
	tip.content_margin_right = 8
	tip.content_margin_top = 6
	tip.content_margin_bottom = 6
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", GameState.UI_TEXT)

	t.set_type_variation("HeaderLabel", "Label")
	t.set_font_size("font_size", "HeaderLabel", 28)
	t.set_color("font_color", "HeaderLabel", Color.WHITE)
	t.set_type_variation("MutedLabel", "Label")
	t.set_color("font_color", "MutedLabel", GameState.UI_MUTED)
	t.set_font_size("font_size", "MutedLabel", 15)
	t.set_type_variation("AccentPanel", "PanelContainer")
	var accent := _box(GameState.UI_PANEL, 0, GameState.UI_ACCENT)
	accent.border_width_top = 3
	accent.border_width_left = 0
	accent.border_width_right = 0
	accent.border_width_bottom = 0
	accent.content_margin_left = 14
	accent.content_margin_right = 14
	accent.content_margin_top = 12
	accent.content_margin_bottom = 12
	t.set_stylebox("panel", "AccentPanel", accent)
	_theme = t
	return t

static func _box(bg: Color, radius: int, border: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.set_corner_radius_all(radius)
	if border.a > 0.0:
		s.set_border_width_all(1)
		s.border_color = border
	return s

static func label(text: String, variation: String = "", size: int = 0) -> Label:
	var l := Label.new()
	l.text = text
	if variation != "":
		l.theme_type_variation = variation
	if size > 0:
		l.add_theme_font_size_override("font_size", size)
	return l

static func button(text: String, tooltip: String = "") -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tooltip
	b.pressed.connect(func() -> void: Sfx.play_ui("click"))
	return b

static func option(items: Array, tooltip: String = "") -> OptionButton:
	var o := OptionButton.new()
	for it in items:
		o.add_item(str(it))
	o.tooltip_text = tooltip
	o.fit_to_longest_item = false
	return o
