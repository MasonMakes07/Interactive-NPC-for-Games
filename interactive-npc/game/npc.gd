extends StaticBody2D
## An NPC standing in the world: a colored circle with a name. Walk close and
## press E to talk. Its character sheet comes from `sheet_path`.

const RADIUS := 16.0
## How close the player must be to talk.
const TALK_DISTANCE := 70.0

@export_file("*.json") var sheet_path := ""
@export var color := Color(0.9, 0.55, 0.2)

var character: NPCCharacter


func _ready() -> void:
	character = NPCCharacter.from_json(sheet_path)
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = RADIUS
	shape.shape = circle
	add_child(shape)

	var label := Label.new()
	label.text = character.display_name if character else "?"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.size = Vector2(120, 20)
	label.position = Vector2(-60, -RADIUS - 24)
	add_child(label)


func can_talk_from(point: Vector2) -> bool:
	return character != null and global_position.distance_to(point) <= TALK_DISTANCE


func _draw() -> void:
	draw_circle(Vector2.ZERO, RADIUS, color)
	draw_arc(Vector2.ZERO, RADIUS, 0.0, TAU, 32, color.darkened(0.5), 2.0)
