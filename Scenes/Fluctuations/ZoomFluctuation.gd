extends Node2D
## El cursor se queda fijo en el centro de la pantalla y el nivel se mueve:
## al mover el ratón se desplaza el mundo, y todo se ve ampliado.
##
## Es más fácil que la vista normal porque siempre ves exactamente dónde
## apuntas. Al desactivarse, el nivel vuelve a su sitio y al tamaño normal.

## Cuántas veces se agranda el mundo.
@export var zoom_factor := 3.0

var _juego = null
var _maze = null
var _centro := Vector2.ZERO
## Centro de la sala de inicio en coordenadas del nivel.
var _inicio_local := Vector2.ZERO
var _desplazamiento := Vector2.ZERO
var _pos_original := Vector2.ZERO
var _escala_original := Vector2.ONE
var _activo := false


func apply(juego) -> void:
	_juego = juego
	_maze = juego.generador()
	_centro = _maze.tamano_mundo() * 0.5
	_inicio_local = _maze.celda_a_mundo(_maze.pos_inicio_tile)
	_pos_original = _maze.position
	_escala_original = _maze.scale


func remove() -> void:
	_activo = false
	_restaurar()
	_juego = null
	_maze = null


func toggle(on: bool) -> void:
	if _juego == null or not is_instance_valid(_juego) or _maze == null:
		return
	_activo = on
	if on:
		# La cámara encuadra el centro del nivel y el puntero se queda en el
		# centro de la pantalla: hay que correr el mundo para que la sala de
		# inicio caiga justo bajo el puntero.
		_desplazamiento = (_centro - _inicio_local) * zoom_factor
		_juego.escala_cursor_extra = zoom_factor
		_aplicar()
		_juego.poner_modo_cursor("fijo")
	else:
		_juego.poner_modo_cursor("libre")
		_restaurar()


func _process(_delta: float) -> void:
	if not _activo or _juego == null or _maze == null or not _maze.is_inside_tree():
		return
	var camara = _juego.camara()
	if camara == null:
		return
	# El delta del ratón se convierte a mundo: en pantalla se mueve igual que
	# el ratón aunque el nivel esté ampliado.
	_desplazamiento -= _juego.delta_raton / maxf(camara.zoom.x * zoom_factor, 0.001)
	_aplicar()


## Escala el mundo alrededor de su centro y lo corre con el scroll acumulado.
func _aplicar() -> void:
	_maze.scale = _escala_original * zoom_factor
	_maze.position = _pos_original + _centro - _centro * zoom_factor + _desplazamiento


func _restaurar() -> void:
	if _maze != null and is_instance_valid(_maze):
		_maze.position = _pos_original
		_maze.scale = _escala_original
	if _juego != null and is_instance_valid(_juego):
		_juego.escala_cursor_extra = 1.0
