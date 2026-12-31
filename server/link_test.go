package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
)

var testKey = []byte("0123456789abcdef0123456789abcdef")

func startRelay(t *testing.T) (*Relay, string) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	r := NewRelay(testKey)
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	go r.Serve(ctx, ln)
	return r, ln.Addr().String()
}

func startAgent(t *testing.T, relay string, key []byte, target string) *Store {
	t.Helper()
	st, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	go RunAgent(ctx, AgentConfig{Store: st, Relay: relay, RelayKey: key, Target: target})
	return st
}

func dialRelay(relay, id string) (net.Conn, error) {
	c, err := net.Dial("tcp", relay)
	if err != nil {
		return nil, err
	}
	if err := writeLine(c, "DIAL", id); err != nil {
		return nil, err
	}
	line, err := readLine(c, handshakeTimeout)
	if err == nil && line != "OK" {
		err = errors.New(line)
	}
	if err != nil {
		c.Close()
		return nil, err
	}
	return c, nil
}

// phone se comporta como la app: entra por el relay y exige la huella.
func phone(relay, id string) *http.Client {
	return phoneVia(id, func(context.Context) (net.Conn, error) { return dialRelay(relay, id) })
}

func phoneVia(id string, dial func(context.Context) (net.Conn, error)) *http.Client {
	return &http.Client{Timeout: 5 * time.Second, Transport: &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			c, err := dial(ctx)
			if err != nil {
				return nil, err
			}
			tc := tls.Client(c, &tls.Config{InsecureSkipVerify: true, VerifyConnection: func(s tls.ConnectionState) error {
				if fingerprint(s.PeerCertificates[0].Raw) != id {
					return errors.New("huella distinta")
				}
				return nil
			}})
			return tc, tc.Handshake()
		},
	}}
}

func waitOnline(t *testing.T, r *Relay, id string) {
	t.Helper()
	for range 200 {
		r.mu.Lock()
		ok := r.agents[id] != nil
		r.mu.Unlock()
		if ok {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("el agente no se registró")
}

func do(t *testing.T, c *http.Client, method, path, token, body string) (*http.Response, string) {
	t.Helper()
	req, _ := http.NewRequest(method, "http://link"+path, strings.NewReader(body))
	req.Header.Set(deviceHeader, token)
	res, err := c.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	b, _ := io.ReadAll(res.Body)
	return res, string(b)
}

func TestEndToEnd(t *testing.T) {
	endToEnd(t, func(t *testing.T, panel string) (*Store, func() *http.Client) {
		r, relay := startRelay(t)
		st := startAgent(t, relay, testKey, panel)
		waitOnline(t, r, st.ID)
		return st, func() *http.Client { return phone(relay, st.ID) }
	})
}

func startTunnel(t *testing.T, panel string) (*Store, string) {
	t.Helper()
	st, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := ln.Addr().String()
	ln.Close()
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	go RunAgent(ctx, AgentConfig{Store: st, Target: panel, Tunnel: addr})
	for range 200 {
		if c, err := net.Dial("tcp", addr); err == nil {
			c.Close()
			return st, addr
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("el agente no abrió el túnel")
	return nil, ""
}

func TestEndToEndTunnel(t *testing.T) {
	endToEnd(t, func(t *testing.T, panel string) (*Store, func() *http.Client) {
		st, addr := startTunnel(t, panel)
		return st, func() *http.Client {
			return phoneVia(st.ID, func(ctx context.Context) (net.Conn, error) {
				ws, _, err := websocket.Dial(ctx, "ws://"+addr+tunnelPath, nil)
				if err != nil {
					return nil, err
				}
				a, b := net.Pipe()
				go splice(b, websocket.NetConn(context.Background(), ws, websocket.MessageBinary))
				return a, nil
			})
		}
	})
}

// Quien abra la dirección pública en un navegador no debe llegar al panel.
func TestTunnelHidesPanel(t *testing.T) {
	panel := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		t.Error("una petición sin enlazar llegó al panel")
	}))
	defer panel.Close()
	_, addr := startTunnel(t, panel.URL)
	for _, path := range []string{"/", "/login", "/_mictlan/pair", tunnelPath, "/_mictlan/../login"} {
		res, err := http.Get("http://" + addr + path)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if res.StatusCode < 400 {
			t.Errorf("%s respondió %d", path, res.StatusCode)
		}
	}
}

func endToEnd(t *testing.T, start func(*testing.T, string) (*Store, func() *http.Client)) {
	big := strings.Repeat("x", 3<<20)
	panel := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get(deviceHeader) != "" {
			t.Error("el token del teléfono llegó al panel")
		}
		b, _ := io.ReadAll(r.Body)
		w.Write(b)
	}))
	defer panel.Close()
	st, connect := start(t, panel.URL)
	c := connect()

	if res, _ := do(t, c, "GET", "/", "", ""); res.StatusCode != 403 || res.Header.Get("X-Mictlan-Link") != "unpaired" {
		t.Fatalf("sin enlazar: %d", res.StatusCode)
	}
	code, err := st.NewPairing(time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	pair := `{"code":"` + code + `","name":"iPhone"}`
	res, body := do(t, c, "POST", "/_mictlan/pair", "", pair)
	if res.StatusCode != 200 {
		t.Fatalf("enlazar: %d %s", res.StatusCode, body)
	}
	token := strings.Split(body, `"`)[3]
	if res, _ := do(t, c, "POST", "/_mictlan/pair", "", pair); res.StatusCode != 403 {
		t.Fatal("el código sirvió dos veces")
	}

	var wg sync.WaitGroup
	for range 12 {
		wg.Go(func() {
			if _, got := do(t, connect(), "POST", "/eco", token, big); got != big {
				t.Errorf("llegaron %d bytes de %d", len(got), len(big))
			}
		})
	}
	wg.Wait()

	list, _ := st.Devices()
	if err := st.Revoke(list[0].ID); err != nil {
		t.Fatal(err)
	}
	if res, _ := do(t, c, "GET", "/", token, ""); res.StatusCode != 403 {
		t.Fatal("un teléfono revocado siguió entrando")
	}
	panel.Close()
}

