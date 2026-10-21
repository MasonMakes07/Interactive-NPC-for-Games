extends StaticBody2D
## An NPC standing in the world, breathing gently, with a name above their head.
## Walk close and press E to talk; a speech bubble shows when you can. Its
## origin is at the feet. Its character sheet comes from `sheet_path`.

const Figure := preload("res://game/figure.gd")
## How close the player must be to talk.
const TALK_DISTANCE := 70.0

@export_file("*.json") var sheet_path := ""
## Colors for Figure.draw(): body, skin, legs, and optionally hair, apron, hood.
var look := {"body": Color(0.6, 0.4, 0.3), "skin": Color(0.9, 0.72, 0.58)}
## Set by the world when the player is close enough to talk.
var highlighted := false:
	set(value):
		highlighted = value
		queue_redraw()

var character: NPCCharacter
var _time := randf() * TAU


func _ready() -> void:
	character = NPCCharacter.from_json(sheet_path)
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 12.0
	shape.shape = circle
	add_child(shape)

	var label := Label.new()
	label.text = character.display_name if character else "?"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.size = Vector2(140, 20)
	label.position = Vector2(-70, -72)
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", Color(1.0, 0.95, 0.82))
	label.add_theme_color_override("font_outline_color", Color(0.1, 0.07, 0.05))
	label.add_theme_constant_override("outline_size", 5)
	add_child(label)


func _process(delta: float) -> void:
	_time += delta
	queue_redraw()


func can_talk_from(point: Vector2) -> bool:
	return character != null and global_position.distance_to(point) <= TALK_DISTANCE


func _draw() -> void:
	Figure.draw(self, look, sin(_time * 2.2) * 0.8, 0.0, 1)
	if highlighted:
		_draw_speech_bubble(Vector2(-13, -100 + sin(_time * 4.0) * 2.0))  # above the name


func _draw_speech_bubble(at: Vector2) -> void:
	var rect := Rect2(at, Vector2(26, 18))
	var box := StyleBoxFlat.new()
	box.bg_color = Color(1.0, 0.98, 0.92)
	box.border_color = Figure.OUTLINE
	box.set_border_width_all(1)
	box.set_corner_radius_all(7)
	draw_colored_polygon(PackedVector2Array([at + Vector2(5, 15), at + Vector2(12, 15), at + Vector2(2, 23)]), Color(1.0, 0.98, 0.92))
	draw_style_box(box, rect)
	for i in 3:
		draw_circle(at + Vector2(7 + i * 6, 9), 1.6, Figure.OUTLINE)
