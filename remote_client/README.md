# PlezyVision Remote

**Gestiona Plezy Vision desde tu móvil Android.**

PlezyVision Remote es una aplicación independiente que se conecta al servidor de Plezy Vision en el Fire TV. Permite consultar los canales, favoritos y la guía EPG, programar, cancelar y gestionar grabaciones sin necesidad de usar el mando del televisor. También permite reproducir canales directamente en el móvil y utilizar un modo autónomo con el catálogo previamente sincronizado.

## Instalación y emparejamiento

1. Instala **Plezy Vision 2.2.0** en el Fire TV y **PlezyVision Remote 1.0.0** en el móvil Android. Ambos APK se encuentran en [GitHub Releases](https://github.com/Guatifo-dev/plezy_guatifo/releases).
2. Conecta el Fire TV y el móvil a la misma red local de confianza (el Fire TV puede estar conectado por Ethernet).
3. En el Fire TV, abre **TV en vivo → Ajustes IPTV → PlezyVision Remote**.
4. Selecciona **Activar Remote**. Si ya estaba activado, puedes usar **Actualizar catálogo e iniciar**. Espera a que aparezca «Servidor activo».
5. En ese mismo menú, selecciona **Mostrar QR**.
6. Abre PlezyVision Remote en el móvil, pulsa **Escanear QR**, concede permiso de cámara y escanea el código que aparece en el televisor. La aplicación iniciará la conexión y sincronizará el catálogo.
7. Si prefieres conectar manualmente, introduce la dirección del Fire TV y la clave que muestra el menú Remote, y pulsa **Conectar**. El servidor utiliza el puerto 8766.

El emparejamiento queda guardado y el servidor puede iniciarse automáticamente. Las grabaciones programadas se ejecutan en el Fire TV, no en el móvil.

## Acceso fuera de casa

Para conectar al servidor desde fuera de tu red local, utiliza una VPN de confianza hacia tu red doméstica. No expongas directamente el puerto 8766 a Internet. El modo autónomo permite consultar el catálogo sincronizado y reproducir las fuentes disponibles desde el móvil sin conexión al servidor, según la accesibilidad de las fuentes.

No incluye listas IPTV ni suscripciones. Utiliza únicamente fuentes autorizadas.

[Volver a Plezy Vision](../README.md) · [Descargas](https://github.com/Guatifo-dev/plezy_guatifo/releases)
