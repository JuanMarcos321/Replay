extends TileMap

# ============================================================================
# GENERADOR DE MAZE PROCEDURAL + GAMEPLAY (DEMO: 50 niveles)
# ============================================================================
# Genera un maze de un solo camino (sin dead-ends) sobre una cuadrícula de
# bloques de 6×6 tiles. Usa corredores de ancho variable configurable:
#
#   Dificultad por BIOMA: cada bioma (10 niveles) reduce el ancho en 1,
#   desde max_corridor_width hasta min_corridor_width, y además los mazes
#   se alargan en biomas avanzados. Demo: 5 biomas × 10 niveles = 50.
#   Valores por defecto: max=5, min=2 → 5→4→3→2→2 (+ mazes más largos)
#
#   Los segmentos individuales pueden angostarse respecto al ancho base,
#   con probabilidad y profundidad PROGRESIVAS: casi nunca en los primeros
#   niveles (caminos amplios) y cada vez más frecuente/angosto al avanzar.
#
# Incluye gameplay loop completo:
#   - Puntero debe entrar en la sala de inicio para activar colisión
#   - Tocar pared → warp al inicio
#   - Tocar sala final → siguiente nivel
# ============================================================================
# NOTA: La UI y la máquina de estados del nivel (muertes, nivel completado,
# botones) se manejan en LevelManager.gd (hermano en el árbol).
# ============================================================================

# ─═══ CONSTANTES EDITABLES ═══─
# Puedes cambiar estos valores desde el inspector del nodo ProceduralGenSystem
# o directamente aquí:
@export var min_corridor_width: int = 2    # Ancho mínimo de corredor (antes era 1)
@export var max_corridor_width: int = 5    # Ancho máximo de corredor (puedes poner 5 o 6)
@export var narrowing_amount: int = 2      # Cuánto se angosta un segmento (corridor_width - este_valor)
@export var zigzag_probabilidad: float = 0.5  # Probabilidad de zigzag (0-1, recomendado 0.35-0.50)
@export var zigzag_min_straight: int = 2  # Pasos rectos minimos antes de zigzaguear
@export var zigzag_min_total_blocks: int = 1  # Bloques totales minimos antes del primer zigzag
@export var platform_extra_width: int = 0  # Cuantos tiles extras de ancho puede tener una plataforma respecto al corredor
@export var platform_max_width: int = 6   # Ancho maximo absoluto de cualquier plataforma
@export var levels_per_section: int = 10   # Niveles por bioma/sección (5 biomas × 10 = 50 niveles de la demo)
@export var platform_probability: float = 0.4  # Probabilidad de que un nivel (7+) intente generar plataformas (0-1). < 0.5 → los niveles SIN plataformas son más comunes que los que tienen.

# ─── Parpadeo de plataformas (CONSTANTE toda la partida) ──────────────
# El parpadeo NUNCA se acelera con el nivel: el nivel 1 y el 50 parpadean
# exactamente igual. La dificultad crece por geometría del maze, no por ritmo.
@export var platform_blink_speed: float = 1.2     # Multiplicador del reloj del parpadeo
@export var platform_blink_period: float = 3.0    # Segundos por ciclo completo
@export var platform_blink_visible_ratio: float = 0.4  # Fracción del ciclo visible

# ─── Secciones del juego ──────────────────────────────────────────────
# Cada sección tiene un color que se aplica como modulate al tilemap
const SECTION_COLORS: Array = [
	Color("31ff1e"),  # 0: The Woods — verde
	Color("ff00ff"),  # 1: The Swamp — magenta
	Color("0024ff"),  # 2: The Mines — azul
	Color("ffff00"),  # 3: The Fortress — amarillo
	Color("ff0000"),  # 4: The Tower — rojo
]

const SECTION_NAMES: Array = [
	"The Woods",
	"The Swamp",
	"The Mines",
	"The Fortress",
	"The Tower",
]

func _get_section(level: int) -> int:
	# Cada bioma dura 10 niveles (levels_per_section) y los 5 se repiten en
	# ciclo: 5 biomas × 10 = 50 niveles de la demo, y al pasar del 50
	# vuelven a empezar (el módulo evita quedarse clavado en el último).
	return ((level - 1) / levels_per_section) % SECTION_COLORS.size()

func _get_section_color(level: int) -> Color:
	var section = _get_section(level)
	if section >= SECTION_COLORS.size():
		section = SECTION_COLORS.size() - 1
	return SECTION_COLORS[section]

# ─── Constantes del grid ──────────────────────────────────────────────────
const ANCHO_GRID = 41
const ALTO_GRID = 31
const BLOCK_SIZE = 6
const BLOQUES_H: int = ANCHO_GRID / BLOCK_SIZE      # 6
const BLOQUES_V: int = ALTO_GRID / BLOCK_SIZE       # 5
const OFFSET_X: int = (ANCHO_GRID - BLOQUES_H * BLOCK_SIZE) / 2   # 2
const OFFSET_Y: int = (ALTO_GRID - BLOQUES_V * BLOCK_SIZE) / 2    # 0
const MIN_TRAMO_RECTAS = 3  # Tramos rectos mínimos antes de evaluar giro (diseño humano)
const MAX_INTENTOS_GEN = 30
const DEMO_TOTAL_LEVELS = 50   # Total de niveles de la demo
const INTRO_LEVELS = 6          # Niveles introductorios (1-6) sin fluctuador

# ─── Variables de nivel ───────────────────────────────────────────────────
var nivel_actual: int = 1
var corridor_width: int = 5   # Ancho del corredor en tiles (5,4,3,2,1)
var room_radio: int = 2       # Radio de la sala de inicio/fin (tiles)
var min_bloques: int = 20     # Mínimo de bloques a visitar

# ─── Señales ──────────────────────────────────────────────────────────────
signal player_died(level_number)
signal level_completed(level_number, next_level_number)
signal level_started(level_number)
signal request_cursor_reset(target_position: Vector2)

# ─── Referencia al LevelManager (hermano en ProceduralGenSystem) ──────────
@onready var level_manager = $"../LevelManager"

# ─── Referencia al cursor artificial ───────────────────────────────────────
@onready var cursor: TextureRect = $"../../Cursor"
@onready var cursor_area: Area2D = $"../../Cursor/CursorArea"
@onready var collision_shape: CollisionShape2D = $"../../Cursor/CursorArea/CollisionShape2D"

# ─── Referencia al FluctuationsManager ───────────────────────────────────
var fluctuations_manager = null

# ─── Modificadores (fluctuadores) habilitados ───────────────────────────
# StoryMode lo apaga: solo la mecánica del steady hand, sin ruleta de
# fluctuación ni fluctuadores.
@export var fluctuations_enabled: bool = true

# ─── Flag para fluctuaciones que congelan el input (como Memorize) ──────
var input_frozen: bool = false

# ─── Referencia a la ruleta de fluctuación actual ───────────────────────
var _roulette_node: CanvasLayer = null
# Overlay negro que cubre el PC mientras la ruleta gira. Se guarda por
# REFERENCIA (no por nombre) para que la ruleta anterior, al liberarse,
# no pueda borrar por accidente el overlay de la ruleta nueva.
var _roulette_overlay: ColorRect = null

# ─── Estado del juego ─────────────────────────────────────────────────────
var juego_iniciado: bool = false
var prev_celda_mouse: Vector2i = Vector2i.ZERO

# ─── Cooldown de colisión al iniciar nivel ──────────────────────────────
# Evita muerte instantánea por fluctuaciones que cambian la posición del
# cursor (Zoom, Crawl) justo cuando el nivel arranca.
var _collision_cooldown: int = 0

# ─── Datos de la ruta ─────────────────────────────────────────────────────
var ruta_bloques: Array[Vector2i] = []
# Ancho real de cada segmento (entre ruta_bloques[i] y ruta_bloques[i+1])
var segment_anchos: Array[int] = []
var celdas_camino: Dictionary = {}
var celdas_ancho: Dictionary = {}
var pos_inicio_tile: Vector2i = Vector2i.ZERO
var pos_fin_tile: Vector2i = Vector2i.ZERO

# ─── Plataformas móviles ──────────────────────────────────────────────────
var plataformas: Array = []

var ancho_actual_racha: int = -1
var segmentos_restantes_racha: int = 0

# ─── Override para shuffle (preservar ancho de un segmento) ──────────────
var _preserved_segment_override: Dictionary = {}  # seg_index → width

# ═══════════════════════════════════════════════════════════════════════════
# DECORACIONES DE FONDO POR BIOMA
# ═══════════════════════════════════════════════════════════════════════════
# Fondo decorativo semi-transparente que da identidad a cada bioma sin
# interferir con el gameplay. Las decoraciones son HIJO del TileMap con
# z_index = -1, así que se dibujan DETRÁS de los tiles del camino (los
# tiles opacos las tapan donde coinciden, y en las paredes se ven tenues).
# Al ser hijos del TileMap heredan automáticamente la rotación (Rotate),
# el zoom (Zoom) y el fade del modulate (Memorize).
# Cada nivel usa un seed distinto → acomodación única y reproducible.

const DECOR_BG_ALPHA: float = 0.3       # opacidad del fondo (0 = invisible, 1 = opaco). Súbela si las decoraciones no se ven.
# ── DONDE AJUSTAR LA OPACIDAD DEL BACKGROUND ──
# Es este número: DECOR_BG_ALPHA justo arriba. El alpha se aplica a cada
# sprite decorativo en _crear_sprite_decoracion() (modulate = Color(1,1,1,
# DECOR_BG_ALPHA)). Baja a 0.25 para más trasparencia, súbela a 0.6+ para
# que se noten más. TAMBIÉN influye el modulate del bioma (SECTION_COLORS
# en la línea ~50), que tiñe TODO el nivel — si un fondo se funde con su
# tinte, súbele el alpha a las decoraciones.
const DECOR_BORDER_MARGIN: int = 2        # margen de celdas al borde del grid
# Cobertura: NO se llena toda la pared — se colocan props GRANDES y
# bien espaciados hasta cubrir una fracción del espacio; la rotación
# y la forma irregular de los sprites completan el resto visualmente.
# Así el nivel se ve lleno pero sin abarrotar.
# (DENSIDAD SUBIDA para el playtest: antes 0.40 con 60 props max.)
const DECOR_COVER_GOAL: float = 0.75      # fracción de pared a cubrir (0.75 = bien lleno)
const DECOR_MAX_PROPS: int = 220          # tope duro de props por nivel
const DECOR_COVER_BIAS: float = 0.9       # fracción del radio del prop que "cubre" pared
const DECOR_OVERLAP_MARGIN: float = 0.9   # respiro entre props (anti-montaje)
const DECOR_GROW_STEPS: int = 3           # reintentos encogiendo la escala si solapa
const DECOR_MIN_SCALE: float = 1.1        # piso: un prop encogido por debajo se descarta (buen tamaño)

# ─── Periferia GIGANTE (anti-borde de la fluctuación Rotate) ───────────
# Rotate gira el TileMap (y sus decoraciones hijas) de forma CONTINUA
# alrededor del centro del viewport (1382×1000), pasando por TODOS los
# ángulos. El rect interior de bolsillos (~1184×864px) es MÁS PEQUEÑO
# que la pantalla, así que al rotar se vería el borde negro donde las
# decoraciones se terminan.
#
# Solución: rellenar una periferia GIGANTE alrededor del grid. Con
# DECOR_PAD_TILES=25 (800px por lado) el medio-radio interior queda en
# ~1296px, muy por encima de la distancia del pivote a las esquinas del
# viewport (~853px): el borde de las decoraciones queda SIEMPRE fuera
# de pantalla sin importar el ángulo de rotación.
const DECOR_PAD_TILES: int = 25       # tiles extra por cada lado del grid (25×32 = 800px)
# La periferia usa el MISMO algoritmo de bolsillos que el interior (para que
# todo se vea en armonía y nada se monte), pero con su propio tope y una
# cobertura más alta: al ser un área abierta (sin caminos que fragmenten),
# se necesitan más props para que no se vea rala durante la rotación.
# PERIPHERY_BIG_BIAS baja la probabilidad de props GRANDES (en el interior
# la probabilidad sube con el hueco; aquí sin camino cerca siempre sería
# ~82% grandes → muy pocos props). Con más pequeños se llena mejor y con
# la MISMA escala/jitter/rotación que el centro.
const DECOR_PERIPHERY_MAX_PROPS: int = 120  # tope de props de la periferia
const DECOR_PERIPHERY_COVER_GOAL: float = 0.90  # fracción del anillo a cubrir (más denso que el interior)
const DECOR_PERIPHERY_BIG_BIAS: float = 0.35  # ×probabilidad de prop grande en la periferia

# Sheets de props por bioma (mismo orden que SECTION_COLORS)
const DECOR_SHEETS: Array = [
	preload("res://Assets/Sprites/Props/WoodsProps.png"),   # 0: The Woods
	preload("res://Assets/Sprites/Props/SwampProps.png"),  # 1: The Swamp
	preload("res://Assets/Sprites/Props/CaveProps.png"),   # 2: The Mines
	preload("res://Assets/Sprites/Props/DungeonProps.png"), # 3: The Fortress
	preload("res://Assets/Sprites/Props/TowerProps.png"),  # 4: The Tower
]

