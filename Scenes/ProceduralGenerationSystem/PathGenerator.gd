extends Node2D
## Generador procedural de caminos.
##
## Es el camino de [code]TilemapRandomizer.gd[/code] sin nada de lo demás: no hay
## decoraciones, ni plataformas móviles, ni colisión del cursor, ni ruleta de
## fluctuaciones. Solo el nivel.
##
## Cómo funciona (igual que el original):
## - La rejilla ([constant ANCHO_GRID] × [constant ALTO_GRID] tiles) se divide en
##   bloques de [constant BLOCK_SIZE] tiles. Se sortea una ruta de bloques sin
##   repetir ninguno, con tramos rectos largos, zigzags y curvas suaves.
## - Cada tramo recto de la ruta tiene su propio ancho, así que el corredor se
##   angosta y ensancha solo en las esquinas, nunca a mitad de un tramo.
## - La ruta se talla en la rejilla y se pinta con autotiling: cada celda elige
##   el tile según qué vecinos son camino (bordes, esquinas exteriores y
##   esquinas interiores), y la sala de inicio y la de fin se abren en cuadrado.
##
## El resultado queda en [member celdas_camino] (y sus anchos en
## [member celdas_ancho]), pintado en el [TileMapLayer] hijo [code]Caminos[/code].
## El resto de sistemas debe preguntar con [method es_camino] en vez de leer el
## tilemap.
##
## Dónde se toca:
## - [member nivel]: cambia el ancho de corredor, el largo y los zigzags.
## - [member semilla]: 0 = una distinta cada vez que se genera.
## - Bloques de export "Corredores", "Zigzag" y "Biomas": el resto del tuning.

## Se emite al terminar [method generar].
signal mapa_generado

# --- Configuración del generador --------------------------------------------

@export_group("Nivel")
## Nivel que se está generando: de él salen el ancho de corredor, el largo
## mínimo, la probabilidad de angostar tramos y la de zigzag.
@export var nivel: int = 1
## Semilla del generador. 0 = aleatoria en cada generación.
@export var semilla: int = 0
## Si es true, el nivel se genera solo al arrancar la escena.
@export var generar_al_iniciar := true
## Márgenes en píxeles que la cámara deja alrededor del nivel al encuadrarlo.
@export var margen_camara: float = 24.0

@export_group("Corredores")
## Ancho mínimo de corredor, en tiles.
@export var min_corridor_width: int = 2
## Ancho máximo de corredor, en tiles.
@export var max_corridor_width: int = 5
## Cuántos tiles puede angostarse un tramo respecto al ancho base.
@export var narrowing_amount: int = 2

@export_group("Zigzag")
## Techo de probabilidad de que un tramo recto haga zigzag (0-1).
@export var zigzag_probabilidad: float = 0.5
## Pasos rectos mínimos antes de poder zigzaguear.
@export var zigzag_min_straight: int = 2
## Bloques totales mínimos antes del primer zigzag.
@export var zigzag_min_total_blocks: int = 1

@export_group("Biomas")
## Niveles por bioma. Cada bioma baja el ancho de corredor en 1 y alarga el maze.
@export var levels_per_section: int = 10
## Tiñe el camino con el color del bioma, como el juego original.
@export var tinte_por_seccion := true

# --- Constantes del grid -----------------------------------------------------

## Lado de cada celda en píxeles del mundo.
const TILE_SIZE := 32
const ANCHO_GRID := 41
const ALTO_GRID := 31
## Lado del bloque de la ruta, en tiles.
const BLOCK_SIZE := 6
const BLOQUES_H: int = ANCHO_GRID / BLOCK_SIZE      # 6
const BLOQUES_V: int = ALTO_GRID / BLOCK_SIZE       # 5
const OFFSET_X: int = (ANCHO_GRID - BLOQUES_H * BLOCK_SIZE) / 2   # 2
const OFFSET_Y: int = (ALTO_GRID - BLOQUES_V * BLOCK_SIZE) / 2    # 0
## Tramos rectos mínimos antes de evaluar un giro (diseño humano).
const MIN_TRAMO_RECTAS := 3
## Intentos de generar una ruta que cumpla el mínimo y la distancia pedida.
const MAX_INTENTOS_GEN := 30
## Ancho máximo absoluto de un tramo recto (da variedad aunque el corredor
## base ya esté en el mínimo).
const MAX_ANCHO_TRAMO := 6

