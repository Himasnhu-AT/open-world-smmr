extends Node3D
class_name NpcManager
## Spawns villagers in settlements near the player, gate guards, and road travellers; ticks them with LOD.

signal said(speaker: String, line: String)

const FOLK := [
	"characters/peasant_male", "characters/peasant_female", "characters/peasant", "characters/peasant_woman",
	"characters/townsfolk", "characters/townswoman", "characters/villager_male", "characters/villager_female",
	"characters/villager_grounded", "characters/woman_grey", "characters/human_npc", "characters/homestead_woman",
	"characters/village_peasant", "characters/peasant_brown", "characters/elder",
]
## Uniformed officers of the Margrave's regiment keep the gates and the old fortress.
const GUARDS := ["characters/officer_navy", "characters/officer_navy"]
const NOBLES := ["characters/noblewoman", "characters/captain"]
const COUNTS := {"city": 34, "town": 16, "village": 9, "castle": 3, "estate": 6}
const WORKER_SPAWN_R := 260.0
const WORKER_DESPAWN_R := 340.0
const LINES := {
	"folk": [
		"Fine weather for the harvest, God willing. The rye stands taller than a man this year.",
		"Mind the ruts on the Velmark road, stranger. The post-coach lost a wheel there on Tuesday.",
		"They say the Margrave means to raise the gate toll again, to pay for his new orangery.",
		"The miller waters his flour, I swear it on my mother.",
		"The recruiting sergeant was at the inn last night, buying beer for any lad with two legs.",
		"My cousin is bound apprentice to a clockmaker in the city. Seven years, and not a penny of wage.",
		"Have you tried these earth-apples the steward makes us plant? Potatoes. Fit for pigs, I say.",
		"Market day is Thursday. Bring coin, not promises.",
		"A ship came in at Hernsberg with coffee and tobacco. The whole quay smells of it.",
		"They are planting poplars all along the high road. To shade the Margrave's carriage, no doubt.",
		"If you ride east, the Ostbruck turnpike is cheaper before noon.",
		"Rain by Sunday, my knee says. My knee is never wrong.",
		"The schoolmaster reads us the gazette on Sundays. War in Silesia again, he says.",
		"Flax is in flower beyond the village. Blue as the sky, and it will be linen by winter.",
	],
	"noble": [
		"A traveller? What news from Vienna, or from Paris?",
		"One simply cannot find a decent wigmaker east of the river.",
		"My gardener insists on the English manner. I say a garden wants straight lines.",
		"The shooting is good in the eastern woods. Poachers go to the galleys.",
	],
	"smith": [
		"Horseshoes, hinges, a fowling piece if you've the silver. What'll it be?",
		"Good Styrian iron, this. None of your bog-ore rubbish.",
	],
	"guard": [
		"Move along. The gate closes at the evening gun.",
		"Toll is two kreuzer for a rider, one for a walker. Carriages pay six.",
		"Papers. No? Then keep moving, and keep out of trouble.",
		"No brawling in Hernsberg, understood?",
	],
	"farmer": [
		"Strip by strip, as my father ploughed it and his before him.",
		"The steward wants turnips sown where the fallow was. New ideas from England.",
		"We cut the wheat next week if the weather holds. Every hand in the village.",
		"Clover for the cattle, flax for the loom, rye for the bread. Nothing wasted.",
	],
}
const NAMES := {"folk": ["Townsfolk", "Villager", "Cottager", "Weaver", "Carter", "Journeyman", "Goodwife"], "noble": ["Gentlewoman", "Gentleman"], "smith": ["Blacksmith"], "guard": ["Officer of the Watch", "Gate Sentry"], "farmer": ["Field Hand", "Reaper", "Ploughman"]}

@export var spawn_radius: float = 430.0
@export var despawn_radius: float = 580.0
@export var traveller_count: int = 8

