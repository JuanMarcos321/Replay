extends Node2D
## El cursor siempre avanza y no se puede parar.
##
## El movimiento lo hace [code]MazeGameplay[/code] en modo CRAWL: mueve el
## puntero a velocidad constante en [member MazeGameplay.direccion_crawl].
## El ratón solo cambia de dirección (gana el eje en el que más se movió).
##
## Al empezar el nivel la dirección apunta hacia donde sale el camino desde la
## sala de inicio, no hacia donde miraba el jugador al morir.

## Velocidad de avance, en píxeles de pantalla por segundo.
@export var velocidad := 75.0

var _juego = null


func apply(juego) -> void:
	_juego = juego
	_apuntar_al_camino()


func remove() -> void:
	if _juego != null and is_instance_valid(_juego):
		_juego.poner_modo_cursor("libre")
	_juego = null


func toggle(on: bool) -> void:
	if _juego == null or not is_instance_valid(_juego):
		return
	if on:
		_apuntar_al_camino()
		_juego.velocidad_crawl = velocidad
		_juego.poner_modo_cursor("crawl")
	else:
		_juego.poner_modo_cursor("libre")


## Pone la dirección de avance hacia el primer tramo del camino.
func _apuntar_al_camino() -> void:
	if _juego == null:
		return
	var ruta: Array = _juego.generador().ruta_bloques
	if ruta.size() >= 2:
		var d: Vector2i = ruta[1] - ruta[0]
		if d.x != 0:
			_juego.direccion_crawl = Vector2(signf(d.x), 0.0)
		else:
			_juego.direccion_crawl = Vector2(0.0, signf(d.y))
	else:
		_juego.direccion_crawl = Vector2.RIGHT