# Regiones (en px del sheet) de cada prop por bioma.
# Cada entrada: [prop_grande, [props_pequeños...]]  (la primera es la grande)
const DECOR_PROPS: Array = [
	# 0: The Woods (verde) — el árbol completo es COPA + TRONCO juntos
	# (48,0,66,94): la copa es y=0..51 y el tronco y=52..93. NUNCA separar.
	[Rect2(48, 0, 66, 94), [Rect2(2, 2, 28, 28), Rect2(2, 38, 26, 18), Rect2(6, 72, 18, 14)]],
	# 1: The Swamp (magenta)
	# Los 3 pequeños ocupan CADA UNO su celda 32×32 COMPLETA (la convención
	# del sheet: 3 apiladas de 32×32). Así las tres decoraciones renderizan
	# EXACTAMENTE el mismo tamaño en el juego. peq1 = el LAGO solo en su
	# celda (0,0); peq2 = las totoras (0,32); peq3 = los DOS charquitos
	# juntos en su celda (0,64) — nunca separarlos (van como una sola pieza).
	# El grande (40,6,78,88) es el árbol: ocupa el resto de la hoja.
	[Rect2(40, 6, 78, 88), [Rect2(0, 0, 32, 32), Rect2(0, 32, 32, 32), Rect2(0, 64, 32, 32)]],
	# 2: The Mines (azul) — los 3 pequeños ocupan CADA UNO su celda 32×32
	# COMPLETA (la convención del sheet: 3 apiladas de 32×32) → los tres
	# renderizan exactamente el mismo tamaño. El grande (48,6,76,86) es el
	# cristal gigante: ocupa el resto de la hoja (x 48..123).
	[Rect2(48, 6, 76, 86), [Rect2(0, 0, 32, 32), Rect2(0, 32, 32, 32), Rect2(0, 64, 32, 32)]],
	# 3: The Fortress (amarillo) — grande = castillo COMPLETO (todas las
	# piezas juntas, x 36..123). Pequeños = los 3 sprites de la izquierda:
	# caballero (2,2), puerta (2,34) y pendón (4,72), cada uno en su celda
	# 32x32. Antes el código usaba piezas del castillo como "pequeños".
	[Rect2(36, 4, 88, 88), [Rect2(2, 2, 28, 26), Rect2(2, 34, 26, 28), Rect2(4, 72, 24, 20)]],
	# 4: The Tower (rojo) — grande = monumento COMPLETO (las 2 torres
	# juntas, x 36..123). Pequeños = espadas cruzadas (0,2), escudo (4,38)
	# y casco con penacho (4,68). Antes la torre derecha se usaba como
	# "pequeño" y el grande solo era la torre izquierda.
	[Rect2(36, 10, 88, 76), [Rect2(0, 2, 30, 28), Rect2(4, 38, 26, 20), Rect2(4, 68, 24, 24)]],
]

var _decor_layer: Node2D = null
var _decor_rng := RandomNumberGenerator.new()

# ═══════════════════════════════════════════════════════════════════════════
# DIFICULTAD PROGRESIVA
# ═══════════════════════════════════════════════════════════════════════════

func _calc_ancho(nivel: int) -> int:
	# Dificultad por BIOMA: cada bioma (10 niveles) reduce el ancho en 1
	var max_w = max_corridor_width
	var min_w = min_corridor_width
	var steps_down = _get_section(nivel)
	return maxi(min_w, max_w - steps_down)

func _calc_min_bloques(cw: int, nivel: int) -> int:
	var base = 28
	match cw:
		6: base = 18
		5: base = 20
		4: base = 21
		3: base = 23
		2: base = 25
	# Rampa suave: el largo crece con el bioma (section) y además hasta +2
	# dentro del mismo bioma, para que cada nivel sea un pelín más largo
	# que el anterior sin saltos bruscos en los bordes de bioma.
	# El primer bioma NO alarga el maze (section 0 → +0) y el segundo solo
	# +1: la dificultad de largo no pega un salto temprano.
	var section = _get_section(nivel)
	return mini(28, base + maxi(0, section - 1) + int(2.0 * _progress_in_section(nivel)))

func _progress_in_section(level: int) -> float:
	# 0.0 en el primer nivel del bioma, 1.0 en el último
	var idx = (level - 1) % levels_per_section
	return float(idx) / float(maxi(1, levels_per_section - 1))

func _get_narrow_prob(level: int) -> float:
	# Probabilidad de que un tramo recto se angoste. Casi nula en los
	# primeros niveles (caminos amplios) y crece progresivamente tanto
	# dentro del bioma como entre biomas.
	# Curva suavizada para la demo de 50 niveles: en el primer bioma los
	# angostamientos son raros (5% al inicio) y recién al final de cada
	# bioma se vuelven notorios (hasta 35%). La variación de grosor sigue
	# existiendo, pero los niveles bajos no castigan.
	var t = _progress_in_section(level)
	var base = lerpf(0.05, 0.35, t)
	return minf(0.55, base + _get_section(level) * 0.04)

func _get_max_narrow(level: int) -> int:
	# Cuántos tiles puede angostarse un tramo respecto al ancho base.
	# El PRIMER y SEGUNDO bioma solo se angostan -1 (nunca menos de
	# base-1): la caída a corredores finos se reserva para los biomas
	# avanzados. Desde el tercero se permite el angostamiento completo
	# (narrowing_amount). Así la dificultad de grosor no salta temprano.
	return mini(narrowing_amount, 1 + maxi(0, _get_section(level) - 1))

func _get_zigzag_prob(level: int) -> float:
	# Los zigzags (giros bruscos) son raros al inicio y crecen con el nivel.
	# Nunca superan zigzag_probabilidad (el valor configurado).
	# Curva suavizada: en el primer bioma casi no hay giros bruscos
	# (8% al inicio) y crecen despacio — los mazes de niveles bajos se
	# sienten más rectos y fáciles de leer.
	var t = _progress_in_section(level)
	var base = lerpf(0.08, 0.32, t)
	return minf(zigzag_probabilidad, base + _get_section(level) * 0.04)

func _calc_min_dist_bloques(cw: int) -> int:
	match cw:
		6: return 3
		5: return 3
		4: return 3
		3: return 2
		2: return 2
		_: return 1


# ═══════════════════════════════════════════════════════════════════════════
# PUNTO DE ENTRADA
# ═══════════════════════════════════════════════════════════════════════════

func _ready():
	randomize()
	juego_iniciado = true

	# Registrar en grupo para que fluctuaciones (como Memorize) nos encuentren
	add_to_group("TilemapRandomizer")

	# Encontrar el FluctuationsManager en el árbol
	fluctuations_manager = get_tree().get_first_node_in_group("FluctuationsManager")

	# Conectar señales del LevelManager
	level_manager.start_level_requested.connect(_on_start_level_requested)
	level_manager.end_level_requested.connect(_on_end_level_requested)
	level_manager.generate_next_level_requested.connect(_on_generate_next_level_requested)

	generar_nivel(nivel_actual)
	# Diferir al siguiente frame para que LevelManager
	# haya inicializado sus @onready antes de usarlos.
	level_manager.call_deferred("setup_initial_state", pos_inicio_tile, nivel_actual)
	# Mostrar ruleta también en el primer nivel.
	# Diferir al siguiente frame porque no se puede hacer add_child
	# durante _ready() (el árbol sigue configurándose).
	# DEBE correr DESPUÉS de setup_initial_state: esa función muestra
	# el botón de inicio, y _show_fluctuation_roulette lo oculta mientras
	# la ruleta gira para que no se vea el parche gris (estilo disabled).
	call_deferred("_show_fluctuation_roulette")


# ═══════════════════════════════════════════════════════════════════════════
# GENERACIÓN DE NIVEL COMPLETO
# ═══════════════════════════════════════════════════════════════════════════

func generar_nivel(nivel: int):
	# Ocultar el tilemap inmediatamente (evita que se vea un frame
	# antes de que setup_initial_state() lo oculte formalmente)
	visible = false
	
	corridor_width = _calc_ancho(nivel)
	room_radio = 2  # Fijo: las salas de inicio/fin siempre son 5×5 para que quepa el botón
	min_bloques = _calc_min_bloques(corridor_width, nivel)

	# Generar maze + tallar + pintar
	_generar_y_pintar_maze()

	# ── Configurar plataformas móviles ────────────────────────────────────
	# REGLAS DE LA DEMO:
	#   - Niveles 1-3 (intro): SIN plataformas
	#   - Niveles 4-6 (intro con plataformas): plataformas OBLIGATORIAS,
	#     la cantidad crece con el nivel (nivel 4 → 1, nivel 5 → 2, nivel 6 → 3)
	#   - Niveles 7+: plataformas según probabilidad (0.4 → los niveles SIN
	#     plataformas son MÁS comunes que los que tienen), de 1 a 3 al azar
	#     (3 es el MÁXIMO, no la norma), y se omiten si la fluctuación es
	#     Memorize o Crawl (imposible sin ver el mapa)
	plataformas.clear()
	
	var _skip_platforms = false
	var _plataformas_obligatorias = 0  # Cantidad exacta a forzar (niveles 4-6)

	# Preguntar al FluctuationsManager qué fluctuación va a tocar
	var fluct_type = FluctuationsManager.FluctuationType.NONE
	if fluctuations_manager and fluctuations_manager.has_method("peek_fluctuation"):
		fluct_type = fluctuations_manager.peek_fluctuation(nivel)

	if nivel <= 3:
		_skip_platforms = true
	elif nivel <= 6:
		# Obligatorias y crecientes con el nivel
		_plataformas_obligatorias = nivel - 3
	else:
		# El enum FluctuationType está en FluctuationsManager (autoload)
		if fluct_type == FluctuationsManager.FluctuationType.MEMORIZE or \
		   fluct_type == FluctuationsManager.FluctuationType.CRAWL:
			_skip_platforms = true
	
	if not _skip_platforms and (_plataformas_obligatorias > 0 or randf() < platform_probability):
		var max_plataformas = _plataformas_obligatorias if _plataformas_obligatorias > 0 else _calc_max_plataformas(nivel)
		var obligatorias = _plataformas_obligatorias > 0
		
		# Falling Tiles: el suelo se cae — MÁXIMO 1 plataforma para no
		# apilar dos peligros a la vez. (Falling Tiles solo aparece desde
		# el nivel 7, así que nunca choca con las obligatorias 4-6.)
		if fluct_type == FluctuationsManager.FluctuationType.FALLING_TILES:
			max_plataformas = mini(max_plataformas, 1)

		# Niveles 4-6: plataformas OBLIGATORIAS y en cantidad EXACTA.
		# Si el maze generado no tiene tramos rectos suficientemente largos,
		# regeneramos el maze completo y reintentamos, hasta 5 mazes distintos.
		# (Con la probabilidad de zigzag baja de los niveles intro, los tramos
		# rectos largos abundan y esto casi nunca necesita reintentar.)
		var reintentos_maze = 0
		while true:
			_intentar_colocar_plataformas(max_plataformas)
			if not obligatorias or plataformas.size() >= max_plataformas:
				break
			reintentos_maze += 1
			if reintentos_maze > 4:
				break
			# Regenerar maze completo y reintentar
			plataformas.clear()
			_generar_y_pintar_maze()

	# Actualizar color de los botones al de la sección actual
	# NOTA: las plataformas heredan el color de sección a través del
	# modulate del TileMap (se aplica a todos los tiles, source 0 y 1).
	_actualizar_color_botones()

	# Aplicar fluctuación diferida: se ejecuta DESPUÉS de que TODOS los _ready()
	# hayan completado. Así FluctuationsManager._ready() ya seteó sus referencias.
	# Usar call_deferred es seguro incluso para niveles posteriores (la transición
	# de nivel ya tiene animación de ~2s, un frame extra no se nota).
	if fluctuations_enabled and fluctuations_manager and fluctuations_manager.has_method("apply_fluctuation"):
		fluctuations_manager.call_deferred("apply_fluctuation", nivel)
		if fluctuations_manager.has_method("toggle_current"):
			fluctuations_manager.call_deferred("toggle_current", false)

	# NOTA: el estado visual se maneja desde LevelManager.setup_initial_state()
	# El warpeo del cursor ocurre al presionar el botón de inicio.


func _generar_y_pintar_maze() -> void:
	"""
	Genera una ruta de bloques válida (la más larga encontrada como
	fallback), la talla como corredores y pinta el nivel.
	Se extrajo de generar_nivel() para poder REGENERAR el maze completo
	cuando las plataformas obligatorias (niveles 4-6) no caben en la
	ruta actual (ej. demasiado zigzag → sin tramos rectos largos).
	"""
	# Intentar generar hasta encontrar un maze válido
	var mejor_ruta: Array = []
	for intento in range(MAX_INTENTOS_GEN):
		generar_ruta_bloques()

		# Siempre guardar la más larga como fallback
		if ruta_bloques.size() > mejor_ruta.size():
			mejor_ruta = ruta_bloques.duplicate()

		# Validar: mínimo de bloques
		if ruta_bloques.size() < min_bloques:
			continue

		# Validar: distancia mínima entre inicio y final (según tipo de nivel)
		var dist = abs(ruta_bloques[0].x - ruta_bloques[-1].x) + \
				   abs(ruta_bloques[0].y - ruta_bloques[-1].y)
		if dist < _calc_min_dist_bloques(corridor_width):
			continue

		# Válido — salir
		break

	ruta_bloques = mejor_ruta

	# Registrar posiciones de inicio y fin (en tiles)
	pos_inicio_tile = _centro_bloque(ruta_bloques[0].x, ruta_bloques[0].y)
	pos_fin_tile = _centro_bloque(ruta_bloques[-1].x, ruta_bloques[-1].y)

	# Tallar y pintar
	tallar_corredores()
	pintar_nivel()


# ═══════════════════════════════════════════════════════════════════════════
# GENERACIÓN DE LA RUTA SOBRE LA CUADRÍCULA DE BLOQUES
# ═══════════════════════════════════════════════════════════════════════════

