<div align="center">

# Plezy Vision

**Una experiencia Plex personalizada para Fire TV**

Cliente de Plex basado en [Plezy](https://github.com/edde746/plezy), adaptado y ampliado para la navegación con mando a distancia, las fichas visuales de películas y series y la reproducción de tráileres.

**Probado en Amazon Fire TV Stick 4K y Fire TV Stick 4K Max (APK ARM32 / armeabi-v7a).**

[**Descargar la última versión**](https://github.com/Guatifo-dev/plezy_guatifo/releases/latest) · [Ver todas las versiones](https://github.com/Guatifo-dev/plezy_guatifo/releases) · [Código fuente](https://github.com/Guatifo-dev/plezy_guatifo)

</div>

---

## Nueva versión 2.2.0 — Deportes en Discover, PiP y mejoras de IPTV

- **Deportes en Discover:** eventos en directo y próximos, con pósteres, selección de deportes, horizonte de hasta siete días, recordatorios e información de fuentes.
- **PiP IPTV:** dos canales y control de foco, audio y posición mediante el mando.
- **EPG:** asignación automática por grupos con revisión manual y caché compartida para acelerar el regreso a IPTV.
- **Reproducción:** transiciones entre Discover e IPTV más fluidas, failover y última fuente válida.
- **Grabaciones:** recuperación de interrupciones, diagnósticos y gestión mejorada.
- **Copias de seguridad:** configuración unificada y restauración mejorada.
- **PlezyVision Remote:** servidor nativo opcional para el cliente móvil independiente.

[Consultar todas las novedades de 2.2.0](CHANGELOG.md#220--11-de-diciembre-de-2026)

### PlezyVision Remote para Android

Aplicación móvil independiente para consultar la programación IPTV, gestionar las grabaciones del Fire TV y reproducir canales desde el móvil. Se enlaza activando el servidor Remote en **TV en vivo → Ajustes IPTV → PlezyVision Remote** y escaneando su QR desde el teléfono, en la misma red local.

[Guía de instalación y emparejamiento de Remote](remote_client/README.md) · [Descargar Remote](https://github.com/Guatifo-dev/plezy_guatifo/releases)

## Versión 2.1.0 — Failover automático, Grabaciones, Timeshift y Chase Play

**La gran novedad: Failover inteligente.** Asocia varias fuentes de un canal, incluso de distintos proveedores, para que Plezy Vision pueda cambiar automáticamente a una alternativa cuando la reproducción falla, manteniendo el nombre, el logo y la EPG del canal.

### Failover inteligente y fuentes alternativas — novedad destacada

- Asocia un mismo canal con varias fuentes, incluso de diferentes proveedores.
- Define la fuente principal y el orden de prioridad de las alternativas.
- Conmutación automática ante errores de reproducción, con tiempo de espera configurable y recorrido circular de las fuentes.
- Nombre, logotipo y EPG comunes para todo el grupo asociado, sin perder la identidad al cambiar de fuente principal.
- Conservación del contexto de navegación, posición y numeración del canal original.
- Selección manual de fuentes alternativas y vista previa con información técnica durante su asociación.
- Asociaciones persistentes al reiniciar la aplicación.

### Otras novedades

- Grabaciones inmediatas y programadas, locales o en red SMB.
- Grabaciones simultáneas con detección de límites por lista y gestión de conflictos.
- Timeshift y Chase Play en canales y grabaciones compatibles.
- Recordatorios EPG y opciones de organización.
- Fila de grabaciones en Discover, temas personalizables y gestión de almacenamiento local/SMB.

[Consultar el changelog completo](CHANGELOG.md)

## TV en vivo e IPTV — incorporado en 2.0.0

Se ha ampliado el módulo de TV en vivo de Plezy, originalmente destinado a los canales de Plex, para permitir la reproducción y gestión de nuestras propias listas IPTV, con una interfaz adaptada a Fire TV y a su mando a distancia.

### TV en vivo

- Compatibilidad con listas M3U y Xtream Codes, múltiples listas, grupos y favoritos.
- Dos diseños de guía electrónica de programación (EPG): cuadrícula horizontal y columnas, con vista previa de televisión en directo.
- Información de programas con carátulas, sinopsis, horarios, temporadas, episodios, género y clasificación por edades cuando la EPG los proporciona.
- Compatibilidad con etiquetas de colores de XMLTV y EPG dobleM configurada de forma predeterminada, modificable por el usuario.
- Actualización de listas y EPG en segundo plano.
- Reproducción mediante ExoPlayer o MPV; compatibilidad con DASH y DRM según el motor, dispositivo y contenido.
- Arranque rápido en el último canal reproducido y tutorial de uso del mando integrado.

### IPTV en Discover

Nueva fila opcional **TV en vivo (Favoritos)** en la pantalla de inicio, con acceso directo a los canales favoritos, información del programa en emisión, fondo ambiental dinámico y vista previa en directo automática o manual.

### Capturas de TV en vivo

**Discover con canales favoritos IPTV**

<p align="center"><img src="media/WhatsApp Image 2026-11-27 at 18.18.04.jpeg" alt="Discover con canales favoritos IPTV" width="920"></p>

**EPG en cuadrícula**

<p align="center"><img src="media/WhatsApp Image 2026-11-27 at 18.11.36.jpeg" alt="EPG en cuadrícula" width="920"></p>

**EPG en columnas**

<p align="center"><img src="media/WhatsApp Image 2026-11-27 at 18.16.02.jpeg" alt="EPG en columnas" width="920"></p>

**Información durante la reproducción**

<p align="center"><img src="media/WhatsApp Image 2026-11-27 at 18.13.20.jpeg" alt="Información durante la reproducción" width="920"></p>

**Ficha ampliada del programa**

<p align="center"><img src="media/WhatsApp Image 2026-11-27 at 18.14.48.jpeg" alt="Ficha ampliada del programa" width="920"></p>

### Agradecimientos

Especial agradecimiento a [**David dobleM**](https://github.com/davidmuma) por su trabajo en el desarrollo y mantenimiento de su EPG, incorporada de forma predeterminada en Plezy Vision.

La aplicación no incluye listas IPTV ni suscripciones: cada usuario debe configurar sus propias fuentes autorizadas.

## Qué es Plezy Vision

Plezy Vision es una personalización de Plezy enfocada en **Plex y la experiencia de televisión**. Incorpora una interfaz adaptada al uso con mando, un diseño renovado de las fichas y opciones adicionales de presentación y reproducción.

> **Compatibilidad probada:** Amazon Fire TV Stick 4K y **Fire TV Stick 4K Max**, utilizando la APK **ARM32 / armeabi-v7a**. No se ha verificado el funcionamiento de esta versión personalizada en todos los modelos de Fire TV, Android TV ni en otras plataformas. Se necesita acceso a un servidor Plex.

## Novedades destacadas

### Ficha de películas

<p align="center"><img src="media/WhatsApp Image 2026-11-23 at 23.20.13.jpeg" alt="Ficha de películas de Plezy Vision en Fire TV" width="920"></p>


- Panel amplio con esquinas redondeadas, fanart integrado y póster destacado.
- Logotipo del título, metadatos, puntuación y sinopsis.
- Insignias visuales de formatos de vídeo y audio cuando están disponibles: **4K UHD, Dolby Vision, HDR10+, Dolby Atmos, Dolby Digital**, entre otras.
- Identificación de audio en español forzado cuando corresponde.
- Controles organizados en tres filas para facilitar la navegación con el mando, sin desplazamiento vertical de botones.

### Ficha de series y episodios

<p align="center"><img src="media/WhatsApp Image 2026-11-23 at 23.21.05.jpeg" alt="Ficha de series y episodios de Plezy Vision" width="920"></p>


- Fanart integrado en el panel de detalles.
- Póster, logotipo, información técnica y sinopsis.
- Selector de temporadas y carrusel horizontal de episodios.
- Información e insignias del episodio seleccionado.
- Vista previa de tráileres conservando su comportamiento de navegación.

### Inicio y exploración

**Pantalla de inicio**

<p align="center"><img src="media/WhatsApp Image 2026-11-23 at 23.17.03.jpeg" alt="Pantalla de inicio de Plezy Vision" width="920"></p>

**Catálogo de películas**

<p align="center"><img src="media/WhatsApp Image 2026-11-23 at 23.18.58.jpeg" alt="Catálogo de películas de Plezy Vision" width="920"></p>


- Presentación con fanart de fondo y logotipos de títulos.
- Secciones configurables **«Todas mis Películas»** y **«Todas mis Series»**.
- Filas de «Seguir viendo» y contenido añadido recientemente.
- Ordenación de catálogos personalizables.
- Fondo ambiental dinámico y opciones de apariencia.

### Tráileres y personalización

<p align="center"><img src="media/WhatsApp Image 2026-11-23 at 23.18.17.jpeg" alt="Ajustes de apariencia de Plezy Vision" width="920"></p>


- Reproducción automática de tráileres de Plex tras un tiempo de espera configurable.
- Opción para activar o silenciar su sonido.
- Continuidad de la sesión del tráiler al entrar y salir de la ficha del mismo título, cuando corresponde.
- Insignias audiovisuales configurables.
- Opciones de imagen destacada, resplandor de selección y personalización de la pantalla de inicio.

## Instalación en Fire TV

1. Descarga el archivo **APK ARM32** de la [última versión publicada](https://github.com/Guatifo-dev/plezy_guatifo/releases/latest).
2. Instálalo en el Fire TV mediante el método de instalación de APK que utilices.
3. Abre **Plezy Vision** e inicia sesión en tu servidor Plex.

**Paquete de la aplicación:** `com.guatifo.plezy`.

Las actualizaciones deben utilizar la misma firma que la versión instalada para conservar la instalación y los ajustes. Si Android informa de un conflicto de firma, no desinstales la aplicación sin comprobar antes la compatibilidad.

## Estado del proyecto

Este repositorio contiene las personalizaciones de **Plezy Vision**. La rama `main` contiene la referencia estable aprobada para esta versión. Los cambios experimentales se prueban antes de incorporarlos a esa referencia.

Las compilaciones y APK se publican en [GitHub Releases](https://github.com/Guatifo-dev/plezy_guatifo/releases).

## Créditos y licencia

Plezy Vision está basado en el proyecto de código abierto [**Plezy** de edde746](https://github.com/edde746/plezy). Agradecimiento a sus autores y colaboradores por el proyecto original.

Plezy Vision es un fork independiente, no una versión oficial de Plezy ni un producto de Plex. Consulta el archivo [LICENSE](LICENSE) para conocer las condiciones de licencia aplicables.