var _world: WorldData
var _player: Node3D
var _scenes: Dictionary = {}
var _active: Dictionary = {}        # settlement id -> Array[Villager]
var _queue: Array = []              # pending spawns
var _travellers: Array[Villager] = []
var _workers: Dictionary = {}       # worker index -> Villager
var _timer: float = 0.0
var _frame: int = 0
var _rng := RandomNumberGenerator.new()


func pending() -> int:
	return _queue.size()


func setup(world: WorldData, player: Node3D) -> void:
	_world = world
	_player = player
	_rng.seed = 42


func _scene(key: String) -> PackedScene:
	if not _scenes.has(key):
		_scenes[key] = load(_world.cat_path(key)) if _world.has_method("cat_path") else load("res://assets/iv/%s.glb" % key)
	return _scenes[key]


func _process(delta: float) -> void:
	if _player == null:
		return
	_frame += 1
	var pp := _player.global_position
	_timer -= delta
	if _timer <= 0.0:
		_timer = 0.5
		_manage(pp)
	if not _queue.is_empty():
		var job: Callable = _queue.pop_front()
		job.call()
	for id in _active:
		for v in _active[id]:
			if is_instance_valid(v):
				v.tick(delta, v.global_position.distance_to(pp), _frame)
	for v in _travellers:
		if is_instance_valid(v):
			v.tick(delta, v.global_position.distance_to(pp), _frame)
	for idx in _workers:
		var w: Villager = _workers[idx]
		if is_instance_valid(w):
			w.tick(delta, w.global_position.distance_to(pp), _frame)


func _manage(pp: Vector3) -> void:
	for s in _world.data.settlements:
		var d := Vector2(pp.x - s.x, pp.z - s.z).length()
		if d < spawn_radius + float(s.r) and not _active.has(s.id):
			_active[s.id] = []
			_spawn_settlement(s)
		elif d > despawn_radius + float(s.r) and _active.has(s.id):
			for v in _active[s.id]:
				if is_instance_valid(v):
					v.queue_free()
			_active.erase(s.id)
	_manage_travellers(pp)
	_manage_workers(pp)


func _make(model_key: String, role: String, seed_value: int) -> Villager:
	var ps := _scene(model_key)
	if ps == null:
		return null
	var v := Villager.new()
	var names: Array = NAMES[role]
	v.init(_world, self, ps.instantiate() as Node3D, "res://assets/iv/%s.glb" % model_key, role, names[seed_value % names.size()], seed_value)
	v.look_target = _player.get_node_or_null("LookTarget") as Node3D
	add_child(v)
	return v


func _spawn_settlement(s: Dictionary) -> void:
	var nav: Dictionary = s.nav
	var nodes: Array = nav.nodes
	var adj := []
	adj.resize(nodes.size())
	for i in range(nodes.size()):
		adj[i] = []
	for e in nav.edges:
		adj[int(e[0])].append(int(e[1]))
		adj[int(e[1])].append(int(e[0]))
	var count: int = COUNTS.get(s.kind, 6)
	var id: String = s.id
	for i in range(count):
		var seed_value := hash(id) + i * 7919
		_queue.append(func():
			if not _active.has(id):
				return
			var role := "folk"
			var key: String = FOLK[seed_value % FOLK.size()]
			if s.kind == "castle":
				role = "guard"
				key = GUARDS[i % 2]
			elif (i == 0 and s.kind != "village") or (i < 3 and s.kind == "estate") or (i == 2 and s.kind == "city"):
				role = "noble"
				key = NOBLES[(seed_value + i) % NOBLES.size()]
			elif i == 1:
				role = "smith"
			var v := _make(key, role, seed_value)
			if v == null:
				return
			v.set_graph(nodes, adj)
			var n: Array = nodes[int(seed_value / 3.0) % nodes.size()]
			v.place_at(Vector2(n[0], n[1]) + Vector2(_rng.randf_range(-2, 2), _rng.randf_range(-2, 2)), _rng.randf() * TAU)
			_active[id].append(v))
	# gate guards
	for g in s.get("gates", []):
		for side in [-1, 1]:
			_queue.append(func():
				if not _active.has(id):
					return
				var v := _make(GUARDS[0 if side < 0 else 1], "guard", hash(id) + side * 31)
				if v == null:
					return
				var out := (Vector2(g[0], g[1]) - Vector2(s.x, s.z)).normalized()
				var tangent := Vector2(-out.y, out.x)
				var p: Vector2 = Vector2(g[0], g[1]) - out * 7.0 + tangent * float(side) * 4.5
				v.place_at(p, atan2(out.x, out.y))
				_active[id].append(v))