func generar_ruta_bloques():
	ruta_bloques.clear()

	var visitados: Dictionary = {}

	var pos = Vector2i(
		randi_range(1, BLOQUES_H - 2),
		randi_range(1, BLOQUES_V - 2)
	)

	var dirs = [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]
	var dir = dirs[randi() % dirs.size()]
	var pasos_rectos = 0
	var sesgo_horario: int = 0  # 1=CW, -1=CCW, 0=sin sesgo — inercia de curva

	visitados[pos] = true
	ruta_bloques.append(pos)

	for _iter in range(1000):
		var en_borde = (pos.x <= 0 or pos.x >= BLOQUES_H - 1 or
						pos.y <= 0 or pos.y >= BLOQUES_V - 1)

		if en_borde and ruta_bloques.size() >= min_bloques:
			break

		# ============================================================================
		# ZIGZAG: Inserta un pequeno 'bache' perpendicular en tramos largos.
		# Condiciones minimas: 2+ pasos rectos y espacio para zig_pos y return_pos.
		# _es_valido_y_libre ya verifica bordes y visitados, no hace falta repetir.
		# ============================================================================
		var hizo_zigzag = false
		if pasos_rectos >= zigzag_min_straight and ruta_bloques.size() >= zigzag_min_total_blocks and randf() < _get_zigzag_prob(nivel_actual):
			var zigzag_dirs = _obtener_perpendiculares(dir)
			for zd in zigzag_dirs:
				var zig_pos = pos + zd
				var return_pos = zig_pos + dir  # Retorna a la direccion original
				if (_es_valido_y_libre(zig_pos, visitados) and
					_es_valido_y_libre(return_pos, visitados)):
					# Ejecutar zigzag: un paso al lado, un paso adelante
					visitados[zig_pos] = true
					visitados[return_pos] = true
					ruta_bloques.append(zig_pos)
					ruta_bloques.append(return_pos)
					pos = return_pos
					pasos_rectos = 2
					hizo_zigzag = true
					break  # Solo un zigzag por iteracion

		if hizo_zigzag:
			continue  # Saltar el resto de esta iteracion del bucle principal

		var nueva_dir = dir

		if pasos_rectos >= MIN_TRAMO_RECTAS:
			var candidatos = _evaluar_direcciones(pos, dir, visitados, sesgo_horario)
			if not candidatos.is_empty():
				var seguir_recto = _es_valido_y_libre(pos + dir, visitados)
				if seguir_recto and randf() < 0.65:  # 65% seguir recto — fluidez humana
					nueva_dir = dir
				else:
					nueva_dir = _escoger_ponderado(candidatos)
					if nueva_dir != dir:
						# Actualizar sesgo de curva para inercia
						sesgo_horario = 1 if _es_horario(dir, nueva_dir) else -1
						pasos_rectos = 0

		var sig = pos + nueva_dir

		if (sig.x < 0 or sig.x >= BLOQUES_H or
			sig.y < 0 or sig.y >= BLOQUES_V or
			visitados.has(sig)):
			var emergencia = _buscar_salida_emergencia(pos, visitados)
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


# ═══════════════════════════════════════════════════════════════════════════
# EVALUACIÓN DE DIRECCIONES (semialeatorio ponderado)
# ═══════════════════════════════════════════════════════════════════════════

func _evaluar_direcciones(pos: Vector2i, dir_actual: Vector2i, visitados: Dictionary, sesgo_horario: int = 0) -> Array:
	var perps = _obtener_perpendiculares(dir_actual)
	var resultados = []
	for d in perps:
		var cand = pos + d
		if _es_valido_y_libre(cand, visitados):
			var p = _puntaje_lookahead(cand, d, 3, visitados)
			if p > 1:
				# Inercia de curva: bonificar la dirección que mantiene el mismo sentido de giro
				if sesgo_horario != 0:
					var es_cw = _es_horario(dir_actual, d)
					if (sesgo_horario == 1 and es_cw) or (sesgo_horario == -1 and not es_cw):
						p = int(round(p * 1.8))  # ×1.8 por continuar la curva
				resultados.append([d, p])
	return resultados


func _escoger_ponderado(candidatos: Array) -> Vector2i:
	var total = 0
	for c in candidatos:
		total += c[1]
	var r = randf() * total
	var acum = 0
	for c in candidatos:
		acum += c[1]
		if r <= acum:
			return c[0]
	return candidatos[-1][0]


func _pick_run_width() -> int:
	"""
	Elige el ancho para un RUN completo (tramo recto entre dos curvas).
	El cambio de ancho solo ocurre ENTRE runs, nunca a mitad de uno.
	
	SIEMPRE garantiza al menos 2-3 valores distintos de ancho entre segmentos,
	incluso cuando corridor_width está en su mínimo. Cuando no podemos reducir
	más, alternamos entre el ancho base y valores MÁS ANCHOS para mantener
	la variedad visual y de gameplay en TODOS los niveles.
	"""
	var base = corridor_width
	# Cuánto se puede angostar: -1 en el primer bioma, luego crece
	var min_posible = maxi(min_corridor_width, base - _get_max_narrow(nivel_actual))

	if min_posible >= base:
		# ── No podemos reducir más (base está en o cerca del mínimo) ──
		# Ofrecemos variación usando VALORES MÁS ANCHOS además del base.
		# El rango va de base+1 hasta base+narrowing_amount, sin exceder platform_max_width.
		var max_posible = mini(base + narrowing_amount, platform_max_width)
		# Asegurar que haya al menos 2 valores posibles
		if max_posible <= base:
			max_posible = base + 1

		if segmentos_restantes_racha <= 0:
			segmentos_restantes_racha = randi_range(3, 7)
			# 50/50 entre el ancho base y uno más ancho (aleatorio)
			if randf() < 0.5:
				ancho_actual_racha = base
			else:
				ancho_actual_racha = randi_range(base + 1, max_posible)

		segmentos_restantes_racha -= 1
		return ancho_actual_racha
	else:
		# ── Normal: el angosto aparece con probabilidad progresiva ──
		if segmentos_restantes_racha <= 0:
			segmentos_restantes_racha = randi_range(3, 7)
			if randf() < _get_narrow_prob(nivel_actual):
				ancho_actual_racha = randi_range(min_posible, base - 1)
			else:
				ancho_actual_racha = base

		segmentos_restantes_racha -= 1
		return ancho_actual_racha


func _compute_segment_widths() -> Array[int]:
	"""
	Agrupa segmentos consecutivos en la MISMA direccion en 'runs' (tramos rectos)
	y asigna UN ancho por run. Asi el ancho solo cambia en las esquinas.
	"""
	var num_seg = ruta_bloques.size() - 1
	if num_seg <= 0:
		return []

	var widths: Array[int] = []
	widths.resize(num_seg)

	# Determinar direccion de cada segmento
	var dirs: Array[Vector2i] = []
	for i in range(num_seg):
		dirs.append(ruta_bloques[i + 1] - ruta_bloques[i])

	# Agrupar por runs (misma direccion consecutiva)
	var i = 0
	while i < num_seg:
		var run_dir = dirs[i]
		var run_start = i

		# Avanzar mientras la direccion sea la misma
		while i < num_seg and dirs[i] == run_dir:
			i += 1
		var run_end = i  # exclusivo

		# Asignar el mismo ancho a todo este tramo recto
		var run_width = _pick_run_width()
		for j in range(run_start, run_end):
			widths[j] = run_width

	return widths


func _buscar_salida_emergencia(pos: Vector2i, visitados: Dictionary) -> Array:
	var todas = [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]
	for d in todas:
		var cand = pos + d
		if _es_valido_y_libre(cand, visitados):
			return [d]
	return []


# ═══════════════════════════════════════════════════════════════════════════
# LOOKAHEAD
# ═══════════════════════════════════════════════════════════════════════════

func _puntaje_lookahead(pos: Vector2i, dir: Vector2i, profundidad: int, visitados: Dictionary) -> int:
	if profundidad <= 0:
		return 0
	if not _es_valido_y_libre(pos, visitados):
		return 0
	var total = 1
	var sig = pos + dir
	total += _puntaje_lookahead(sig, dir, profundidad - 1, visitados)
	if profundidad >= 2:
		for d in _obtener_perpendiculares(dir):
			var girado = pos + d
			total += _puntaje_lookahead(girado, d, profundidad - 2, visitados)
	return total


# ═══════════════════════════════════════════════════════════════════════════
# FUNCIONES AUXILIARES
# ═══════════════════════════════════════════════════════════════════════════

func _obtener_perpendiculares(dir: Vector2i) -> Array:
	if dir == Vector2i.RIGHT or dir == Vector2i.LEFT:
		return [Vector2i.UP, Vector2i.DOWN]
	else:
		return [Vector2i.RIGHT, Vector2i.LEFT]

func _es_horario(dir_actual: Vector2i, perp: Vector2i) -> bool:
	"""
	Determina si 'perp' es una rotación horaria (CW) respecto a dir_actual.
	RIGHT→DOWN=CW, DOWN→LEFT=CW, LEFT→UP=CW, UP→RIGHT=CW.
	RIGHT→UP=CCW, UP→LEFT=CCW, LEFT→DOWN=CCW, DOWN→RIGHT=CCW.
	"""
	if dir_actual == Vector2i.RIGHT:  return perp == Vector2i.DOWN
	if dir_actual == Vector2i.DOWN:   return perp == Vector2i.LEFT
	if dir_actual == Vector2i.LEFT:   return perp == Vector2i.UP
	if dir_actual == Vector2i.UP:     return perp == Vector2i.RIGHT
	return false

func _es_valido_y_libre(pos: Vector2i, visitados: Dictionary) -> bool:
	return (pos.x >= 0 and pos.x < BLOQUES_H and
			pos.y >= 0 and pos.y < BLOQUES_V and
			not visitados.has(pos))

func _centro_bloque(bx: int, by: int) -> Vector2i:
	return Vector2i(
		bx * BLOCK_SIZE + BLOCK_SIZE / 2 + OFFSET_X,
		by * BLOCK_SIZE + BLOCK_SIZE / 2 + OFFSET_Y
	)


# ═══════════════════════════════════════════════════════════════════════════
# TALLADO DE CORREDORES
# ═══════════════════════════════════════════════════════════════════════════

func tallar_corredores():
	celdas_camino.clear()
	celdas_ancho.clear()
	segment_anchos.clear()
	# Resetear rachas para este nivel
	segmentos_restantes_racha = 0
	ancho_actual_racha = -1

	# --- Primera pasada: calcular anchos por RUN (tramo recto entre curvas) ---
	# El ancho solo cambia en las esquinas, nunca a mitad de un tramo recto
	segment_anchos = _compute_segment_widths()

	# ── Override para Shuffle: forzar el ancho preservado de un segmento ──
	if not _preserved_segment_override.is_empty():
		for idx in _preserved_segment_override.keys():
			var w = _preserved_segment_override[idx] as int
			if idx >= 0 and idx < segment_anchos.size():
				segment_anchos[idx] = w

	# --- Segunda pasada: tallar todos los segmentos ---
	for i in range(ruta_bloques.size() - 1):
		var a = ruta_bloques[i]
		var b = ruta_bloques[i + 1]
		var ca = _centro_bloque(a.x, a.y)
		var cb = _centro_bloque(b.x, b.y)
		_tallar_entre(ca, cb, segment_anchos[i])    # --- Tercera pasada: esquinas ---
	# NOTA: Solo se rellena el CUADRANTE EXTERIOR del giro (donde ambos
	# segmentos NO llegan). Esto evita las 'orejas' que se formaban al
	# usar un cuadrado completo. Las salas de inicio/fin se exceptuan y
	# siguen usando _tallar_room() que se ve natural con conexion centrada.
	for i in range(1, ruta_bloques.size()):
		var a = ruta_bloques[i]
		var a_prev = ruta_bloques[i - 1]
		var ca = _centro_bloque(a.x, a.y)

		var sig_i = i + 1
		var hay_siguiente = sig_i < ruta_bloques.size()

		if not hay_siguiente:
			break  # Ultimo bloque, no hay esquina despues

		var b = ruta_bloques[sig_i]
		var cambia_eje = (a.x != a_prev.x) != (b.x != a.x)

		if cambia_eje:
			var ancho_entrada = segment_anchos[i - 1]  # Segmento que LLEGA
			var ancho_salida = segment_anchos[i]        # Segmento que SALE
			var dir_entrada = a - a_prev
			var dir_salida = b - a
			_tallar_esquina_fluida(ca, dir_entrada, dir_salida, ancho_entrada, ancho_salida)

	_tallar_room(pos_inicio_tile, room_radio)
	_tallar_room(pos_fin_tile, room_radio)


func _tallar_entre(a: Vector2i, b: Vector2i, ancho: int = -1):
	if ancho < 0:
		ancho = corridor_width
	var half = ancho / 2
	var max_dxdy = half if ancho % 2 == 1 else half - 1
	if a.x == b.x:
		var min_y = min(a.y, b.y)
		var max_y = max(a.y, b.y)
		for y in range(min_y, max_y + 1):
			for dx in range(-half, max_dxdy + 1):
				_poner_celda(a.x + dx, y)
				celdas_ancho[Vector2i(a.x + dx, y)] = ancho
	else:
		var min_x = min(a.x, b.x)
		var max_x = max(a.x, b.x)
		for x in range(min_x, max_x + 1):
			for dy in range(-half, max_dxdy + 1):
				_poner_celda(x, a.y + dy)
				celdas_ancho[Vector2i(x, a.y + dy)] = ancho


func _tallar_room(centro: Vector2i, radio: int):
	for dx in range(-radio, radio + 1):
		for dy in range(-radio, radio + 1):
			_poner_celda(centro.x + dx, centro.y + dy)


func _poner_celda(x: int, y: int):
	if x >= 0 and x < ANCHO_GRID and y >= 0 and y < ALTO_GRID:
		celdas_camino[Vector2i(x, y)] = true

func _tallar_esquina_fluida(centro: Vector2i, dir_e: Vector2i, dir_s: Vector2i, ancho_e: int, ancho_s: int):
	"""
	Rellena SOLO el cuadrante exterior del giro (donde ambos segmentos
	NO llegan). Esto da una esquina suave sin 'orejas' ni prolongaciones.
	
	IMPORTANTE: para anchos pares (2,4,6), _tallar_entre() es asimetrico:
	  half = n/2, max = half-1
	  El segmento cubre: centro-half .. centro+max
	  En el lado NEGATIVO usa half, en el POSITIVO usa max.
	El relleno debe usar el mismo criterio para no sobredimensionar.
	
	dir_e = direccion del segmento que ENTRA al bloque esquina
	dir_s = direccion del segmento que SALE del bloque esquina
	"""
	# Determinar que segmento es HORIZONTAL y cual VERTICAL
	var es_horizontal_e = dir_e.x != 0

	# half y max de cada segmento (max = half para impares, half-1 para pares)
	var half_e = ancho_e / 2
	var max_e = half_e if ancho_e % 2 == 1 else half_e - 1
	var half_s = ancho_s / 2
	var max_s = half_s if ancho_s % 2 == 1 else half_s - 1

	# Asignar half/max segun cual es HORIZONTAL (perp=y) y cual VERTICAL (perp=x)
	var half_h: int
	var max_h: int
	var half_v: int
	var max_v: int

	if es_horizontal_e:
		# entrada HORIZONTAL, salida VERTICAL
		half_h = half_e
		max_h = max_e
		half_v = half_s
		max_v = max_s
	else:
		# entrada VERTICAL, salida HORIZONTAL
		half_v = half_e
		max_v = max_e
		half_h = half_s
		max_h = max_s

	# Direccion del exterior en cada eje
	# En x: si la entrada se mueve en x (horizontal), exterior = signo de su direccion
	# Si no, la salida se mueve en x y exterior = -signo de la salida
	var x_sign: int
	if dir_e.x != 0:
		x_sign = sign(dir_e.x)
	else:
		x_sign = -sign(dir_s.x)

	# En y: si la entrada se mueve en y (vertical), exterior = signo de su direccion
	# Si no, la salida se mueve en y y exterior = -signo de la salida
	var y_sign: int
	if dir_e.y != 0:
		y_sign = sign(dir_e.y)
	else:
		y_sign = -sign(dir_s.y)

	var cx = centro.x
	var cy = centro.y

	# El segmento se extiende half en el lado NEGATIVO y max en el POSITIVO
	# El relleno exterior debe usar la extension correcta para cada lado
	var ext_x = max_v if x_sign > 0 else half_v
	var ext_y = max_h if y_sign > 0 else half_h

	# Calcular el rectangulo del exterior
	var x1: int
	var x2: int
	if x_sign > 0:
		x1 = cx + 1
		x2 = cx + ext_x
	else:
		x1 = cx - ext_x
		x2 = cx - 1

	var y1: int
	var y2: int
	if y_sign > 0:
		y1 = cy + 1
		y2 = cy + ext_y
	else:
		y1 = cy - ext_y
		y2 = cy - 1

	# Rellenar el rectangulo exterior
	for x in range(x1, x2 + 1):
		for y in range(y1, y2 + 1):
			_poner_celda(x, y)

