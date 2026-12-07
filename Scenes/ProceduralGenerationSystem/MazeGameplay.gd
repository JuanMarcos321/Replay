extends Node2D
## Bucle de la demo sobre el nivel generado.
##
## Reproduce lo que hacía el sistema viejo repartido entre el
## [code]TilemapRandomizer[/code] y el [code]LevelManager[/code], sin las
## fluctuaciones ni las plataformas:
##
## - [b]ESPERANDO[/b]: el nivel está oculto y en pantalla solo queda el botón de
##   inicio, en el centro de la sala de arranque. El puntero se mueve libre.
## - [b]JUGANDO[/b]: se muestra el camino y el botón de fin, y el puntero pasa a
##   tener física: la caja de [member area_cursor] tiene que ir siempre sobre el
##   camino. Tocar pared = muerte.
## - [b]MURIENDO[/b]: glitch corto (shader [code]DeathGlitch[/code], flash rojo y
##   temblor de cámara) y de vuelta a la pantalla del botón de inicio, que es
##   como se reinicia el nivel.
##
## Se revisan también las celdas intermedias entre la posición del frame
## anterior y la actual, para que mover el ratón rápido no atraviese paredes.
##
## Es un hijo del nodo que lleva [code]PathGenerator[/code]: de ahí saca el mapa,
## y de la escena que lo contiene el [code]Cursor[/code], la [code]Camera2D[/code]
## y el [code]Flash[/code], así que funciona igual en MainMode que en cualquier
## escena que instancie el maze.

enum Estado { ESPERANDO, JUGANDO, MURIENDO }

## Sonido del botón de inicio y del choque contra la pared.
const SFX_INICIO := preload("res://Assets/Audio/SFX/StartButton.wav")
const SFX_PERDER := preload("res://Assets/Audio/SFX/LoseLevel.wav")
const SFX_SIGNIVEL := preload("res://Assets/Audio/SFX/NextLevel.mp3")

## Caja de colisión del puntero, en píxeles del mundo (un tile mide 32).
@export var area_cursor := Vector2(12.0, 12.0)
## Fuerza del temblor de cámara al chocar, en píxeles del mundo.
@export var fuerza_temblor := 7.0
## Duración del glitch de muerte, en segundos. Es también la espera hasta que
## vuelve la pantalla del botón de inicio.
@export var duracion_muerte := 0.18
## Frames de gracia tras pulsar inicio (el ratón viene de moverse, no de morir).
@export var frames_gracia := 2

var _proc
var _inicio
var _fin
var _caminos: Node
var _fondo: ColorRect = null

var _cursor: Node2D = null
var _camara: Camera2D = null
var _flash: ColorRect = null
var _glitch: ColorRect = null
var _sfx_inicio: AudioStreamPlayer = null
var _sfx_perder: AudioStreamPlayer = null
var _sfx_signivel: AudioStreamPlayer = null

## Estado actual del bucle.
var estado: Estado = Estado.ESPERANDO

var _gracia := 0
var _prev_celda := Vector2i.ZERO
var _muerte_restante := 0.0


func _ready() -> void:
	_proc = get_parent()
	_caminos = _proc.get_node("Caminos")
	_inicio = _proc.get_node("Inicio")
	_fin = _proc.get_node("Fin")
	# Ventana interior del cartel: se pinta con el color del camino del bioma.
	_fondo = _inicio.get_node_or_null("Fondo") as ColorRect
	_inicio.presionado.connect(_al_presionar_inicio)
	_fin.presionado.connect(_al_presionar_fin)
	_proc.mapa_generado.connect(_mostrar_espera)
	get_viewport().size_changed.connect(_ajustar_escala_cursor)
	_sfx_inicio = _crear_sfx(SFX_INICIO)
	_sfx_perder = _crear_sfx(SFX_PERDER)
	_sfx_signivel = _crear_sfx(SFX_SIGNIVEL)
	# Ya deja la pantalla de inicio, para no ver el mapa un frame de más.
	_mostrar_espera()
	# Diferido: la cámara del juego y el cursor terminan de entrar al árbol
	# después de este _ready.
	_resolver_escena.call_deferred()


## Busca en la escena la cámara activa, el cursor artificial y el flash de
## muerte. Se hace por nombre para no depender de dónde estén colgados.
func _resolver_escena() -> void:
	_cursor = _buscar_nodo(get_tree().root, "Cursor") as Node2D
	_flash = _buscar_nodo(get_tree().root, "Flash") as ColorRect
	_glitch = _buscar_nodo(get_tree().root, "DeathGlitch") as ColorRect
	_camara = get_viewport().get_camera_2d()
	_ajustar_escala_cursor()
	_mostrar_espera()


## Reproductor suelto (sin posición en el mundo) para un efecto de sonido.
func _crear_sfx(stream: AudioStream) -> AudioStreamPlayer:
	var reproductor := AudioStreamPlayer.new()
	reproductor.stream = stream
	add_child(reproductor)
	return reproductor


func _buscar_nodo(desde: Node, nombre: String) -> Node:
	if desde.name == nombre:
		return desde
	for hijo in desde.get_children():
		var encontrado := _buscar_nodo(hijo, nombre)
		if encontrado != null:
			return encontrado
	return null


