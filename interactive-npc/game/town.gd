extends Node2D
## The town's ground, drawn once: grass with tufts and flowers, dirt paths, the
## cobbled market square with its well and market props, and the stone town wall
## with a south gate. Collision for the wall, well, and props is added by the world.

## Footprint of each prop kind (width, depth), measured up from its base.
const PROP_SIZES := {"stall": Vector2(84, 34), "barrel": Vector2(22, 14), "crate": Vector2(24, 16)}

var world_size := Vector2(1600, 1000)
var square := Rect2(500, 450, 600, 330)
var well_at := Vector2(800, 615)
## Dirt paths, each a list of points.
var paths: Array[PackedVector2Array] = []
## Market props in the square: {kind: "stall" | "barrel" | "crate", at: base position, color}.
var props: Array[Dictionary] = [
	{"kind": "stall", "at": Vector2(610, 540), "color": Color(0.75, 0.25, 0.2)},
	{"kind": "stall", "at": Vector2(990, 540), "color": Color(0.25, 0.45, 0.7)},
	{"kind": "stall", "at": Vector2(610, 740), "color": Color(0.85, 0.7, 0.25)},
	{"kind": "barrel", "at": Vector2(1050, 700), "color": Color.WHITE},
	{"kind": "barrel", "at": Vector2(1074, 712), "color": Color.WHITE},
	{"kind": "crate", "at": Vector2(1040, 744), "color": Color.WHITE},
	{"kind": "barrel", "at": Vector2(540, 610), "color": Color.WHITE},
]
var wall_thickness := 24.0
var gate_width := 90.0

var _tufts: Array[Vector2] = []
var _flowers: Array[Dictionary] = []


func _ready() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	for i in 650:
		_tufts.append(Vector2(rng.randf_range(30, world_size.x - 30), rng.randf_range(30, world_size.y - 30)))
	var petals := [Color(0.95, 0.85, 0.3), Color(0.95, 0.95, 0.95), Color(0.85, 0.45, 0.6), Color(0.6, 0.6, 0.95)]
	for i in 120:
		_flowers.append({"at": Vector2(rng.randf_range(40, world_size.x - 40), rng.randf_range(40, world_size.y - 40)), "color": petals[rng.randi() % petals.size()]})


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, world_size), Color(0.35, 0.47, 0.28))
	for tuft in _tufts:
		if square.has_point(tuft):
			continue
		draw_line(tuft, tuft + Vector2(-2, -5), Color(0.27, 0.4, 0.22), 1.5)
		draw_line(tuft, tuft + Vector2(2, -6), Color(0.3, 0.44, 0.24), 1.5)

	for path in paths:
		draw_polyline(path, Color(0.5, 0.4, 0.28), 40.0, true)
		draw_polyline(path, Color(0.58, 0.47, 0.33), 32.0, true)
		for point in path:
			draw_circle(point, 20, Color(0.58, 0.47, 0.33))

	for flower in _flowers:
		if square.grow(10).has_point(flower.at) or _on_path(flower.at):
			continue
		draw_circle(flower.at, 2.2, flower.color)
		draw_circle(flower.at, 0.9, Color(0.95, 0.8, 0.2))

	_draw_square()
	_draw_well()
	for prop in props:
		_draw_prop(prop)
	_draw_wall()


func _on_path(point: Vector2) -> bool:
	for path in paths:
		for i in path.size() - 1:
			if Geometry2D.get_closest_point_to_segment(point, path[i], path[i + 1]).distance_to(point) < 24.0:
				return true
	return false


func _draw_square() -> void:
	draw_rect(square.grow(4), Color(0.42, 0.38, 0.33))
	draw_rect(square, Color(0.56, 0.52, 0.46))
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var stone := Vector2(26, 18)
	var y := square.position.y
	var row := 0
	while y < square.end.y:
		var x := square.position.x - (stone.x / 2.0 if row % 2 == 1 else 0.0)
		while x < square.end.x:
			var cell := Rect2(Vector2(x + 1, y + 1), stone - Vector2(2, 2)).intersection(square)
			if cell.has_area():
				draw_rect(cell, Color(0.6, 0.56, 0.5).darkened(rng.randf_range(0.0, 0.12)))
			x += stone.x
		y += stone.y
		row += 1


