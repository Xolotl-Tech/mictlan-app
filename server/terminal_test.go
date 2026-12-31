package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os/exec"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func phoneKey(t *testing.T) (*ecdsa.PrivateKey, string) {
	t.Helper()
	k, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, _ := x509.MarshalPKIXPublicKey(&k.PublicKey)
	return k, base64.StdEncoding.EncodeToString(der)
}

type terminalTest struct {
	*testing.T
	st     *Store
	terms  *terminals
	alerts *Alerts
	url    string
	token  string
}

func newTerminalTest(t *testing.T) *terminalTest {
	st, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	alerts, err := OpenAlerts(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	code, _ := st.NewPairing(time.Minute)
	token, err := st.Pair(code, "iPhone")
	if err != nil {
		t.Fatal(err)
	}
	terms := newTerminals(st, alerts)
	terms.every = 20 * time.Millisecond
	terms.command = func() *exec.Cmd { return exec.Command("/bin/sh") }
	srv := httptest.NewServer(terms.handler())
	t.Cleanup(srv.Close)
	return &terminalTest{t, st, terms, alerts, srv.URL + "/_mictlan/terminal/", token}
}

func (t *terminalTest) ask(key string) (status, code string) {
	t.Helper()
	body, _ := json.Marshal(map[string]string{"key": key})
	req, _ := http.NewRequest("POST", t.url, bytes.NewReader(body))
	req.Header.Set(deviceHeader, t.token)
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	var out struct{ Terminal, Code string }
	json.NewDecoder(res.Body).Decode(&out)
	return out.Terminal, out.Code
}

// open contesta al reto con key y devuelve la conexión.
func (t *terminalTest) open(key *ecdsa.PrivateKey) (*websocket.Conn, error) {
	t.Helper()
	ws, _, err := websocket.Dial(context.Background(), t.url+"open", &websocket.DialOptions{HTTPHeader: http.Header{deviceHeader: {t.token}}})
	if err != nil {
		return nil, err
	}
	t.Cleanup(func() { ws.CloseNow() })
	_, data, err := ws.Read(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	var in struct{ Nonce string }
	json.Unmarshal(data, &in)
	digest := sha256.Sum256(terminalMessage(t.st.ID, in.Nonce))
	sig, _ := ecdsa.SignASN1(rand.Reader, key, digest[:])
	writeJSON(context.Background(), ws, map[string]any{"sig": sig, "cols": 91, "rows": 33})
	return ws, nil
}

// until lee hasta ver want, y si want está vacío hasta que se cierre.
func (t *terminalTest) until(ws *websocket.Conn, want string) (seen, reason string) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	for {
		_, data, err := ws.Read(ctx)
		if err != nil {
			if want != "" || ctx.Err() != nil {
				t.Fatalf("esperaba %q; llegó %q y %v", want, seen, err)
			}
			_, reason, _ = strings.Cut(err.Error(), "reason = ")
			return seen, reason
		}
		if seen += string(data); want != "" && strings.Contains(seen, want) {
			return seen, ""
		}
	}
}

func (t *terminalTest) allow(key string) {
	t.Helper()
	_, code := t.ask(key)
	list, _ := t.st.Devices()
	if err := t.st.AllowTerminal(list[0].ID, code); err != nil {
		t.Fatal(err)
	}
}

// Que un teléfono la abre con su código se ve antes de permitirla, y deja de
// valer al pedirla otra vez sin él o al quitarla.
func TestTerminalPasscode(tt *testing.T) {
	t := newTerminalTest(tt)
	_, public := phoneKey(tt)
	post := func(passcode bool) (out struct{ Passcode *bool }) {
		body, _ := json.Marshal(map[string]any{"key": public, "passcode": passcode})
		req, _ := http.NewRequest("POST", t.url, bytes.NewReader(body))
		req.Header.Set(deviceHeader, t.token)
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		json.NewDecoder(res.Body).Decode(&out)
		return out
	}
	check := func(ask, terminal bool) string {
		t.Helper()
		list, _ := t.st.Devices()
		if d := list[0]; d.AskPasscode != ask || d.TerminalPasscode != terminal {
			t.Fatalf("%+v", d)
		}
		return list[0].ID
	}
	if out := post(true); out.Passcode == nil || !*out.Passcode {
		t.Fatal("no contestó que es con código")
	}
	id := check(true, false)
	if err := t.st.AllowTerminal(id, keyCode(public)); err != nil {
		t.Fatal(err)
	}
	check(false, true)
	// Ya permitida, no se puede cambiar lo que se dijo al permitirla.
	if out := post(false); !*out.Passcode {
		t.Fatal("dejó de avisar")
	}
	check(false, true)
	_, public = phoneKey(tt)
	post(false)
	check(false, true)
	if err := t.st.AllowTerminal(id, keyCode(public)); err != nil {
		t.Fatal(err)
	}
	check(false, false)
	_, public = phoneKey(tt)
	post(true)
	t.st.DenyTerminal(id)
	check(false, false)
}

func TestTerminalNeedsPermission(tt *testing.T) {
	t := newTerminalTest(tt)
	key, public := phoneKey(tt)
	if _, err := t.open(key); err == nil {
		t.Fatal("se abrió sin permiso")
	}
	status, code := t.ask(public)
	if status != "asks" || len(code) != 11 {
		t.Fatalf("%s %s", status, code)
	}
	if _, err := t.open(key); err == nil {
		t.Fatal("bastó con pedirla")
	}
	list, _ := t.st.Devices()
	if t.st.AllowTerminal(list[0].ID, "AAAAA-AAAAA") == nil {
		t.Fatal("se permitió con otro código")
	}
	if err := t.st.AllowTerminal(list[0].ID, code); err != nil {
		t.Fatal(err)
	}
	if status, _ := t.ask(public); status != "on" {
		t.Fatal(status)
	}
	// Con el token robado se puede pedir otra llave, pero no quita la buena.
	thief, stolen := phoneKey(tt)
	if status, _ := t.ask(stolen); status != "asks" {
		t.Fatal(status)
	}
	ws, err := t.open(thief)
	if err != nil {
		t.Fatal(err)
	}
	if seen, why := t.until(ws, ""); seen != "" || !strings.Contains(why, "denied") {
		t.Fatalf("%q %q", seen, why)
	}
	ws, _ = t.open(key)
	ws.Write(context.Background(), websocket.MessageBinary, []byte("stty size; echo a$((40+2))b\n"))
	if seen, _ := t.until(ws, "a42b"); !strings.Contains(seen, "33 91") {
		t.Fatalf("tamaño: %q", seen)
	}
	writeJSON(context.Background(), ws, map[string]int{"cols": 70, "rows": 20})
	ws.Write(context.Background(), websocket.MessageBinary, []byte("stty size\n"))
	t.until(ws, "20 70")
	ws.Write(context.Background(), websocket.MessageBinary, []byte("exit\n"))
	if _, why := t.until(ws, ""); !strings.Contains(why, "exit") {
		t.Fatal(why)
	}
	got, _ := t.alerts.Snapshot()
	if len(got) != 2 || got[1].Level != critical || got[0].Title != "Se abrió la terminal" || !strings.Contains(got[0].Body, "iPhone") {
		t.Fatalf("%+v", got)
	}
}

func TestTerminalClosesAlone(tt *testing.T) {
	t := newTerminalTest(tt)
	t.terms.idle, t.terms.warn = 1500*time.Millisecond, 700*time.Millisecond
	key, public := phoneKey(tt)
	t.allow(public)
	ws, err := t.open(key)
	if err != nil {
		t.Fatal(err)
	}
	t.until(ws, `{"closing":1}`)
	// Que salga texto no cuenta como uso; teclear, sí.
	ws.Write(context.Background(), websocket.MessageBinary, []byte("while sleep 0.1; do echo x; done\n"))
	t.until(ws, `{"closing":0}`)
	start := time.Now()
	if _, why := t.until(ws, ""); !strings.Contains(why, "idle") || time.Since(start) > 3*time.Second {
		t.Fatal(why)
	}
	for range 100 {
		if t.terms.open.Load() == 0 {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("quedó abierta")
}

func TestTerminalFailsToStart(tt *testing.T) {
	t := newTerminalTest(tt)
	t.terms.command = func() *exec.Cmd { return exec.Command("/bin/sh", "-c", "echo sin bus; exit 1") }
	key, public := phoneKey(tt)
	t.allow(public)
	ws, err := t.open(key)
	if err != nil {
		t.Fatal(err)
	}
	if seen, reason := t.until(ws, ""); !strings.Contains(seen, "sin bus") || !strings.Contains(reason, "failed") {
		t.Errorf("%q %q", seen, reason)
	}
}

func TestTerminalRevoked(tt *testing.T) {
	t := newTerminalTest(tt)
	key, public := phoneKey(tt)
	t.allow(public)
	ws, _ := t.open(key)
	ws.Write(context.Background(), websocket.MessageBinary, []byte("echo l$((1+1))sto\n"))
	t.until(ws, "l2sto")
	list, _ := t.st.Devices()
	if err := t.st.DenyTerminal(list[0].ID); err != nil {
		t.Fatal(err)
	}
	if _, why := t.until(ws, ""); !strings.Contains(why, "revoked") {
		t.Fatal(why)
	}
}

func TestSystemdRun(t *testing.T) {
	for in, want := range map[string]int{"Version=systemd 219\n": 219, "Version=255.4-1ubuntu8\n": 255, "Version=257~rc1": 257, "": 0} {
		if got := systemdVersion(in); got != want {
			t.Errorf("%q: %d", in, got)
		}
	}
	if old := strings.Join(systemdRun(219), " "); strings.Contains(old, "collect") || strings.Contains(old, "background") {
		t.Error(old)
	}
}
