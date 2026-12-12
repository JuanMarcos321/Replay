extends Node2D
## Controles invertidos: el cursor va al revés de lo que mueves el ratón.
##
## [code]MazeGameplay[/code] en modo ESPEJO mueve el puntero con el movimiento
## del ratón cambiado de signo, y lo mantiene dentro de la pantalla para que
## nunca se pierda.

var _juego = null


func apply(juego) -> void:
	_juego = juego


func remove() -> void:
	if _juego != null and is_instance_valid(_juego):
		_juego.poner_modo_cursor("libre")
	_juego = null


func toggle(on: bool) -> void:
	if _juego == null or not is_instance_valid(_juego):
		return
	_juego.poner_modo_cursor("espejo" if on else "libre")