# ═══════════════════════════════════════════════════════════════════════════
# RENDERIZADO
# ═══════════════════════════════════════════════════════════════════════════

func pintar_nivel() -> void:
	clear()
	for x in range(ANCHO_GRID):
		for y in range(ALTO_GRID):
			var celda = Vector2i(x, y)
			if celdas_camino.has(celda):
				set_cell(0, celda, 0, _get_tile_para_celda(celda))
	# Tinte por sección — cada X niveles cambia de color
	modulate = _get_section_color(nivel_actual)
	# Fondo decorativo del bioma (se dibuja detrás del camino)
	_pintar_decoraciones_fondo()


func _dist_cheb(a: Vector2i, b: Vector2i) -> int:
	return maxi(abs(a.x - b.x), abs(a.y - b.y))


# ═══════════════════════════════════════════════════════════════════════════
# DECORACIONES DE FONDO POR BIOMA
# ═══════════════════════════════════════════════════════════════════════════

func _pintar_decoraciones_fondo() -> void:
	"""
	Coloca las decoraciones del bioma actual como FONDO semi-transparente
	que da identidad al nivel SIN abarrotarlo.
	
	Reglas de colocación (cobertura con aire):
	  1. Se construye el mapa de celdas de pared "por cubrir" (todo el
	     grid menos el camino y el margen del viewport).
	  2. Cada iteración elige la celda sin cubrir con más vecinos sin
	     cubrir (corazón del bolsillo más grande), calcula el hueco y
	     coloca un prop GRANDE con la escala que quepa sin montar a otros.
	  3. Las celdas dentro del radio del prop se marcan cubiertas.
	  4. Se repite hasta cubrir DECOR_COVER_GOAL (75%) de la pared: el
	     resto del espacio lo completan la ROTACIÓN y la forma irregular
	     de los sprites — el nivel se ve lleno pero con aire.
	  5. Semilla por nivel: cada nivel tiene SU acomodación, pero si
	     reinicias el MISMO nivel, la acomodación es idéntica.
	  6. Los props van DETRÁS (z_index=-1): los tiles opacos del camino
	     los tapan donde coinciden (pasan por debajo del sendero).
	  7. Variación de escala, rotación y flip para que se vea natural.
	  8. PASO 2: además se colocan algunos props anclados EN celdas del
	     camino cercanas a una pared — el sendero parece tallado a través
	     de la vegetación (solo se asoman por los bordes; el resto queda
	     oculto bajo los tiles opacos del camino).
	"""
	# ── Capa de fondo (detrás del tilemap) ──
	if _decor_layer == null:
		_decor_layer = Node2D.new()
		_decor_layer.name = "DecorationsLayer"
		_decor_layer.z_index = -1
		add_child(_decor_layer)
	# Limpiar decoraciones del nivel anterior.
	# IMPORTANTE: remover del árbol ANTES de queue_free (que es diferido).
	# Si no, en el loop de regeneración del mismo frame (plataformas
	# obligatorias 4-6 llaman _generar_y_pintar_maze hasta 5 veces), el
	# queue_free diferido de cada iteración acabaría liberando TAMBIÉN los
	# sprites recién creados → nivel sin decoraciones.
	for c in _decor_layer.get_children().duplicate():
		_decor_layer.remove_child(c)
		c.queue_free()

	var section := _get_section(nivel_actual)
	if section < 0 or section >= DECOR_SHEETS.size():
		return
	var sheet: Texture2D = DECOR_SHEETS[section]
	var props: Array = DECOR_PROPS[section]

	# Semilla determinista por nivel
	_decor_rng.seed = 424242 + nivel_actual * 1000003

	# ═══════════════════════════════════════════════════════════════
	# ALGORITMO DE COBERTURA CON AIRE: props grandes y bien
	# espaciados hasta cubrir ~40% de la pared. La rotación y la
	# forma irregular del sprite completan el resto del espacio.
	# ═══════════════════════════════════════════════════════════════
	# 1. Se construye un mapa de "por cubrir" con TODAS las celdas de
	#    pared (no camino) dentro del margen del viewport.
	# 2. En cada iteración se elige la celda sin cubrir con más vecinos
	#    sin cubrir (el corazón del bolsillo más grande), se calcula el
	#    hueco disponible, se elige prop grande o pequeño según el hueco
	#    y se coloca con la escala que quepa sin montar a otros.
	# 3. Las celdas dentro del radio del prop se marcan como cubiertas.
	# 4. Se repite hasta cubrir DECOR_COVER_GOAL de la pared (o se llegue
	#    al tope DECOR_MAX_PROPS): el resto lo completa la rotación.
	# La capa va DETRÁS (z_index=-1): los tiles opacos del camino tapan
	# los props donde coinciden → pasan por debajo del sendero.
	var por_cubrir: Dictionary = {}  # Vector2i → true
	for x in range(DECOR_BORDER_MARGIN, ANCHO_GRID - DECOR_BORDER_MARGIN):
		for y in range(DECOR_BORDER_MARGIN, ALTO_GRID - DECOR_BORDER_MARGIN):
			var celda := Vector2i(x, y)
			if not celdas_camino.has(celda):
				por_cubrir[celda] = true
	var total_pared := por_cubrir.size()
	# Meta REAL: celdas cubiertas por props COLOCADOS (no por anclas
	# descartadas). Se acumula con lo que devuelve _marcar_cubierto().
	var meta_cubrir := int(total_pared * DECOR_COVER_GOAL)

	var posiciones: Array[Vector2] = []  # centro en px de cada prop colocado
	var radios: Array[float] = []        # radio conservador de cada prop
	var colocados := 0
	# Relleno de bolsillos (compartido con la periferia del PASO 3): TODOS
	# los props usan la MISMA escala, el MISMO jitter y comparten
	# posiciones/radios, así que nada se monta entre sí y todo se ve en
	# armonía aunque vengan de pases distintos.
	colocados += _rellenar_bolsillos(por_cubrir, sheet, props, meta_cubrir,
			DECOR_MAX_PROPS, posiciones, radios, DECOR_BORDER_MARGIN,
			ANCHO_GRID - DECOR_BORDER_MARGIN - 1, DECOR_BORDER_MARGIN,
			ALTO_GRID - DECOR_BORDER_MARGIN - 1)

	# ═══════════════════════════════════════════════════════════════
	# PASO 2: PROPS BAJO EL CAMINO
	# ═══════════════════════════════════════════════════════════════
	# Coloca props anclados EN celdas de camino que tienen pared cerca,
	# para que el sendero parezca tallado a través de la vegetación:
	# van DETRÁS (z_index=-1) y solo se asoman por los bordes del camino;
	# los que caen bajo el centro quedan ocultos por los tiles opacos
	# (efecto real de "por debajo del sendero").
	var bordes_camino: Array[Vector2i] = []
	for x in range(DECOR_BORDER_MARGIN, ANCHO_GRID - DECOR_BORDER_MARGIN):
		for y in range(DECOR_BORDER_MARGIN, ALTO_GRID - DECOR_BORDER_MARGIN):
			var celda := Vector2i(x, y)
			if not celdas_camino.has(celda):
				continue
			var tiene_pared := false
			for dx in range(-1, 2):
				for dy in range(-1, 2):
					if dx == 0 and dy == 0:
						continue
					if not celdas_camino.has(celda + Vector2i(dx, dy)):
						tiene_pared = true
						break
				if tiene_pared:
					break
			if tiene_pared:
				bordes_camino.append(celda)

	if not bordes_camino.is_empty() and colocados < DECOR_MAX_PROPS:
		var bajo_cubrir: Dictionary = {}
		for celda in bordes_camino:
			bajo_cubrir[celda] = true
		var bajo_max := clampi(int(bordes_camino.size() / 7.0), 4, 16)
		var bajo_colocados := 0
		var bajo_iter := 0
		var pequenos: Array = props[1]
		while not bajo_cubrir.is_empty() and bajo_colocados < bajo_max and colocados < DECOR_MAX_PROPS and bajo_iter < 400:
			bajo_iter += 1
			var anchor := _pick_anchor_sin_cubrir(bajo_cubrir)
			if anchor == Vector2i(-1, -1):
				break
			var region: Rect2 = pequenos[_decor_rng.randi_range(0, pequenos.size() - 1)]
			var escala: float = _decor_rng.randf_range(1.6, 2.8)
			var local := map_to_local(anchor)
			var pos := local + Vector2(
				_decor_rng.randf_range(-8.0, 8.0),
				_decor_rng.randf_range(-8.0, 8.0)
			)
			var escala_final := _escala_sin_solape(region, escala, pos, posiciones, radios)
			if escala_final <= 0.0:
				bajo_cubrir.erase(anchor)
				continue
			escala = escala_final
			var radio := 0.5 * Vector2(region.size.x, region.size.y).length() * escala
			_decor_layer.add_child(_crear_sprite_decoracion(sheet, region, escala, pos))
			posiciones.append(pos)
			radios.append(radio)
			colocados += 1
			bajo_colocados += 1
			bajo_cubrir.erase(anchor)

	# ═══════════════════════════════════════════════════════════════
	# PASO 3: PERIFERIA GIGANTE (anti-borde de la fluctuación Rotate)
	# ═══════════════════════════════════════════════════════════════
	# Rotate rota el TileMap (y sus decoraciones hijas) de forma continua
	# alrededor del centro del viewport. Los pasos 1-2 solo decoran las
	# paredes del grid (~1184×864px), MÁS PEQUEÑO que el viewport
	# (1382×1000): al rotar se vería el borde negro donde se terminan
	# las decoraciones.
	#
	# Aquí se rellena una periferia GIGANTE (DECOR_PAD_TILES por lado) con
	# el MISMO _rellenar_bolsillos que el interior: misma escala, mismo
	# jitter, misma rotación y compartiendo posiciones/radios, de modo que
	# TODO se ve en una sola capa armónica y ningún prop monta a otro. El
	# corte radial de 950px desde el centro del grid supera la distancia
	# del pivote a las esquinas de la pantalla (~853px), así el borde de
	# las decoraciones nunca se ve, pase el ángulo que pase.
	var pad := DECOR_PAD_TILES
	# Mapa de celdas a cubrir en la periferia: todo el rectángulo gigante
	# MENOS el rect interior que ya cubrieron los pasos 1-2, y con un corte
	# radial de 950px (más allá nunca se ve → no gastar props).
	var por_cubrir_peri: Dictionary = {}
	for ox in range(-pad, ANCHO_GRID + pad):
		for oy in range(-pad, ALTO_GRID + pad):
			var celda_peri := Vector2i(ox, oy)
			if celda_peri.x >= DECOR_BORDER_MARGIN and celda_peri.x < ANCHO_GRID - DECOR_BORDER_MARGIN and \
			   celda_peri.y >= DECOR_BORDER_MARGIN and celda_peri.y < ALTO_GRID - DECOR_BORDER_MARGIN:
				continue
			if map_to_local(celda_peri).distance_to(Vector2(ANCHO_GRID * 16.0, ALTO_GRID * 16.0)) > 950.0:
				continue
			por_cubrir_peri[celda_peri] = true
	var meta_peri := int(por_cubrir_peri.size() * DECOR_PERIPHERY_COVER_GOAL)
	_rellenar_bolsillos(por_cubrir_peri, sheet, props, meta_peri,
			DECOR_PERIPHERY_MAX_PROPS, posiciones, radios,
			-pad, ANCHO_GRID + pad - 1, -pad, ALTO_GRID + pad - 1,
			DECOR_PERIPHERY_BIG_BIAS)


