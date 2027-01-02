package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"net/http/httputil"
	"net/url"
	"strings"
	"sync"
	"time"
)

type AgentConfig struct {
	Store    *Store
	Relay    string
	RelayKey []byte
	Target   string
	LAN      string
	Tunnel   string // dirección local a la que apunta cloudflared
	Panel    aaPanel
	Source   string // desde dónde se le habla a aaPanel; ver openSource
	Alerts   *Alerts
	Notifier *Notifier
	Rules    *Rules
	History  *History
	Backups  *Backups
}

const deviceHeader = "X-Mictlan-Device"

func RunAgent(ctx context.Context, cfg AgentConfig) error {
	handler, err := newHandler(cfg)
	if err != nil {
		return err
	}
	remote := &connListener{conns: make(chan net.Conn), done: make(chan struct{})}
	g := newGate()
	go g.watch(ctx, cfg.Store, revokeEvery)
	srv := &http.Server{
		Handler:           handler,
		ConnContext:       connContext,
		ReadHeaderTimeout: handshakeTimeout,
		IdleTimeout:       idleTimeout / 2,
		// HTTP/1.1 basta y es lo que habla la app.
		TLSNextProto: map[string]func(*http.Server, *tls.Conn, http.Handler){},
	}
	tlsConf := &tls.Config{Certificates: []tls.Certificate{cfg.Store.Cert}, MinVersion: tls.VersionTLS13}
	stop := context.AfterFunc(ctx, func() { srv.Close() })
	defer stop()

	if cfg.LAN != "" {
		ln, err := net.Listen("tcp", cfg.LAN)
		if err != nil {
			return err
		}
		log.Printf("red local: %s", ln.Addr())
		go srv.Serve(tls.NewListener(lanListener{ln, g}, tlsConf))
	}
	if cfg.Tunnel != "" {
		if err := serveTunnel(ctx, cfg.Tunnel, remote, g); err != nil {
			return err
		}
	}
	go srv.Serve(tls.NewListener(remote, tlsConf))
	if cfg.Relay == "" {
		<-ctx.Done()
		return ctx.Err()
	}

	wait := time.Second
	for ctx.Err() == nil {
		start := time.Now()
		err := keepRegistered(ctx, cfg, remote, g)
		if ctx.Err() != nil {
			break
		}
		if time.Since(start) > time.Minute {
			wait = time.Second
		}
		log.Printf("punto de encuentro: %v; reintento en %s", err, wait)
		select {
		case <-ctx.Done():
		case <-time.After(wait):
		}
		wait = min(wait*2, time.Minute)
	}
	return ctx.Err()
}

func keepRegistered(ctx context.Context, cfg AgentConfig, out *connListener, g *gate) error {
	d := net.Dialer{Timeout: handshakeTimeout}
	c, err := d.DialContext(ctx, "tcp", cfg.Relay)
	if err != nil {
		return err
	}
	defer c.Close()
	stop := context.AfterFunc(ctx, func() { c.Close() })
	defer stop()

	if err := writeLine(c, "REG", b64.EncodeToString(cfg.Store.Cert.Certificate[0])); err != nil {
		return err
	}
	line, err := readLine(c, handshakeTimeout)
	if err != nil {
		return err
	}
	nonce, ok := strings.CutPrefix(line, "NONCE ")
	if !ok {
		return fmt.Errorf("respuesta inesperada %q", line)
	}
	digest := sha256.Sum256(registerMessage(nonce))
	sig, err := ecdsa.SignASN1(rand.Reader, cfg.Store.Cert.PrivateKey.(*ecdsa.PrivateKey), digest[:])
	if err != nil {
		return err
	}
	mac := registerMAC(cfg.RelayKey, cfg.Store.ID, nonce)
	if err := writeLine(c, "AUTH", b64.EncodeToString(sig), b64.EncodeToString(mac)); err != nil {
		return err
	}
	if line, err = readLine(c, handshakeTimeout); err != nil {
		return err
	}
	if line != "OK" {
		return fmt.Errorf("registro rechazado (%s): revisa MICTLAN_RELAY_KEY", line)
	}
	log.Printf("registrado en %s como %.8s", cfg.Relay, cfg.Store.ID)

	for {
		line, err := readLine(c, controlTimeout)
		if err != nil {
			return err
		}
		if token, ok := strings.CutPrefix(line, "OPEN "); ok {
			go acceptRemote(ctx, cfg.Relay, token, out, g)
		} else if line == "PING" {
			if err := writeLine(c, "PONG"); err != nil {
				return err
			}
		}
	}
}

func acceptRemote(ctx context.Context, relay, token string, out *connListener, g *gate) {
	leave, ok := g.enter("")
	if !ok {
		return
	}
	d := net.Dialer{Timeout: handshakeTimeout}
	c, err := d.DialContext(ctx, "tcp", relay)
	if err != nil {
		leave()
		return
	}
	gc := g.wrap(c, leave)
	if writeLine(c, "ACCEPT", token) == nil {
		if line, err := readLine(c, handshakeTimeout); err == nil && line == "OK" {
			select {
			case out.conns <- gc:
				return
			case <-out.done:
			}
		}
	}
	gc.Close()
}

// connListener entrega a http.Server las conexiones que llegan por el punto
// de encuentro, como si alguien se hubiera conectado a un puerto local.
type connListener struct {
	conns chan net.Conn
	done  chan struct{}
	once  sync.Once
}

