extends Node2D
## El suelo se va cayendo bajo el cursor.
##
## Cada tile que tocas acumula decaimiento y se oscurece poco a poco. Si te
## quedas encima, cae rápido; si solo pasas, igual cae, pero más lento. Cuando
## el decaimiento llega a 1, el tile desaparece del camino (ya no se puede
## pisar) y se ve un flash blanco.
##
## El oscurecimiento se dibuja en [method _draw], en coordenadas del mundo, así
## sigue a la cámara y al nivel.

## Segundos que tarda en desvanecerse el flash blanco de un tile que cae.
const DURACION_FLASH := 0.4
## Decaimiento que hace caer un tile.
const UMBRAL := 1.0
## Decaimiento por segundo con el cursor encima.
const VELOCIDAD_ENCIMA := 2.5
## Decaimiento por segundo en el anillo de al lado.
const VELOCIDAD_CERCA := 0.9
## Decaimiento por segundo en el anillo exterior.
const VELOCIDAD_BORDE := 0.4
## Decaimiento por segundo fuera del área del cursor (ya tocado antes).
const VELOCIDAD_PASIVA := 0.18
## Radio máximo del área que afecta el cursor, en tiles.
const RADIO_MAX := 3

var _juego = null
var _maze = null
var _dibujo: Node2D = null
var _activo := false

## Decaimiento de cada celda tocada: Vector2i → float.
var _decaimiento: Dictionary = {}
## Celdas que ya se cayeron.
var _caidas: Array[Vector2i] = []
## Tiempo que le queda al flash de cada celda caída: Vector2i → float.
var _flashes: Dictionary = {}
var _frame := 0
## Lado del tile en píxeles del mundo, guardado al aplicar el fluctuador.
var _tam_tile := Vector2.ZERO
## Nivel con el que se aplicó el fluctuador ([member PathGenerator.generacion]).
var _generacion := -1


func apply(juego) -> void:
	_juego = juego
	_maze = juego.generador()
	_tam_tile = Vector2(_maze.TILE_SIZE, _maze.TILE_SIZE)
	_generacion = _maze.generacion
	_dibujo = Node2D.new()
	_dibujo.name = "FallingTilesOverlay"
	_dibujo.z_index = 1
	_dibujo.draw.connect(_dibujar)
	_maze.add_child(_dibujo)
	_limpiar()


func remove() -> void:
	if _dibujo != null and is_instance_valid(_dibujo):
		# Se corta la señal antes de liberar: si no, el dibujo puede correr un
		# frame más con el generador ya en null.
		if _dibujo.draw.is_connected(_dibujar):
			_dibujo.draw.disconnect(_dibujar)
		_dibujo.queue_free()
	_dibujo = null
	_limpiar()
	_juego = null
	_maze = null
	_activo = false


func toggle(on: bool) -> void:
	_activo = on
	# Al reanudar el nivel se reconstruye todo desde cero.
	if not on:
		_restaurar()
	_limpiar()


func _limpiar() -> void:
	_decaimiento.clear()
	_flashes.clear()
	_caidas.clear()
	if _dibujo != null and is_instance_valid(_dibujo):
		_dibujo.queue_redraw()


# --- Bucle ------------------------------------------------------------------