func _manage_travellers(pp: Vector3) -> void:
	for i in range(_travellers.size() - 1, -1, -1):
		var v := _travellers[i]
		if not is_instance_valid(v) or v.global_position.distance_to(pp) > 520.0:
			if is_instance_valid(v):
				v.queue_free()
			_travellers.remove_at(i)
	if _travellers.size() >= traveller_count:
		return
	var roads: Array = _world.data.roads
	for attempt in range(6):
		var r: Dictionary = roads[_rng.randi() % roads.size()]
		var pts: Array = r.pts
		var k := _rng.randi() % pts.size()
		var p: Array = pts[k]
		var d := Vector2(p[0] - pp.x, p[2] - pp.z).length()
		if d < 90.0 or d > 380.0:
			continue
		if not _world.settlement_near(Vector3(p[0], 0, p[2]), 20.0).is_empty():
			continue
		var v := _make(FOLK[_rng.randi() % FOLK.size()], "folk", _rng.randi())
		if v == null:
			return
		v.display_name = "Traveller"
		var off := 1.2 if _rng.randf() < 0.5 else -1.2
		var shifted := []
		for q in pts:
			shifted.append([q[0] + off, q[1], q[2] + off * 0.5])
		v.road = shifted
		v.road_i = k
		v.road_dir = 1 if _rng.randf() < 0.5 else -1
		v.place_at(Vector2(p[0] + off, p[2]), 0.0)
		v.state = Villager.State.WALK
		v._play(v.walk_anim)
		_travellers.append(v)
		return


## Field hands walk the balks beside the strips they are working.
func _manage_workers(pp: Vector3) -> void:
	var workers: Array = _world.data.get("workers", [])
	for idx in _workers.keys():
		var w: Villager = _workers[idx]
		if not is_instance_valid(w) or w.global_position.distance_to(pp) > WORKER_DESPAWN_R:
			if is_instance_valid(w):
				w.queue_free()
			_workers.erase(idx)
	for i in range(workers.size()):
		if _workers.has(i):
			continue
		var pts: Array = workers[i].pts
		if Vector2(float(pts[0][0]) - pp.x, float(pts[0][1]) - pp.z).length() > WORKER_SPAWN_R:
			continue
		var v := _make(FOLK[(i * 7) % FOLK.size()], "farmer", 9000 + i * 13)
		if v == null:
			return
		v.road = [[pts[0][0], 0.0, pts[0][1]], [pts[1][0], 0.0, pts[1][1]]]
		v.road_i = 1
		v.place_at(Vector2(float(pts[0][0]), float(pts[0][1])), 0.0)
		v.state = Villager.State.WALK
		v._play(v.walk_anim)
		_workers[i] = v
		return   # one per pass keeps the spawn cost off a single frame


func speak(v: Villager) -> void:
	# a task or an errand takes precedence over small talk
	var game := GameState.instance
	if game:
		var line := game.on_talk(_world.settlement_near(v.global_position, 30.0))
		if line != "":
			said.emit(v.display_name, line)
			return
	var lines: Array = LINES.get(v.role, LINES.folk)
	said.emit(v.display_name, lines[_rng.randi() % lines.size()])
