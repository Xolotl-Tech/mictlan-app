# Mictlan

- `app/`: app de iOS y Android (Flutter) para administrar aaPanel y Tezcapanel.
- `server/`: programa (Go) que corre junto al panel y da el acceso remoto.
- `aapanel-plugin/`: plugin Mictlan, que instala el programa desde aaPanel con un QR.

Binarios para el instalador, desde `server/`:

    for a in amd64 arm64; do CGO_ENABLED=0 GOOS=linux GOARCH=$a go build -trimpath -ldflags='-s -w' -o dist/mictlan-linux-$a . ; done

Las claves de `app/test/fixtures` son de un certificado inventado para las
pruebas; no protegen nada.