func _rellenar_bolsillos(por_cubrir: Dictionary, sheet: Texture2D, props: Array,
		meta_cubrir: int, max_props: int, posiciones: Array, radios: Array,
		x_min: int, x_max: int, y_min: int, y_max: int, big_bias: float = 1.0) -> int:
	"""
	Algoritmo de cobertura con aire: rellena 'por_cubrir' con props GRANDES
	y bien espaciados hasta cubrir 'meta_cubrir' celdas (o el tope
	'max_props'). Compartido por el PASO 1 (interior del maze) y el PASO 3
	(periferia gigante) para que TODAS las decoraciones usen la MISMA
	escala, el MISMO jitter y la MISMA rotación, y compartan
	posiciones/radios → nada se monta sobre nada. Devuelve cuántos colocó.

	'big_bias' (1.0 por defecto) escala la probabilidad de props grandes:
	el interior la usa sin cambio; la periferia la baja para que no salgan
	casi solo grandes (en área abierta el hueco siempre es 6.5 → ~82%
	grandes → muy pocos props → periferia rala).
	"""
	var colocados := 0
	var cubiertas := 0
	var iter := 0
	# Terminación garantizada: cada iteración o coloca un prop (cubre
	# celdas) o hace por_cubrir.erase(anchor). Se detiene al alcanzar
	# la meta de cobertura, el tope de props o al no quedar pared.
	while not por_cubrir.is_empty() and colocados < max_props and iter < 8000 and cubiertas < meta_cubrir:
		iter += 1

		# ── Elegir la celda sin cubrir con más vecinos sin cubrir ──
		var anchor := _pick_anchor_sin_cubrir(por_cubrir, x_min, x_max, y_min, y_max)
		if anchor == Vector2i(-1, -1):
			break

		var hueco := _radio_pared_libre(anchor)
		# El prop GRANDE es la prioridad: se prefiere SIEMPRE que haya hueco
		# (la probabilidad sube con el tamaño del bolsillo), porque un solo
		# prop grande llena más espacio que varios chicos — menos abarrotado.
		# big_bias ajusta esa probabilidad (ver docstring).
		var usar_grande: bool = hueco >= 2.0 and _decor_rng.randf() < (0.30 + hueco * 0.08) * big_bias
		var region: Rect2
		if usar_grande:
			region = props[0]
		else:
			var pequenos: Array = props[1]
			region = pequenos[_decor_rng.randi_range(0, pequenos.size() - 1)]

		# Escala inicial: el grande llena el hueco (mínimo generoso para que
		# se vea bien); los chicos siempre salen grandes.
		var escala: float
		if usar_grande:
			escala = clampf(hueco * 32.0 / maxf(region.size.x, region.size.y), 1.6, 3.2)
		else:
			escala = _decor_rng.randf_range(2.2, 3.6)

		# Posición: centro de la celda + jitter sub-tile (look humano)
		var local := map_to_local(anchor)
		var pos := local + Vector2(
			_decor_rng.randf_range(-10.0, 10.0),
			_decor_rng.randf_range(-10.0, 10.0)
		)

		# ── Ajustar escala para que NO monte a otros props ──
		# Intenta con la escala inicial y, si solapa, va encogiéndola en
		# pasos hasta que quepa (o descarta el punto si ni encogido cabe).
		var escala_final := _escala_sin_solape(region, escala, pos, posiciones, radios)
		if escala_final <= 0.0:
			# No cabe ni encogido → marcar esta celda como cubierta para
			# GARANTIZAR progreso: sin esto, el anchor de mayor score se
			# volvería a elegir y fallar cada iteración hasta el cap.
			por_cubrir.erase(anchor)
			continue
		escala = escala_final

		var radio := 0.5 * Vector2(region.size.x, region.size.y).length() * escala
		_decor_layer.add_child(_crear_sprite_decoracion(sheet, region, escala, pos))

		posiciones.append(pos)
		radios.append(radio)
		colocados += 1

		# ── Marcar como cubiertas las celdas de pared que el prop tapa ──
		cubiertas += _marcar_cubierto(por_cubrir, pos, radio)

	return colocados


func _radio_pared_libre(centro: Vector2i) -> float:
	"""
	Radio (en tiles) del hueco de pared libre alrededor del centro.
	Cuenta cuántas celdas de pared hay contiguas; si encuentra camino
	cerca, devuelve el radio aproximado del hueco disponible.
	"""
	var radio := 1
	while radio <= 6:
		for dx in range(-radio, radio + 1):
			for dy in range(-radio, radio + 1):
				var n := centro + Vector2i(dx, dy)
				if celdas_camino.has(n):
					return float(radio - 1) + 0.5
		radio += 1
	return 6.5


func _pick_anchor_sin_cubrir(por_cubrir: Dictionary,
		x_min: int = DECOR_BORDER_MARGIN, x_max: int = ANCHO_GRID - DECOR_BORDER_MARGIN - 1,
		y_min: int = DECOR_BORDER_MARGIN, y_max: int = ALTO_GRID - DECOR_BORDER_MARGIN - 1) -> Vector2i:
	"""
	Elige la celda sin cubrir con MÁS vecinos sin cubrir dentro de un
	radio de 2 tiles (el corazón del bolsillo de pared más grande).
	Muestrea algunas celdas al azar dentro de los bounds dados y devuelve
	la mejor. Retorna Vector2i(-1,-1) si no hay ninguna sin cubrir.
	"""
	if por_cubrir.is_empty():
		return Vector2i(-1, -1)
	var mejor: Vector2i = Vector2i(-1, -1)
	var mejor_score := -1
	# Muestreo SIN keys(): probar hasta 40 coordenadas aleatorias del grid
	# hasta dar con una sin cubrir (evita asignar un array gigante por
	# iteración, que era muy costoso: hasta 8000 × ~600 claves).
	for _k in range(40):
		var cand := Vector2i(
			_decor_rng.randi_range(x_min, x_max),
			_decor_rng.randi_range(y_min, y_max)
		)
		if not por_cubrir.has(cand):
			continue
		var score := 0
		for dx in range(-2, 3):
			for dy in range(-2, 3):
				if por_cubrir.has(cand + Vector2i(dx, dy)):
					score += 1
		if score > mejor_score:
			mejor_score = score
			mejor = cand
	return mejor


func _escala_sin_solape(region: Rect2, escala: float, pos: Vector2,
		posiciones: Array, radios: Array) -> float:
	"""
	Devuelve la mayor escala que NO monta a ningún prop ya colocado.
	Intenta la escala pedida y, si solapa, la encoge en pasos
	(DECOR_GROW_STEPS) hasta que quepa. Si ni encogida cabe, retorna 0.
	"""
	var best := -1.0
	for paso in range(DECOR_GROW_STEPS + 1):
		var s: float = escala * pow(0.7, paso)
		var r := 0.5 * Vector2(region.size.x, region.size.y).length() * s
		var ok := true
		for i in posiciones.size():
			if pos.distance_to(posiciones[i]) < (r + radios[i]) * DECOR_OVERLAP_MARGIN:
				ok = false
				break
		if ok:
			best = s
			break
	# Piso de escala: si encogido queda menor que DECOR_MIN_SCALE, se
	# descarta el punto (retorna 0) — nunca se coloca un prop diminuto.
	if best < DECOR_MIN_SCALE:
		return 0.0
	return best


func _crear_sprite_decoracion(sheet: Texture2D, region: Rect2, escala: float, pos: Vector2) -> Sprite2D:
	"""
	Crea un Sprite2D de fondo con el prop indicado (AtlasTexture del sheet,
	escala, rotación amplia, flip y alpha del fondo). Compartido por el pase
	de paredes y el pase bajo el camino. La rotación amplia hace que la forma
	irregular del sprite girado complete los espacios en blanco.
	"""
	var atlas := AtlasTexture.new()
	atlas.atlas = sheet
	atlas.region = region
	var sprite := Sprite2D.new()
	sprite.texture = atlas
	sprite.scale = Vector2(escala, escala)
	sprite.rotation_degrees = _decor_rng.randf_range(-40.0, 40.0)
	sprite.flip_h = _decor_rng.randf() < 0.5
	sprite.position = pos
	sprite.modulate = Color(1, 1, 1, DECOR_BG_ALPHA)
	return sprite


func _marcar_cubierto(por_cubrir: Dictionary, pos: Vector2, radio: float) -> int:
	"""
	Marca como cubiertas las celdas de pared dentro del radio del prop
	(multiplicado por DECOR_COVER_BIAS) y devuelve CUÁNTAS se cubrieron.
	Así el loop solo cuenta cobertura REAL (props colocados), nunca los
	anclajes descartados.
	"""
	var cover_px := radio * DECOR_COVER_BIAS
	var centro := local_to_map(pos)
	var radio_tiles := int(ceil(cover_px / 32.0)) + 1
	var borradas := 0
	for dx in range(-radio_tiles, radio_tiles + 1):
		for dy in range(-radio_tiles, radio_tiles + 1):
			var celda := centro + Vector2i(dx, dy)
			if not por_cubrir.has(celda):
				continue
			var c_center := map_to_local(celda)
			if c_center.distance_to(pos) <= cover_px:
				por_cubrir.erase(celda)
				borradas += 1
	return borradas


func _actualizar_color_botones() -> void:
	"""
	Actualiza los colores de la UI, labels y la luz del monitor de la PC
	para que coincidan con el color de la sección actual.
	"""
	var color = _get_section_color(nivel_actual)
	
	# ── Botón de inicio ───────────────────────────────────────────────
	var btn_start = $"../StartButton" as Button
	if btn_start:
		var normal = btn_start.get_theme_stylebox("normal") as StyleBoxTexture
		var pressed = btn_start.get_theme_stylebox("pressed") as StyleBoxTexture
		if normal: normal.modulate_color = color
		if pressed: pressed.modulate_color = color
	
	# ── Botón de final ─────────────────────────────────────────────────
	var btn_end = $"../EndButton" as Button
	if btn_end:
		var normal = btn_end.get_theme_stylebox("normal") as StyleBoxTexture
		var pressed = btn_end.get_theme_stylebox("pressed") as StyleBoxTexture
		if normal: normal.modulate_color = color
		if pressed: pressed.modulate_color = color
	
	# ── Labels del LevelCompleteUI ─────────────────────────────────────
	var lvl_label = $"../LevelCompleteUI/LevelNumberLabel" as Label
	if lvl_label:
		lvl_label.add_theme_color_override("font_color", color)
		print("Color aplicado a LevelNumberLabel: ", color, " — nivel: ", nivel_actual, " — sección: ", _get_section(nivel_actual))
	else:
		print("ERROR: no se encontró LevelNumberLabel en la ruta esperada")
	var sec_label = $"../LevelCompleteUI/SectionLabel" as Label
	if sec_label:
		sec_label.add_theme_color_override("font_color", color)
	
	# ── Luz del monitor de la PC ───────────────────────────────────────
	var pc_light = get_tree().get_first_node_in_group("PcLights") as OmniLight3D
	if pc_light:
		pc_light.light_color = color


func _get_tile_para_celda(celda: Vector2i) -> Vector2i:
	"""
	Retorna el atlas coordinate correcto del tileset 5×3 (GreenTiles32x)
	según los vecinos camino de la celda.
	
	Los tiles del spritesheet:
	  (0,0)=NW-ext  (1,0)=N      (2,0)=NE-ext  (3,0)=NE-int  (4,0)=NW-int
	  (0,1)=W       (1,1)=C      (2,1)=E       (3,1)=SE-int  (4,1)=SW-int
	  (0,2)=SW-ext  (1,2)=S      (2,2)=SE-ext  (3,2)=—       (4,2)=—
	
	Donde:
	- CENTRO (1,1): todos los 4 vecinos son camino
	- BORDE N (1,0): el vecino de arriba NO es camino
	- ESQUINA NW (0,0): arriba e izquierda NO son camino (exterior)
	- ESQUINA NE-int (3,0): esquina interior con muesca en NE
	  (no se usa — las esquinas interiores se renderizan con tiles EXT)
	"""
	var n = celdas_camino.has(celda + Vector2i.UP)
	var s = celdas_camino.has(celda + Vector2i.DOWN)
	var w = celdas_camino.has(celda + Vector2i.LEFT)
	var e = celdas_camino.has(celda + Vector2i.RIGHT)

	var no_n = not n
	var no_s = not s
	var no_w = not w
	var no_e = not e

	# Esquinas (2 lados adyacentes expuestos)
	# Se revisan ANTES de los opuestos para que las curvas
	# de corredor angosto reciban tiles EXT con notch visible
	if no_n and no_w:
		return Vector2i(0, 0)  # NW-ext
	if no_n and no_e:
		return Vector2i(2, 0)  # NE-ext
	if no_s and no_w:
		return Vector2i(0, 2)  # SW-ext
	if no_s and no_e:
		return Vector2i(2, 2)  # SE-ext

	# Lados opuestos expuestos (tramo recto de 1 tile de ancho)
	# Se revisan DESPUÉS de las esquinas para que las curvas
	# tengan prioridad. Usamos N/S/W/E para mostrar algo de pared.
	if no_n and no_s:
		# Horizontal: paredes arriba y abajo → mostrar pared norte
		return Vector2i(1, 0)  # N
	if no_w and no_e:
		# Vertical: paredes izquierda y derecha → mostrar pared oeste
		return Vector2i(0, 1)  # W

	# Bordes (1 lado expuesto)
	if no_n:
		return Vector2i(1, 0)  # N
	if no_s:
		return Vector2i(1, 2)  # S
	if no_w:
		return Vector2i(0, 1)  # W
	if no_e:
		return Vector2i(2, 1)  # E

	if no_n and no_w:
		return Vector2i(0, 0)
	if no_n and no_e:
		return Vector2i(2, 0)
	if no_s and no_w:
		return Vector2i(0, 2)
	if no_s and no_e:
		return Vector2i(2, 2)

	if no_n and no_s:
		return Vector2i(1, 0)
	if no_w and no_e:
		return Vector2i(0, 1)

	if no_n:
		return Vector2i(1, 0)
	if no_s:
		return Vector2i(1, 2)
	if no_w:
		return Vector2i(0, 1)
	if no_e:
		return Vector2i(2, 1)

	# NUEVO: en este punto, los 4 lados ortogonales SÍ son camino.
	# Revisamos las diagonales para detectar esquinas interiores (concavas).
	var nw = celdas_camino.has(celda + Vector2i(-1, -1))
	var ne = celdas_camino.has(celda + Vector2i(1, -1))
	var sw = celdas_camino.has(celda + Vector2i(-1, 1))
	var se = celdas_camino.has(celda + Vector2i(1, 1))

	if not nw:
		return Vector2i(4, 0)  # NW-int
	if not ne:
		return Vector2i(3, 0)  # NE-int
	if not sw:
		return Vector2i(4, 1)  # SW-int
	if not se:
		return Vector2i(3, 1)  # SE-int

	return Vector2i(1, 1)  # Centro real: las 8 celdas alrededor son camino
	# Centro (todos los lados rodeados)


# ═══════════════════════════════════════════════════════════════════════════
# GAMEPLAY LOOP (COLISIÓN POR ÁREA)
# ═══════════════════════════════════════════════════════════════════════════
# La detección usa el CollisionShape2D del CursorArea.
# Todas las celdas que el área del cursor toque deben estar
# sobre el camino. Si alguna está fuera → el jugador muere.
# Así puedes editar el tamaño del CollisionShape2D para
# ajustar el margen de error del puntero.
# ═══════════════════════════════════════════════════════════════════════════