func _process(delta: float) -> void:
	# La cámara se encuadra un frame después: se reajusta el puntero solo.
	_ajustar_escala_cursor()
	match estado:
		Estado.JUGANDO:
			if _gracia > 0:
				_gracia -= 1
				_prev_celda = _celda_cursor()
				return
			_comprobar_colision()
		Estado.MURIENDO:
			_actualizar_muerte(delta)


# --- Estados ----------------------------------------------------------------

## Pantalla de solo botón de inicio: nivel oculto, puntero libre.
func _mostrar_espera() -> void:
	estado = Estado.ESPERANDO
	_muerte_restante = 0.0
	_gracia = 0
	if _flash != null:
		_flash.color.a = 0.0
	_poner_glitch(0.0)
	if _camara != null:
		_camara.offset = Vector2.ZERO
	_caminos.visible = false
	if _fondo != null:
		_fondo.color = _proc._get_section_color(_proc.nivel)
	_inicio.visible = true
	_fin.visible = false
	_ajustar_escala_cursor()


func _al_presionar_inicio() -> void:
	if estado != Estado.ESPERANDO:
		return
	estado = Estado.JUGANDO
	_sfx_inicio.play()
	_caminos.visible = true
	_inicio.visible = false
	_fin.visible = true
	_prev_celda = _celda_cursor()
	_gracia = frames_gracia


func _al_presionar_fin() -> void:
	if estado != Estado.JUGANDO:
		return
	_sfx_signivel.play()
	# Siguiente nivel: se regenera el mapa y vuelve la pantalla de inicio.
	_proc.generar_nivel(_proc.nivel + 1)


# --- Física del puntero -----------------------------------------------------

func _comprobar_colision() -> void:
	if _cursor == null:
		return
	var actual := _celda_cursor()

	# 1. Todas las celdas que ocupa la caja del puntero ahora mismo.
	for celda in _celdas_area(_cursor.global_position):
		if not _proc.es_camino(celda):
			_morir()
			return

	# 2. Celdas intermedias: si el ratón saltó, se simula el área en cada paso.
	for celda in _celdas_entre(_prev_celda, actual):
		if celda == _prev_celda or celda == actual:
			continue
		for simulada in _celdas_area(_proc.celda_a_mundo(celda)):
			if not _proc.es_camino(simulada):
				_morir()
				return

	_prev_celda = actual


func _celda_cursor() -> Vector2i:
	var celda: Vector2i = _proc.mundo_a_celda(_cursor.global_position)
	return celda


## Celdas que toca la caja de colisión si está centrada en [param centro_mundo].
func _celdas_area(centro_mundo: Vector2) -> Array[Vector2i]:
	var mitad := area_cursor * 0.5
	var esquina_a: Vector2i = _proc.mundo_a_celda(centro_mundo - mitad)
	var esquina_b: Vector2i = _proc.mundo_a_celda(centro_mundo + mitad)
	var celdas: Array[Vector2i] = []
	for x in range(esquina_a.x, esquina_b.x + 1):
		for y in range(esquina_a.y, esquina_b.y + 1):
			celdas.append(Vector2i(x, y))
	return celdas


## Celdas de la línea entre dos celdas (para no atravesar paredes al saltar).
func _celdas_entre(desde: Vector2i, hasta: Vector2i) -> Array[Vector2i]:
	var delta := hasta - desde
	var pasos := maxi(absi(delta.x), absi(delta.y))
	var celdas: Array[Vector2i] = [desde]
	if pasos == 0:
		return celdas
	for i in range(1, pasos + 1):
		var t := float(i) / float(pasos)
		celdas.append(desde + Vector2i(roundi(delta.x * t), roundi(delta.y * t)))
	return celdas


# --- Puntero ----------------------------------------------------------------

## Deja el puntero del tamaño que tendría sin zoom: el mundo está encogido por
## la cámara, así que el cursor se agranda en la misma proporción.
func _ajustar_escala_cursor() -> void:
	if _cursor == null or _camara == null:
		return
	var zoom := maxf(_camara.zoom.x, 0.001)
	_cursor.scale = Vector2.ONE / zoom


# --- Muerte -----------------------------------------------------------------

func _morir() -> void:
	estado = Estado.MURIENDO
	_sfx_perder.play()
	_muerte_restante = duracion_muerte
	_poner_glitch(1.0)
	if _flash != null:
		_flash.color = Color(1.0, 0.1, 0.1, 0.45)


## Intensidad del shader [code]DeathGlitch[/code]: 0 normal, 1 glitch total.
func _poner_glitch(intensidad: float) -> void:
	if _glitch == null:
		return
	var material := _glitch.material as ShaderMaterial
	if material != null:
		material.set_shader_parameter("death_intensity", intensidad)


func _actualizar_muerte(delta: float) -> void:
	_muerte_restante -= delta
	var fuerza := clampf(_muerte_restante / duracion_muerte, 0.0, 1.0)
	if _camara != null:
		_camara.offset = Vector2(
			randf_range(-fuerza_temblor, fuerza_temblor),
			randf_range(-fuerza_temblor, fuerza_temblor)
		) * fuerza
	if _flash != null:
		_flash.color.a = 0.45 * fuerza
	_poner_glitch(fuerza)
	if _muerte_restante <= 0.0:
		_mostrar_espera()
