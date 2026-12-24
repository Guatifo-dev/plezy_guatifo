# Changelog — Plezy Vision

## 2.3.1 — 24 de diciembre de 2026

### Copias de seguridad
- Se excluye del backup la caché del catálogo VOD, ya que es información derivada que se reconstruye desde el proveedor IPTV.
- Se conserva la selección de grupos VOD y el resto de preferencias portables.
- Se mantiene el límite de seguridad de 10 MB y la compatibilidad para restaurar copias anteriores que incluyan la caché.


## 2.3.0 — 24 de diciembre de 2026

### PiP entre Plex y TV en vivo
- Intercambio de pantalla entre Plex y un canal IPTV sin cerrar las sesiones de reproducción.
- Gestión coordinada de foco, audio y pausa/reanudación de Plex al intercambiar las ventanas.
- Cambio de canal IPTV desde PiP y edición de la posición con el mando.

### Catálogo VOD
- Mejoras de navegación por grupos, pósteres, temporadas y episodios con mando a distancia.
- Acciones para marcar temporadas como vistas o no vistas.
- Conservación y presentación del progreso de reproducción y mejoras en «Seguir viendo».
- Mejoras en los avisos para reproducir el siguiente episodio.

### Marcadores y fútbol
- Integración de API-Football, Football-Data.org y ESPN para resultados y datos deportivos.
- Configuración de claves API, comprobaciones de conexión y herramientas de diagnóstico.
- Competiciones favoritas y avisos de goles configurables por pantalla.
- Documentación de registro y obtención de claves de los proveedores.

### Documentación
- Guía ampliada de navegación con el mando y capturas del catálogo VOD, deportes, marcadores y PiP.

### Compatibilidad
- APK ARM32 (armeabi-v7a), firmado con la clave habitual para actualizar la instalación anterior.
- La disponibilidad de resultados deportivos depende de las claves, los planes y los límites de cada proveedor.

