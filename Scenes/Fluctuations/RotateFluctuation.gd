extends Node2D
## El nivel gira lentamente mientras juegas.
##
## Gira el nodo del nivel alrededor de su propio centro (que está en el centro
## de la pantalla), así el mapa nunca sale del encuadre. Al morir o al volver a
## la pantalla de inicio, el nivel queda otra vez derecho.

## Grados por segundo.
@export var velocidad_giro := 15.0

var _juego = null
var _maze = null
var _centro := Vector2.ZERO
var _pos_original := Vector2.ZERO
var _rot_original := 0.0
var _escala_original := Vector2.ONE
var _angulo := 0.0
var _activo := false


func apply(juego) -> void:
	_juego = juego
	_maze = juego.generador()
	_centro = _maze.tamano_mundo() * 0.5
	_pos_original = _maze.position
	_rot_original = _maze.rotation
	_escala_original = _maze.scale


func remove() -> void:
	_activo = false
	_restaurar()
	_juego = null
	_maze = null


func toggle(on: bool) -> void:
	if _maze == null or not is_instance_valid(_maze):
		return
	_activo = on
	if on:
		_angulo = _rot_original
	else:
		_restaurar()


func _process(delta: float) -> void:
	if not _activo or _maze == null or not _maze.is_inside_tree():
		return
	_angulo += deg_to_rad(velocidad_giro) * delta
	_maze.rotation = _angulo
	# Giro alrededor del centro del nivel.
	_maze.position = _pos_original + _centro - _centro.rotated(_angulo)


func _restaurar() -> void:
	if _maze != null and is_instance_valid(_maze):
		_maze.rotation = _rot_original
		_maze.position = _pos_original
		_maze.scale = _escala_original
	_angulo = _rot_original