## Color de cada bioma, aplicado como modulate al camino.
## Por ahora todos los biomas usan el mismo verde: la entrada se mantiene por
## bioma porque también marca cuántos biomas hay (el corredor se angosta en
## cada uno), pero el nivel se ve igual siempre.
const SECTION_COLORS: Array = [
	Color("31ff1e"),  # 0: The Woods — verde
	Color("31ff1e"),  # 1: The Swamp — verde
	Color("31ff1e"),  # 2: The Mines — verde
	Color("31ff1e"),  # 3: The Fortress — verde
	Color("31ff1e"),  # 4: The Tower — verde
]

# --- Tiles -------------------------------------------------------------------

## Textura de la que salen los tiles del camino (5×3 tiles de 32 px).
const TEXTURA_TILES: Texture2D = preload("res://Assets/Sprites/GreenTiles32x.png")
## Columnas y filas de tiles que tiene la textura.
const ATLAS_COLUMNAS := 5
const ATLAS_FILAS := 3
## Celdas del atlas que están vacías en el PNG y no se registran.
const ATLAS_VACIAS := [Vector2i(3, 2), Vector2i(4, 2)]

# --- Estado del nivel --------------------------------------------------------

## Ancho base del corredor en tiles (5, 4, 3, 2...).
var corridor_width: int = 5
## Radio de las salas de inicio y fin, en tiles (2 = 5×5, para que quepa el botón).
var room_radio: int = 2
## Mínimo de bloques que debe visitar la ruta.
var min_bloques: int = 20

## Bloques que forma la ruta, en orden (coordenadas de bloque, no de tile).
var ruta_bloques: Array[Vector2i] = []
## Ancho real de cada segmento (entre ruta_bloques[i] y ruta_bloques[i+1]).
var segment_anchos: Array[int] = []
## Celdas que forman camino: Vector2i -> true.
var celdas_camino: Dictionary = {}
## Ancho con el que se talló cada celda de camino: Vector2i -> int.
var celdas_ancho: Dictionary = {}
## Centro en tiles de la sala de inicio y de la sala de fin.
var pos_inicio_tile := Vector2i.ZERO
var pos_fin_tile := Vector2i.ZERO

## Contador de niveles generados. Los fluctuadores lo usan para no tocar el
## nivel nuevo con datos del nivel viejo.
var generacion := 0

var _rng := RandomNumberGenerator.new()
var _fuente_tiles := -1
var ancho_actual_racha: int = -1
var segmentos_restantes_racha: int = 0

@onready var _caminos: TileMapLayer = $Caminos

var _marca_inicio: Sprite2D = null
var _marca_fin: Sprite2D = null
var _camara: Camera2D = null


func _ready() -> void:
	_preparar_tiles()
	_marca_inicio = get_node_or_null("Inicio") as Sprite2D
	_marca_fin = get_node_or_null("Fin") as Sprite2D
	get_viewport().size_changed.connect(_encuadrar_camara)
	# Diferido: en MainMode la cámara vive en otra rama del árbol y todavía
	# no está activa cuando corre este _ready.
	_resolver_camara.call_deferred()
	if generar_al_iniciar:
		generar()


## Usa la cámara propia (hijo [code]Camara[/code]) si la hay; si no, la que esté
## activa en la escena, y encuadra el nivel con ella.
func _resolver_camara() -> void:
	_camara = get_node_or_null("Camara") as Camera2D
	if _camara == null:
		_camara = get_viewport().get_camera_2d()
	_encuadrar_camara()