func _process(delta):
	if not juego_iniciado:
		return

	# Actualizar plataformas móviles solo cuando el nivel es visible
	if visible and not plataformas.is_empty():
		_actualizar_plataformas(delta)

	# ── Estados sin detección ──
	if level_manager.level_state == level_manager.LevelState.WAITING_TO_START or \
	   level_manager.level_state == level_manager.LevelState.LEVEL_COMPLETE:
		# Si hay fluctuación activa, ocultarla (nivel no visible)
		if fluctuations_manager and fluctuations_manager.has_method("toggle_current"):
			fluctuations_manager.toggle_current(false)
		return

	# ── Cooldown: saltar colisión los primeros frames tras iniciar nivel ──
	# Esto da tiempo para que fluctuaciones (Zoom, Crawl, etc.) se estabilicen
	# antes de empezar a detectar paredes. Sin esto, el cursor puede quedar
	# en una posición insegura justo después de activar la fluctuación.
	#
	# NOTA: toggle_current() NO se llama desde _process. La activación de la
	# fluctuación ocurre exclusivamente en _on_start_level_requested(), DESPUÉS
	# de que el nivel ya se ha mostrado y el cursor está posicionado. Esto evita
	# que la fluctuación se active antes de tiempo durante el await de la ruleta
	# y cause muerte instantánea por desajuste de coordenadas (Zoom, Crawl, etc.).
	if _collision_cooldown > 0:
		_collision_cooldown -= 1
		return

	# ── PLAYING: Detección por ÁREA del cursor ──
	var current_center = _get_cursor_area_center_cell()

	# 1. Revisar TODAS las celdas que el área del cursor toca AHORA
	var area_cells = _get_cursor_area_cells()
	for c in area_cells:
		if not _is_cell_safe(c):
			_morir()
			return

	# 2. Interpolación para movimiento rápido — revisar el área
	#    simulada en cada celda entre la posición anterior y actual.
	var celdas_ruta = _get_cells_between(prev_celda_mouse, current_center)
	for c in celdas_ruta:
		if c == prev_celda_mouse or c == current_center:
			continue  # Ya se revisaron arriba
		# Simular el área centrada en esta celda intermedia
		var simulated = _get_area_cells_centered_at(c)
		for sc in simulated:
			if not _is_cell_safe(sc):
				_morir()
				return

	prev_celda_mouse = current_center


# ═══════════════════════════════════════════════════════════════════════════
# MANEJO DE COLISIÓN Y REINICIO
# ═══════════════════════════════════════════════════════════════════════════

func set_input_frozen(frozen: bool) -> void:
	"""
	Establece si el input del jugador está congelado.
	Lo usan fluctuaciones como Memorize para evitar que el
	jugador se mueva durante las fases de revelación del mapa.
	"""
	input_frozen = frozen


func _is_death_animation_running() -> bool:
	"""
	True mientras la animación de muerte (glitch) esté en curso.
	Durante ese tiempo NO puede suceder NADA más: ni ruleta, ni botones,
	ni tecla R, ni muerte repetida — todo espera a que termine la animación.
	"""
	return level_manager != null and level_manager.is_death_animation_running()


func _morir():
	"""
	El jugador tocó una pared: delega en LevelManager para la UI y estado.
	"""
	if _is_death_animation_running():
		return  # La animación de muerte ya está en curso: no morir de nuevo
	emit_signal("player_died", nivel_actual)
	level_manager.on_player_died(nivel_actual, pos_inicio_tile)


# ═══════════════════════════════════════════════════════════════════════════
# RESPUESTA A SEÑALES DEL LEVEL MANAGER
# ═══════════════════════════════════════════════════════════════════════════

func _show_fluctuation_roulette() -> void:
	"""
	Muestra la ruleta de fluctuación después de generar el nivel.
	La ruleta aparece en los TVs (TvScreens), no en el monitor de la PC.
	El monitor de la PC se pone en negro durante la animación.
	
	⚠️ Esta función NO usa await internamente. La limpieza del overlay
	negro se maneja mediante señales (labels_shown + tree_exiting) para
	evitar corrutinas colgadas que ocurren cuando la ruleta se libera
	antes de que labels_shown se emita (durante transiciones de nivel).
	
	La ruleta NO se limpia después de la animación — el sprite se queda
	en pantalla hasta que el nivel termina. Los labels desaparecen cuando
	el jugador presiona el botón de inicio (_on_start_level_requested).
	"""
	# Mientras la animación de muerte esté en curso, NO se muestra la ruleta
	# (ni nada más): todo espera a que termine la animación.
	if _is_death_animation_running():
		return

	# Sin modificadores (StoryMode): no hay ruleta que mostrar, el botón de
	# inicio queda disponible de inmediato.
	if not fluctuations_enabled:
		_enable_start_button()
		return
	
	# Obtener el tipo de fluctuación seleccionado
	var fluct_type = FluctuationsManager.FluctuationType.NONE
	if fluctuations_manager and fluctuations_manager.has_method("get_peeked_type"):
		fluct_type = fluctuations_manager.get_peeked_type()
		# Si la ruleta corre DESPUÉS de que apply_fluctuation ya consumió el
		# peek (ej. primer nivel en _ready, donde todo es call_deferred),
		# get_peeked_type() devuelve -2 → usar el tipo actual aplicado.
		if fluct_type == -2:
			fluct_type = fluctuations_manager.current_type
	
	# Niveles intro (1-6): SIN ruleta. A partir del nivel 7 la ruleta
	# SIEMPRE aparece (incluso si toca NONE → sprite Null).
	if nivel_actual <= INTRO_LEVELS:
		# Sin ruleta: asegurar que el botón de inicio quede visible y
		# habilitado.
		_enable_start_button()
		return
	
	# Voz del maniquí: Fluctuadores suena la PRIMERA vez que aparece la
	# ruleta (LevelManager la reproduce solo una vez por partida).
	# ⚠️ COMENTADO PARA PLAYTEST — quitar el "#" para reactivar.
	# level_manager.play_fluctuadores_voice()
	
	# Crear la ruleta (escena con nodos editables en el editor)
	var RouletteScene = preload("res://Scenes/FluctuationRoulette/FluctuationRoulette.tscn")
	if not RouletteScene:
		return
	
	var roulette = RouletteScene.instantiate()
	_roulette_node = roulette
	roulette.fluctuation_type = fluct_type
	roulette.section_color = _get_section_color(nivel_actual)
	
	# ── Agregar ruleta a TvScreens ──────────────────────────────────
	var tv_screens = get_tree().get_first_node_in_group("TvScreensUI")
	if not tv_screens:
		# Fallback: agregar al Control padre (monitor PC)
		tv_screens = $"../.."
		if not tv_screens:
			roulette.queue_free()
			_roulette_node = null
			return
	tv_screens.add_child(roulette)
	
	# ── Poner PC en negro durante la ruleta ─────────────────────────
	var pc_black_overlay = ColorRect.new()
	pc_black_overlay.name = "RouletteBlackOverlay"
	pc_black_overlay.color = Color.BLACK
	pc_black_overlay.anchor_right = 1.0
	pc_black_overlay.anchor_bottom = 1.0
	pc_black_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pc_control = $"../.."
	if pc_control:
		# Limpiar overlay anterior si quedó colgado de una ruleta previa
		if _roulette_overlay and is_instance_valid(_roulette_overlay):
			_roulette_overlay.queue_free()
		_roulette_overlay = pc_black_overlay
		pc_control.add_child(pc_black_overlay)
	
	# ── Limpiar overlay cuando la ruleta muestre los labels ─────────
	# Usamos señal CONECTADA (no await) para evitar corrutinas colgadas
	# que nunca se resuelven si la ruleta se libera antes de emitir.
	#
	# IMPORTANTE: NO usar lambdas que capturen pc_black_overlay. Si la
	# primera señal (labels_shown) libera el overlay y luego tree_exiting
	# invoca el lambda, la captura ya es un objeto liberado → error
	# "Lambda capture at index 0 was freed". En su lugar conectamos a un
	# método de self (el TileMap vive toda la partida) que libera el
	# overlay por REFERENCIA (_roulette_overlay), no por nombre, para
	# que la ruleta vieja no pueda borrar el overlay de la ruleta nueva.
	roulette.labels_shown.connect(_cleanup_roulette_overlay, CONNECT_ONE_SHOT)
	roulette.labels_shown.connect(_enable_start_button, CONNECT_ONE_SHOT)
	roulette.tree_exiting.connect(_cleanup_roulette_overlay, CONNECT_ONE_SHOT)
	
	# ── Ocultar el botón de inicio mientras la ruleta gira ────────────
	# El botón deshabilitado se ve gris (estilo disabled) y queda como
	# un parche feo en el monitor donde va a aparecer. Se oculta por
	# completo y se muestra habilitado cuando labels_shown se emite
	# (la ruleta ya terminó y mostró los labels del fluctuador).
	var btn_start = $"../StartButton" as Button
	if btn_start:
		btn_start.disabled = true
		btn_start.hide()
	
	# NOTA: esta función retorna INMEDIATAMENTE. No hay await.
	# La limpieza ocurre cuando labels_shown o tree_exiting se emiten.


func _enable_start_button() -> void:
	"""
	Muestra y habilita el botón de inicio cuando la ruleta terminó
	(labels_shown). Se conecta con CONNECT_ONE_SHOT para no acumular
	llamadas. El botón se ocultó al iniciar la ruleta para que no se
	vea un parche gris (estilo disabled) en el monitor.
	"""
	var btn_start = $"../StartButton" as Button
	if btn_start:
		btn_start.disabled = false
		btn_start.show()


func _cleanup_roulette_overlay() -> void:
	"""
	Libera el overlay negro de la ruleta ACTUAL en el monitor de la PC.
	Se conecta a labels_shown y tree_exiting de la ruleta. Solo toca el
	overlay que pertenece a esta ruleta (_roulette_overlay), nunca busca
	por nombre: así la ruleta vieja (liberada al transicionar de nivel)
	no puede borrar por accidente el overlay de la ruleta nueva.
	"""
	if _roulette_overlay and is_instance_valid(_roulette_overlay):
		_roulette_overlay.queue_free()
		_roulette_overlay = null


func _on_start_level_requested():
	"""
	El jugador presiona el botón de inicio (gestionado por LevelManager):
	- Muestra el nivel y el EndButton AL INSTANTE
	- Aplica la fluctuación apenas se presiona el botón (sin esperar el
	  tween de la ruleta)
	- Inicia la detección de colisiones desde la posición actual del cursor
	  (el botón ya está en el centro de la sala de inicio)
	- La ruleta se desvanece EN PARALELO (transición visual en los TVs)
	"""
	# Durante la animación de muerte el botón de inicio no responde:
	# espera a que termine (LevelManager lo muestra recién al final).
	if _is_death_animation_running():
		return
	
	# ── Reset prev_celda_mouse ANTES de activar el nivel ───────────────
	# Esto evita muerte instantánea: prev_celda_mouse aún contiene la
	# última celda del nivel ANTERIOR. Si no se resetea, la interpolación
	# en _process interpolaría desde la celda vieja hasta la actual,
	# atravesando paredes inexistentes.
	prev_celda_mouse = _get_cursor_area_center_cell()
	
	# ── Arrancar el nivel AL INSTANTE (sin esperar el tween de la ruleta) ──
	level_manager.show_tilemap_and_end_button(pos_fin_tile)
	# Mostrar fluctuación al empezar a jugar (si la hay)
	# IMPORTANTE: toggle_current() puede cambiar la posición del cursor
	# (ej: Zoom lo congela en el centro, Crawl empieza a moverlo).
	# Revisar prev_celda_mouse DESPUÉS de toggle para evitar muerte
	# instantánea por desajuste de coordenadas.
	if fluctuations_manager and fluctuations_manager.has_method("toggle_current"):
		fluctuations_manager.toggle_current(true)
	prev_celda_mouse = _get_cursor_area_center_cell()
	# Iniciar cooldown de colisión: saltar detección los primeros 3 frames
	# para que fluctuaciones (Zoom, Crawl) se estabilicen después de toggle.
	_collision_cooldown = 3
	emit_signal("level_started", nivel_actual)
	
	# ── Desvanecer la ruleta EN PARALELO (ya no bloquea el arranque) ──
	if _roulette_node and is_instance_valid(_roulette_node):
		if _roulette_node.has_method("dismiss_labels"):
			# dismiss_labels() retorna true solo si el fade se inició AHORA
			# (hay que esperar finished). Si retorna false (muerte y
			# reinicio: los labels ya estaban ocultos), NO hacer await:
			# la señal finished ya se emitió ANTES de que el await se
			# conecte, por lo que el await colgaría para siempre y el
			# nivel quedaría oscuro sin fluctuación al reintentar.
			var need_wait: bool = _roulette_node.dismiss_labels()
			if need_wait:
				await _roulette_node.finished

func _on_end_level_requested():
	"""
	El jugador presionó el botón de final:
	incrementa el nivel y muestra la pantalla de completado.
	Si completa el nivel 50 (fin de la demo), muestra la pantalla final.
	"""
	# El botón de final tampoco responde durante la animación de muerte.
	if _is_death_animation_running():
		return
	
	var old_level = nivel_actual
	if old_level >= DEMO_TOTAL_LEVELS:
		# ── Demo completada: limpiar ruleta/fluctuación y mostrar final ──
		if _roulette_node and is_instance_valid(_roulette_node):
			_roulette_node.queue_free()
			_roulette_node = null
		if fluctuations_manager and fluctuations_manager.has_method("remove_fluctuation"):
			fluctuations_manager.remove_fluctuation()
		emit_signal("level_completed", old_level, old_level)
		level_manager.show_demo_complete_screen()
		return
	nivel_actual += 1
	emit_signal("level_completed", old_level, nivel_actual)
	level_manager.show_level_complete_and_prepare_next(old_level, nivel_actual)

func restart_demo() -> void:
	"""
	Reinicia la demo desde el nivel 1 sin recargar la escena.
	Lo llama la pantalla final (botón Play Again).
	"""
	if _is_death_animation_running():
		return
	
	# Limpiar ruleta y fluctuación activas
	if _roulette_node and is_instance_valid(_roulette_node):
		_roulette_node.queue_free()
		_roulette_node = null
	if fluctuations_manager and fluctuations_manager.has_method("remove_fluctuation"):
		fluctuations_manager.remove_fluctuation()
	level_manager.total_deaths = 0
	nivel_actual = 1
	generar_nivel(1)
	level_manager.setup_initial_state(pos_inicio_tile, nivel_actual)
	_show_fluctuation_roulette()


