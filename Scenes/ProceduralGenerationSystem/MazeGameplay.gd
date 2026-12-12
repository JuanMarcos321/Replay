extends Node2D
## Bucle de la demo sobre el nivel generado.
##
## Reproduce lo que hacía el sistema viejo repartido entre el
## [code]TilemapRandomizer[/code] y el [code]LevelManager[/code]:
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
## Se revisa también el recorrido entre la posición del frame anterior y la
## actual, para que mover el ratón rápido no atraviese paredes.
##
## Es un hijo del nodo que lleva [code]PathGenerator[/code]: de ahí saca el mapa,
## y de la escena que lo contiene el [code]Cursor[/code], la [code]Camera2D[/code]
## y el [code]Flash[/code], así que funciona igual en MainMode que en cualquier
## escena que instancie el maze.
##
## Los fluctuadores ([code]FluctuationsManager[/code]) cambian cómo se juega el
## nivel. De aquí sacan el generador, el cursor, la cámara y el modo de control
## del puntero ([member modo_cursor]), y aquí se les avisa de la muerte.

enum Estado { ESPERANDO, JUGANDO, MURIENDO }
## Cómo se mueve el puntero. Los fluctuadores lo cambian.
enum ModoCursor { LIBRE, ESPEJO, CRAWL, FIJO }

## Sonido del botón de inicio y del choque contra la pared.
const SFX_INICIO := preload("res://Assets/Audio/SFX/StartButton.wav")
const SFX_PERDER := preload("res://Assets/Audio/SFX/LoseLevel.wav")
const SFX_SIGNIVEL := preload("res://Assets/Audio/SFX/NextLevel.mp3")

## Caja de colisión del puntero, en píxeles del mundo (un tile mide 32). Va
## centrada en la punta del sprite, así que conviene que sea chica: una caja
## grande mata antes de que la punta toque la pared dibujada.
@export var area_cursor := Vector2(4.0, 4.0)
## Fuerza del temblor de cámara al chocar, en píxeles del mundo.
@export var fuerza_temblor := 7.0
## Duración del glitch de muerte, en segundos. Es también la espera hasta que
## vuelve la pantalla del botón de inicio.
@export var duracion_muerte := 0.18
## Frames de gracia tras pulsar inicio (el ratón viene de moverse, no de morir).
@export var frames_gracia := 2
## Distancia al borde de la ventana (en píxeles de pantalla) a la que el ratón
## real vuelve al centro. Evita que el ratón se trabe contra el límite.
@export var margen_recogida := 40.0
## Velocidad del puntero en modo CRAWL, en píxeles de pantalla por segundo.
@export var velocidad_crawl := 75.0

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

## Modo de control del puntero. Los fluctuadores lo cambian.
var modo_cursor: int = ModoCursor.LIBRE
## Escala extra del puntero: el fluctuador de zoom la sube con el mundo.
var escala_cursor_extra := 1.0
## Cambio de la posición del ratón en el último frame, en píxeles de pantalla.
var delta_raton := Vector2.ZERO
## Dirección de avance en modo CRAWL (una sola componente).
var direccion_crawl := Vector2.RIGHT

## Posición del puntero virtual, en píxeles de pantalla (modos ESPEJO y CRAWL).
var _cursor_pantalla := Vector2.ZERO
var _raton_anterior := Vector2.ZERO

var _gracia := 0
## Posición del puntero en el frame anterior, en coordenadas del nivel.
var _prev_pos_local := Vector2.ZERO
var _muerte_restante := 0.0


func _ready() -> void:
	add_to_group("MazeGameplay")
	_proc = get_parent()
	_caminos = _proc.get_node("Caminos")
	_inicio = _proc.get_node("Inicio")
	_fin = _proc.get_node("Fin")
	# Ventana interior del cartel: se pinta con el color del camino del bioma.
	_fondo = _inicio.get_node_or_null("Fondo") as ColorRect
	_inicio.presionado.connect(_al_presionar_inicio)
	_fin.presionado.connect(_al_presionar_fin)
	_proc.mapa_generado.connect(_al_generar_mapa)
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
	if _cursor != null:
		_cursor_pantalla = get_viewport().get_mouse_position()
		_raton_anterior = _cursor_pantalla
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
	_medir_raton()
	_actualizar_cursor(delta)
	# La cámara se encuadra un frame después: se reajusta el puntero solo.
	_ajustar_escala_cursor()
	match estado:
		Estado.JUGANDO:
			if _gracia > 0:
				_gracia -= 1
				_recordar_posicion()
				return
			_comprobar_colision()
		Estado.MURIENDO:
			_actualizar_muerte(delta)


# --- Acceso para los fluctuadores -------------------------------------------

## Nodo del nivel (donde vive [code]PathGenerator[/code]).
func generador():
	return _proc


## Puntero artificial de la escena.
func cursor_artificial() -> Node2D:
	return _cursor


## Cámara que está encuadrando el nivel.
func camara() -> Camera2D:
	return _camara


