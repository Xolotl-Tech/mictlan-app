// mictlan: acceso remoto propio a un panel que vive detrás de un router.
//
//	agent   junto al panel; recibe a la app por un Cloudflare Tunnel o la red local
//	pair    crea un código de un solo uso para enlazar un teléfono
//	devices lista los teléfonos enlazados, o quita uno con -revoke
//	terminal permite o quita la terminal a un teléfono
//	check   comprueba que el túnel llega hasta este servidor
//	version dice qué versión es
//	relay   punto de encuentro propio, si algún día no quieres usar Cloudflare
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

// Se compara con la del plugin para saber si hay que actualizar.
const version = "2.4.2"

func main() {
	log.SetFlags(log.LstdFlags | log.Lmsgprefix)
	if len(os.Args) < 2 {
		usage()
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	fs := flag.NewFlagSet(os.Args[1], flag.ExitOnError)
	state := func() *string { return fs.String("state", "/var/lib/mictlan", "carpeta de estado del agente") }
	relayFlag := func() *string { return fs.String("relay", "", "punto de encuentro, host:puerto") }
	jsonFlag := func() *bool { return fs.Bool("json", false, "responde en JSON, para el plugin del panel") }
	var err error
	switch os.Args[1] {
	case "relay":
		listen := fs.String("listen", ":7443", "dirección donde escuchar")
		parse(fs)
		var ln net.Listener
		if ln, err = net.Listen("tcp", *listen); err == nil {
			log.Printf("punto de encuentro en %s", ln.Addr())
			err = NewRelay(relayKey()).Serve(ctx, ln)
		}
	case "agent":
		dir, relay := state(), relayFlag()
		target := fs.String("target", "http://127.0.0.1:8080", "panel local")
		lan := fs.String("lan", ":7444", "puerto para la red local; vacío lo apaga")
		tunnel := fs.String("tunnel", "127.0.0.1:7445", "dirección para cloudflared; vacío lo apaga")
		parse(fs)
		var key []byte
		if *relay != "" {
			key = relayKey()
		}
		var st *Store
		if st, err = OpenStore(*dir); err == nil {
			cfg := AgentConfig{Store: st, Relay: *relay, RelayKey: key, Target: *target, LAN: *lan, Tunnel: *tunnel, Panel: "/www/server/panel", Source: openSource(*dir)}
			if cfg.Alerts, err = OpenAlerts(*dir); err != nil {
				break
			}
			if cfg.Notifier, err = OpenNotifier(*dir); err != nil {
				break
			}
			cfg.Alerts.notify = cfg.Notifier.Notify
			go cfg.Notifier.Run(ctx)
			if cfg.Rules, err = OpenRules(*dir, cfg.Alerts); err != nil {
				break
			}
			go cfg.Rules.Run(ctx)
			if cfg.Backups, err = OpenBackups(*dir, cfg.Alerts, backupRoot(aaPanelDir)); err != nil {
				break
			}
			go cfg.Backups.Run(ctx)
			cfg.History = OpenHistory(*dir)
			measured := make(chan struct{})
			go func() { cfg.History.Run(ctx); close(measured) }()
			go RunMonitor(ctx, cfg.Alerts, cfg.Rules.Scanned)
			err = RunAgent(ctx, cfg)
			if ctx.Err() != nil {
				<-measured // guarda el historial antes de salir
			}
		}
	case "pair":
		dir, relay := state(), relayFlag()
		host := fs.String("host", "", "nombre público del túnel, por ejemplo panel.ejemplo.com")
		lanPort := fs.String("lan-port", "7444", "puerto del agente en la red local; vacío si está apagado")
		asJSON := jsonFlag()
		parse(fs)
		if *host != "" {
			if strings.ContainsAny(*host, ":/ ") {
				log.Fatal("-host lleva solo el nombre, sin https:// ni puerto")
			}
			*relay = "wss://" + *host
		}
		need(*relay, "-host")
		var st *Store
		if st, err = OpenStore(*dir); err == nil {
			var code string
			if code, err = st.NewPairing(pairingTTL); err == nil {
				q := url.Values{"relay": {*relay}, "id": {st.ID}, "code": {code}}
				if *lanPort != "" {
					for _, ip := range lanAddresses() {
						q.Add("lan", net.JoinHostPort(ip, *lanPort))
					}
				}
				link := "mictlan://link?" + q.Encode()
				if *asJSON {
					printJSON(map[string]any{"link": link, "seconds": int(pairingTTL.Seconds())})
					break
				}
				fmt.Printf("Pega este código en la app. Sirve una vez y vence en 10 minutos:\n\n%s\n", link)
			}
		}
	case "devices":
		dir := state()
		revoke := fs.String("revoke", "", "id del teléfono que pierde el acceso")
		asJSON := jsonFlag()
		parse(fs)
		var st *Store
		if st, err = OpenStore(*dir); err == nil {
			if *revoke != "" {
				err = st.Revoke(*revoke)
			}
			if err == nil {
				err = printDevices(st, *asJSON)
			}
		}
	case "terminal":
		dir := state()
		allow := fs.String("allow", "", "id del teléfono que podrá abrir la terminal")
		code := fs.String("code", "", "código que enseña ese teléfono")
		deny := fs.String("deny", "", "id del teléfono que ya no podrá")
		asJSON := jsonFlag()
		parse(fs)
		var st *Store
		if st, err = OpenStore(*dir); err == nil {
			if *allow != "" {
				need(*code, "-code")
				err = st.AllowTerminal(*allow, strings.ToUpper(*code))
			} else if *deny != "" {
				err = st.DenyTerminal(*deny)
			}
			if err == nil {
				err = printDevices(st, *asJSON)
			}
		}
	case "check":
		dir := state()
		host := fs.String("host", "", "nombre público del túnel")
		asJSON := jsonFlag()
		parse(fs)
		need(*host, "-host")
		var st *Store
		if st, err = OpenStore(*dir); err == nil {
			reason, status := CheckTunnel(ctx, "wss://"+*host, st.ID)
			if *asJSON {
				printJSON(map[string]any{"ok": reason == "", "reason": reason, "status": status})
			} else if reason == "" {
				fmt.Println("El túnel llega a este servidor.")
			} else {
				err = fmt.Errorf("el túnel no funciona: %s (%d)", reason, status)
			}
		}
	case "version":
		fmt.Println(version)
	default:
		usage()
	}
	if err != nil && ctx.Err() == nil {
		log.Fatal(err)
	}
}

const pairingTTL = 10 * time.Minute

func printDevices(st *Store, asJSON bool) error {
	list, err := st.Devices()
	if err != nil {
		return err
	}
	if asJSON {
		out := []map[string]any{} // sin la huella del token
		for _, d := range list {
			out = append(out, map[string]any{"id": d.ID, "name": d.Name, "added": d.Added.Unix(),
				"terminal": d.Terminal != "", "terminal_passcode": d.TerminalPasscode,
				"ask": keyCode(d.Ask), "ask_passcode": d.AskPasscode})
		}
		printJSON(out)
		return nil
	}
	for _, d := range list {
		terminal := ""
		if d.Terminal != "" {
			terminal = "  con terminal"
			if d.TerminalPasscode {
				terminal += " (la abre con el código del teléfono)"
			}
		}
		if d.Ask != "" {
			terminal += "  pide la terminal, código " + keyCode(d.Ask)
			if d.AskPasscode {
				terminal += " (la abrirá con el código del teléfono, no con rostro o huella)"
			}
		}
		fmt.Printf("%s  %s  %s%s\n", d.ID, d.Added.Format("2006-01-02 15:04"), d.Name, terminal)
	}
	return nil
}

func printJSON(v any) { _ = json.NewEncoder(os.Stdout).Encode(v) }

func parse(fs *flag.FlagSet) { _ = fs.Parse(os.Args[2:]) }

func need(v, name string) {
	if v == "" {
		log.Fatalf("falta %s", name)
	}
}

// La clave va en el entorno y no en los argumentos, que cualquiera ve con ps.
func relayKey() []byte {
	k := os.Getenv("MICTLAN_RELAY_KEY")
	if len(k) < 32 {
		log.Fatal("define MICTLAN_RELAY_KEY con al menos 32 caracteres (openssl rand -hex 32)")
	}
	return []byte(k)
}

func usage() {
	fmt.Fprintln(os.Stderr, "uso: mictlan relay|agent|pair|devices|terminal|check|version [opciones]")
	os.Exit(2)
}

func lanAddresses() (out []string) {
	addrs, _ := net.InterfaceAddrs()
	for _, a := range addrs {
		if n, ok := a.(*net.IPNet); ok && n.IP.To4() != nil && n.IP.IsPrivate() && len(out) < 4 {
			out = append(out, n.IP.String())
		}
	}
	return out
}