## Genera un nivel nuevo con el [member nivel] actual y lo pinta.
func generar() -> void:
	if semilla != 0:
		_rng.seed = semilla
	else:
		_rng.randomize()
	_limpiar()
	generacion += 1

	corridor_width = _calc_ancho(nivel)
	room_radio = 2
	min_bloques = _calc_min_bloques(corridor_width, nivel)

	_generar_y_pintar_maze()
	_colocar_marcas()
	mapa_generado.emit()


## Cambia de nivel y lo genera. Es la entrada que usaba el sistema viejo.
func generar_nivel(nivel_nuevo: int) -> void:
	nivel = nivel_nuevo
	generar()


# --- Consultas públicas -----------------------------------------------------

## True si la celda es camino transitable.
func es_camino(celda: Vector2i) -> bool:
	return celdas_camino.has(celda)


## Todas las celdas de camino (Array de Vector2i).
func celdas_de_camino() -> Array:
	return celdas_camino.keys()


## Vecinas de camino de una celda (como mucho 4).
func vecinos_camino(celda: Vector2i) -> Array[Vector2i]:
	var salida_vecinos: Array[Vector2i] = []
	for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var vecina: Vector2i = celda + dir
		if celdas_camino.has(vecina):
			salida_vecinos.append(vecina)
	return salida_vecinos


## Centro en píxeles del mundo de una celda.
func celda_a_mundo(celda: Vector2i) -> Vector2:
	return Vector2(celda) * TILE_SIZE + Vector2.ONE * (TILE_SIZE * 0.5)


## Celda de la rejilla que contiene un punto del mundo.
func mundo_a_celda(punto: Vector2) -> Vector2i:
	return Vector2i((punto / TILE_SIZE).floor())


## Tamaño total del nivel en píxeles del mundo.
func tamano_mundo() -> Vector2:
	return Vector2(ANCHO_GRID, ALTO_GRID) * TILE_SIZE


# --- Dificultad progresiva ---------------------------------------------------

## Bioma del nivel: cada [member levels_per_section] niveles, ciclando.
func _get_section(nivel_sel: int) -> int:
	return ((nivel_sel - 1) / levels_per_section) % SECTION_COLORS.size()


## Color del bioma del nivel.
func _get_section_color(nivel_sel: int) -> Color:
	var seccion := clampi(_get_section(nivel_sel), 0, SECTION_COLORS.size() - 1)
	return SECTION_COLORS[seccion]


## Ancho de corredor del nivel: baja 1 por bioma, desde max hasta min.
func _calc_ancho(nivel_sel: int) -> int:
	return maxi(min_corridor_width, max_corridor_width - _get_section(nivel_sel))


## Largo mínimo de la ruta del nivel (crece dentro y entre biomas).
func _calc_min_bloques(cw: int, nivel_sel: int) -> int:
	var base := 28
	match cw:
		6: base = 18
		5: base = 20
		4: base = 21
		3: base = 23
		2: base = 25
	var seccion := _get_section(nivel_sel)
	return mini(28, base + maxi(0, seccion - 1) + int(2.0 * _progress_in_section(nivel_sel)))


## 0.0 en el primer nivel del bioma, 1.0 en el último.
func _progress_in_section(nivel_sel: int) -> float:
	var idx := (nivel_sel - 1) % levels_per_section
	return float(idx) / float(maxi(1, levels_per_section - 1))


## Probabilidad de que un tramo recto se angoste (crece con el nivel).
func _get_narrow_prob(nivel_sel: int) -> float:
	var t := _progress_in_section(nivel_sel)
	var base := lerpf(0.05, 0.35, t)
	return minf(0.55, base + _get_section(nivel_sel) * 0.04)


## Cuántos tiles puede angostarse un tramo (los dos primeros biomas, solo -1).
func _get_max_narrow(nivel_sel: int) -> int:
	return mini(narrowing_amount, 1 + maxi(0, _get_section(nivel_sel) - 1))


## Probabilidad de zigzag del nivel (nunca por encima de [member zigzag_probabilidad]).
func _get_zigzag_prob(nivel_sel: int) -> float:
	var t := _progress_in_section(nivel_sel)
	var base := lerpf(0.08, 0.32, t)
	return minf(zigzag_probabilidad, base + _get_section(nivel_sel) * 0.04)


