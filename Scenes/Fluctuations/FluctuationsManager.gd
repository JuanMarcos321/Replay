extends Node
## Administrador global (autoload) de fluctuadores.
##
## Un fluctuador cambia CÓMO se juega un nivel sin cambiar el nivel: oscuridad
## alrededor del cursor, un perseguidor, el mundo que gira, el cursor que avanza
## solo, etc. Este nodo elige uno por nivel, lo guarda en [member current_instance]
## y lo activa o desactiva cuando el [code]MazeGameplay[/code] lo pide.
##
## Reglas de elección (iguales que en el juego viejo):
## - Los primeros niveles no llevan fluctuador: desde
##   [member min_level_for_fluctuation] puede tocar cualquiera.
## - [code]NONE[/code] (sin fluctuador) entra en el sorteo como uno más.
## - Un tipo no se repite hasta que hayan pasado [constant REPEAT_COOLDOWN]
##   niveles, y nunca sale dos veces seguidas.
##
## Uso, desde [code]MazeGameplay[/code]:
## [codeblock]
## FluctuationsManager.apply_fluctuation(nivel)  # al generar el nivel
## FluctuationsManager.toggle_current(true)      # al pulsar inicio
## FluctuationsManager.toggle_current(false)     # al morir o volver al inicio
## [/codeblock]
##
## Cada fluctuador es un [Node2D] con [code]apply(juego)[/code],
## [code]remove()[/code] y [code]toggle(on)[/code], donde [code]juego[/code] es
## el [code]MazeGameplay[/code] de la escena.

## Tipos de fluctuador disponibles.
enum FluctuationType {
	NONE = -1,
	DARKNESS = 0,
	PURSUIT = 1,
	MIRROR = 2,
	ZOOM = 3,
	ROTATE = 4,
	CRAWL = 5,
	FALLING_TILES = 6,
}

## Scripts de cada fluctuador.
const RECURSOS: Dictionary = {
	FluctuationType.DARKNESS: preload("res://Scenes/Fluctuations/DarknessFluctuation.gd"),
	FluctuationType.PURSUIT: preload("res://Scenes/Fluctuations/PursuitFluctuation.gd"),
	FluctuationType.MIRROR: preload("res://Scenes/Fluctuations/MirrorFluctuation.gd"),
	FluctuationType.ZOOM: preload("res://Scenes/Fluctuations/ZoomFluctuation.gd"),
	FluctuationType.ROTATE: preload("res://Scenes/Fluctuations/RotateFluctuation.gd"),
	FluctuationType.CRAWL: preload("res://Scenes/Fluctuations/CrawlFluctuation.gd"),
	FluctuationType.FALLING_TILES: preload("res://Scenes/Fluctuations/FallingTilesFluctuation.gd"),
}

## Niveles que tiene que pasar un tipo antes de poder volver a salir.
const REPEAT_COOLDOWN := 4

## Si es false, ningún nivel lleva fluctuador.
@export var enabled := true
## Primer nivel que puede llevar fluctuador.
@export var min_level_for_fluctuation := 2

## Tipo del nivel actual ([code]NONE[/code] si no lleva).
var current_type: int = FluctuationType.NONE
## Instancia del fluctuador del nivel actual (o null).
var current_instance: Node = null

## Historial de los últimos tipos elegidos, para la anti-repetición.
var _historial: Array[int] = []
## Si es true, el fluctuador del nivel está visible y actuando.
var _activo := false


## True si el nivel lleva algún fluctuador (aunque esté oculto).
func hay_fluctuador() -> bool:
	return current_instance != null


## Elige el tipo del nivel sin aplicarlo (mira el estado del juego).
func pick_fluctuation_for_level(level: int) -> int:
	if not enabled or level < min_level_for_fluctuation:
		return FluctuationType.NONE

	var candidatos: Array = RECURSOS.keys()
	# NONE es un candidato más: hay niveles sin fluctuador.
	candidatos.append(FluctuationType.NONE)

	# Anti-repetición: fuera los que ya salieron hace poco.
	if not _historial.is_empty():
		var filtrados: Array = candidatos.filter(
			func(t: int) -> bool: return not (t in _historial)
		)
		if not filtrados.is_empty():
			candidatos = filtrados
		else:
			# Nadie queda libre: al menos nunca el mismo dos veces seguidas.
			var ultimo: int = _historial[-1]
			candidatos = candidatos.filter(func(t: int) -> bool: return t != ultimo)

	if candidatos.is_empty():
		return FluctuationType.NONE

	var elegido: int = candidatos[randi() % candidatos.size()]
	_historial.append(elegido)
	while _historial.size() > REPEAT_COOLDOWN:
		_historial.pop_front()
	return elegido


## Nombre legible de un tipo (para los prints de depuración).
func nombre_de(tipo: int) -> String:
	var nombres := {
		FluctuationType.NONE: "NINGUNO",
		FluctuationType.DARKNESS: "DARKNESS",
		FluctuationType.PURSUIT: "PURSUIT",
		FluctuationType.MIRROR: "MIRROR",
		FluctuationType.ZOOM: "ZOOM",
		FluctuationType.ROTATE: "ROTATE",
		FluctuationType.CRAWL: "CRAWL",
		FluctuationType.FALLING_TILES: "FALLING_TILES",
	}
	return nombres.get(tipo, "DESCONOCIDO")


## Elige y prepara el fluctuador del nivel. Arranca desactivado: se muestra al
## pulsar el botón de inicio.
func apply_fluctuation(level: int) -> void:
	remove_fluctuation()
	if not enabled:
		return
	var juego := get_tree().get_first_node_in_group("MazeGameplay")
	if juego == null:
		push_warning("FluctuationsManager: no hay MazeGameplay en la escena")
		return

	current_type = pick_fluctuation_for_level(level)
	var recurso: GDScript = RECURSOS.get(current_type)
	if recurso == null:
		current_type = FluctuationType.NONE
		_activo = false
		return

	current_instance = recurso.new()
	add_child(current_instance)
	if current_instance.has_method("apply"):
		current_instance.apply(juego)
	toggle_current(false)
	print("Fluctuations: nivel ", level, " → ", nombre_de(current_type))


## Muestra u oculta el fluctuador del nivel actual.
func toggle_current(on: bool) -> void:
	_activo = on and current_instance != null
	if current_instance != null and current_instance.has_method("toggle"):
		current_instance.toggle(_activo)


## True si el fluctuador del nivel está actuando.
func esta_activo() -> bool:
	return _activo


## Borra el fluctuador del nivel (al cambiar de nivel o al salir).
func remove_fluctuation() -> void:
	if current_instance != null:
		if current_instance.has_method("remove"):
			current_instance.remove()
		current_instance.queue_free()
	current_instance = null
	current_type = FluctuationType.NONE
	_activo = false


## Borra todo lo que haya colgado de este nodo.
func clear_all() -> void:
	for hijo in get_children():
		if hijo.has_method("remove"):
			hijo.remove()
		hijo.queue_free()
	current_instance = null
	current_type = FluctuationType.NONE
	_activo = false