Gracias a [David dobleM](https://github.com/davidmuma) por su EPG y a [edde746](https://github.com/edde746/plezy) por el proyecto original.


## 2.2.0 — 11 de diciembre de 2026

### Deportes en Discover — novedad destacada

- Nueva fila configurable de eventos deportivos en directo y próximos, obtenidos de la EPG de los canales disponibles.
- Selección de deportes y horizonte de hoy, 3, 5 o 7 días; eventos en emisión primero y próximos en orden cronológico.
- Pósteres verticales, horarios, sinopsis, indicador de directo y recordatorios.
- Acceso al canal desde el evento en emisión, respetando favoritos, asociaciones y prioridad de fuentes. Recordatorios para eventos futuros, con opción de cambio automático.
- Logo del canal según configuración M3U/EPG, lista y grupo IPTV, favorito e indicador de fuentes asociadas.

### IPTV, EPG y reproducción

- Asignación automática de EPG por grupo, con revisión de coincidencias, selección individual y corrección manual antes de guardar.
- Búsqueda EPG mejorada, navegación del mando corregida y caché en memoria limitada para reutilizar la programación al volver desde Discover.
- Transiciones más fluidas entre los favoritos en Discover y la televisión a pantalla completa, reutilizando el reproductor cuando es posible.
- Failover en la vista previa de Discover, detección de pantalla negra persistente y preferencia configurable de última fuente válida.
- Menú de reproducción a pantalla completa renovado, con iconos y acceso directo a favoritos, fuentes, EPG, grabación y PiP.

### Picture-in-Picture (PiP)

- Segundo canal IPTV dentro de la propia aplicación, en dispositivos compatibles.
- Cambio de foco y audio, intercambio de pantallas, cambio de canal y desplazamiento del recuadro mediante el mando.

### Grabaciones y almacenamiento

- Mejoras en la recuperación de interrupciones, conservación de archivos parciales y diagnóstico de grabaciones.
- Priorización de fuentes en uso y última fuente válida para grabaciones cuando corresponde.
- Listado de grabaciones ordenado, actualización de estados y acciones integradas, con limpieza confirmada.
- Controles de reproducción, velocidad y navegación temporal mejorados; diagnóstico de duración y discontinuidades MPEG-TS y opciones experimentales de reparación.

### Copias de seguridad y Plex

- Copia de seguridad unificada de configuración, con archivos fechados, restauración y gestión de copias locales o en SMB.
- Mejoras de navegación en restauración y conservación de sesiones Plex.
- Ambientación musical de series, modos de reproducción de tema y tráiler y transiciones suavizadas.

### PlezyVision Remote

- Servidor nativo Kotlin opcional para la aplicación móvil independiente, con emparejamiento, catálogo, EPG y gestión de grabaciones.
- Mejoras de persistencia del servidor, sincronización del catálogo, conectividad y compatibilidad con el modo autónomo del cliente.
- El APK de esta release corresponde a Plezy Vision para Fire TV; el cliente móvil es independiente.

### Compatibilidad

APK ARM32 (armeabi-v7a), firmado con la clave habitual para actualizar la instalación anterior. Funciones sujetas al dispositivo, formato y límites del proveedor. No incluye listas IPTV ni suscripciones.

Gracias a [David dobleM](https://github.com/davidmuma) por su EPG y a [edde746](https://github.com/edde746/plezy) por el proyecto original.

## 2.1.0 — 3 de diciembre de 2026

### Failover inteligente y fuentes alternativas — novedad destacada

- Asocia un mismo canal con varias fuentes, incluso de diferentes proveedores.
- Define la fuente principal y el orden de prioridad de las alternativas.
- Conmutación automática ante errores de reproducción, con tiempo de espera configurable y recorrido circular de las fuentes.
- Nombre, logotipo y EPG comunes para todo el grupo asociado, sin perder la identidad al cambiar de fuente principal.
- Conservación del contexto de navegación, posición y numeración del canal original.
- Selección manual de fuentes alternativas y vista previa con información técnica durante su asociación.
- Asociaciones persistentes al reiniciar la aplicación.

### Grabaciones y almacenamiento
- Grabaciones MPEG-TS inmediatas y programadas desde ambas guías EPG, con márgenes configurables y servicio Android en segundo plano.
- Grabaciones locales o en red SMB, catálogo compartido, reproducción, gestión de archivos y recuperación de grabaciones incompletas válidas.
- Grabaciones simultáneas con límites globales y por lista, detección automática de conexiones Xtream y ajuste manual.
- Distribución compartida de un mismo flujo MPEG-TS entre directo y grabación, sin duplicar la conexión cuando es compatible.
- Avisos de inicio con logo, póster y horario; indicadores REC y avisos de error.
- Fila opcional de grabaciones en Discover, con acceso a reproducción y gestión.
- Optimización de escritura SMB, colas de grabación independientes y gestión de conflictos.

### Timeshift y Chase Play
- Pausa y recuperación del directo en canales compatibles, almacenamiento local o SMB y tamaño configurable del búfer de red.
- Reproducción desde el principio de grabaciones en curso, con navegación y saltos configurables.
- Controles y paneles adaptados al mando de Fire TV.

### IPTV, listas y EPG
- Búsqueda global, edición de favoritos, ordenación de listas, grupos y canales, ocultación y reglas de nombres.
- Listas con información de cuenta Xtream, caducidad y conexiones cuando el servidor las proporciona.
- Recordatorios EPG con antelación configurable y opción de cambio automático de canal.
- Mejoras de navegación, información de programas y acceso al último canal.

### Interfaz y configuración
- Temas IPTV con personalización independiente por tema, selección explícita mediante OK y vista previa.
- Copias de seguridad y restauración en red SMB.
- Opciones de arranque IPTV al iniciar el dispositivo o salir de suspensión.
- Confirmaciones simplificadas: OK confirma y Atrás cancela.
- Corrección de pantalla negra al volver desde HOME.

### Compatibilidad
APK ARM32 (armeabi-v7a), con la firma habitual de Plezy Vision, para actualizar la instalación anterior. Funciones de grabación y Timeshift sujetas a formatos compatibles y límites del proveedor. No incluye listas IPTV ni suscripciones.

Gracias a [David dobleM](https://github.com/davidmuma) por su EPG y a [edde746](https://github.com/edde746/plezy) por el proyecto original.

## 2.0.0 — 27 de noviembre de 2026
- Incorporación de IPTV M3U y Xtream, dos guías EPG, favoritos en Discover, actualización en segundo plano y tutorial del mando.
- Consulta las [notas de la versión 2.0.0](https://github.com/Guatifo-dev/plezy_guatifo/releases/tag/v2.0.0).
