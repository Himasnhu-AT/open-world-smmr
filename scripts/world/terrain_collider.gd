extends StaticBody3D
class_name TerrainCollider
## A 256 m HeightMapShape3D window that follows the player. Each rebuild assigns a fresh shape resource and
## moves the body itself (more reliable across physics backends than mutating a live shape).

@export var samples: int = 129
@export var rebuild_distance: float = 40.0

var _world: WorldData
var _target: Node3D
var _col := CollisionShape3D.new()
var _center := Vector2(INF, INF)


func setup(world: WorldData, target: Node3D) -> void:
	_world = world
	_target = target
	collision_layer = AdventureLayers.WORLD
	collision_mask = 0
	_col.name = "Shape"
	# HeightMapShape3D spacing is 1 unit; uniform scale by the heightmap cell (heights are divided by it).
	_col.scale = Vector3.ONE * world.cell
	add_child(_col)
	refresh(true)


func _physics_process(_delta: float) -> void:
	refresh(false)


func refresh(force: bool) -> void:
	if _target == null:
		return
	var p := _target.global_position
	if not force and Vector2(p.x, p.z).distance_to(_center) < rebuild_distance:
		return
	var ci := int(round((p.x + _world.half) / _world.cell))
	var cj := int(round((p.z + _world.half) / _world.cell))
	var h := int(samples / 2.0)
	var data := PackedFloat32Array()
	data.resize(samples * samples)
	var inv := 1.0 / _world.cell
	for j in range(samples):
		for i in range(samples):
			data[j * samples + i] = _world.height_index(ci - h + i, cj - h + j) * inv
	var shape := HeightMapShape3D.new()
	shape.map_width = samples
	shape.map_depth = samples
	shape.map_data = data
	_center = Vector2(ci * _world.cell - _world.half, cj * _world.cell - _world.half)
	global_position = Vector3(_center.x, 0.0, _center.y)
	_col.shape = shape