func _on_generate_next_level_requested(new_level: int):
	"""
	LevelManager emitió generate_next_level_requested después de la
	pantalla de nivel completado. Genera el nuevo nivel y resetea la UI.
	
	IMPORTANTE: La fluctuación ANTERIOR se remueve AQUÍ (sincrónicamente),
	ANTES de generar el nuevo nivel. Esto evita que el transform de
	fluctuaciones como Zoom (que escalan/desplazan ProceduralGenSystem)
	interfiera con el posicionamiento del StartButton en setup_initial_state.
	"""
	# Mientras la animación de muerte corre no se genera ningún nivel
	# nuevo (la ruleta y el resto esperan a que termine).
	if _is_death_animation_running():
		return
	
	_cleanup_previous_level()
	
	generar_nivel(new_level)
	
	level_manager.setup_initial_state(pos_inicio_tile, nivel_actual)
	
	# ── Ruleta de fluctuación ──────────────────────────────────────
	# Después de generar el nivel, mostramos la ruleta que revela
	# qué fluctuador tocó. El start button aparece DESPUÉS de la ruleta:
	# setup_initial_state lo muestra y _show_fluctuation_roulette lo
	# oculta mientras gira (para no ver el parche gris del botón
	# deshabilitado), re-mostrándolo con labels_shown.
	_show_fluctuation_roulette()


func _cleanup_previous_level() -> void:
	"""
	Limpia la ruleta anterior (sprite + overlays) y la fluctuación activa.
	Se extrajo para reutilizarla en _on_generate_next_level_requested.
	DEBE correr sincrónicamente ANTES de generar el nuevo nivel para que
	fluctuaciones tipo Zoom no desplacen el StartButton.
	"""
	# ── Limpiar ruleta anterior (sprite que se quedó en pantalla) ────
	if _roulette_node and is_instance_valid(_roulette_node):
		# Desconectar señales ANTES de liberar: la conexión tree_exiting
		# de la ruleta vieja apunta a _cleanup_roulette_overlay, y al
		# liberarse (fin de frame, DESPUÉS de crear la ruleta nueva en
		# _show_fluctuation_roulette) borraría el overlay nuevo por
		# accidente, dejando el monitor sin cubrir durante el giro.
		if _roulette_node.has_signal("labels_shown"):
			if _roulette_node.labels_shown.is_connected(_cleanup_roulette_overlay):
				_roulette_node.labels_shown.disconnect(_cleanup_roulette_overlay)
			if _roulette_node.labels_shown.is_connected(_enable_start_button):
				_roulette_node.labels_shown.disconnect(_enable_start_button)
		if _roulette_node.has_signal("tree_exiting"):
			if _roulette_node.tree_exiting.is_connected(_cleanup_roulette_overlay):
				_roulette_node.tree_exiting.disconnect(_cleanup_roulette_overlay)
		_roulette_node.queue_free()
		_roulette_node = null
	
	# ── Limpiar overlays negros colgados de la ruleta ───────────────
	# Previene el bug donde await colgado deja un ColorRect negro
	# permanente en la pantalla de la PC.
	#
	# Busca por nombre (nuevos overlays) Y por propiedades (viejos
	# overlays sin nombre de antes de la corrección, que aún pueden
	# estar colgados en el árbol de esta sesión).
	var pc_control = $"../.."
	if pc_control:
		for child in pc_control.get_children():
			if child is ColorRect:
				if child.name == "RouletteBlackOverlay":
					child.queue_free()
				# También atrapar overlays sin nombre (legacy) — un ColorRect
				# negro con mouse_filter=IGNORE es inequívocamente un overlay
				# de ruleta colgado.
				elif child.mouse_filter == Control.MOUSE_FILTER_IGNORE and child.color == Color.BLACK:
					child.queue_free()
	
	# Remover fluctuación anterior inmediatamente (no diferido)
	if fluctuations_manager and fluctuations_manager.has_method("remove_fluctuation"):
		fluctuations_manager.remove_fluctuation()

# ═══════════════════════════════════════════════════════════════════════════
# COLISIÓN POR ÁREA (CursorArea)
# ═══════════════════════════════════════════════════════════════════════════

func _get_cursor_area_rect() -> Rect2:
	"""
	Calcula el rectángulo del CollisionShape2D del CursorArea
	en coordenadas LOCALES del TileMap.
	
	IMPORTANTE: Convierte la posición del cursor (Control space)
	a TileMap local space usando to_local(). Esto asegura que
	la detección de colisiones funcione correctamente incluso
	cuando fluctuaciones como Zoom escalan/desplazan el
	ProceduralGenSystem que contiene al TileMap.
	
	Estructura:
	  Cursor (TextureRect) — posición en Control coords
	    └── CursorArea (Area2D) — offset relativo al cursor
	        └── CollisionShape2D — centro relativo al Area2D
	
	Nota: cursor_area.position está en Node2D coords (NO hereda scale del TextureRect).
	"""
	if not cursor or not cursor_area or not collision_shape or not collision_shape.shape:
		return Rect2()
	
	var shape: RectangleShape2D = collision_shape.shape
	
	# Posición del cursor en Control space (root canvas = global coords)
	var shape_center = cursor.position + cursor_area.position + collision_shape.position
	
	# Tamaño del cursor en Control space
	var half_size = shape.size / 2.0
	
	# Convertir a TileMap local space
	# to_local() transforma de coordenadas globales a locales del TileMap,
	# considerando TODOS los ancestros (incluyendo scale/offset de
	# ProceduralGenSystem cuando Zoom está activo).
	var local_center = to_local(shape_center)
	
	# Escalar el tamaño proporcionalmente al zoom global
	# (cuando no hay zoom, get_global_transform().get_scale() = (1,1), división por 1 = no-op)
	var global_scale = get_global_transform().get_scale()
	var local_half = half_size / global_scale if global_scale.x > 0 else half_size
	
	return Rect2(local_center - local_half, local_half * 2.0)


func _get_cursor_area_cells() -> Array:
	"""
	Devuelve todas las celdas del TileMap que el CursorArea
	(CollisionShape2D) está ocupando en este frame.
	"""
	var rect = _get_cursor_area_rect()
	if rect.size == Vector2.ZERO:
		return []
	
	var tl = local_to_map(rect.position)
	var br = local_to_map(rect.position + rect.size)
	
	var cells: Array = []
	for x in range(tl.x, br.x + 1):
		for y in range(tl.y, br.y + 1):
			cells.append(Vector2i(x, y))
	return cells


func _get_cursor_area_center_cell() -> Vector2i:
	"""
	Retorna la celda en el centro del CursorArea.
	Se usa para la interpolación entre frames.
	"""
	var rect = _get_cursor_area_rect()
	if rect.size == Vector2.ZERO:
		return Vector2i.ZERO
	var center = rect.position + rect.size / 2.0
	return local_to_map(center)


func _get_area_cells_centered_at(cell: Vector2i) -> Array:
	"""
	Simula qué celdas ocuparía el CursorArea si estuviera
	centrado en 'cell'. Útil para la interpolación de colisión
	(cuando el cursor se mueve rápido entre frames).
	"""
	var rect = _get_cursor_area_rect()
	if rect.size == Vector2.ZERO:
		return [cell]
	
	var half_size = rect.size / 2.0
	var cell_center = map_to_local(cell)
	var sim_rect = Rect2(cell_center - half_size, rect.size)
	
	var tl = local_to_map(sim_rect.position)
	var br = local_to_map(sim_rect.position + sim_rect.size)
	
	var cells: Array = []
	for x in range(tl.x, br.x + 1):
		for y in range(tl.y, br.y + 1):
			cells.append(Vector2i(x, y))
	return cells


func _is_cell_safe(cell: Vector2i) -> bool:
	"""
	Retorna true si la celda es camino o está en una plataforma.
	"""
	if celdas_camino.has(cell):
		return true
	for p in plataformas:
		if p.celdas.has(cell):
			return true
	return false


# ═══════════════════════════════════════════════════════════════════════════
# PLATAFORMA MÓVIL
# ═══════════════════════════════════════════════════════════════════════════

func _calc_max_plataformas(_nivel: int) -> int:
	"""
	Plataformas por nivel (7+): entre 1 y 3 al azar.
	3 es el MÁXIMO absoluto, pero NO es obligatorio ni lo más común.
	"""
	return randi_range(1, 3)


func _intentar_colocar_plataformas(max_plataformas: int) -> void:
	"""
	Intenta colocar hasta max_plataformas plataformas en el camino actual.
	El 'extra' se suma al ancho REAL del tramo una vez encontrado, no se
	calcula antes (eso causaba plataformas más anchas que su camino).
	"""
	var intentos = 0
	while plataformas.size() < max_plataformas and intentos < max_plataformas * 12:
		intentos += 1
		var extra = randi_range(0, platform_extra_width)
		var p = _crear_plataforma(extra)
		if not p.is_empty():
			plataformas.append(p)


func _crear_plataforma(extra_width: int = 0) -> Dictionary:
	"""
	Encuentra un tramo recto del camino, CREA un gap artificial
	(eliminando las celdas del tilemap y de celdas_camino),
	y configura una plataforma INTERMITENTE (aparece/desaparece).
	
	Usa el ancho REAL del run (celdas_ancho) en vez de corridor_width,
	para nunca mezclar tramos de distinto ancho.
	
	Devuelve diccionario vacío si no encuentra sitio.
	"""
	var dirs = [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]
	var gap_min = 4
	var gap_max = 10
	var candidatos: Array = []

	for celda in celdas_camino.keys():
		var c: Vector2i = celda

		# Saltar celdas cerca del inicio o final
		var dc = c - pos_inicio_tile
		if abs(dc.x) <= room_radio + 4 and abs(dc.y) <= room_radio + 4:
			continue
		dc = c - pos_fin_tile
		if abs(dc.x) <= room_radio + 4 and abs(dc.y) <= room_radio + 4:
			continue

		var ancho_run = celdas_ancho.get(c, -1)
		if ancho_run < 0:
			continue  # celda sin ancho registrado (ej. dentro de una sala), saltar

		var min_len_req = ancho_run + gap_min + ancho_run

		for d in dirs:
			# Medir longitud de tramo recto continuo, DETENIÉNDOSE si el ancho cambia
			var longitud = 0
			for i in range(30):
				var p = c + d * i
				if not celdas_camino.has(p):
					break
				if celdas_ancho.get(p, -1) != ancho_run:
					break  # cambio de ancho: el tramo uniforme termina aquí
				longitud += 1

			if longitud < min_len_req:
				continue

			# Verificar que haya camino DETRÁS de la celda de inicio (no es dead-end)
			if not celdas_camino.has(c - d):
				continue

			candidatos.append({
				"start": c,
				"dir": d,
				"len": longitud,
				"ancho_real": ancho_run
			})

	if candidatos.is_empty():
		print("_crear_plataforma: NO hay candidatos para nivel ", nivel_actual, " (corridor_width=", corridor_width, ")")
		return {}

	# Elegir entre los 3 tramos más largos (aleatorio). Si el tramo más
	# largo no puede alojar un gap, elegir siempre el mismo hacía que
	# TODOS los intentos fallaran; con top-K se prueba también el 2º y 3º.
	candidatos.sort_custom(func(a, b): return a.len > b.len)
	var top_n = mini(3, candidatos.size())
	var mejor = candidatos[randi_range(0, top_n - 1)]

	var c = mejor.start
	var d = mejor.dir
	var full_len = mejor.len
	var perp = Vector2i(d.y, d.x)
	var ancho_real = mejor.ancho_real

	# El ancho VISUAL de la plataforma: si platform_width es -1, usa el ancho real del tramo
	var platform_width = mini(ancho_real + extra_width, platform_max_width)

	# Tamaño del gap: que quepa dentro del tramo con buffer en ambos extremos
	var gap_size = mini(randi_range(gap_min, gap_max), full_len - ancho_real * 2)
	var offset = maxi((full_len - gap_size) / 2 - ancho_real / 2, 1)

	var half = ancho_real / 2
	var max_dx = half if ancho_real % 2 == 1 else half - 1

	# --- Verificar que el área del GAP tenga todos los tiles al ancho real ---
	var gap_valido = true
	for i in range(1, gap_size + 1):
		var pos_gap = c + d * (offset + i)
		for dx in range(-half, max_dx + 1):
			if not celdas_camino.has(pos_gap + perp * dx):
				gap_valido = false
				break
		if not gap_valido:
			break

	if not gap_valido:
		# No hay suficientes tiles de camino en el área del gap → reintentar con gap menor
		gap_size = maxi(2, gap_size - 2)
		gap_valido = true
		for i in range(1, gap_size + 1):
			var pos_gap = c + d * (offset + i)
			for dx in range(-half, max_dx + 1):
				if not celdas_camino.has(pos_gap + perp * dx):
					gap_valido = false
					break
			if not gap_valido:
				break

	if not gap_valido:
		return {}

	# Punto central del borde A (última celda antes del gap)
	var borde_a = c + d * offset
	# Punto central del borde B (primera celda después del gap)
	var borde_b = c + d * (offset + gap_size + 1)

	# --- CREAR EL GAP: eliminar las celdas intermedias ---
	for i in range(1, gap_size + 1):
		var pos_gap = c + d * (offset + i)
		for dx in range(-half, max_dx + 1):
			var celda_gap = pos_gap + perp * dx
			if celdas_camino.has(celda_gap):
				celdas_camino.erase(celda_gap)
				set_cell(0, celda_gap, -1)

	return {
		"borde_a": borde_a,
		"borde_b": borde_b,
		"dir": d,
		"distancia": gap_size,
		"ancho": platform_width,
		"t": 0.0,
		"vel": platform_blink_speed,  # Constante: el parpadeo no acelera con el nivel
		"celdas": {},
		"was_visible": false
	}