func TestPairingExpires(t *testing.T) {
	st, _ := OpenStore(t.TempDir())
	code, _ := st.NewPairing(-time.Second)
	if _, err := st.Pair(code, ""); err != errBadCode {
		t.Fatal(err)
	}
	code, _ = st.NewPairing(time.Minute)
	if _, err := st.Pair("otro", ""); err != errBadCode {
		t.Fatal(err)
	}
	var ok int
	var mu sync.Mutex
	var wg sync.WaitGroup
	for range 20 {
		wg.Go(func() {
			if _, err := st.Pair(code, ""); err == nil {
				mu.Lock()
				ok++
				mu.Unlock()
			}
		})
	}
	wg.Wait()
	if ok != 1 {
		t.Fatalf("el código se canjeó %d veces", ok)
	}
}

func TestRelayRejectsStrangers(t *testing.T) {
	r, relay := startRelay(t)
	// Otra clave de relay: no puede registrarse.
	st := startAgent(t, relay, bytes.Repeat([]byte("z"), 32), "http://127.0.0.1:1")
	time.Sleep(300 * time.Millisecond)
	if _, err := dialRelay(relay, st.ID); err == nil || !strings.Contains(err.Error(), "offline") {
		t.Fatalf("esperaba offline: %v", err)
	}
	// Suplantar a otro: su certificado es público, su clave no.
	victim, _ := OpenStore(t.TempDir())
	thief, _ := OpenStore(t.TempDir())
	fake := thief.Cert
	fake.Certificate = victim.Cert.Certificate
	err := keepRegistered(context.Background(), AgentConfig{
		Store: &Store{ID: victim.ID, Cert: fake}, Relay: relay, RelayKey: testKey,
	}, nil, newGate())
	if err == nil || !strings.Contains(err.Error(), "denied") {
		t.Fatalf("suplantación aceptada: %v", err)
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if len(r.agents) != 0 {
		t.Fatal("quedó registrado un extraño")
	}
}

// Un punto de encuentro malicioso no puede hacerse pasar por el servidor.
func TestMaliciousRelayIsDetected(t *testing.T) {
	real, _ := OpenStore(t.TempDir())
	evil, _ := OpenStore(t.TempDir())
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	defer ln.Close()
	go func() {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		readLine(c, time.Second)
		writeLine(c, "OK")
		tls.Server(c, &tls.Config{Certificates: []tls.Certificate{evil.Cert}}).Handshake()
	}()
	_, err := phone(ln.Addr().String(), real.ID).Get("http://link/")
	if err == nil || !strings.Contains(err.Error(), "huella") {
		t.Fatalf("no lo detectó: %v", err)
	}
}

func TestAgentReconnects(t *testing.T) {
	r, relay := startRelay(t)
	st := startAgent(t, relay, testKey, "http://127.0.0.1:1")
	waitOnline(t, r, st.ID)
	r.mu.Lock()
	r.agents[st.ID].conn.Close()
	delete(r.agents, st.ID)
	r.mu.Unlock()
	waitOnline(t, r, st.ID)
}

func TestRelayReleasesEverything(t *testing.T) {
	r, relay := startRelay(t)
	st := startAgent(t, relay, testKey, "http://127.0.0.1:1")
	waitOnline(t, r, st.ID)
	for range 100 {
		c, err := dialRelay(relay, st.ID)
		if err != nil {
			t.Fatal(err)
		}
		c.Close()
	}
	for range 200 {
		r.mu.Lock()
		total, open, waiting := r.total, r.agents[st.ID].open, len(r.waiting)
		r.mu.Unlock()
		if total == 1 && open == 0 && waiting == 0 {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatalf("fuga: %d conexiones", r.total)
}

// lateEnd tarda en confirmar que ya no hay más que leer, como cuando el panel
// contesta antes de que el proxy se entere de que terminó de mandar.
type lateEnd struct {
	io.ReadCloser
	left int64
}

func (l *lateEnd) Read(p []byte) (int, error) {
	if l.left == 0 {
		time.Sleep(100 * time.Millisecond)
	}
	n, err := l.ReadCloser.Read(p)
	if l.left -= int64(n); n > 0 {
		err = nil
	}
	return n, err
}

func TestAnswerSurvivesLateEnd(t *testing.T) {
	big := strings.Repeat("x", 8<<20)
	panel := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.ReadAll(r.Body)
		io.WriteString(w, big[:4<<20])
		http.NewResponseController(w).Flush()
		time.Sleep(200 * time.Millisecond)
		io.WriteString(w, big[4<<20:])
	}))
	defer panel.Close()
	st, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	code, _ := st.NewPairing(time.Minute)
	token, err := st.Pair(code, "iPhone")
	if err != nil {
		t.Fatal(err)
	}
	h, err := newHandler(AgentConfig{Store: st, Target: panel.URL})
	if err != nil {
		t.Fatal(err)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		r.Body = &lateEnd{r.Body, r.ContentLength}
		h.ServeHTTP(w, r)
	}))
	defer srv.Close()
	req, _ := http.NewRequest("POST", srv.URL+"/system", strings.NewReader("a=1"))
	req.Header.Set(deviceHeader, token)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if got, err := io.ReadAll(res.Body); err != nil || len(got) != len(big) {
		t.Fatalf("llegaron %d bytes de %d: %v", len(got), len(big), err)
	}
}
