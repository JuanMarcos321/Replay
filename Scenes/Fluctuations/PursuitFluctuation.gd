extends Node2D
## Un segundo cursor rojo te persigue por el nivel.
##
## Va en línea recta hacia ti (atraviesa paredes) y, si te alcanza, mueres. Sale
## de un lado distinto al que apunta el camino, para no aparecer encima de la
## salida.

const TEXTURA := preload("res://Assets/Sprites/MousePointerOriginal.png")

## Píxeles de pantalla por segundo.
@export var velocidad := 45.0
## Distancia (en píxeles de pantalla) a la que atrapa.
@export var distancia_ataque := 9.0
## Tamaño respecto al cursor.
@export var escala := 1.4
## Píxeles de pantalla desde el inicio donde aparece.
@export var distancia_aparicion := 200.0

var _juego = null
var _maze = null
var _perseguidor: Sprite2D = null
var _activo := false
var _pos_inicial := Vector2.ZERO


func apply(juego) -> void:
	_juego = juego
	_maze = juego.generador()
	_perseguidor = Sprite2D.new()
	_perseguidor.name = "Pursuer"
	_perseguidor.texture = TEXTURA
	# Igual que el cursor: el origen del nodo es la punta del sprite, así la
	# caja que mata queda justo en la punta del puntero enemigo.
	_perseguidor.centered = false
	_perseguidor.modulate = Color(1.0, 0.2, 0.2, 0.9)
	_perseguidor.visible = false
	_maze.add_child(_perseguidor)
	_pos_inicial = _calcular_aparicion()
	_perseguidor.global_position = _pos_inicial


## Lado de aparición: una dirección cardinal distinta a la del primer tramo.
func _calcular_aparicion() -> Vector2:
	var centro: Vector2 = _maze.celda_a_mundo(_maze.pos_inicio_tile)
	var dir_camino := Vector2i.RIGHT
	if _maze.ruta_bloques.size() >= 2:
		dir_camino = _maze.ruta_bloques[1] - _maze.ruta_bloques[0]

	var candidatas: Array[Vector2] = []
	for d in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		if Vector2i(d) != dir_camino:
			candidatas.append(d)
	var direccion: Vector2 = candidatas[randi() % candidatas.size()]

	# La distancia se mide en pantalla: con la cámara encogida hay que
	# multiplicar para que se vea el mismo recorrido.
	var camara = _juego.camara()
	var zoom: float = camara.zoom.x if camara != null else 1.0
	return _maze.to_global(centro) + direccion * distancia_aparicion / maxf(zoom, 0.001)


func remove() -> void:
	if _perseguidor != null and is_instance_valid(_perseguidor):
		_perseguidor.queue_free()
	_perseguidor = null
	_juego = null
	_maze = null
	_activo = false


func toggle(on: bool) -> void:
	_activo = on
	if _perseguidor == null or not is_instance_valid(_perseguidor):
		return
	_perseguidor.visible = on
	if on:
		_perseguidor.global_position = _pos_inicial


func _process(delta: float) -> void:
	if not _activo or _perseguidor == null or _juego == null:
		return
	if not _juego.jugando():
		return
	var cursor = _juego.cursor_artificial()
	if cursor == null:
		return

	# Tamaño y velocidad constantes en pantalla, como el cursor.
	var zoom: float = maxf(_juego.camara().zoom.x, 0.001)
	_perseguidor.scale = Vector2.ONE / zoom * escala

	var objetivo: Vector2 = cursor.global_position
	var distancia: float = _perseguidor.global_position.distance_to(objetivo)
	if distancia < 0.001:
		return
	_perseguidor.global_position += (objetivo - _perseguidor.global_position) / distancia \
			* velocidad / zoom * delta

	if _perseguidor.global_position.distance_to(objetivo) < distancia_ataque / zoom:
		_juego.morir()