func _actualizar_plataformas(delta: float) -> void:
	"""
	Plataformas INTERMITENTES: aparecen y desaparecen.
	El jugador tiene una ventana de tiempo limitada para cruzar.
	Usa tile source 1 (PlatformTiles) para distinguirlas de los tiles base.
	Renderiza tiles de borde/esquina para que la plataforma se vea
	alineada con el camino (usa el spritesheet 3×3 de PlatformTiles).
	"""
	for p in plataformas:
		# El reloj avanza con velocidad CONSTANTE (platform_blink_speed):
		# el nivel 1 y el nivel 50 parpadean exactamente igual de rápido.
		p.t += delta * p.vel

		# Ciclo de parpadeo: visible_ratio del tiempo visible, el resto oculta
		var is_visible = fmod(p.t, platform_blink_period) < platform_blink_period * platform_blink_visible_ratio

		if is_visible == p.was_visible:
			continue  # Sin cambio de estado

		p.was_visible = is_visible

		var half = p.ancho / 2
		var max_dx = half if p.ancho % 2 == 1 else half - 1
		var perp_plat = Vector2i(p.dir.y, p.dir.x)

		if is_visible:
			# ── Mostrar plataforma COMPLETA (todo el gap) ──
			var nuevas: Dictionary = {}
			for dx in range(-half, max_dx + 1):
				for i in range(1, p.distancia + 1):
					var celda = p.borde_a + p.dir * i + perp_plat * dx
					if celda.x >= 0 and celda.x < ANCHO_GRID and \
					   celda.y >= 0 and celda.y < ALTO_GRID:
						nuevas[celda] = true

			# Renderizar todas las celdas nuevas con tiles de borde/esquina
			for celda in nuevas.keys():
				if not celdas_camino.has(celda):
					var tile = _get_platform_tile(celda, nuevas, celdas_camino)
					set_cell(0, celda, 1, tile)

			p.celdas = nuevas
		else:
			# ── Ocultar plataforma COMPLETA ──
			for celda in p.celdas.keys():
				if not celdas_camino.has(celda):
					set_cell(0, celda, -1)
			p.celdas.clear()


# ═══════════════════════════════════════════════════════════════════════════
# COLISIÓN POR INTERPOLACIÓN
# ═══════════════════════════════════════════════════════════════════════════

func _get_cells_between(desde: Vector2i, hasta: Vector2i) -> Array:
	"""
	Devuelve un Array con TODAS las celdas que atraviesa el mouse
	entre dos frames consecutivos, usando interpolación lineal.
	Si el mouse no se movió, devuelve solo la celda actual.
	"""
	var celdas: Array = []
	var dx = hasta.x - desde.x
	var dy = hasta.y - desde.y
	var pasos = max(abs(dx), abs(dy))
	for i in range(pasos + 1):
		var t = float(i) / float(pasos) if pasos > 0 else 0.0
		var x = int(round(desde.x + dx * t))
		var y = int(round(desde.y + dy * t))
		celdas.append(Vector2i(x, y))
	return celdas

func _get_platform_tile(celda: Vector2i, plat_celdas: Dictionary, corredor: Dictionary) -> Vector2i:
	"""
	Determina el tile correcto del spritesheet PlatformTiles (3×3)
	para que la plataforma se alinee visualmente con el camino.
	
	Evalúa qué vecinos del tile están ocupados por la plataforma
	O por el camino (en los bordes del gap).
	
	Spritesheet 3×3 de PlatformTiles:
	  (0,0)=NW  (1,0)=N  (2,0)=NE
	  (0,1)=W   (1,1)=C  (2,1)=E
	  (0,2)=SW  (1,2)=S  (2,2)=SE
	"""
	var n = plat_celdas.has(celda + Vector2i.UP) or corredor.has(celda + Vector2i.UP)
	var s = plat_celdas.has(celda + Vector2i.DOWN) or corredor.has(celda + Vector2i.DOWN)
	var w = plat_celdas.has(celda + Vector2i.LEFT) or corredor.has(celda + Vector2i.LEFT)
	var e = plat_celdas.has(celda + Vector2i.RIGHT) or corredor.has(celda + Vector2i.RIGHT)

	var no_n = not n
	var no_s = not s
	var no_w = not w
	var no_e = not e

	# Esquina: 2 lados adyacentes sin plataforma/camino
	if no_n and no_w: return Vector2i(0, 0)  # NW
	if no_n and no_e: return Vector2i(2, 0)  # NE
	if no_s and no_w: return Vector2i(0, 2)  # SW
	if no_s and no_e: return Vector2i(2, 2)  # SE

	# Borde: 1 lado sin plataforma/camino
	if no_n: return Vector2i(1, 0)  # N
	if no_s: return Vector2i(1, 2)  # S
	if no_w: return Vector2i(0, 1)  # W
	if no_e: return Vector2i(2, 1)  # E

	# Centro: todos los lados ocupados
	return Vector2i(1, 1)  # C


# ═══════════════════════════════════════════════════════════════════════════
# SHUFFLE FLUCTUATION HELPERS
# ═══════════════════════════════════════════════════════════════════════════

func find_player_segment(player_tile: Vector2i) -> Dictionary:
	"""
	Encuentra qué segmento (par de bloques consecutivos en ruta_bloques)
	está más cercano a la posición del jugador.
	
	Retorna: {block_a, block_b, width, seg_index} o {} si no encuentra.
	"""
	if ruta_bloques.size() < 2:
		return {}

	# Convertir tile a coordenadas de bloque
	var bx = (player_tile.x - OFFSET_X) / BLOCK_SIZE
	var by = (player_tile.y - OFFSET_Y) / BLOCK_SIZE
	var player_block = Vector2i(bx, by)

	# Encontrar el índice más cercano en ruta_bloques
	var nearest_idx = 0
	var nearest_dist = 1000
	for i in range(ruta_bloques.size()):
		var d = abs(ruta_bloques[i].x - player_block.x) + abs(ruta_bloques[i].y - player_block.y)
		if d < nearest_dist:
			nearest_dist = d
			nearest_idx = i

	# Determinar el segmento: del bloque nearest_idx al siguiente
	var seg_idx = nearest_idx
	if seg_idx >= ruta_bloques.size() - 1:
		seg_idx = ruta_bloques.size() - 2

	var block_a = ruta_bloques[seg_idx]
	var block_b = ruta_bloques[seg_idx + 1]
	var seg_width = segment_anchos[seg_idx] if seg_idx < segment_anchos.size() else corridor_width

	return {
		"block_a": block_a,
		"block_b": block_b,
		"width": seg_width,
		"seg_index": seg_idx
	}


func shuffle_level_preserving_segment(segment_data: Dictionary, player_tile: Vector2i = Vector2i(-1, -1)) -> void:
	"""
	Regenera el camino del nivel actual pero preserva el segmento
	donde está el jugador (ancho, largo y posición).
	
	segment_data debe contener: block_a, block_b, width
	player_tile: celda donde está el jugador (para warp si queda fuera)
	"""
	var block_a: Vector2i = segment_data.get("block_a", Vector2i.ZERO)
	var block_b: Vector2i = segment_data.get("block_b", Vector2i.ZERO)
	var seg_width: int = segment_data.get("width", corridor_width)

	if block_a == block_b:
		return

	# Resetear override antes de generar
	_preserved_segment_override = {}
	plataformas.clear()

	# 1. Generar nueva ruta de bloques
	for intento in range(MAX_INTENTOS_GEN):
		generar_ruta_bloques()
		if ruta_bloques.size() >= min_bloques:
			break

	# 2. Inyectar el segmento preservado en la nueva ruta
	var injected_idx = -1

	# Buscar block_a en la nueva ruta
	for i in range(ruta_bloques.size()):
		if ruta_bloques[i] == block_a:
			injected_idx = i
			break

	if injected_idx >= 0 and injected_idx + 1 < ruta_bloques.size():
		# block_a encontrado — reemplazar el siguiente bloque con block_b
		ruta_bloques[injected_idx + 1] = block_b
	elif injected_idx < 0:
		# block_a NO encontrado — buscar el segmento en la nueva ruta
		# que esté más CERCA del JUGADOR (su tile position), no de block_a.
		# Así la inyección ocurre donde el jugador realmente está.
		var player_block = Vector2i(
			(player_tile.x - OFFSET_X) / BLOCK_SIZE,
			(player_tile.y - OFFSET_Y) / BLOCK_SIZE
		) if player_tile.x >= 0 and player_tile.y >= 0 else block_a

		var closest_idx = 0
		var closest_dist = 1000
		for i in range(ruta_bloques.size() - 1):
			var d = abs(ruta_bloques[i].x - player_block.x) + abs(ruta_bloques[i].y - player_block.y)
			if d < closest_dist:
				closest_dist = d
				closest_idx = i

		ruta_bloques[closest_idx] = block_a
		if closest_idx + 1 < ruta_bloques.size():
			ruta_bloques[closest_idx + 1] = block_b
		injected_idx = closest_idx

	# ── 2b. Reparar conectividad del camino tras la inyección ──
	# Al reemplazar bloques, los vecinos pueden quedar desconectados.
	# Podamos los bloques sueltos desde atrás y adelante del segmento.
	
	# Reparar conexión DESDE ATRÁS: caminar desde injected_idx-1 hacia atrás
	# hasta encontrar un bloque adyacente a block_a
	var connect_back = -1
	for i in range(injected_idx - 1, -1, -1):
		var d = abs(ruta_bloques[i].x - block_a.x) + abs(ruta_bloques[i].y - block_a.y)
		if d == 1:
			connect_back = i
			break
	
	if connect_back >= 0:
		# Podar bloques entre connect_back+1 y injected_idx-1
		var keep_before = ruta_bloques.slice(0, connect_back + 1)
		var inject = ruta_bloques.slice(injected_idx)
		ruta_bloques = keep_before + inject
		injected_idx = connect_back + 1
	else:
		# Nada conecta con block_a desde atrás → intentar pre-pender
		# un bloque adyacente para que el jugador no esté en el inicio
		var pre_block = Vector2i(-1, -1)
		for d in [Vector2i.RIGHT, Vector2i.LEFT, Vector2i.UP, Vector2i.DOWN]:
			var cand = block_a + d
			if cand.x >= 0 and cand.x < BLOQUES_H and cand.y >= 0 and cand.y < BLOQUES_V:
				if not cand in ruta_bloques:
					pre_block = cand
					break
		
		if pre_block.x >= 0:
			# Pre-pender SOLO pre_block + segmento preservado.
			# Los bloques viejos antes de injected_idx NO conectaban con
			# block_a (por eso estamos en esta rama). Mantenerlos crearía
			# otra desconexión — los descartamos.
			ruta_bloques.clear()
			ruta_bloques.append(pre_block)
			ruta_bloques.append(block_a)
			ruta_bloques.append(block_b)
			injected_idx = 1
		else:
			# No hay espacio para pre-pender → block_a es el nuevo inicio
			ruta_bloques = ruta_bloques.slice(injected_idx)
			injected_idx = 0
		
		# Recalcular inicio
		pos_inicio_tile = _centro_bloque(ruta_bloques[0].x, ruta_bloques[0].y)
	
	# Reparar conexión HACIA ADELANTE: caminar desde b_idx+1 hacia adelante
	# hasta encontrar un bloque adyacente a block_b
	var b_idx = injected_idx + 1
	var connect_forward = -1
	for i in range(b_idx + 1, ruta_bloques.size()):
		var d = abs(ruta_bloques[i].x - block_b.x) + abs(ruta_bloques[i].y - block_b.y)
		if d == 1:
			connect_forward = i
			break
	
	if connect_forward >= 0:
		# Podar bloques entre b_idx+1 y connect_forward-1
		var keep_before = ruta_bloques.slice(0, b_idx + 1)
		var keep_after = ruta_bloques.slice(connect_forward)
		ruta_bloques = keep_before + keep_after
	else:
		# Nada conecta con block_b hacia adelante → block_b es el nuevo final
		ruta_bloques = ruta_bloques.slice(0, b_idx + 1)

	# Guardar el override de ancho para este segmento
	if injected_idx >= 0 and injected_idx < ruta_bloques.size() - 1:
		_preserved_segment_override = {injected_idx: seg_width}

	# 3. Recalcular posiciones de inicio y fin
	pos_inicio_tile = _centro_bloque(ruta_bloques[0].x, ruta_bloques[0].y)
	pos_fin_tile = _centro_bloque(ruta_bloques[-1].x, ruta_bloques[-1].y)

	# 4. Tallar y pintar
	tallar_corredores()
	pintar_nivel()

	# 5. Calcular centro del segmento preservado (garantizado en el camino)
	# para warpear el cursor si el jugador quedó fuera.
	var ca = _centro_bloque(block_a.x, block_a.y)
	var cb = _centro_bloque(block_b.x, block_b.y)
	var seg_center_tile = (ca + cb) / 2  # Tile centro del segmento

	# 6. Verificar posición del jugador — si quedó fuera, warpear al segmento
	if player_tile.x >= 0 and player_tile.y >= 0:
		if not celdas_camino.has(player_tile):
			print("Shuffle: jugador fuera del camino → warpeando al segmento preservado")
			# Warpear cursor al centro del segmento preservado
			var warp_pos = map_to_local(seg_center_tile)
			if cursor:
				cursor.position = warp_pos - cursor.size / 2.0
			prev_celda_mouse = _get_cursor_area_center_cell()

	# 7. Reposicionar EndButton al nuevo punto final
	# (después del shuffle, pos_fin_tile cambió y el botón
	#  sigue en su posición anterior)
	var btn_end = $"../EndButton" as Button
	if btn_end:
		var local_pos = map_to_local(pos_fin_tile)
		btn_end.position = local_pos - btn_end.size / 2.0

	# 8. Actualizar colores de botones
	_actualizar_color_botones()

	# Resetear override
	_preserved_segment_override = {}

	print("Shuffle: nivel regenerado preservando segmento ", block_a, "→", block_b, " (ancho=", seg_width, ", ruta=", ruta_bloques.size(), " bloques)")


# ═══════════════════════════════════════════════════════════════════════════
# DEBUG
# ═══════════════════════════════════════════════════════════════════════════

func _input(event):
	if _is_death_animation_running():
		return  # Nada (ni la tecla R de reinicio) durante la animación de muerte
	if event is InputEventKey and event.pressed and event.keycode == KEY_R:
		# Tecla R para reiniciar el nivel actual
		generar_nivel(nivel_actual)
		level_manager.setup_initial_state(pos_inicio_tile, nivel_actual)
		# Este camino no pasa por la ruleta: asegurar que el botón Start
		# quede visible y habilitado (por si R se pulsó con una ruleta
		# a medio girar, que había dejado el botón oculto/deshabilitado).
		_enable_start_button()