func _draw_well() -> void:
	draw_set_transform(well_at + Vector2(5, 6), 0.0, Vector2(1.0, 0.5))
	draw_circle(Vector2.ZERO, 30, Color(0, 0, 0, 0.25))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	draw_circle(well_at, 26, Color(0.4, 0.38, 0.36))
	draw_circle(well_at, 22, Color(0.55, 0.53, 0.5))
	draw_circle(well_at, 15, Color(0.16, 0.24, 0.3))
	draw_circle(well_at + Vector2(-4, -4), 4, Color(0.4, 0.55, 0.65, 0.6))
	for x in [-22, 22]:
		draw_rect(Rect2(well_at.x + x - 2, well_at.y - 36, 4, 30), Color(0.35, 0.23, 0.13))
	draw_rect(Rect2(well_at.x - 26, well_at.y - 40, 52, 6), Color(0.4, 0.27, 0.15))


func _draw_prop(prop: Dictionary) -> void:
	var at: Vector2 = prop.at
	var wood := Color(0.45, 0.3, 0.17)
	match prop.kind:
		"stall":
			draw_rect(Rect2(at.x - 40, at.y - 4, 88, 10), Color(0, 0, 0, 0.2))  # shadow
			draw_rect(Rect2(at.x - 42, at.y - 30, 84, 26), wood)  # counter
			draw_rect(Rect2(at.x - 42, at.y - 30, 84, 26), wood.darkened(0.4), false, 2.0)
			for i in 4:  # goods on the counter
				draw_circle(Vector2(at.x - 28 + i * 18, at.y - 32), 5, [Color(0.85, 0.3, 0.2), Color(0.9, 0.75, 0.3), Color(0.5, 0.7, 0.3), Color(0.75, 0.55, 0.35)][i])
			for x in [-40, 38]:  # posts
				draw_rect(Rect2(at.x + x, at.y - 62, 3, 32), wood.darkened(0.3))
			var awning := Rect2(at.x - 48, at.y - 74, 96, 16)
			for i in 6:  # striped awning
				draw_rect(Rect2(awning.position.x + i * 16, awning.position.y, 16, awning.size.y), prop.color if i % 2 == 0 else Color(0.95, 0.92, 0.85))
			draw_rect(awning, prop.color.darkened(0.4), false, 2.0)
		"barrel":
			draw_set_transform(at + Vector2(3, 0), 0.0, Vector2(1.0, 0.45))
			draw_circle(Vector2.ZERO, 13, Color(0, 0, 0, 0.22))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
			draw_rect(Rect2(at.x - 10, at.y - 24, 20, 24), wood)
			for y in [-20, -6]:
				draw_line(Vector2(at.x - 10, at.y + y), Vector2(at.x + 10, at.y + y), Color(0.3, 0.3, 0.32), 2.0)
			draw_set_transform(Vector2(at.x, at.y - 24), 0.0, Vector2(1.0, 0.4))
			draw_circle(Vector2.ZERO, 10, wood.lightened(0.15))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
		"crate":
			draw_rect(Rect2(at.x - 10, at.y - 4, 24, 6), Color(0, 0, 0, 0.2))
			var box := Rect2(at.x - 12, at.y - 22, 24, 22)
			draw_rect(box, wood.lightened(0.1))
			draw_rect(box, wood.darkened(0.35), false, 2.0)
			draw_line(box.position, box.end, wood.darkened(0.35), 2.0)
			draw_line(Vector2(box.end.x, box.position.y), Vector2(box.position.x, box.end.y), wood.darkened(0.35), 2.0)


func _draw_wall() -> void:
	var t := wall_thickness
	var color := Color(0.5, 0.47, 0.43)
	var gate_left := world_size.x / 2.0 - gate_width / 2.0
	var pieces := [
		Rect2(0, 0, world_size.x, t),
		Rect2(0, 0, t, world_size.y),
		Rect2(world_size.x - t, 0, t, world_size.y),
		Rect2(0, world_size.y - t, gate_left, t),
		Rect2(gate_left + gate_width, world_size.y - t, gate_left, t),
	]
	for piece in pieces:
		draw_rect(piece, color)
		draw_rect(piece, color.darkened(0.35), false, 2.0)
		# Crenellations along the long sides.
		var horizontal: bool = piece.size.x > piece.size.y
		var length: float = piece.size.x if horizontal else piece.size.y
		var i := 0.0
		while i < length:
			var notch := Rect2(piece.position + (Vector2(i, 0) if horizontal else Vector2(0, i)), Vector2(10, t * 0.35) if horizontal else Vector2(t * 0.35, 10))
			draw_rect(notch, color.lightened(0.12))
			i += 20.0
	# The gate: an open wooden gateway.
	draw_rect(Rect2(gate_left - 8, world_size.y - t - 10, 8, t + 10), Color(0.35, 0.23, 0.13))
	draw_rect(Rect2(gate_left + gate_width, world_size.y - t - 10, 8, t + 10), Color(0.35, 0.23, 0.13))