## Distancia mínima (Manhattan, en bloques) entre el inicio y el fin.
func _calc_min_dist_bloques(cw: int) -> int:
	match cw:
		6: return 3
		5: return 3
		4: return 3
		3: return 2
		2: return 2
		_: return 1


# --- Generación del nivel ----------------------------------------------------

func _limpiar() -> void:
	ruta_bloques.clear()
	segment_anchos.clear()
	celdas_camino.clear()
	celdas_ancho.clear()
	pos_inicio_tile = Vector2i.ZERO
	pos_fin_tile = Vector2i.ZERO
	ancho_actual_racha = -1
	segmentos_restantes_racha = 0
	_caminos.clear()


## Genera rutas hasta dar con una válida, talla la mejor encontrada y la pinta.
func _generar_y_pintar_maze() -> void:
	var mejor_ruta: Array = []
	for _intento in range(MAX_INTENTOS_GEN):
		generar_ruta_bloques()

		# Siempre se guarda la más larga como respaldo.
		if ruta_bloques.size() > mejor_ruta.size():
			mejor_ruta = ruta_bloques.duplicate()

		if ruta_bloques.size() < min_bloques:
			continue

		var dist := absi(ruta_bloques[0].x - ruta_bloques[-1].x) \
				+ absi(ruta_bloques[0].y - ruta_bloques[-1].y)
		if dist < _calc_min_dist_bloques(corridor_width):
			continue

		break

	ruta_bloques.assign(mejor_ruta)

	# Centro (en tiles) de la sala de inicio y de la de fin.
	pos_inicio_tile = _centro_bloque(ruta_bloques[0].x, ruta_bloques[0].y)
	pos_fin_tile = _centro_bloque(ruta_bloques[-1].x, ruta_bloques[-1].y)

	tallar_corredores()
	pintar_nivel()


# --- Ruta sobre la cuadrícula de bloques -------------------------------------

## Camina por la cuadrícula de bloques sin repetir ninguno, prefiriendo seguir
## recto y girando con lookahead + inercia de curva.
func generar_ruta_bloques() -> void:
	ruta_bloques.clear()

	var visitados: Dictionary = {}
	var pos := Vector2i(
		_rng.randi_range(1, BLOQUES_H - 2),
		_rng.randi_range(1, BLOQUES_V - 2)
	)
	var dirs := [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]
	var dir: Vector2i = dirs[_rng.randi() % dirs.size()]
	var pasos_rectos := 0
	var sesgo_horario := 0  # 1 = CW, -1 = CCW, 0 = sin sesgo: inercia de curva

	visitados[pos] = true
	ruta_bloques.append(pos)

	for _iter in range(1000):
		var en_borde := (pos.x <= 0 or pos.x >= BLOQUES_H - 1
				or pos.y <= 0 or pos.y >= BLOQUES_V - 1)
		if en_borde and ruta_bloques.size() >= min_bloques:
			break

		# Zigzag: un bache perpendicular y de vuelta a la dirección original.
		var hizo_zigzag := false
		if pasos_rectos >= zigzag_min_straight \
				and ruta_bloques.size() >= zigzag_min_total_blocks \
				and _rng.randf() < _get_zigzag_prob(nivel):
			for zd in _obtener_perpendiculares(dir):
				var zig_pos: Vector2i = pos + zd
				var return_pos: Vector2i = zig_pos + dir
				if _es_valido_y_libre(zig_pos, visitados) \
						and _es_valido_y_libre(return_pos, visitados):
					visitados[zig_pos] = true
					visitados[return_pos] = true
					ruta_bloques.append(zig_pos)
					ruta_bloques.append(return_pos)
					pos = return_pos
					pasos_rectos = 2
					hizo_zigzag = true
					break
		if hizo_zigzag:
			continue

		var nueva_dir := dir
		if pasos_rectos >= MIN_TRAMO_RECTAS:
			var candidatos := _evaluar_direcciones(pos, dir, visitados, sesgo_horario)
			if not candidatos.is_empty():
				# 65% seguir recto: da fluidez de dibujo humano.
				if _es_valido_y_libre(pos + dir, visitados) and _rng.randf() < 0.65:
					nueva_dir = dir
				else:
					nueva_dir = _escoger_ponderado(candidatos)
					if nueva_dir != dir:
						sesgo_horario = 1 if _es_horario(dir, nueva_dir) else -1
						pasos_rectos = 0

		var sig: Vector2i = pos + nueva_dir
		if sig.x < 0 or sig.x >= BLOQUES_H or sig.y < 0 or sig.y >= BLOQUES_V \
				or visitados.has(sig):
			var emergencia := _buscar_salida_emergencia(pos, visitados)
			if emergencia.is_empty():
				break
			nueva_dir = emergencia[0]
			sig = pos + nueva_dir
			if visitados.has(sig):
				break
			pasos_rectos = 0

		dir = nueva_dir
		pos = sig
		pasos_rectos += 1
		visitados[pos] = true
		ruta_bloques.append(pos)


