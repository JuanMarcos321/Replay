extends Sprite2D
## Fondo infinito en movimiento.
## Este nodo es uno de los trozos del fondo. Los demás trozos son copias suyas
## que se crean solo cuando van a entrar en pantalla, y se ocultan en cuanto
## salen; así que en la escena siempre hay un solo nodo "Main Background".

## Píxeles de más que se cubren alrededor de la pantalla. La cámara tiembla
## unos pocos píxeles al pulsar un botón y así nunca se ve un borde vacío.
const SHAKE_MARGIN := 8.0

## Velocidad del fondo en píxeles por segundo. X = derecha, Y = abajo.
@export var scroll_speed := Vector2(20.0, 20.0)

## Tamaño de un trozo en pantalla (el de la textura con la escala del nodo).
var _tile_size := Vector2.ZERO
## Esquina superior izquierda de la cuadrícula de trozos; avanza con el tiempo.
var _origin := Vector2.ZERO
## Trozo visible de cada celda de la cuadrícula. La celda (0, 0) es este nodo.
var _active := {}  # Vector2i -> Sprite2D
## Copias ocultas listas para volver a usarse.
var _pool: Array[Sprite2D] = []


func _ready() -> void:
	if texture == null:
		set_process(false)
		return
	_tile_size = texture.get_size() * scale
	# Con repetición, los bordes de cada trozo se mezclan con el lado opuesto
	# de la textura y no queda ninguna línea entre trozos.
	texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	_origin = position
	_active[Vector2i.ZERO] = self
	# Diferido: en _ready el padre todavía está colocando los hijos de la escena
	# y no deja crear los trozos que hagan falta.
	_update_tiles.call_deferred()


func _process(delta: float) -> void:
	_origin += scroll_speed * delta
	_update_tiles()


## Cambia la dirección del movimiento sin cambiar su velocidad.
func set_scroll_direction(direction: Vector2) -> void:
	if direction == Vector2.ZERO:
		return
	scroll_speed = direction.normalized() * scroll_speed.length()


func _update_tiles() -> void:
	var view: Rect2 = get_viewport_rect().grow(SHAKE_MARGIN)
	# La posición no se redondea: así el movimiento es suave, sin saltos de píxel.
	var top_left := _origin
	var first := Vector2i(
		floori((view.position.x - top_left.x) / _tile_size.x),
		floori((view.position.y - top_left.y) / _tile_size.y))
	# El -0.001 evita contar un trozo que solo toca el borde por fuera.
	var last := Vector2i(
		floori((view.end.x - 0.001 - top_left.x) / _tile_size.x),
		floori((view.end.y - 0.001 - top_left.y) / _tile_size.y))

	# Trozos que tocan la pantalla: se activan si no lo estaban.
	var needed := {}
	for j in range(first.y, last.y + 1):
		for i in range(first.x, last.x + 1):
			var cell := Vector2i(i, j)
			needed[cell] = true
			var tile: Sprite2D = _active.get(cell)
			if tile == null:
				tile = _take_tile()
				_active[cell] = tile
			tile.visible = true
			tile.position = top_left + Vector2(cell) * _tile_size
			# Se copia el color cada frame: si cambia, cambia en todos los trozos.
			tile.modulate = modulate

	# Trozos que ya no tocan la pantalla: se ocultan hasta que hagan falta.
	for cell: Vector2i in _active.keys().duplicate():
		if needed.has(cell):
			continue
		var tile: Sprite2D = _active[cell]
		_active.erase(cell)
		tile.visible = false
		_pool.append(tile)


func _take_tile() -> Sprite2D:
	if not _pool.is_empty():
		return _pool.pop_back()
	var tile := Sprite2D.new()
	tile.texture = texture
	tile.centered = centered
	tile.scale = scale
	tile.modulate = modulate
	tile.z_index = z_index
	tile.z_as_relative = z_as_relative
	tile.texture_filter = texture_filter
	tile.texture_repeat = texture_repeat
	var parent := get_parent()
	parent.add_child(tile)
	# Mismo orden de dibujo que este nodo: detrás del resto de la escena.
	parent.move_child(tile, get_index() + 1)
	return tile


func _exit_tree() -> void:
	for tile: Sprite2D in _pool:
		if is_instance_valid(tile):
			tile.queue_free()
	for cell: Vector2i in _active:
		var tile: Sprite2D = _active[cell]
		if tile != self and is_instance_valid(tile):
			tile.queue_free()
	_pool.clear()
	_active.clear()
