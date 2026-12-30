# Tezcpanel

- `tezcpanel/`: app de iOS y Android (Flutter) para administrar aaPanel y Tezcapanel.
- `tezca-link/`: programa (Go) que corre junto al panel y da el acceso remoto.
- `aapanel-plugin/`: plugin Mictlan, que instala tezca-link desde aaPanel con un QR.

Binarios de tezca-link para el instalador, desde `tezca-link/`:

    for a in amd64 arm64; do CGO_ENABLED=0 GOOS=linux GOARCH=$a go build -trimpath -ldflags='-s -w' -o dist/tezca-link-linux-$a . ; done

Las claves de `tezcpanel/test/fixtures` son de un certificado inventado para las
pruebas; no protegen nada.