## Giros posibles con su puntaje, bonificando el que mantiene el sentido de giro.
func _evaluar_direcciones(pos: Vector2i, dir_actual: Vector2i,
		visitados: Dictionary, sesgo_horario: int = 0) -> Array:
	var resultados := []
	for d in _obtener_perpendiculares(dir_actual):
		if not _es_valido_y_libre(pos + d, visitados):
			continue
		var p := _puntaje_lookahead(pos + d, d, 3, visitados)
		if p <= 1:
			continue
		if sesgo_horario != 0:
			var es_cw := _es_horario(dir_actual, d)
			if (sesgo_horario == 1 and es_cw) or (sesgo_horario == -1 and not es_cw):
				p = int(round(p * 1.8))  # ×1.8 por continuar la curva
		resultados.append([d, p])
	return resultados


## Sorteo proporcional al puntaje de cada candidato.
func _escoger_ponderado(candidatos: Array) -> Vector2i:
	var total := 0
	for c in candidatos:
		total += c[1]
	var r := _rng.randf() * total
	var acum := 0
	for c in candidatos:
		acum += c[1]
		if r <= acum:
			return c[0]
	return candidatos[-1][0]


## Cuánto espacio libre hay alrededor de un candidato (recursivo, profundidad 3).
func _puntaje_lookahead(pos: Vector2i, dir: Vector2i, profundidad: int,
		visitados: Dictionary) -> int:
	if profundidad <= 0:
		return 0
	if not _es_valido_y_libre(pos, visitados):
		return 0
	var total := 1
	total += _puntaje_lookahead(pos + dir, dir, profundidad - 1, visitados)
	if profundidad >= 2:
		for d in _obtener_perpendiculares(dir):
			total += _puntaje_lookahead(pos + d, d, profundidad - 2, visitados)
	return total


## Todas las direcciones libres desde un bloque (válvula de escape).
func _buscar_salida_emergencia(pos: Vector2i, visitados: Dictionary) -> Array:
	for d in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
		if _es_valido_y_libre(pos + d, visitados):
			return [d]
	return []


func _obtener_perpendiculares(dir: Vector2i) -> Array:
	if dir == Vector2i.RIGHT or dir == Vector2i.LEFT:
		return [Vector2i.UP, Vector2i.DOWN]
	return [Vector2i.RIGHT, Vector2i.LEFT]


## True si [param perp] es un giro horario respecto a [param dir_actual].
func _es_horario(dir_actual: Vector2i, perp: Vector2i) -> bool:
	if dir_actual == Vector2i.RIGHT: return perp == Vector2i.DOWN
	if dir_actual == Vector2i.DOWN: return perp == Vector2i.LEFT
	if dir_actual == Vector2i.LEFT: return perp == Vector2i.UP
	if dir_actual == Vector2i.UP: return perp == Vector2i.RIGHT
	return false


## True si el bloque está dentro de la cuadrícula y sin visitar.
func _es_valido_y_libre(pos: Vector2i, visitados: Dictionary) -> bool:
	return pos.x >= 0 and pos.x < BLOQUES_H \
			and pos.y >= 0 and pos.y < BLOQUES_V \
			and not visitados.has(pos)


