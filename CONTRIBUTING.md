# Contributing

You can write in English or Spanish. Most code comments are in Spanish.

- **Security problems:** never in a public issue. See [SECURITY.md](SECURITY.md).
- **Bugs:** open an issue with the versions of Mictlan, aaPanel and your phone's
  system. Remove domains, IP addresses, keys and pairing codes first.
- **Changes:** for anything large, open an issue before you write the code.

Before a pull request, run what applies to your change:

    cd server && go vet ./... && go test ./...
    cd app && flutter analyze && flutter test
    cd aapanel-plugin && python3 -m unittest test_plugin    # needs PyYAML

- Text in the app is written in Spanish inside `tr()`, and translated in
  `app/lib/l10n_en.dart` and `app/lib/l10n_zh.dart`.
- The plugin must run on Python 3.7, and every method of `mictlan_main` needs
  `@admin_only`.
- Contributions are under the [Apache 2.0](LICENSE) license.

---

# Cómo ayudar

Puedes escribir en español. Los problemas de seguridad no van en un issue
público: consulta [SECURITY.md](SECURITY.md). Para reportar un error, incluye las
versiones de Mictlan, de aaPanel y del sistema de tu teléfono, y quita antes
dominios, direcciones IP, claves y códigos de enlace. Si el cambio es grande, abre
primero un issue. Antes de mandar un pull request, corre las pruebas de arriba.
