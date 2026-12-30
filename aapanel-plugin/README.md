# Plugin Mictlan para aaPanel

Instala y administra [el programa del servidor](../server/README.md) desde aaPanel, sin
terminal: servicio, dirección del túnel, QR para enlazar y teléfonos enlazados.

El programa sigue siendo un servicio aparte de systemd: las alertas no dependen
de que el panel funcione.

## Instalar

1. App Store > Third-party Plug-ins > Import plugins, y elige
   `mictlan-VERSION.zip` sin descomprimir. (Safari descomprime solo lo que baja:
   desactiva "Abrir archivos seguros al descargarlos" o usa otro navegador.)
2. Abre Mictlan con Setting y sigue los cuatro pasos.

Para actualizar, importa el zip nuevo encima. Los teléfonos se conservan.

Necesita systemd y un procesador x86_64 o arm64, y un túnel de Cloudflare.

## Qué cambia en el servidor, y solo si lo pides

- **Encender la API**: agrega 127.0.0.1 a las IP permitidas y conserva las demás.
  Si la API estaba apagada crea una clave nueva; si estaba encendida, conserva la
  que hay.
- **Agregar la ruta**: aparece si el túnel usa un archivo de este servidor y
  todavía no lleva a Mictlan. Pone la ruta `/_mictlan/tunnel` en una dirección que
  ya tengas, valida el archivo con cloudflared, guarda una copia y reinicia
  cloudflared, así que los sitios del túnel se cortan unos segundos. Si la ruta no
  funciona, deja el archivo como estaba. No se ofrece si el archivo tiene cambios
  sin aplicar.

Si el túnel se administra desde Cloudflare, la dirección también se detecta sola,
pero la ruta se agrega allá: el plugin dice cómo.

## Si el programa ya estaba instalado

El plugin lo adopta: actualiza el programa si el suyo es más nuevo y conserva
la identidad, los teléfonos y la configuración. Si apunta a otro panel, lo
avisa y no lo cambia hasta que lo pidas.

## Desinstalar

- Si lo puso el plugin, se borra todo: servicio, programa, accesos y
  ajustes de alertas. La ruta de Cloudflare se quita en Cloudflare.
- Si ya estaba, se queda funcionando.

## Quién puede enlazar teléfonos

Solo un administrador con sesión en el navegador. Se rechazan la clave de API,
los usuarios limitados, las entradas temporales y las peticiones que no salen
de la página del plugin. El código sirve una vez y vence en 10 minutos. Crear
un código y quitar un teléfono quedan en el registro del panel.

## Desarrollo

    sh construir.sh            # deja salida/mictlan-VERSION.zip; necesita Go
    python3 -m unittest test_plugin   # necesita PyYAML

- La versión del plugin está en `mictlan/info.json`; la del programa, en la
  constante `version` de `main.go`. Hay que subirla para que el plugin
  reemplace el programa ya instalado.
- Los métodos de `mictlan_main` se pueden llamar por HTTP: todos deben llevar
  `@admin_only`.
- `terceros/` tiene qrcode-generator 2.0.4 (licencia MIT), que dibuja el QR en
  el navegador. El código de enlace no sale del panel.