## Centro en tiles de un bloque.
func _centro_bloque(bx: int, by: int) -> Vector2i:
	return Vector2i(
		bx * BLOCK_SIZE + BLOCK_SIZE / 2 + OFFSET_X,
		by * BLOCK_SIZE + BLOCK_SIZE / 2 + OFFSET_Y
	)


# --- Tallado -----------------------------------------------------------------

## Calcula el ancho de cada tramo recto y talla segmentos, esquinas y salas.
func tallar_corredores() -> void:
	celdas_camino.clear()
	celdas_ancho.clear()
	segment_anchos.clear()
	segmentos_restantes_racha = 0
	ancho_actual_racha = -1

	# Un ancho por tramo recto: nunca cambia a mitad de un tramo.
	segment_anchos = _compute_segment_widths()

	for i in range(ruta_bloques.size() - 1):
		var a: Vector2i = ruta_bloques[i]
		var b: Vector2i = ruta_bloques[i + 1]
		_tallar_entre(_centro_bloque(a.x, a.y), _centro_bloque(b.x, b.y), segment_anchos[i])

	# Solo se rellena el cuadrante exterior del giro: sin "orejas".
	for i in range(1, ruta_bloques.size()):
		var a: Vector2i = ruta_bloques[i]
		var a_prev: Vector2i = ruta_bloques[i - 1]
		if i + 1 >= ruta_bloques.size():
			break
		var b: Vector2i = ruta_bloques[i + 1]
		var cambia_eje := (a.x != a_prev.x) != (b.x != a.x)
		if cambia_eje:
			_tallar_esquina_fluida(
				_centro_bloque(a.x, a.y), a - a_prev, b - a,
				segment_anchos[i - 1], segment_anchos[i]
			)

	_tallar_room(pos_inicio_tile, room_radio)
	_tallar_room(pos_fin_tile, room_radio)


## Elige el ancho del tramo recto que empieza ahora (solo cambia entre tramos).
func _pick_run_width() -> int:
	var base := corridor_width
	var min_posible := maxi(min_corridor_width, base - _get_max_narrow(nivel))

	if min_posible >= base:
		# No se puede angostar más: la variedad sale de tramos algo más anchos.
		var max_posible := mini(base + narrowing_amount, MAX_ANCHO_TRAMO)
		if max_posible <= base:
			max_posible = base + 1
		if segmentos_restantes_racha <= 0:
			segmentos_restantes_racha = _rng.randi_range(3, 7)
			if _rng.randf() < 0.5:
				ancho_actual_racha = base
			else:
				ancho_actual_racha = _rng.randi_range(base + 1, max_posible)
		segmentos_restantes_racha -= 1
		return ancho_actual_racha

	if segmentos_restantes_racha <= 0:
		segmentos_restantes_racha = _rng.randi_range(3, 7)
		if _rng.randf() < _get_narrow_prob(nivel):
			ancho_actual_racha = _rng.randi_range(min_posible, base - 1)
		else:
			ancho_actual_racha = base
	segmentos_restantes_racha -= 1
	return ancho_actual_racha


## Agrupa segmentos consecutivos en la misma dirección y les da un ancho común.
func _compute_segment_widths() -> Array[int]:
	var num_seg := ruta_bloques.size() - 1
	if num_seg <= 0:
		return []

	var dirs: Array[Vector2i] = []
	for i in range(num_seg):
		dirs.append(ruta_bloques[i + 1] - ruta_bloques[i])

	var widths: Array[int] = []
	widths.resize(num_seg)
	var i := 0
	while i < num_seg:
		var run_dir := dirs[i]
		var inicio_run := i
		while i < num_seg and dirs[i] == run_dir:
			i += 1
		var ancho_run := _pick_run_width()
		for j in range(inicio_run, i):
			widths[j] = ancho_run
	return widths


