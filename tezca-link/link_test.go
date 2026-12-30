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
	return &http.Client{Timeout: 5 * time.Second, Transport: &http.Transport{
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			c, err := dialRelay(relay, id)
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
	big := strings.Repeat("x", 3<<20)
	panel := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get(deviceHeader) != "" {
			t.Error("el token del teléfono llegó al panel")
		}
		b, _ := io.ReadAll(r.Body)
		w.Write(b)
	}))
	defer panel.Close()
	r, relay := startRelay(t)
	st := startAgent(t, relay, testKey, panel.URL)
	waitOnline(t, r, st.ID)
	c := phone(relay, st.ID)

	if res, _ := do(t, c, "GET", "/", "", ""); res.StatusCode != 403 || res.Header.Get("X-Tezca-Link") != "unpaired" {
		t.Fatalf("sin enlazar: %d", res.StatusCode)
	}
	code, err := st.NewPairing(time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	pair := `{"code":"` + code + `","name":"iPhone"}`
	res, body := do(t, c, "POST", "/_tezca/pair", "", pair)
	if res.StatusCode != 200 {
		t.Fatalf("enlazar: %d %s", res.StatusCode, body)
	}
	token := strings.Split(body, `"`)[3]
	if res, _ := do(t, c, "POST", "/_tezca/pair", "", pair); res.StatusCode != 403 {
		t.Fatal("el código sirvió dos veces")
	}

	var wg sync.WaitGroup
	for range 12 {
		wg.Go(func() {
			if _, got := do(t, phone(relay, st.ID), "POST", "/eco", token, big); got != big {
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
	}, nil)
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