## True mientras el jugador está jugando el nivel.
func jugando() -> bool:
	return estado == Estado.JUGANDO


## Celda del nivel donde está el puntero.
func celda_del_cursor() -> Vector2i:
	if _cursor == null:
		return Vector2i.ZERO
	return _proc.mundo_a_celda(_proc.to_local(_cursor.global_position))


## Cambia cómo se mueve el puntero. Los fluctuadores lo llaman al activarse y al
## desactivarse, por nombre: "libre", "espejo", "crawl" o "fijo".
func poner_modo_cursor(modo: String) -> void:
	var nuevo: int = ModoCursor.LIBRE
	match modo:
		"espejo": nuevo = ModoCursor.ESPEJO
		"crawl": nuevo = ModoCursor.CRAWL
		"fijo": nuevo = ModoCursor.FIJO
	modo_cursor = nuevo
	if _cursor == null:
		return
	if nuevo == ModoCursor.LIBRE:
		_cursor.follow_mouse = true
		escala_cursor_extra = 1.0
		_cursor_pantalla = get_viewport().get_mouse_position()
		if estado == Estado.JUGANDO:
			# El puntero salta de la posición virtual a la del ratón: se
			# descarta ese salto y se da la misma gracia que al entrar.
			_gracia = frames_gracia
		_recordar_posicion()
		return
	# Los modos virtuales arrancan donde está el ratón y ya no lo siguen.
	_cursor_pantalla = get_viewport().get_mouse_position()
	_cursor.follow_mouse = false
	_cursor.move_to_screen_position(_cursor_pantalla)
	# Cambiar de modo puede saltar el puntero a otro lado: ese salto no es
	# atravesar paredes, así que no debe matar por el recorrido intermedio.
	if estado == Estado.JUGANDO:
		_gracia = frames_gracia
		_recordar_posicion()


## Mata al jugador (lo usan el perseguidor y otros fluctuadores).
func morir() -> void:
	if estado == Estado.JUGANDO:
		_morir()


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
	_fluctuaciones("toggle_current", [false])
	poner_modo_cursor("libre")
	_caminos.visible = false
	if _fondo != null:
		_fondo.color = _proc._get_section_color(_proc.nivel)
	_inicio.visible = true
	_fin.visible = false
	_ajustar_escala_cursor()


## Nivel nuevo generado: se elige su fluctuador y se vuelve a la pantalla de
## inicio. Se hace diferido para que el resto de la escena ya esté listo.
func _al_generar_mapa() -> void:
	_fluctuaciones("apply_fluctuation", [_proc.nivel])
	_mostrar_espera()


func _al_presionar_inicio() -> void:
	if estado != Estado.ESPERANDO:
		return
	estado = Estado.JUGANDO
	_sfx_inicio.play()
	_fluctuaciones("toggle_current", [true])
	_caminos.visible = true
	_inicio.visible = false
	_fin.visible = true
	_recordar_posicion()
	_gracia = frames_gracia


func _al_presionar_fin() -> void:
	if estado != Estado.JUGANDO:
		return
	_sfx_signivel.play()
	# Siguiente nivel: se regenera el mapa y vuelve la pantalla de inicio.
	_proc.generar_nivel(_proc.nivel + 1)


## Llamada al [code]FluctuationsManager[/code] global, si está instalado.
func _fluctuaciones(metodo: String, argumentos: Array) -> void:
	var gestor := get_tree().root.get_node_or_null("FluctuationsManager")
	if gestor == null:
		return
	if metodo == "apply_fluctuation":
		gestor.call_deferred(metodo, argumentos[0])
	else:
		gestor.callv(metodo, argumentos)


# --- Ratón y puntero --------------------------------------------------------

func _medir_raton() -> void:
	_recoger_raton()
	var actual := get_viewport().get_mouse_position()
	delta_raton = actual - _raton_anterior
	_raton_anterior = actual
	# Un salto de media pantalla en un solo frame no es movimiento del jugador:
	# es el que deja la recogida del ratón. Si se usara, el puntero daría un
	# tirón. En los modos virtuales el puntero solo usa desplazamientos.
	var limite := get_viewport().get_visible_rect().size.length() * 0.5
	if delta_raton.length() > limite:
		delta_raton = Vector2.ZERO


## En los modos con puntero virtual (ESPEJO, CRAWL y FIJO) el ratón real no
## manda la posición del puntero, solo sus desplazamientos. Pero la flecha del
## sistema sí se mueve y termina chocando con el borde de la pantalla: al no
## poder avanzar más, el puntero del juego se queda quieto. Para que eso no
## pase, cuando el ratón real se acerca a un borde se devuelve al centro de la
## ventana, así el jugador puede seguir moviéndolo en cualquier dirección.
func _recoger_raton() -> void:
	if estado != Estado.JUGANDO or modo_cursor == ModoCursor.LIBRE:
		return
	if not DisplayServer.has_feature(DisplayServer.FEATURE_MOUSE):
		return
	var ventana := get_window()
	if ventana == null or not ventana.has_focus():
		return
	var vista := get_viewport().get_visible_rect().size
	if vista.x < 1.0 or vista.y < 1.0:
		return
	var raton := get_viewport().get_mouse_position()
	var margen := minf(margen_recogida, minf(vista.x, vista.y) * 0.25)
	var cerca := raton.x <= margen or raton.y <= margen \
			or raton.x >= vista.x - margen or raton.y >= vista.y - margen
	if not cerca:
		return
	var centro := vista * 0.5
	get_viewport().warp_mouse(centro)
	# La recogida no es movimiento del jugador: el próximo delta se mide desde
	# el centro.
	_raton_anterior = centro
	delta_raton = Vector2.ZERO


