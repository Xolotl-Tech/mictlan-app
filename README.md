<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="logo/logotipo-fondo-oscuro.svg">
    <img src="logo/logotipo-fondo-claro.svg" width="320" alt="Mictlan">
  </picture>
</h1>

**Your server on your phone, without opening ports to the internet.** · [Español](README.es.md)

Mictlan connects an Android or iOS app to an aaPanel server that has no public
IP. It watches the server and tells you what happened: a service that stopped,
a full disk, an SSH attack, or a bot scanning your sites, and whether that bot
found anything.

![Servers in groups, summary, alerts and charts in the app, with sample data](docs/capturas.png)

> **Beta.** The server program runs as root. It has had an internal review, not
> an external security audit. Try it on a server you can afford to break.

## How it works

    phone ──► Cloudflare Tunnel ──► Mictlan ──► local panel
      └───── end-to-end TLS ───────────┘

- An aaPanel plugin installs a small Go service next to the panel.
- You pair a phone by scanning a QR code. The code works once and expires in
  10 minutes.
- The QR code carries the fingerprint of the server's certificate, and the app
  accepts only that certificate. Cloudflare carries the traffic but cannot read
  it. It does see IP addresses, times and volume.
- Alerts keep working when the panel is down.
- The app asks for Face ID, a fingerprint, face or the phone's passcode when it
  opens and before every change to the server.
- Several servers in one app, in groups by client or project if you want.
- Charts of CPU, memory, disk and network for up to 30 days.
- Docker containers: view, start, stop and restart them, and read their logs.
- A server terminal, off until you allow it in the plugin. It opens as **root**,
  so whoever opens it can do anything on the server. Every time, it asks for Face
  ID, a fingerprint or, if you choose it, the phone's passcode.
- In English, Spanish and Chinese, with a light or dark theme.
- Files of an aaPanel server: view and download them, read-only.
- Copies of your backups in Pixqui Cloud or any Nextcloud, encrypted before they leave the server.
- Each site's traffic for up to 30 days, and the IP addresses it comes from.
- Each site's error log, scheduled tasks, and an alert when an aaPanel backup fails.
- It warns you before a site's SSL certificate expires. If aaPanel got it from
  Let's Encrypt, a button renews it.

## What you need

- A Linux server with systemd and aaPanel. x86_64, or arm64 as an
  experiment: we have not tested it.
- A domain on Cloudflare and a tunnel (`cloudflared`) running on the server.
- Android 7 or later. On iPhone, the file in Releases is unsigned: sign it with
  your own Apple account, with a tool such as Sideloadly or AltStore, or build the
  app with Xcode. With a free account you have to sign it again every 7 days.

## Install

1. Download the plugin zip and the APK from **Releases**. Do not unzip the
   plugin; Safari may do it for you.
2. In aaPanel, open App Store > Third-party Plug-ins > Import plugins.
3. Open Mictlan and follow its four steps. A button turns on aaPanel's API and
   adds 127.0.0.1 to its IP list. The plugin finds your tunnel's address by itself; if the
   route is missing, it offers to add it or tells you how.
4. In the app, add a server, turn on remote access and scan the QR code. You do
   not need to copy the aaPanel API key: Mictlan does not send it to the phone.

On some Samsung phones, **Auto Blocker** stops the APK from being installed. Turn
it off in Settings, Security and privacy, install the app, and turn it back on.

The terminal is optional and opens as **root**. Allow it in the plugin only for
your own phone, and only if both show the same code. You can remove it there at
any time.

To update, import the new plugin zip over the old one and install the new APK
over the old app. Do not uninstall either: you would have to pair again.

To install without aaPanel's plugin, see the [server program](server/README.md). To remove
it, uninstall the plugin in aaPanel, then delete the route in Cloudflare.
Uninstalling does not delete firewall rules that you applied from the app. Your
Claude and Cloudflare keys also stay valid: revoke them where you created them.

## Firewall rules suggested by Claude (optional, experimental)

Not yet tested with real accounts. Read each rule before you apply it.

After a scan, Claude can suggest what to block in Cloudflare. You use your own
Claude API key and Cloudflare token.

- Claude picks from a fixed list. It cannot write rules and has no access to
  Cloudflare.
- Nothing changes until you tap Apply, and you can undo it.
- Claude receives the site name and up to 12 requested paths, without query
  strings or IP addresses. It is called at most 10 times a day.

Without keys, everything else works the same. Mictlan is not affiliated with or
endorsed by Anthropic, aaPanel or Cloudflare.

## Known limits

- **iPhone alerts** are instant only while the app is open. In the background,
  iOS decides when to check, which can take hours.
- **Android alerts** also arrive with the app closed, if you allow notifications
  and unrestricted battery use. Force-stopping the app stops them until you open
  it again. Not tested on many phones.
- Experimental: rules suggested by Claude, ARM servers, and Telegram, Slack and
  WhatsApp alerts.
- Alerts sent to Telegram, Slack or WhatsApp and Claude's suggestions are in
  Spanish only.
- The plugin was tested on aaPanel 6.8, 7.65 and 8.3.
- Every paired phone has the same permissions.
- A server that is switched off cannot send its own alert.

## Development

- `app/`: Android and iOS app (Flutter).
- `server/`: the Go program that runs next to the panel.
- `aapanel-plugin/`: the plugin. `sh aapanel-plugin/construir.sh` builds its zip.

The app, the plugin and the server program share one version number.

Run the tests with `go test ./...` in `server/` and `flutter test` in `app/`.
Each folder has its own README, in Spanish. To help, see
[CONTRIBUTING.md](CONTRIBUTING.md). The keys in `app/test/fixtures`
belong to a made-up certificate for the tests and protect nothing.

## Security

Please report vulnerabilities privately: see [SECURITY.md](SECURITY.md).

## License

[Apache 2.0](LICENSE). Third-party code: [THIRD_PARTY_LICENSES.txt](THIRD_PARTY_LICENSES.txt).
Built by Xolotl Tech with Claude Code.