func _process(delta: float) -> void:
	if not _activo or _juego == null or _maze == null:
		return
	if not _juego.jugando():
		return
	_frame += 1

	var celda: Vector2i = _juego.celda_del_cursor()
	if not _maze.es_camino(celda):
		return

	var ancho: int = _maze.celdas_ancho.get(celda, _maze.corridor_width)
	var radio: int = mini(maxi(ancho / 2, 1), RADIO_MAX)

	# Área del cursor: cuanto más cerca, más rápido cae.
	for dx in range(-radio, radio + 1):
		for dy in range(-radio, radio + 1):
			var objetivo := Vector2i(celda.x + dx, celda.y + dy)
			if not _maze.es_camino(objetivo):
				continue
			if objetivo in _caidas or _en_zona_segura(objetivo):
				continue
			var velocidad := VELOCIDAD_ENCIMA
			if objetivo != celda:
				velocidad = VELOCIDAD_CERCA if absi(dx) <= 1 and absi(dy) <= 1 else VELOCIDAD_BORDE
			_acumular(objetivo, velocidad * delta)

	# Lo ya tocado sigue decayendo aunque el cursor se aleje.
	if _frame % 3 == 0:
		for objetivo in _decaimiento.keys():
			if objetivo in _caidas:
				continue
			if absi(objetivo.x - celda.x) <= radio and absi(objetivo.y - celda.y) <= radio:
				continue
			if not _maze.es_camino(objetivo):
				_decaimiento.erase(objetivo)
				continue
			_acumular(objetivo, VELOCIDAD_PASIVA * delta * 3.0)

	# Flash de los tiles que acaban de caer.
	var hay_flash := false
	for celda_flash in _flashes.keys():
		_flashes[celda_flash] -= delta
		if _flashes[celda_flash] <= 0.0:
			_flashes.erase(celda_flash)
		else:
			hay_flash = true
	if hay_flash or _dibujo != null:
		_dibujo.queue_redraw()


func _acumular(celda: Vector2i, cantidad: float) -> void:
	var actual: float = _decaimiento.get(celda, 0.0) + cantidad
	_decaimiento[celda] = actual
	_dibujo.queue_redraw()
	if actual >= UMBRAL:
		_caer(celda)


## Quita un tile del camino sin repintar los de alrededor.
func _caer(celda: Vector2i) -> void:
	if celda in _caidas:
		return
	_decaimiento.erase(celda)
	_caidas.append(celda)
	_flashes[celda] = DURACION_FLASH
	_maze.celdas_camino.erase(celda)
	# Solo se borra el tile que cae: las celdas de alrededor conservan su
	# autotile, así no se convierten en bordes ni dejan huecos visuales.
	_maze.borrar_celda(celda)


## Las salas de inicio y fin nunca se caen.
func _en_zona_segura(celda: Vector2i) -> bool:
	var radio: int = _maze.room_radio + 3
	var al_inicio: int = absi(celda.x - _maze.pos_inicio_tile.x) + absi(celda.y - _maze.pos_inicio_tile.y)
	var al_fin: int = absi(celda.x - _maze.pos_fin_tile.x) + absi(celda.y - _maze.pos_fin_tile.y)
	return al_inicio <= radio or al_fin <= radio


## Devuelve al camino todos los tiles caídos.
func _restaurar() -> void:
	if _maze == null or not is_instance_valid(_maze) or _caidas.is_empty():
		return
	# Si ya se generó otro nivel, esas celdas son de este mapa por casualidad:
	# devolverlas dejaría camino invisible encima del nivel nuevo.
	if _maze.generacion != _generacion:
		return
	for celda in _caidas:
		_maze.celdas_camino[celda] = true
	for celda in _caidas:
		_maze.refrescar_celda(celda)


# --- Dibujo ----------------------------------------------------------------

## Dibuja el oscurecimiento y el flash en coordenadas del nivel.
func _dibujar() -> void:
	if _maze == null or not is_instance_valid(_maze) or _tam_tile == Vector2.ZERO:
		return
	var tam := _tam_tile
	for celda in _decaimiento.keys():
		var t: float = clampf(_decaimiento[celda] / UMBRAL, 0.0, 1.0)
		if t <= 0.02:
			continue
		_dibujo.draw_rect(Rect2(Vector2(celda) * tam, tam), Color(0.0, 0.0, 0.0, t * 0.75))
	for celda in _flashes.keys():
		var resta: float = _flashes[celda] / DURACION_FLASH
		_dibujo.draw_rect(Rect2(Vector2(celda) * tam, tam),
				Color(1.0, 1.0, 1.0, 0.6 * clampf(resta, 0.0, 1.0)))


## Las celdas caídas siguen en la lista hasta que se restaura el camino.
func celdas_caidas() -> Array[Vector2i]:
	return _caidas
