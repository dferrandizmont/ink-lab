<!--
No es asesoramiento jurídico. Resume qué hace la app con los datos, comprobado contra el código.
-->

# Privacidad y cumplimiento

Resume qué hace la app con los datos, comprobado contra el código el 7-nov-2026 y, para «Probar en una página», el
1-dic-2026 y, para los rotuladores y sets propios, el 1-ene-2027. La política para el usuario está en
[`docs/legal/politica-privacidad.md`](legal/politica-privacidad.md) y tiene que decir lo mismo que este documento.
English version: [`privacy.en.md`](privacy.en.md).

## Flujo de datos
- **Rotuladores y sets propios («Mis sets»):** «Leer colores» (`lib/ui/pages/custom/custom_get_colours_sheet.dart`) saca
  los colores de la foto de la carta impresa por el usuario («Leer carta»), de la carta del fabricante o de sus muestras
  («Desde una foto») o de una sola muestra («Uno a uno»). Las fotos, hechas con la cámara o elegidas, se procesan en el
  móvil y no se guardan; los sets, códigos, nombres y colores sí, en el dispositivo y en las dos copias de la app. Un
  set solo sale del móvil si el usuario lo comparte: como texto, archivo JSON o tarjetas QR (nombre del set y códigos,
  nombres y colores), o como carta para imprimir («Imprimir carta», `shareReadableChart`: imágenes PNG con el nombre del
  set y los códigos y nombres, sin colores). Va al menú de compartir del sistema o, con «Copiar» en el texto
  (`share_text_page.dart`), al portapapeles. «Importar un set» lee un texto, un archivo o tarjetas QR elegidas o
  fotografiadas (`set_import_page.dart`), sin red y sin guardar las imágenes. Los rotuladores y colores propios nunca se
  envían a la IA en línea.
