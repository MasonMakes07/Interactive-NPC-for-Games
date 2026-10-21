extends StaticBody2D
## A leafy tree drawn in code. Its origin is the base of the trunk (which blocks
## movement); `variety` changes its size and shade.

@export var variety := 0


func _ready() -> void:
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 9.0
	shape.shape = circle
	add_child(shape)


func _draw() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = variety * 7919 + 13
	var grow := rng.randf_range(0.85, 1.25)
	var green := Color(0.22, 0.42, 0.2).lerp(Color(0.3, 0.5, 0.22), rng.randf())

	draw_set_transform(Vector2(6, 0), 0.0, Vector2(1.0, 0.45))
	draw_circle(Vector2.ZERO, 30 * grow, Color(0, 0, 0, 0.25))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	draw_rect(Rect2(-6 * grow, -34 * grow, 12 * grow, 34 * grow), Color(0.36, 0.24, 0.14))

	var canopy := Vector2(0, -58 * grow)
	var blobs := [Vector2(0, 0), Vector2(-16, 6), Vector2(16, 6), Vector2(-8, -12), Vector2(9, -13)]
	for blob in blobs:
		draw_circle(canopy + blob * grow, 21 * grow, green.darkened(0.35))
	for blob in blobs:
		draw_circle(canopy + blob * grow + Vector2(0, -2), 18 * grow, green)
	draw_circle(canopy + Vector2(-6, -16) * grow, 8 * grow, green.lightened(0.18))
