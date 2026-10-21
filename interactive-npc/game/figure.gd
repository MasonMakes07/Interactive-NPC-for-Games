extends RefCounted
## Draws a little person on any CanvasItem: shadow, legs, tunic, arms, head, hair.
## The origin is at their feet. `look` holds colors: body, skin, legs, and
## optionally hair, apron (a front panel), and hood (covers the hair).
## `bob` lifts the body (walking or breathing), `step` swings the legs (-1..1),
## and `facing` is -1 (left) or 1 (right).

const OUTLINE := Color(0.12, 0.09, 0.07)

static var _box := StyleBoxFlat.new()


static func draw(canvas: CanvasItem, look: Dictionary, bob := 0.0, step := 0.0, facing := 1) -> void:
	# Shadow: a squashed circle on the ground.
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, 0.4))
	canvas.draw_circle(Vector2.ZERO, 12.0, Color(0, 0, 0, 0.28))
	canvas.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	var legs: Color = look.get("legs", Color(0.24, 0.19, 0.16))
	canvas.draw_rect(Rect2(-6 + step * 2.0, -11, 5, 11), legs)
	canvas.draw_rect(Rect2(1 - step * 2.0, -11, 5, 11), legs)

	_box.bg_color = look.body
	_box.border_color = OUTLINE
	_box.set_border_width_all(1)
	_box.set_corner_radius_all(6)
	canvas.draw_style_box(_box, Rect2(-10, -30 - bob, 20, 22))
	if look.has("apron"):
		_box.bg_color = look.apron
		_box.set_border_width_all(0)
		_box.set_corner_radius_all(3)
		canvas.draw_style_box(_box, Rect2(-6, -25 - bob, 12, 16))
	var skin: Color = look.skin
	canvas.draw_circle(Vector2(-11, -19 - bob + step), 3.4, skin)
	canvas.draw_circle(Vector2(11, -19 - bob - step), 3.4, skin)

	var head := Vector2(0, -38 - bob)
	canvas.draw_circle(head, 9.0, OUTLINE)
	if look.has("hood"):
		canvas.draw_circle(head, 8.0, look.hood)
		canvas.draw_circle(head + Vector2(facing * 1.5, 1.5), 5.5, skin)
	else:
		canvas.draw_circle(head, 8.0, look.get("hair", skin))
		canvas.draw_circle(head + Vector2(facing * 1.5, 2.0), 6.5, skin)
	canvas.draw_circle(head + Vector2(facing * 3.5, 1.5), 1.2, OUTLINE)