## Talla un tramo recto de una celda de ancho [param ancho] alrededor del centro.
func _tallar_entre(a: Vector2i, b: Vector2i, ancho: int = -1) -> void:
	if ancho < 0:
		ancho = corridor_width
	var half := ancho / 2
	# Los anchos pares se extienden half hacia el negativo y half-1 al positivo.
	var max_dxdy := half if ancho % 2 == 1 else half - 1
	if a.x == b.x:
		for y in range(mini(a.y, b.y), maxi(a.y, b.y) + 1):
			for dx in range(-half, max_dxdy + 1):
				_poner_celda(a.x + dx, y)
				celdas_ancho[Vector2i(a.x + dx, y)] = ancho
	else:
		for x in range(mini(a.x, b.x), maxi(a.x, b.x) + 1):
			for dy in range(-half, max_dxdy + 1):
				_poner_celda(x, a.y + dy)
				celdas_ancho[Vector2i(x, a.y + dy)] = ancho


## Abre un cuadrado de lado 2×[param radio] + 1 centrado en [param centro].
func _tallar_room(centro: Vector2i, radio: int) -> void:
	for dx in range(-radio, radio + 1):
		for dy in range(-radio, radio + 1):
			_poner_celda(centro.x + dx, centro.y + dy)


func _poner_celda(x: int, y: int) -> void:
	if x >= 0 and x < ANCHO_GRID and y >= 0 and y < ALTO_GRID:
		celdas_camino[Vector2i(x, y)] = true


## Rellena solo el cuadrante exterior del giro, donde ninguno de los dos
## segmentos llega: así la curva queda suave y sin prolongaciones de más.
func _tallar_esquina_fluida(centro: Vector2i, dir_e: Vector2i, dir_s: Vector2i,
		ancho_e: int, ancho_s: int) -> void:
	var half_e := ancho_e / 2
	var max_e := half_e if ancho_e % 2 == 1 else half_e - 1
	var half_s := ancho_s / 2
	var max_s := half_s if ancho_s % 2 == 1 else half_s - 1

	# Qué segmento es horizontal (su perpendicular es y) y cuál vertical.
	var half_h: int
	var max_h: int
	var half_v: int
	var max_v: int
	if dir_e.x != 0:
		half_h = half_e
		max_h = max_e
		half_v = half_s
		max_v = max_s
	else:
		half_v = half_e
		max_v = max_e
		half_h = half_s
		max_h = max_s

	var x_sign := signi(dir_e.x) if dir_e.x != 0 else -signi(dir_s.x)
	var y_sign := signi(dir_e.y) if dir_e.y != 0 else -signi(dir_s.y)

	var ext_x := max_v if x_sign > 0 else half_v
	var ext_y := max_h if y_sign > 0 else half_h

	var x1 := centro.x + 1 if x_sign > 0 else centro.x - ext_x
	var x2 := centro.x + ext_x if x_sign > 0 else centro.x - 1
	var y1 := centro.y + 1 if y_sign > 0 else centro.y - ext_y
	var y2 := centro.y + ext_y if y_sign > 0 else centro.y - 1

	for x in range(x1, x2 + 1):
		for y in range(y1, y2 + 1):
			_poner_celda(x, y)


# --- Pintado y cámara --------------------------------------------------------

## Arma el TileSet en código para que la escena no dependa de un recurso .tres.
func _preparar_tiles() -> void:
	if _fuente_tiles != -1:
		return
	var tileset := TileSet.new()
	tileset.tile_size = Vector2i(TILE_SIZE, TILE_SIZE)
	var atlas := TileSetAtlasSource.new()
	atlas.texture = TEXTURA_TILES
	atlas.texture_region_size = Vector2i(TILE_SIZE, TILE_SIZE)
	for x in ATLAS_COLUMNAS:
		for y in ATLAS_FILAS:
			var coords := Vector2i(x, y)
			if coords in ATLAS_VACIAS:
				continue
			atlas.create_tile(coords)
	_fuente_tiles = tileset.add_source(atlas)
	_caminos.tile_set = tileset