## Coloca el puntero según el modo. LIBRE lo maneja el propio [code]Cursor[/code].
func _actualizar_cursor(delta: float) -> void:
	if _cursor == null or estado != Estado.JUGANDO:
		return
	if modo_cursor == ModoCursor.LIBRE:
		return
	var tamano := get_viewport().get_visible_rect().size
	match modo_cursor:
		ModoCursor.ESPEJO:
			_cursor_pantalla -= delta_raton
		ModoCursor.CRAWL:
			if delta_raton.length() >= 1.0:
				if absf(delta_raton.x) >= absf(delta_raton.y):
					direccion_crawl = Vector2(signf(delta_raton.x), 0.0)
				else:
					direccion_crawl = Vector2(0.0, signf(delta_raton.y))
			_cursor_pantalla += direccion_crawl * velocidad_crawl * delta
		ModoCursor.FIJO:
			_cursor_pantalla = tamano * 0.5
	# Nunca se sale de la pantalla: en esos modos el puntero ya no sigue al ratón.
	_cursor_pantalla = _cursor_pantalla.clamp(Vector2.ZERO, tamano)
	_cursor.move_to_screen_position(_cursor_pantalla)


# --- Física del puntero -----------------------------------------------------

func _comprobar_colision() -> void:
	if _cursor == null:
		return
	var centro_local: Vector2 = _proc.to_local(_cursor.global_position)

	# 1. Todas las celdas que ocupa la caja del puntero ahora mismo.
	for celda in _celdas_area(centro_local):
		if not _proc.es_camino(celda):
			_morir()
			return

	# 2. Recorrido real entre el frame anterior y este, muestra a muestra. Se
	# usa la posición exacta del puntero y no la recta entre celdas: esa recta
	# inventaba paredes en las esquinas que el puntero nunca tocó.
	# En ZOOM el mundo se mueve bajo un puntero fijo, así que ese salto no es
	# el recorrido del puntero: se saltea para no morir en paredes que nunca
	# estuvieron debajo de él.
	if modo_cursor != ModoCursor.FIJO:
		for punto in _muestras_entre(_prev_pos_local, centro_local):
			for celda in _celdas_area(punto):
				if not _proc.es_camino(celda):
					_morir()
					return

	_recordar_posicion()


## Guarda dónde está la punta del puntero ahora, para el próximo frame.
func _recordar_posicion() -> void:
	if _cursor == null:
		return
	_prev_pos_local = _proc.to_local(_cursor.global_position)


## Celdas que toca la caja de colisión si está centrada en [param centro_mundo]
## (coordenadas del nivel, no globales: el nivel puede estar girado o escalado).
func _celdas_area(centro_mundo: Vector2) -> Array[Vector2i]:
	var mitad := area_cursor * 0.5
	var esquina_a: Vector2i = _proc.mundo_a_celda(centro_mundo - mitad)
	var esquina_b: Vector2i = _proc.mundo_a_celda(centro_mundo + mitad)
	var celdas: Array[Vector2i] = []
	for x in range(esquina_a.x, esquina_b.x + 1):
		for y in range(esquina_a.y, esquina_b.y + 1):
			celdas.append(Vector2i(x, y))
	return celdas


## Puntos intermedios del segmento que va de una posición a otra, separados
## por media caja de colisión. Los extremos ya se revisan aparte.
func _muestras_entre(desde: Vector2, hasta: Vector2) -> Array[Vector2]:
	var paso := maxf(maxf(area_cursor.x, area_cursor.y) * 0.5, 2.0)
	var tramo := hasta - desde
	var pasos := int(ceil(tramo.length() / paso))
	var puntos: Array[Vector2] = []
	for i in range(1, pasos):
		puntos.append(desde + tramo * (float(i) / float(pasos)))
	return puntos


# --- Puntero ----------------------------------------------------------------

## Deja el puntero del tamaño que tendría sin zoom: el mundo está encogido por
## la cámara, así que el cursor se agranda en la misma proporción.
func _ajustar_escala_cursor() -> void:
	if _cursor == null or _camara == null:
		return
	var zoom := maxf(_camara.zoom.x, 0.001)
	_cursor.scale = Vector2.ONE / zoom * escala_cursor_extra


# --- Muerte -----------------------------------------------------------------

func _morir() -> void:
	estado = Estado.MURIENDO
	_sfx_perder.play()
	_fluctuaciones("toggle_current", [false])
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
