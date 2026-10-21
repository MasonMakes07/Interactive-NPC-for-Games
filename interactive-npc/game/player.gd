extends CharacterBody2D
## The player: a blue circle that walks with WASD or the arrow keys.
## The camera follows it. `frozen` stops movement (while loading or chatting).

const SPEED := 220.0
const RADIUS := 14.0

var frozen := true


func _ready() -> void:
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = RADIUS
	shape.shape = circle
	add_child(shape)


func _physics_process(_delta: float) -> void:
	if frozen:
		velocity = Vector2.ZERO
		return
	var direction := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	direction += Vector2(
		float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
		float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	velocity = direction.limit_length(1.0) * SPEED
	move_and_slide()


func _draw() -> void:
	draw_circle(Vector2.ZERO, RADIUS, Color(0.35, 0.6, 1.0))
	draw_arc(Vector2.ZERO, RADIUS, 0.0, TAU, 32, Color(0.1, 0.2, 0.4), 2.0)