## Pinta el camino con autotiling y aplica el tinte del bioma.
func pintar_nivel() -> void:
	_caminos.clear()
	for celda in celdas_camino.keys():
		_caminos.set_cell(celda, _fuente_tiles, _get_tile_para_celda(celda))
	_caminos.modulate = _get_section_color(nivel) if tinte_por_seccion else Color.WHITE


## Tile del atlas que corresponde a una celda, según sus vecinos de camino.
##
## Los tiles del spritesheet (5×3, 32 px):
##   (0,0)=NW-ext  (1,0)=N       (2,0)=NE-ext  (3,0)=NE-int  (4,0)=NW-int
##   (0,1)=W       (1,1)=centro  (2,1)=E       (3,1)=SE-int  (4,1)=SW-int
##   (0,2)=SW-ext  (1,2)=S       (2,2)=SE-ext
func _get_tile_para_celda(celda: Vector2i) -> Vector2i:
	var no_n := not celdas_camino.has(celda + Vector2i.UP)
	var no_s := not celdas_camino.has(celda + Vector2i.DOWN)
	var no_w := not celdas_camino.has(celda + Vector2i.LEFT)
	var no_e := not celdas_camino.has(celda + Vector2i.RIGHT)

	# Esquinas exteriores (dos lados adyacentes al aire), antes que los lados.
	if no_n and no_w: return Vector2i(0, 0)
	if no_n and no_e: return Vector2i(2, 0)
	if no_s and no_w: return Vector2i(0, 2)
	if no_s and no_e: return Vector2i(2, 2)

	# Corredor de un tile de ancho (dos lados opuestos al aire).
	if no_n and no_s: return Vector2i(1, 0)
	if no_w and no_e: return Vector2i(0, 1)

	# Bordes (un solo lado al aire).
	if no_n: return Vector2i(1, 0)
	if no_s: return Vector2i(1, 2)
	if no_w: return Vector2i(0, 1)
	if no_e: return Vector2i(2, 1)

	# Los cuatro lados son camino: mirar las diagonales para las esquinas
	# interiores (cóncavas), que llevan la muesca.
	if not celdas_camino.has(celda + Vector2i(-1, -1)): return Vector2i(4, 0)
	if not celdas_camino.has(celda + Vector2i(1, -1)): return Vector2i(3, 0)
	if not celdas_camino.has(celda + Vector2i(-1, 1)): return Vector2i(4, 1)
	if not celdas_camino.has(celda + Vector2i(1, 1)): return Vector2i(3, 1)

	return Vector2i(1, 1)


## Repinta una celda con el tile de autotiling que le toca ahora mismo, o la
## borra si ya no es camino. Se usa cuando un fluctuador quita o devuelve celdas.
func refrescar_celda(celda: Vector2i) -> void:
	if celdas_camino.has(celda):
		_caminos.set_cell(celda, _fuente_tiles, _get_tile_para_celda(celda))
	else:
		_caminos.erase_cell(celda)


## Borra el dibujo de una celda sin recalcular las de alrededor: las celdas
## vecinas conservan su autotile (Falling Tiles las usa así).
func borrar_celda(celda: Vector2i) -> void:
	_caminos.erase_cell(celda)


## Pone las marcas de entrada y salida en su sala, por encima del camino.
func _colocar_marcas() -> void:
	if _marca_inicio != null:
		_marca_inicio.position = celda_a_mundo(pos_inicio_tile)
	if _marca_fin != null:
		_marca_fin.position = celda_a_mundo(pos_fin_tile)


## Centra la cámara y ajusta el zoom para que se vea el nivel entero.
func _encuadrar_camara() -> void:
	if _camara == null:
		return
	var vista := get_viewport_rect().size
	if vista.x <= 0.0 or vista.y <= 0.0:
		return
	var mundo := tamano_mundo()
	var zoom_x := vista.x / (mundo.x + margen_camara * 2.0)
	var zoom_y := vista.y / (mundo.y + margen_camara * 2.0)
	_camara.zoom = Vector2.ONE * minf(zoom_x, zoom_y)
	_camara.position = mundo * 0.5
	_camara.make_current()
