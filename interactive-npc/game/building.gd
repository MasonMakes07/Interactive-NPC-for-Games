extends StaticBody2D
## A building drawn in code: shadow, stone walls, a shingled roof, a door, lit
## windows, and a name on the roof. Its origin is the middle of the front wall's
## base, so characters in front of it draw on top. `kind` adds a detail:
## "forge" (chimney smoke and an ember glow), "inn" (a lantern), "chapel" (a bell
## tower with the Dawn Mother's sun).

@export var size := Vector2(280, 160)
@export var wall_color := Color(0.55, 0.52, 0.48)
@export var roof_color := Color(0.42, 0.22, 0.18)
@export var title := ""
@export var kind := ""

var _time := 0.0


func _ready() -> void:
	var shape := CollisionShape2D.new()
	var box := RectangleShape2D.new()
	box.size = size
	shape.shape = box
	shape.position = Vector2(0, -size.y / 2.0)
	add_child(shape)

	if not title.is_empty():
		var label := Label.new()
		label.text = title
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.size = Vector2(size.x, 24)
		label.position = Vector2(-size.x / 2.0, -size.y + 14)
		label.add_theme_font_size_override("font_size", 16)
		label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.75))
		label.add_theme_color_override("font_outline_color", Color(0.12, 0.07, 0.05))
		label.add_theme_constant_override("outline_size", 6)
		add_child(label)

	if kind == "forge":
		var smoke := CPUParticles2D.new()
		smoke.position = Vector2(size.x / 2.0 - 46, -size.y - 34)
		smoke.amount = 14
		smoke.lifetime = 2.6
		smoke.direction = Vector2(0.3, -1)
		smoke.spread = 12.0
		smoke.gravity = Vector2(6, -8)
		smoke.initial_velocity_min = 14.0
		smoke.initial_velocity_max = 24.0
		smoke.scale_amount_min = 5.0
		smoke.scale_amount_max = 9.0
		var fade := Gradient.new()
		fade.set_color(0, Color(0.55, 0.55, 0.55, 0.55))
		fade.set_color(1, Color(0.7, 0.7, 0.7, 0.0))
		smoke.color_ramp = fade
		add_child(smoke)


func _process(delta: float) -> void:
	if kind in ["forge", "inn"]:
		_time += delta
		queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	var wall_top := -h * 0.45
	# Shadow falling down and to the right.
	draw_rect(Rect2(-w / 2.0 + 10, -h + 12, w, h), Color(0, 0, 0, 0.22))

	# Walls: stone with mortar lines.
	draw_rect(Rect2(-w / 2.0, wall_top, w, -wall_top), wall_color)
	for row in range(1, 4):
		var y := wall_top + row * (-wall_top / 4.0)
		draw_line(Vector2(-w / 2.0, y), Vector2(w / 2.0, y), wall_color.darkened(0.25), 1.0)
		var offset := 18.0 if row % 2 == 0 else 0.0
		var x := -w / 2.0 + offset
		while x < w / 2.0:
			draw_line(Vector2(x, y), Vector2(x, y - (-wall_top / 4.0)), wall_color.darkened(0.2), 1.0)
			x += 36.0

	# Roof: overhangs the walls, shingle rows, a dark ridge.
	var roof := Rect2(-w / 2.0 - 10, -h - 6, w + 20, h - (-wall_top) + 10)
	draw_rect(roof, roof_color)
	var shingle_y := roof.position.y + 12
	while shingle_y < roof.end.y:
		draw_line(Vector2(roof.position.x, shingle_y), Vector2(roof.end.x, shingle_y), roof_color.darkened(0.3), 2.0)
		shingle_y += 12.0
	draw_rect(Rect2(roof.position.x, roof.position.y, roof.size.x, 6), roof_color.darkened(0.45))
	draw_rect(Rect2(roof.position.x, roof.end.y - 3, roof.size.x, 3), roof_color.darkened(0.5))

	# Door with an arched top, and warm lit windows either side.
	var door := Rect2(-15, -38, 30, 38)
	draw_rect(door, Color(0.3, 0.19, 0.11))
	draw_circle(Vector2(0, -38), 15, Color(0.3, 0.19, 0.11))
	draw_line(Vector2(0, -50), Vector2(0, 0), Color(0.2, 0.12, 0.07), 1.5)
	draw_circle(Vector2(7, -18), 1.8, Color(0.85, 0.7, 0.3))
	for side in [-1, 1]:
		var window := Rect2(side * w * 0.28 - 13, wall_top + 14, 26, 22)
		draw_rect(window, Color(1.0, 0.82, 0.45))
		draw_rect(window, Color(0.25, 0.16, 0.1), false, 3.0)
		draw_line(window.get_center() - Vector2(0, 11), window.get_center() + Vector2(0, 11), Color(0.25, 0.16, 0.1), 2.0)

	match kind:
		"forge":
			draw_rect(Rect2(w / 2.0 - 58, -h - 34, 24, 34), Color(0.35, 0.33, 0.32))
			draw_rect(Rect2(w / 2.0 - 60, -h - 38, 28, 6), Color(0.25, 0.24, 0.23))
			var glow := 0.25 + 0.1 * sin(_time * 5.0) + 0.05 * sin(_time * 13.0)
			draw_circle(Vector2(-w * 0.28, wall_top + 25), 30, Color(1.0, 0.45, 0.1, glow * 0.5))
			draw_circle(Vector2(-40, -8), 10, Color(0.15, 0.15, 0.17))  # anvil base
			draw_rect(Rect2(-54, -20, 28, 8), Color(0.22, 0.22, 0.25))  # anvil top
		"inn":
			draw_line(Vector2(34, 0), Vector2(34, -48), Color(0.25, 0.16, 0.1), 3.0)
			draw_line(Vector2(34, -48), Vector2(48, -48), Color(0.25, 0.16, 0.1), 3.0)
			var flicker := 0.35 + 0.12 * sin(_time * 7.0) + 0.06 * sin(_time * 17.0)
			draw_circle(Vector2(48, -38), 18, Color(1.0, 0.75, 0.3, flicker * 0.5))
			draw_rect(Rect2(43, -44, 10, 12), Color(1.0, 0.85, 0.45))
			draw_rect(Rect2(43, -44, 10, 12), Color(0.2, 0.13, 0.08), false, 1.5)
		"chapel":
			var tower := Rect2(-22, -h - 46, 44, 52)
			draw_rect(tower, wall_color.lightened(0.05))
			draw_rect(Rect2(tower.position.x - 4, tower.position.y - 8, tower.size.x + 8, 10), roof_color.darkened(0.2))
			draw_circle(tower.get_center() + Vector2(0, -4), 9, Color(0.95, 0.75, 0.3))
			for i in 8:
				var angle := i * TAU / 8.0
				var center := tower.get_center() + Vector2(0, -4)
				draw_line(center + Vector2.from_angle(angle) * 11, center + Vector2.from_angle(angle) * 15, Color(0.95, 0.75, 0.3), 2.0)
