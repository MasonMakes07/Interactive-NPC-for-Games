extends RefCounted
## A warm, dark-wood look for the game's UI (chat box, top bar, loading screen),
## built in code. Apply it to a Control and its children inherit it.

const TEXT := Color(0.94, 0.89, 0.78)
const ACCENT := Color(0.86, 0.66, 0.36)


static func make() -> Theme:
	var theme := Theme.new()

	var panel := _box(Color(0.13, 0.1, 0.08, 0.94), Color(0.55, 0.42, 0.25), 2, 10, 14)
	panel.shadow_color = Color(0, 0, 0, 0.45)
	panel.shadow_size = 8
	theme.set_stylebox("panel", "PanelContainer", panel)
	theme.set_stylebox("panel", "Panel", panel)

	var log_box := _box(Color(0.08, 0.06, 0.05, 0.6), Color(0.3, 0.23, 0.15), 1, 6, 10)
	theme.set_stylebox("normal", "RichTextLabel", log_box)
	theme.set_color("default_color", "RichTextLabel", TEXT)

	theme.set_stylebox("normal", "LineEdit", _box(Color(0.07, 0.05, 0.04), Color(0.42, 0.32, 0.2), 1, 6, 8))
	theme.set_stylebox("focus", "LineEdit", _box(Color(0, 0, 0, 0), ACCENT, 2, 6, 8))
	theme.set_stylebox("read_only", "LineEdit", _box(Color(0.1, 0.08, 0.07), Color(0.3, 0.23, 0.15), 1, 6, 8))
	theme.set_color("font_color", "LineEdit", TEXT)
	theme.set_color("font_placeholder_color", "LineEdit", Color(TEXT, 0.4))
	theme.set_color("caret_color", "LineEdit", ACCENT)

	theme.set_stylebox("normal", "Button", _box(Color(0.38, 0.26, 0.15), Color(0.6, 0.45, 0.26), 1, 6, 10))
	theme.set_stylebox("hover", "Button", _box(Color(0.48, 0.33, 0.18), ACCENT, 1, 6, 10))
	theme.set_stylebox("pressed", "Button", _box(Color(0.28, 0.19, 0.11), ACCENT, 1, 6, 10))
	theme.set_stylebox("disabled", "Button", _box(Color(0.22, 0.18, 0.15), Color(0.32, 0.27, 0.22), 1, 6, 10))
	theme.set_stylebox("focus", "Button", _box(Color(0, 0, 0, 0), ACCENT, 1, 6, 10))
	theme.set_color("font_color", "Button", TEXT)
	theme.set_color("font_hover_color", "Button", Color(1, 0.95, 0.85))
	theme.set_color("font_disabled_color", "Button", Color(TEXT, 0.4))

	theme.set_color("font_color", "Label", TEXT)
	return theme


static func _box(bg: Color, border: Color, border_width: int, radius: int, margin: int) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.set_border_width_all(border_width)
	box.set_corner_radius_all(radius)
	box.set_content_margin_all(margin)
	box.content_margin_top = margin * 0.6
	box.content_margin_bottom = margin * 0.6
	return box