func (l *connListener) Accept() (net.Conn, error) {
	select {
	case c := <-l.conns:
		return c, nil
	case <-l.done:
		return nil, net.ErrClosed
	}
}
func (l *connListener) Close() error   { l.once.Do(func() { close(l.done) }); return nil }
func (l *connListener) Addr() net.Addr { return &net.TCPAddr{} }

func newHandler(cfg AgentConfig) (http.Handler, error) {
	st, target := cfg.Store, cfg.Target
	u, err := url.Parse(target)
	if err != nil || u.Host == "" || (u.Scheme != "http" && u.Scheme != "https") {
		return nil, fmt.Errorf("-target no es una dirección válida: %q", target)
	}
	ip := net.ParseIP(u.Hostname())
	transport := newPanelTransport(cfg.Panel, cfg.Source, u.Hostname() == "localhost" || ip != nil && ip.IsLoopback())
	proxy := &httputil.ReverseProxy{
		Transport: transport,
		Rewrite: func(p *httputil.ProxyRequest) {
			p.SetURL(u)
			p.Out.Header.Del(deviceHeader)
			p.Out.Header.Del("X-Real-Ip")
		},
		ErrorHandler: func(w http.ResponseWriter, r *http.Request, err error) {
			log.Printf("panel local: %v", err)
			linkError(w, http.StatusBadGateway, "panel-offline")
		},
	}
	mux := http.NewServeMux()
	mux.HandleFunc("POST /_mictlan/pair", func(w http.ResponseWriter, r *http.Request) {
		var in struct{ Code, Name string }
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&in) != nil {
			linkError(w, http.StatusBadRequest, "bad-request")
			return
		}
		name := []rune(strings.Join(strings.Fields(in.Name), " "))
		token, err := st.Pair(in.Code, string(name[:min(len(name), 40)]))
		if errors.Is(err, errBadCode) {
			linkError(w, http.StatusForbidden, "bad-code")
			return
		}
		if err != nil {
			log.Printf("enlazar: %v", err)
			linkError(w, http.StatusInternalServerError, "error")
			return
		}
		log.Printf("teléfono enlazado")
		w.Header().Set("Content-Type", "application/json")
		out := map[string]string{"token": token}
		if cfg.Panel.serves(u) {
			out["panel"] = "aapanel" // no hace falta pedir la clave: ver signed
		}
		_ = json.NewEncoder(w).Encode(out)
	})
	paired := func(h http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			token := r.Header.Get(deviceHeader)
			if !st.Authorized(token) {
				w.Header().Set("Connection", "close")
				linkError(w, http.StatusForbidden, "unpaired")
				return
			}
			admit(r, token)
			h.ServeHTTP(w, r)
		})
	}
	mux.Handle("POST /_mictlan/forget", paired(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var in struct{ Token string }
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&in) != nil || in.Token == r.Header.Get(deviceHeader) {
			linkError(w, http.StatusBadRequest, "bad-request")
			return
		}
		if err := st.Forget(in.Token); err != nil {
			log.Printf("olvidar: %v", err)
			linkError(w, http.StatusInternalServerError, "error")
		}
	})))
	if cfg.Alerts != nil {
		mux.Handle("/_mictlan/alerts/", paired(alertsHandler(cfg.Alerts, cfg.Notifier, cfg.Rules)))
	}
	mux.Handle("/_mictlan/ssl/", paired(newRenewer(cfg.Panel, u, transport, cfg.Alerts).handler()))
	if cfg.History != nil {
		mux.Handle("/_mictlan/metrics/", paired(cfg.History.handler()))
	}
	mux.Handle("/_mictlan/tasks/", paired(tasksHandler(aaPanelDir, cronDir)))
	mux.Handle("/_mictlan/errors/", paired(siteLogsHandler("/")))
	mux.Handle("/_mictlan/tech/", paired(siteTechHandler("/")))
	mux.Handle("/_mictlan/traffic/", paired(trafficHandler("/")))
	mux.Handle("/_mictlan/docker/", paired(newDocker("/var/run/docker.sock").handler()))
	if cfg.Backups != nil {
		mux.Handle("/_mictlan/backups/", paired(cfg.Backups.handler()))
	}
	// Con aaPanel el teléfono ya puede leer todo por su API. Con Tezcapanel no:
	// ahí enlazarse no debe dar más de lo que da el panel.
	files := filesHandler(st.dir)
	mux.Handle("/_mictlan/files/", paired(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !cfg.Panel.serves(u) {
			jsonError(w, http.StatusForbidden, "Por ahora los archivos solo se ven en servidores con aaPanel.")
			return
		}
		files.ServeHTTP(w, r)
	})))
	mux.Handle("/_mictlan/terminal/", paired(newTerminals(st, cfg.Alerts).handler()))
	forward := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		// Al empezar a responder, el servidor de Go cierra lo que se está
		// recibiendo. Si el panel contesta en cuanto llega el último byte, el
		// proxy lo toma por un error y corta la respuesta a la mitad.
		_ = http.NewResponseController(w).EnableFullDuplex()
		proxy.ServeHTTP(w, r)
	})
	mux.Handle("/", paired(signed(cfg.Panel, u, forward)))
	return oldNames(mux), nil
}

// La cabecera distingue un error del enlace de uno del panel.
func linkError(w http.ResponseWriter, status int, reason string) {
	w.Header().Set("X-Mictlan-Link", reason)
	w.Header().Set("X-Tezca-Link", reason) // ver oldNames
	http.Error(w, reason, status)
}
