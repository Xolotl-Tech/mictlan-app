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

Necesita systemd y un procesador x86_64 o arm64. El servidor necesita además
cloudflared con un túnel: el plugin explica qué ruta agregar y comprueba que
funcione, pero no la crea.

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

- La versión del plugin está en `mictlan/info.json`; la del programa, en la
  constante `version` de `main.go`. Hay que subirla para que el plugin
  reemplace el programa ya instalado.
- Los métodos de `mictlan_main` se pueden llamar por HTTP: todos deben llevar
  `@admin_only`.
- `terceros/` tiene qrcode-generator 2.0.4 (licencia MIT), que dibuja el QR en
  el navegador. El código de enlace no sale del panel.
