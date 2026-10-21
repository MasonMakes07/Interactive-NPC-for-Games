extends CharacterBody2D
## The player: walks with WASD or the arrow keys, with a little walking bounce.
## Its origin is at the feet. The camera follows it. `frozen` stops movement
## (while loading or chatting).

const Figure := preload("res://game/figure.gd")
const SPEED := 220.0
const LOOK := {
	"body": Color(0.24, 0.38, 0.66),
	"skin": Color(0.96, 0.8, 0.66),
	"hair": Color(0.36, 0.23, 0.13),
	"legs": Color(0.2, 0.17, 0.15),
}

var frozen := true
var _facing := 1
var _walk_time := 0.0


func _ready() -> void:
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 10.0
	shape.shape = circle
	add_child(shape)


func _physics_process(delta: float) -> void:
	if frozen:
		velocity = Vector2.ZERO
	else:
		var direction := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
		direction += Vector2(
			float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
			float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
		velocity = direction.limit_length(1.0) * SPEED
		move_and_slide()
	if absf(velocity.x) > 1.0:
		_facing = 1 if velocity.x > 0.0 else -1
	_walk_time = _walk_time + delta if velocity.length() > 1.0 else 0.0
	queue_redraw()


func _draw() -> void:
	var swing := sin(_walk_time * 14.0)
	Figure.draw(self, LOOK, absf(swing) * 1.8, swing, _facing)
