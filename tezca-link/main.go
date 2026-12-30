// tezca-link: acceso remoto propio a un panel que vive detrás de un router.
//
//	agent   junto al panel; recibe a la app por un Cloudflare Tunnel o la red local
//	pair    crea un código de un solo uso para enlazar un teléfono
//	devices lista los teléfonos enlazados, o quita uno con -revoke
//	relay   punto de encuentro propio, si algún día no quieres usar Cloudflare
package main

import (
	"context"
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

func main() {
	log.SetFlags(log.LstdFlags | log.Lmsgprefix)
	if len(os.Args) < 2 {
		usage()
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	fs := flag.NewFlagSet(os.Args[1], flag.ExitOnError)
	state := func() *string { return fs.String("state", "/var/lib/tezca-link", "carpeta de estado del agente") }
	relayFlag := func() *string { return fs.String("relay", "", "punto de encuentro, host:puerto") }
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
			cfg := AgentConfig{Store: st, Relay: *relay, RelayKey: key, Target: *target, LAN: *lan, Tunnel: *tunnel}
			if cfg.Alerts, err = OpenAlerts(*dir); err != nil {
				break
			}
			if cfg.Notifier, err = OpenNotifier(*dir); err != nil {
				break
			}
			cfg.Alerts.notify = cfg.Notifier.Notify
			go cfg.Notifier.Run(ctx)
			go RunMonitor(ctx, cfg.Alerts)
			err = RunAgent(ctx, cfg)
		}
	case "pair":
		dir, relay := state(), relayFlag()
		host := fs.String("host", "", "nombre público del túnel, por ejemplo panel.ejemplo.com")
		lanPort := fs.String("lan-port", "7444", "puerto del agente en la red local")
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
			if code, err = st.NewPairing(10 * time.Minute); err == nil {
				q := url.Values{"relay": {*relay}, "id": {st.ID}, "code": {code}}
				for _, ip := range lanAddresses() {
					q.Add("lan", net.JoinHostPort(ip, *lanPort))
				}
				fmt.Printf("Pega este código en la app. Sirve una vez y vence en 10 minutos:\n\ntezca://link?%s\n", q.Encode())
			}
		}
	case "devices":
		dir := state()
		revoke := fs.String("revoke", "", "id del teléfono que pierde el acceso")
		parse(fs)
		var st *Store
		if st, err = OpenStore(*dir); err == nil {
			if *revoke != "" {
				err = st.Revoke(*revoke)
			}
			var list []Device
			if err == nil {
				list, err = st.Devices()
			}
			for _, d := range list {
				fmt.Printf("%s  %s  %s\n", d.ID, d.Added.Format("2006-01-02 15:04"), d.Name)
			}
		}
	default:
		usage()
	}
	if err != nil && ctx.Err() == nil {
		log.Fatal(err)
	}
}

func parse(fs *flag.FlagSet) { _ = fs.Parse(os.Args[2:]) }

func need(v, name string) {
	if v == "" {
		log.Fatalf("falta %s", name)
	}
}

// La clave va en el entorno y no en los argumentos, que cualquiera ve con ps.
func relayKey() []byte {
	k := os.Getenv("TEZCA_RELAY_KEY")
	if len(k) < 32 {
		log.Fatal("define TEZCA_RELAY_KEY con al menos 32 caracteres (openssl rand -hex 32)")
	}
	return []byte(k)
}

func usage() {
	fmt.Fprintln(os.Stderr, "uso: tezca-link relay|agent|pair|devices [opciones]")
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