- **Por defecto la app no habla con ningún servidor.** No hay cuentas, servidor propio, analítica ni telemetría
  propias, anuncios, compras ni informes de errores. Con la IA apagada no hay tráfico de red (medido en emulador) y la
  app no llama a ML Kit. Los catálogos de las 15 marcas de rotuladores (Ohuhu, DecoTime, Copic, Finecolour, Touch
  Twin, Promarker, Promarker Brush, Prismacolor Premier, Spectrum Noir, Arrtx, ZIG Kurecolor, Graph'it, Marvy Le Plume,
  Blick Studio Brush y Artist's Loft; 3420 colores en `assets/data/*_colors.json`) van incluidos en la app y el motor
  de paletas es Dart local (`lib/core/`): todo funciona sin conexión. También se calculan solo en el móvil, con esos
  catálogos y los datos del usuario, las equivalencias «En otras marcas» del detalle de un rotulador, «Sombra y luz»,
  «Mezclar con…» y el aviso de casi duplicados (`lib/core/shadow_light.dart`, `lib/core/gradient_preview.dart`), la
  búsqueda por hex (`lib/core/hex_search.dart`), la vista «Valores» en gris (`lib/core/value_view.dart`), la
  previsualización «Visión del color» de Paleta (solo cambia lo que se dibuja; guardar y compartir usan los colores
  reales), el «Mapa de color» y el traductor de recetas de Herramientas (`lib/core/collection_wheel.dart`,
  `lib/core/recipe_codes.dart`) y los «Números del diario».
- **El diario de obras se queda en el móvil:** las fotos que el usuario añade a una entrada del «Diario» (Ideas →
  Diario) se copian reducidas a la carpeta privada de la app y no se suben a ningún sitio: ni a un servidor propio, ni
  a las funciones de IA (OpenRouter, Gemini Nano o ML Kit). El resto del diario (título, fecha, rotuladores usados,
  notas) es texto en el almacenamiento privado de la app. «Compartir esta entrada» (`lib/ui/share/diary_entry_renderer.dart`)
  dibuja, solo al tocarlo, un PNG con título, fecha, soporte, estado, la primera foto, los rotuladores y los colores de
  la paleta enlazada, y lo entrega al menú de compartir del sistema; la foto se decodifica para esa imagen y se libera
  al terminar.
- **«Probar en una página» se procesa en el móvil y nunca guarda la foto** (`lib/ui/pages/page_try/`,
  `lib/core/line_art/`). Se abre desde Muestras, Paleta y Mi colección → Herramientas. El usuario hace o elige la foto
  de una página para colorear impresa (`PlatformImagePickerService`: lado máx. 2048, JPEG 100,
  `requestFullMetadata: false`); la foto se decodifica en memoria y Dart local detecta la página (`page_quad.dart`), la
  endereza con una homografía (`page_warp.dart`), limpia las líneas (`line_cleaner.dart`, `paper_color.dart`) y calcula
  las zonas (`zone_map.dart`). Sin red, sin IA y sin ML Kit: ninguno de esos ficheros usa un cliente de red. Si la
  página ya está a medio pintar, `prefilled_zones.dart` mide el color de cada zona pintada (mediana Lab, corregida con
  el blanco del papel) y, si el usuario elige «Mantener mis colores y pintar lo que falta», `page_try_prefill.dart`
  asigna a cada una el rotulador más parecido de su colección (ΔE76, como Emparejar), también en el móvil. La foto vive
  solo en memoria mientras se recorta y se previsualiza; se libera al empezar a pintar, al descartar la página o al
  salir de ella (o pasar a segundo plano) antes de pintar. A partir de ahí solo quedan las líneas en grises, las zonas y
  los colores. **La foto original nunca se escribe en disco.** Las copias temporales que `image_picker` deja en la caché
  (`getTemporaryDirectory()` y, en iOS, también `NSTemporaryDirectory`) las borra `PhotoPickerCache`
  (`lib/ui/pages/match/image_picker_service.dart`) tras cada selección, con un manifiesto `.ink_lab_photo_picker` que
  marca qué ficheros son de esa selección, y al arrancar la app (`lib/main.dart`) recupera las de una selección
  interrumpida. Vale para todos los selectores de fotos de la app. Si un borrado falla no se reintenta, y la copia
  queda en la caché, que el sistema puede vaciar.
- **La página pintada sale de la pantalla solo si el usuario lo pide** (`lib/ui/pages/page_try/page_try_export.dart`):
  la imagen se compone con los píxeles de la página pintada (líneas y colores) y se codifica como PNG sin pérdida, de como
  máximo 2 MB, sin EXIF ni perfil de color (`package:image`, MIT, sin red). «Guardar en el Diario» crea o actualiza una
  entrada (ver «Qué se guarda en el móvil»). «Compartir» solo se activa con alguna zona pintada, muestra antes el aviso
  «Comparte solo dibujos que tengas derecho a difundir» y entrega la imagen al menú de compartir del sistema
  (`share_plus`): el PNG se escribe como `ink-lab-page-<marca de tiempo>-<sufijo aleatorio>.png` en
  `getTemporaryDirectory()` y se borra al cerrarse el menú; en Android, la copia que hace `share_plus` en
  `cache/share_plus/` se borra 5 minutos después (o enseguida si se cierra el menú sin elegir), y las que quedaran
  porque la app se cerró con el menú abierto se borran la próxima vez que se abre la página.
- **Solo hay red si el usuario activa la IA** (Ajustes → Asistente de IA → Sugerir con IA): con OpenRouter y su propia
  clave, y en Android por los diagnósticos que ML Kit envía a Google al usar la IA en el móvil (ver abajo). El manifiesto
  de Android declara `INTERNET`; el manifiesto fusionado añade `ACCESS_NETWORK_STATE` y el componente
  `com.google.android.datatransport` (el transporte de registros de Google que usa ML Kit); `usesCleartextTraffic="false"` y `network_security_config.xml` rechazan
  el tráfico sin cifrar. El cliente (`lib/ai/open_router_client.dart`) solo habla con `openrouter.ai` por HTTPS, no
  sigue redirecciones, limita el tamaño de las respuestas y sanea el texto que recibe.
- **IA en el móvil (Android):** Gemini Nano mediante ML Kit GenAI Prompt API (`com.google.mlkit:genai-prompt` en
  `android/app/build.gradle.kts`) y AICore (`lib/ai/platform_on_device_palette_advisor.dart`,
  `android/.../OnDeviceAiChannel.kt`). La petición (escenario y códigos de color) se resuelve en el teléfono y no se
  envía a ningún sitio. La app solo llama a ML Kit con la IA activada; a partir de ahí comprueba si Gemini Nano está
  disponible y, al comprobar, descargar o generar, **ML Kit envía a Google** por HTTPS (a
  `firebaselogging.googleapis.com`, en lotes, con prioridad baja, más o menos una vez al día) datos de diagnóstico y
  de uso. Según la [divulgación de datos de ML Kit para Android](https://developers.google.com/ml-kit/android-data-disclosure):
  información del dispositivo (fabricante, modelo, versión y compilación del sistema), de la app (paquete y versión),
  identificadores del dispositivo y otros (incluidos identificadores por instalación), métricas de rendimiento,
  configuración de la API, tamaño de entrada y salida, versión de la función, tipo de evento, códigos de error y, en
  GenAI, los idiomas configurados. Finalidad: diagnóstico y analítica de uso; Google dice que no los transfiere a
  terceros. No incluye el contenido de la petición, los colores ni fotos (solo tamaños). El desarrollador no recibe
  esos datos; Google los trata según su [política de privacidad](https://policies.google.com/privacy). Si el modelo no
  está en el móvil, Android lo descarga una vez y lo comparte entre apps; esa descarga la hace el sistema (servicios de
  Google), no la app. En iOS 26+ la opción «En el dispositivo» usa Apple Intelligence (framework Foundation
  Models, `ios/Runner/OnDeviceAiChannel.swift`): el modelo lo instala y gestiona iOS, la app no descarga nada, no hay
  ML Kit ni otro SDK y no sale nada del teléfono.
- **Valoración en la tienda, como mucho tres veces** (`lib/core/review_policy.dart`, `lib/data/review_prompt.dart`,
  paquete `in_app_review`): al guardar una paleta o una entrada nueva del diario, la app puede pedir al sistema que
  muestre el diálogo de valoración de la tienda (Google Play In-App Review en Android, StoreKit en iOS), solo si han
  pasado 7 días desde la primera apertura registrada, la app se ha abierto en 5 días distintos, hay una paleta guardada
  o una entrada del diario, no está en la bienvenida, no hay una restauración o importación de copia en esta sesión, y
  quedan peticiones (3 en total, una por versión, 90 días entre ellas). La tienda decide si aparece; la app solo le
  dice de qué app se trata (su paquete o su Apple ID), no recibe la nota ni el texto, no sabe si se valoró y no le pasa
  ningún otro dato. La reseña la recibe Google o Apple con la cuenta de la tienda del usuario. En Android es una llamada entre
  procesos (IPC) a la app de Play Store del teléfono. «Valorar Ink Lab» (Ajustes → Acerca de) abre la ficha de la app
  en la tienda (`openStoreListing`, Apple ID `6830184034`). Los contadores van en `shared_preferences`
  (`review_state`, un JSON: primer día y último día de apertura, número de días distintos, número de peticiones, día y
  versión de la última, veces que la tienda no tenía diálogo), fuera de `AppSettingsState` y de las dos copias de la
  app; las claves antiguas `review_prompt_asked` y `review_prompt_unavailable` se pasan a `review_state` una vez y se
  borran. Si la tienda no puede mostrar el diálogo (una app instalada sin Play, por ejemplo) lo cuenta y deja de
  intentarlo a la tercera. En Android la copia del sistema está desactivada; en iOS entran en la copia del iPhone o de
  iCloud si el usuario la tiene activada, como el resto de `UserDefaults`.
- **Modo caballete** (Paleta): mientras está abierto, `wakelock_plus` (`lib/ui/screen_awake.dart`) mantiene la pantalla
  encendida (una bandera de la ventana en Android, el temporizador de reposo en iOS) y la suelta al cerrarlo. No pide
  permisos (no declara `WAKE_LOCK`) ni guarda o envía datos.
- **Accesos directos en la pantalla de inicio** (`quick_actions`, `lib/ui/shell/app_shortcuts.dart`): una pulsación
  larga en el icono (Android) o las acciones rápidas (iOS) abren Emparejar, Nueva paleta o Buscar muestras. Son tres
  entradas fijas con textos de la app: no llevan datos del usuario ni piden permisos.
- **Paletas y colecciones como texto:** «Compartir como texto» (Paleta), la exportación de la colección en CSV o texto
  y la receta traducida (Herramientas) se entregan, solo al tocarlas, al menú de compartir del sistema o al portapapeles
  (`lib/ui/pages/palette/palette_text_flow.dart`, `lib/ui/pages/tools/`). «Importar desde texto» y la importación de
  códigos leen solo el texto que el usuario pega o escribe, con un tope de tamaño (`lib/core/palette_text.dart`), y no
  abren enlaces.
- **Sin analítica ni dependencias de rastreo propias:** `pubspec.yaml` no incluye SDK de analítica, publicidad ni
  informes de errores. La única telemetría es la de ML Kit hacia Google descrita arriba, solo con la IA activada. La app
  no usa el identificador publicitario.
- **Registro de errores local, que nunca se envía solo:** los errores inesperados que captura `runGuardedByErrorLog`
  (`lib/main.dart`, `lib/core/error_log.dart`) se añaden a `ink-lab-errors.log` en
  `getApplicationSupportDirectory()/error_log/` (almacenamiento privado de la app). Cada anotación: hora, versión de la
  app, plataforma y versión del sistema, dónde se capturó el error, la primera línea del mensaje (como máximo 300
  caracteres) y una traza recortada (como máximo 40 líneas y 4000 caracteres). Antes de escribir, `ErrorLog.redact`
  sustituye los parámetros de las URL, los tokens bearer, los secretos con nombre y las claves `sk-`, los tokens largos,
  las direcciones de correo y los nombres de carpeta de la app y del usuario. Al llegar a unos 200 KB el fichero pasa a
  `ink-lab-errors.1.log` (se conserva un único fichero anterior). No hay subida ni SDK de informes de errores. Ajustes →
  Acerca de: «Compartir registro de errores» entrega el texto al menú de compartir del sistema (`share_plus`,
  `lib/ui/share/share_sink.dart`, `lib/ui/pages/settings/about_section.dart`) y «Borrar registro de errores» borra los
  dos ficheros. Android: dominio `file`, excluido de la copia y de la transferencia; iOS: dentro del contenedor de la
  app, así que puede entrar en la copia del iPhone o de iCloud del usuario.
- **App gratuita y de código abierto:** código MIT, contenido propio CC BY-SA 4.0 (`LICENSE`, `LICENSE-CONTENT.es.md`).
- Todo funciona sin pedir nombre, correo, teléfono ni edad.

## Qué se guarda en el móvil
En `shared_preferences` (almacenamiento privado de la app): marca activa, packs y rotuladores propios, favoritos
(`favorite_marker_ids`), lista de deseos (`wishlist_marker_ids`, ids de rotulador con marca), rotuladores marcados como
secos (`dried_marker_ids`), nivel de tinta: rotuladores que se acaban (`running_out_marker_ids`), notas de recarga de
hasta 80 caracteres (`marker_refill_notes`), los nombres de archivo de las fotos de las muestras reales en papel
(`marker_swatch_photos`; las fotos son archivos en la carpeta privada de la app, junto a las del diario), colores
propios por rotulador (`own_marker_colors`, `brandId:CODE` → hex: solo el hex derivado, nunca la foto), paletas
guardadas (`saved_palettes:<brandId>`), historial de las últimas elecciones de Match (`color_match_history`: color
muestreado, rotulador emparejado y distancia; nunca la foto), el diario de obras (`artwork_diary`, solo en instalaciones
anteriores a la 1.0.0: al arrancar se pasa a su propio fichero, ver abajo), las ideas favoritas y las vistas hace poco
(`idea_favorites`, `idea_recent`: solo ids de idea, `lib/data/idea_favorites_repository.dart`), el borrador de la
bienvenida (`onboarding_draft`: marca y packs elegidos hasta pulsar Empezar u Omitir, que lo borran), los contadores de
la valoración en la tienda (`review_state`), preferencias de apariencia, la fecha del último archivo de copia
(`last_backup_at`, milisegundos desde epoch; se muestra en Ajustes y sirve para proponer una copia nueva pasados 30
días; nunca entra en una copia), las últimas cartas impresas de los sets propios (`custom_chart_prints`, ver abajo) y
los ajustes de IA **sin la clave** (`ai_settings`). Sin identificadores de dispositivo ni de usuario. La clave de
OpenRouter, si el usuario la guarda, va aparte: Android Keystore (`flutter_secure_storage`) o Keychain de iOS «solo este
dispositivo» (`lib/data/secure_secret_store.dart`).

El widget de Android para la pantalla de inicio («Idea del día») lee su propio fichero privado de preferencias,
`HomeWidgetPreferences` (clave `ideas`), que escribe la app: el catálogo de ideas en el idioma de la app (título,
resumen, categoría y minutos) y hasta cinco colores hex por idea, elegidos entre los rotuladores del usuario
(`lib/data/idea_widget_sync.dart`). Sin identificadores, notas, fotos ni datos del diario. El widget se actualiza solo
con una alarma no exacta a medianoche (sin permiso de alarmas exactas); los permisos de WorkManager que añadiría la
librería del widget (`WAKE_LOCK`, `RECEIVE_BOOT_COMPLETED`, `FOREGROUND_SERVICE`) se quitan del manifiesto.

El diario de obras (título, fecha, sobre qué se pintó, estado, rotuladores usados, paleta enlazada y notas) es un
fichero JSON propio, `artwork_diary.json`, en `getApplicationDocumentsDirectory()`, que se reemplaza de forma atómica y
deja una copia `.bak` del anterior (`lib/data/artwork_diary_storage.dart`). Las recetas de mezcla propias (Herramientas
→ Mis recetas: nombre, rotuladores, notas y una foto opcional) van en `blend_recipes.json`, en la misma carpeta y con
las mismas garantías (`lib/data/blend_recipe_repository.dart`).

Los sets y rotuladores propios (nombre del set, códigos, nombres, colores en hex y de dónde salió cada color) van en
`custom_markers.json`, en la misma carpeta (`lib/data/custom_marker_repository.dart`). Las cartas impresas se recuerdan
aparte, en la clave `custom_chart_prints` de `shared_preferences` (`lib/data/chart_print_repository.dart`): de cada una,
un identificador al azar, el set, la fecha y qué rotulador (código e identificador interno) iba en cada casilla de cada
página, para poder leer su foto. Se conservan como máximo 3 por set y 10 en total. Ese registro no va en ninguna de las
dos copias de la app; en iOS, como el resto de `UserDefaults`, puede entrar en la copia del iPhone o de iCloud.

Las fotos del diario no están en `shared_preferences`: son ficheros en `getApplicationDocumentsDirectory()/artworks/` (la
carpeta `artworks/` del directorio de documentos de la app), como máximo 4 por entrada, y se copian reducidas a 2048
píxeles de lado al añadirlas (`lib/main.dart`, `lib/data/artwork_photo_store.dart`). El diario guarda solo el **nombre**
del fichero, nunca una ruta (`lib/data/artwork_diary_repository.dart`). Las fotos se borran al quitar la foto o la
entrada, y con la app al desinstalarla.

La foto de la muestra real en papel de un rotulador (la fila «Muestra real» del detalle) es un fichero en la misma
carpeta, con un nombre que empieza por `sw-`, una por rotulador, reducida por el selector a unos 1024 píxeles de lado
(`lib/data/marker_extras_repository.dart`). Sigue las mismas reglas que las del diario: nunca se envía, se borra al
quitarla o sustituirla, viaja en el ZIP de la copia y no en la del portapapeles, y la copia del sistema de Android la
deja fuera. La foto de una receta de mezcla es otro fichero de esa carpeta (reducida a 2048 píxeles de lado, JPEG de
calidad 85) con las mismas reglas: nunca se envía, se borra al quitarla o al borrar la receta y viaja en el ZIP.

**«Probar en una página»** deja dos tipos de fichero, nunca la foto original:
- **Un único borrador temporal** (`lib/data/page_try_draft.dart`, `PageTryDraftStore`):
  `getApplicationSupportDirectory()/page_try/draft.bin`, escrito de forma atómica (`draft.bin.tmp` y renombrado). Lleva
  las líneas en grises (la tinta limpiada, un canal), las etiquetas de las zonas, `zona → color` y el rotulador de cada
  zona, el historial de deshacer y rehacer, la decisión «Mantener mis colores» o «Empezar de cero» con las zonas que se
  detectaron pintadas y su color medido (Lab y fracción pintada), y, si la página viene del Diario, el id de la entrada
  y el nombre de su imagen pintada. Se escribe solo en la fase de pintar: 1,5 segundos después del último cambio,
  como mucho 8 segundos después del primero mientras se sigue pintando, y al
  pasar a segundo plano o salir de la página. Se borra al descartar la página («Descartar» en «Tienes una página sin
  terminar»), al empezar otra y al guardarla en el Diario. Está fuera del Diario y de las dos copias de la app. Android:
  dominio `file`, excluido de la copia y de la transferencia. iOS: antes de cada escritura la app marca la carpeta
  `Application Support/page_try` con `isExcludedFromBackup` (`ios/Runner/AppDelegate.swift`), así que no entra en la
  copia del iPhone ni en la de iCloud.
- **La página guardada en el Diario, solo si el usuario toca «Guardar en el Diario»**
  (`lib/data/artwork_diary_repository.dart`): la imagen pintada (el PNG descrito en «Flujo de datos») es una foto más
  de la entrada en `artworks/`, con su nombre en el campo `paintedPhoto` de la entrada, y la página editable (formato
  IPD3: lo mismo que el borrador sin el id de la entrada) va en `artworks/.pages/<nombre de la imagen pintada>`
  (`lib/data/artwork_photo_store.dart`, `editablePages()`). Con ella, «Seguir pintando» reabre la página; al guardar
  otra vez se sustituyen la imagen y la página de esa entrada. La entrada se crea con los rotuladores usados; los que
  el usuario no tiene puede añadirlos a su lista de deseos si lo elige. La imagen y la página se borran al borrar la
  entrada o al sustituirlas. Camino normal: lo que el borrador todavía nombra espera en una cola en memoria; tras guardar
  en el Diario y limpiar el borrador, la cola se reintenta enseguida, así que la imagen y la página sustituidas al
  volver a guardar se borran en ese momento. La cola se reintenta también en cada cambio del Diario y al descartar la
  página, al empezar otra página y al volver a la versión del Diario. Quedan cuatro casos poco frecuentes: una copia de
  recuperación (`.bak`) desfasada que aún las nombra; un fallo al borrar el fichero; que el borrador todavía las nombre
  o no se pueda leer (por ejemplo, se borra la entrada con su página abierta y sin guardar, o falla la limpieza del
  borrador); o que la app se cierre justo en medio. Si la app se cierra con algo pendiente, los ficheros se quedan en la
  carpeta privada (no hay barrido al arrancar) hasta que se borren los datos de la app o se desinstale; la app no los
  muestra y el ZIP no los lleva, pero en iOS pueden entrar en la copia del iPhone o de iCloud. La política lo dice en
  una frase.

| Dónde | Qué pasa |
|---|---|
| Copia del sistema de Android | **Desactivada:** `allowBackup="false"` y reglas explícitas que excluyen las preferencias (`sharedpref`), la base de datos (`database`), los ficheros de la app (`file`) y `root/app_flutter/`, que es `getApplicationDocumentsDirectory()` (las fotos del diario), tanto en la copia en la nube como en la transferencia entre móviles (`android/app/src/main/res/xml/backup_rules.xml`, `android/app/src/main/res/xml/data_extraction_rules.xml`). Ni los ajustes, ni la clave, ni las fotos, ni el registro de errores (`files/error_log/`), ni el borrador y las páginas de «Probar en una página» (`files/page_try/`, `app_flutter/artworks/.pages/`) salen por esa vía. |
| Copia del sistema de iOS | **Una sola exclusión:** la carpeta del borrador de «Probar en una página» (`Application Support/page_try`, `isExcludedFromBackup`) no entra en la copia. La clave está en el Keychain «solo este dispositivo» y no pasa a otro iPhone; las preferencias (con `custom_chart_prints`), el diario, las recetas de mezcla, los sets y rotuladores propios (`custom_markers.json`), todas las fotos guardadas (también las páginas pintadas y editables guardadas en el Diario) y el registro de errores sí entran en la copia del iPhone o de iCloud que gestiona el usuario con su Apple ID. |
| Copia `Exportar` de la app (portapapeles) | Ver «Copia de seguridad». Nunca incluye la clave, las fotos ni las páginas editables: solo el nombre interno de los ficheros de las fotos (también el de la imagen pintada, `paintedPhoto`). Nunca incluye el borrador ni el registro de cartas impresas (`custom_chart_prints`). |
| Copia en archivo de la app (ZIP) | Ver «Copia de seguridad». Lleva el mismo documento y, además, las fotos del diario (con las páginas pintadas), de las muestras reales y de las recetas, y las páginas editables del Diario (`pages/`); nunca la clave, el borrador ni el registro de cartas impresas. Solo sale del móvil por el menú de compartir del sistema, a donde el usuario la mande. |

## Permisos
Se piden cuando el usuario toca la función, nunca al arrancar.

| Permiso | Para qué | Dónde |
|---|---|---|
| Cámara y fotos (`NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription` en iOS; selector del sistema en Android) | Emparejar el color de una foto con un rotulador, sacar los colores principales de una foto para una paleta («Escena desde una foto»), leer el color propio de un rotulador en la foto de una muestra pintada («Mi color»; solo se guarda el hex) y añadir fotos a una entrada del «Diario» (Ideas → Diario), la foto de la muestra real de un rotulador («Muestra real», en el detalle) o la de una receta de mezcla (Herramientas), fotografiar una página para colorear en «Probar en una página», leer los colores de una carta o de una muestra en «Mis sets» («Leer colores») y leer tarjetas QR en «Importar un set». La foto se decodifica y se analiza **en el móvil** y nunca se envía a ningún proveedor de IA. En «Emparejar», «Escena desde una foto», «Mi color», «Probar en una página», «Leer colores» e «Importar un set» no se guarda; en el «Diario», en «Muestra real» y en las recetas se guarda una copia reducida en la carpeta privada de la app (ver «Qué se guarda en el móvil»). | `ios/Runner/Info.plist`, `lib/ui/pages/match/`, `lib/ui/pages/palette/palette_photo_scene.dart`, `lib/ui/pages/swatches/`, `lib/ui/pages/diary/`, `lib/ui/pages/tools/blend_recipe_page.dart`, `lib/ui/pages/page_try/`, `lib/ui/pages/custom/` |
| Red (`INTERNET`, y `ACCESS_NETWORK_STATE` vía ML Kit, Android) | Solo con la IA activada: la IA opcional con OpenRouter y los diagnósticos de ML Kit a Google al usar la IA en el móvil. Con la IA apagada, la app no abre ningún socket. | `AndroidManifest.xml`, manifiesto fusionado |

Sin permisos de ubicación, contactos, calendario, micrófono, almacenamiento general, notificaciones ni identificador
publicitario. El modo caballete, los accesos directos, la valoración en la tienda y «Probar en una página» no añaden
permisos: esta usa la cámara y la galería que ya usaban Emparejar y el Diario (ningún permiso nuevo en
`AndroidManifest.xml` ni en `Info.plist`; `package:image` no pide nada). Los textos de `NSCameraUsageDescription` y
`NSPhotoLibraryUsageDescription` (`Info.plist` y `ios/Runner/*.lproj/InfoPlist.strings`) mencionan desde el 1-dic-2026
las páginas para colorear. `ios/Runner/PrivacyInfo.xcprivacy` declara sin seguimiento y sin datos recogidos, y dos API
con motivo: `UserDefaults` (`CA92.1`) y las fechas de los ficheros (`NSPrivacyAccessedAPICategoryFileTimestamp`,
`C617.1`), que enlaza `package_info_plus` (dependencia de `wakelock_plus`) y que la app usa también para la caducidad de
sus temporales (las copias de `image_picker` y la imagen que se comparte desde «Probar en una página»); solo se usan con
los ficheros de la propia app, dentro de su contenedor. Compartir una paleta, un set, una carta de muestras, una entrada
del diario o una página pintada como imagen, la copia en archivo o el registro de errores, no necesita permiso: la
imagen, el ZIP o el registro solo se entregan a la app que el usuario elige en el menú de compartir del sistema
(`share_plus`, `lib/ui/share/`, `lib/ui/pages/settings/backup_file_io.dart`). Elegir un archivo de copia tampoco:
`file_selector` abre el selector de documentos del sistema sin declarar ningún permiso.

## IA opcional
Apagada por defecto. Antes de activarla, la app muestra qué saldría del móvil.

- **Motor local (teoría del color):** no usa IA ni red.
- **En el móvil (Gemini Nano, Android):** el escenario y los códigos de color se procesan en el teléfono; ML Kit envía
  a Google los diagnósticos descritos en «Flujo de datos».
- **OpenRouter con clave propia:** solo con la IA activada, OpenRouter elegido, clave guardada y al pulsar «Sugerir con
  IA» (o al abrir la lista de modelos). La app envía, desde el móvil a `openrouter.ai` por HTTPS y con la clave del
  usuario en la cabecera `Authorization` (`lib/ai/open_router_client.dart`, `lib/ai/open_router_palette_advisor.dart`):
  marca (`BRAND_ID`, `BRAND_LABEL`), modo de paleta (`MODE`), nombre de la escena en inglés (`SCENARIO`), código y
  nombre del rotulador base si lo hay (`BASE_CODE`, `BASE_NAME`), si está fijado (`BASE_LOCKED`), tamaño de la paleta
  (`PALETTE_SIZE`), códigos y hex del catálogo de los candidatos sin sus nombres (`AVAILABLE_COLORS`; nunca los colores
  propios, `test/ai/own_color_privacy_test.dart`), ajustes de generación (modelo, temperatura, límite de tokens), un
  prompt de sistema fijo y la cabecera `X-Title: Ink Lab`. La consulta del catálogo de modelos envía la clave. **Nunca**
  se envían fotos (`IMAGE_ATTACHED=false`; ningún camino del código adjunta una imagen), colores propios, favoritos,
  paletas guardadas ni identificadores. OpenRouter y el proveedor del modelo ven la IP del dispositivo, como en
  cualquier conexión, y aplican sus propias condiciones y su conservación (https://openrouter.ai/privacy); el
  desarrollador no ve nada.
- Si la IA falla, la app vuelve al motor local. Importar una copia de seguridad nunca activa la IA.

## Copia de seguridad
«Exportar copia» (Ajustes) genera un **texto JSON** (no un fichero), con versión (`version`) y **sin cifrar**, con estas
secciones: ajustes de la app (`appSettings`), paletas guardadas (`savedPalettes`), historial de Match
(`colorMatchHistory`), colores propios (`ownColors`), sets y rotuladores propios (`customMarkers`), lista de deseos
(`wishlist`), rotuladores secos (`driedMarkers`), rotuladores que se acaban (`runningOutMarkers`), notas de recarga
(`refillNotes`), nombres de las fotos de muestras (`swatchPhotos`), entradas del diario (`artworkDiary`), recetas de
mezcla (`blendRecipes`, con el nombre de su foto), los ajustes de IA no secretos (`aiSettings`) y las ideas favoritas y
vistas hace poco (`ideaFavorites`, `recentIdeas`) (`lib/data/backup_service.dart`). Lo entrega **copiándolo al
portapapeles**; «Importar copia» lo recibe pegándolo. Dónde acabe ese texto es decisión del usuario. El portapapeles del
sistema puede ser visible para el teclado o para otras apps según el sistema operativo, así que conviene no dejar la
copia pegada. La clave de API nunca forma parte de la copia, y las fotos (del diario, de las muestras y de las recetas)
tampoco: las entradas viajan con el **nombre interno** del fichero de cada foto, nunca con la foto.

Al importar, la copia **reemplaza** los datos que trae; las secciones que no estén en ella se dejan como están. Como el
diario va completo, las entradas que no estén en la copia se **borran junto con sus fotos**, y la app lo avisa antes de
importar («¿Reemplazar tus datos actuales?»).

**Copia en archivo** (Ajustes → Tus datos → Copia en archivo, `lib/ui/pages/settings/backup_section.dart`). «Guardar
copia en un archivo» construye en memoria un ZIP (`package:archive`, `lib/data/backup_archive.dart`) con `manifest.json`
(formato `ink-lab-backup`, versión del formato, versión de la app y número de fotos), `backup.json` (exactamente el
mismo documento que la copia del portapapeles: **nunca la clave de API**) y `photos/<nombre>` con las fotos del diario,
de las muestras reales y de las recetas de mezcla que referencia el documento, y `pages/<nombre>` con las páginas
editables de «Probar en una página» (versión 2 del formato, con el número de páginas en el manifiesto; sin páginas,
el archivo sigue siendo de versión 1). El borrador temporal nunca entra. `SystemBackupFileIo` (`lib/ui/pages/settings/backup_file_io.dart`) lo escribe como
`ink-lab-backup-AAAA-MM-DD.zip` en la carpeta temporal de la app (`getTemporaryDirectory()`, caché que el sistema puede
vaciar), borra antes los `ink-lab-backup-*.zip` anteriores de esa carpeta y abre el menú de compartir del sistema
(`share_plus`): el archivo solo va a donde el usuario lo mande (Archivos, Drive, otra app...); no se borra al cerrar el
menú porque la app elegida puede seguir leyéndolo, y lo borra el siguiente guardado. «Restaurar desde un archivo» abre
el selector de documentos del sistema (`file_selector`; en Android, `BackupPickerChannel.kt`; filtrado a ZIP; sin permisos declarados). En Android la app
copia el archivo elegido a una carpeta propia dentro de la caché de la app; la app borra esa copia (nunca el original
del usuario) al terminar, con éxito o sin él. El archivo se comprueba entero antes de escribir nada (tamaño máximo 100
MB, entrada máxima 32 MB, 2000 entradas, nombres de foto saneados, cada entrada con su CRC, cada foto decodificada
como imagen y cada página editable decodificada); una copia
rechazada deja los datos y las fotos como estaban. Tras la confirmación, la importación reemplaza los datos como la del
portapapeles y, además, escribe las fotos del archivo y **borra las fotos del diario, de las muestras y de las recetas que no estén en él**; si una foto no
se puede escribir, se deshace y los datos quedan como estaban. La importación nunca activa la IA ni toca la clave.

## Soporte y enlaces
La dirección de soporte es **inklab@mainshai.com** (qué proveedores intervienen en ese correo: política de privacidad, «Si nos escribes»). «Acerca de» ofrece **copiar** la URL del repositorio al
portapapeles; la app no abre el navegador. Solo abre el correo cuando tocas «Enviar comentarios» (Acerca de) o «Reportar
esta sugerencia» en un resultado de IA (Paleta), y no se envía nada si no mandas tú el correo. «Enviar comentarios»
(`lib/ui/pages/settings/feedback_email.dart`) prepara un `mailto:` a inklab@mainshai.com con el asunto
`Ink Lab <versión> feedback` y un cuerpo con espacio para escribir más la versión de la app, la plataforma y la versión del
sistema; no adjunta nada (tampoco el registro de errores) y, sin app de correo, se copia la dirección al portapapeles.
«Reportar esta sugerencia» abre un mensaje ya escrito para inklab@mainshai.com que tú decides si envías: motivo,
versión, proveedor y modelo, marca, modo o escena y los códigos y textos de la sugerencia; nunca la clave de API ni
fotos. Sin app de correo, el informe se copia al portapapeles. La política de privacidad se publica en
`https://inklab.mainshai.com/es/privacy/` (inglés: `https://inklab.mainshai.com/privacy/`), generada desde
`docs/legal/politica-privacidad.md` (`docs/legal/LEEME.md`).

## Declaraciones en tiendas
- App Store, App Privacy: la app no recoge datos y no hace seguimiento (iOS no tiene ML Kit; Apple Intelligence funciona en
  el dispositivo y no envía nada). Si se quiere ser prudente por la IA opcional
  con OpenRouter (un tercero integrado por el usuario con su propia clave), se puede declarar el envío opcional de
  «otros datos de uso» sin vincular a la identidad ni usar para seguimiento.
- Google Play, Seguridad de los datos: hay que declarar los datos que recoge el SDK ML Kit (identificadores del
  dispositivo, diagnósticos y otros datos de rendimiento; opcionales, solo con la IA activada; para analítica; cifrados
  en tránsito) y la petición opcional a OpenRouter.
- Las fotos (del diario, de las muestras y de las recetas) nunca salen del móvil, así que los formularios no cambian: ni en Google Play (Seguridad de los
  datos) ni en Apple (etiquetas de privacidad) hay datos nuevos que recoger ni que compartir.
- Lo de la 0.8 tampoco los cambia: la copia en archivo y la imagen de una entrada del diario solo salen por el menú de
  compartir del sistema, a donde el usuario las mande (transferencia iniciada por el usuario, que las tiendas no
  cuentan como recogida ni compartición); las equivalencias entre marcas, la visión del color, los números del diario,
  las ideas favoritas y recientes y el catálogo Finecolour se calculan o van dentro de la app, sin red; el selector de
  archivos no añade permisos.
- El registro de errores, «Enviar comentarios» y la fecha de la última copia no envían nada por sí solos: el registro
  solo sale por el menú de compartir del sistema y el correo de comentarios por la app de correo del usuario, cuando él
  lo decide; la fecha se queda en el móvil. Con el binario final, comprobar si los formularios deben mencionar los
  diagnósticos (detalles del error, versión de la app y del sistema) que un usuario puede enviar a mano.
- Lo de la 1.0.0 tampoco los cambia: las fotos de las muestras y de las recetas, el nivel de tinta y las notas de
  recarga se quedan en el móvil; los catálogos nuevos van dentro de la app; el texto de una paleta o de la colección
  solo sale por el menú de compartir o el portapapeles, cuando lo decide el usuario; el modo caballete y los accesos
  directos no tratan datos; y el diálogo de valoración lo muestra la tienda (Play o App Store), sin que la app reciba ni
  envíe nada. En App Privacy no hay nada nuevo que declarar; el manifiesto ya incluye el motivo `C617.1`.
- «Probar en una página» (1-dic-2026) tampoco los cambia: la foto de la página y los colores que se leen en ella se
  procesan solo en el móvil, sin red ni IA, y la foto no se guarda; el borrador, la imagen pintada y la página editable
  se quedan en el almacenamiento privado; compartir la imagen es una transferencia iniciada por el usuario por el menú
  del sistema; no hay permisos nuevos ni SDK nuevos con red (`package:image` es local). Ni en Google Play ni en App Store
  hay datos nuevos que recoger ni que compartir; detalle en `docs/legal/tiendas-pagina.md`.
- No hay cuentas que borrar; los datos se eliminan desinstalando la app o borrando sus datos desde el sistema.
