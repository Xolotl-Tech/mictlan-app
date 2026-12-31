package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base32"
	"encoding/base64"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"os"
	"os/exec"
	"os/user"
	"regexp"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
)

// La terminal es lo más delicado que ofrece Mictlan: es el servidor entero. Por
// eso no le basta con el token de un teléfono enlazado:
//
//   - Está apagada. El teléfono solo puede pedirla; se permite en el servidor,
//     teléfono por teléfono (mictlan terminal, o el plugin del panel).
//   - Al permitirla queda ligada a una llave que vive en el chip del teléfono y
//     que solo firma tras pasar el rostro o la huella. Cada vez que se abre, el
//     servidor pide firmar algo nuevo. Con el token robado no alcanza. Un
//     teléfono sin rostro ni huella puede pedirla para abrirla con su código, y
//     eso se avisa al permitirla.
//   - Se cierra sola si nadie la usa, y avisa cada vez que se abre.
const (
	maxTerminals    = 4
	terminalConfirm = time.Minute // para pasar el rostro, la huella o el código
)

type terminals struct {
	st     *Store
	alerts *Alerts
	open   atomic.Int32
	// Cambian en las pruebas.
	idle, warn, every time.Duration
	command           func() *exec.Cmd
}

func newTerminals(st *Store, alerts *Alerts) *terminals {
	return &terminals{st: st, alerts: alerts, idle: 5 * time.Minute, warn: time.Minute, every: 5 * time.Second, command: shellCommand}
}

// parsePhoneKey lee una llave pública P-256 en DER y base64.
func parsePhoneKey(s string) (*ecdsa.PublicKey, error) {
	der, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		return nil, err
	}
	k, err := x509.ParsePKIXPublicKey(der)
	if err != nil {
		return nil, err
	}
	if p, ok := k.(*ecdsa.PublicKey); ok && p.Curve == elliptic.P256() {
		return p, nil
	}
	return nil, errors.New("la llave no es P-256")
}

// keyCode es lo que se compara a ojo entre el teléfono y el servidor. Son 50
// bits: buscar otra llave con el mismo código no es práctico.
func keyCode(key string) string {
	if key == "" {
		return ""
	}
	h := sha256.Sum256([]byte(key))
	c := base32.StdEncoding.EncodeToString(h[:])
	return c[:5] + "-" + c[5:10]
}

// terminalMessage es lo que firma el teléfono. Lleva la identidad del servidor
// para que una firma pedida por uno no sirva en otro.
func terminalMessage(id, nonce string) []byte {
	return []byte("mictlan/1 terminal\n" + id + "\n" + nonce)
}

// AskTerminal anota que el teléfono con ese token quiere la terminal con esa
// llave, y si la abrirá con su código. La que ya estuviera permitida sigue
// valiendo.
func (s *Store) AskTerminal(token, key string, passcode bool) error {
	h := hashToken(token)
	return s.update(func(st *stateFile) error {
		for i := range st.Devices {
			if d := &st.Devices[i]; same(d.Hash, h) && d.Terminal != key {
				d.Ask, d.AskPasscode = key, passcode
			}
		}
		return nil
	})
}

// AllowTerminal permite la llave que pidió un teléfono. Con el código no se
// puede permitir por error una distinta de la que se vio.
func (s *Store) AllowTerminal(id, code string) error {
	return s.update(func(st *stateFile) error {
		for i := range st.Devices {
			if d := &st.Devices[i]; d.ID == id && d.Ask != "" && same(keyCode(d.Ask), code) {
				d.Terminal, d.Ask = d.Ask, ""
				d.TerminalPasscode, d.AskPasscode = d.AskPasscode, false
				return nil
			}
		}
		return errors.New("ese teléfono ya no pide la terminal, o su código cambió")
	})
}

func (s *Store) DenyTerminal(id string) error {
	return s.update(func(st *stateFile) error {
		for i := range st.Devices {
			if d := &st.Devices[i]; d.ID == id {
				d.Terminal, d.Ask = "", ""
				d.TerminalPasscode, d.AskPasscode = false, false
				return nil
			}
		}
		return errors.New("no hay ningún teléfono con ese id")
	})
}

// device da el teléfono que tiene ese token.
func (s *Store) device(token string) (found Device, ok bool) {
	list, err := s.Devices()
	if err != nil || token == "" {
		return found, false
	}
	h := hashToken(token)
	for _, d := range list {
		if same(d.Hash, h) {
			found, ok = d, true
		}
	}
	return found, ok
}

func (t *terminals) handler() http.Handler {
	mux := http.NewServeMux()
	state := func(w http.ResponseWriter, r *http.Request, key string) {
		d, _ := t.st.device(r.Header.Get(deviceHeader))
		status, passcode := "off", false
		if key != "" && d.Terminal == key {
			status, passcode = "on", d.TerminalPasscode
		} else if key != "" && d.Ask == key {
			status, passcode = "asks", d.AskPasscode
		}
		jsonReply(w, http.StatusOK, map[string]any{"terminal": status, "code": keyCode(key), "passcode": passcode, "idle": int(t.idle.Seconds())})
	}
	mux.HandleFunc("GET /_mictlan/terminal/", func(w http.ResponseWriter, r *http.Request) {
		state(w, r, r.FormValue("key"))
	})
	mux.HandleFunc("POST /_mictlan/terminal/", func(w http.ResponseWriter, r *http.Request) {
		var in struct {
			Key      string
			Passcode bool
		}
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096)).Decode(&in) != nil {
			jsonError(w, http.StatusBadRequest, "Datos no válidos.")
			return
		}
		if _, err := parsePhoneKey(in.Key); err != nil {
			jsonError(w, http.StatusBadRequest, "La llave del teléfono no es válida.")
			return
		}
		if err := t.st.AskTerminal(r.Header.Get(deviceHeader), in.Key, in.Passcode); err != nil {
			log.Printf("terminal: %v", err)
			jsonError(w, http.StatusInternalServerError, "El servidor no pudo guardar la petición.")
			return
		}
		state(w, r, in.Key)
	})
	mux.HandleFunc("GET /_mictlan/terminal/open", t.serve)
	return mux
}

// serve atiende una terminal. Por el WebSocket, lo binario es lo que se teclea
// y lo que se ve; el texto son avisos en JSON.
func (t *terminals) serve(w http.ResponseWriter, r *http.Request) {
	token := r.Header.Get(deviceHeader)
	d, ok := t.st.device(token)
	if !ok || d.Terminal == "" {
		jsonError(w, http.StatusForbidden, "La terminal no está permitida para este teléfono.")
		return
	}
	defer t.open.Add(-1)
	if t.open.Add(1) > maxTerminals {
		jsonError(w, http.StatusServiceUnavailable, "Hay demasiadas terminales abiertas en este servidor.")
		return
	}
	ws, err := websocket.Accept(w, r, nil)
	if err != nil {
		return // Accept ya respondió
	}
	defer ws.CloseNow()
	ws.SetReadLimit(256 << 10) // pegar un texto largo
	ctx, cancel := context.WithCancel(context.WithoutCancel(r.Context()))
	defer cancel()

	size, reason := t.confirm(ctx, ws, d)
	if reason != "" {
		ws.Close(websocket.StatusPolicyViolation, reason)
		return
	}
	cmd := t.command()
	pty, err := startPTY(cmd, size.Cols, size.Rows)
	if err != nil {
		log.Printf("terminal: %v", err)
		ws.Close(websocket.StatusInternalError, "failed")
		return
	}
	log.Printf("terminal abierta desde %q (%s)", d.Name, d.ID)
	started := time.Now()
	defer func() {
		pty.Close()
		time.AfterFunc(5*time.Second, func() { cmd.Process.Kill() })
		_ = cmd.Wait()
		log.Printf("terminal de %q (%s) cerrada tras %s", d.Name, d.ID, time.Since(started).Round(time.Second))
	}()
	if t.alerts != nil {
		t.alerts.Raise(started, "terminal "+randomToken(6), 0, Alert{Kind: kindTerminal, Level: warning,
			Title: "Se abrió la terminal", Body: "Desde " + d.label() + ". Si no fuiste tú, quita ese teléfono en el plugin Mictlan de tu panel."})
	}
	ws.Close(websocket.StatusNormalClosure, t.run(ctx, cancel, ws, pty, token, d.Terminal))
}

func (d Device) label() string {
	if d.Name == "" {
		return "un teléfono enlazado"
	}
	return d.Name
}

type terminalSize struct{ Cols, Rows uint16 }

func (s terminalSize) valid() bool {
	return s.Cols > 0 && s.Rows > 0 && s.Cols <= 1000 && s.Rows <= 1000
}

// confirm exige la firma que solo sale tras pasar el rostro, la huella o el código.
func (t *terminals) confirm(ctx context.Context, ws *websocket.Conn, d Device) (terminalSize, string) {
	ctx, cancel := context.WithTimeout(ctx, terminalConfirm)
	defer cancel()
	nonce := randomToken(32)
	if writeJSON(ctx, ws, map[string]string{"nonce": nonce}) != nil {
		return terminalSize{}, "timeout"
	}
	var in struct {
		Sig []byte
		terminalSize
	}
	kind, data, err := ws.Read(ctx)
	if err != nil {
		return terminalSize{}, "timeout"
	}
	digest := sha256.Sum256(terminalMessage(t.st.ID, nonce))
	key, bad := parsePhoneKey(d.Terminal)
	if kind != websocket.MessageText || json.Unmarshal(data, &in) != nil || !in.valid() || bad != nil ||
		!ecdsa.VerifyASN1(key, digest[:], in.Sig) {
		log.Printf("terminal: firma rechazada de %q (%s)", d.Name, d.ID)
		if t.alerts != nil {
			t.alerts.Raise(time.Now(), "terminal denied "+d.ID, time.Hour, Alert{Kind: kindTerminal, Level: critical,
				Title: "Rechacé una terminal", Body: "Con el acceso de " + d.label() +
					" quisieron abrir la terminal sin la llave de ese teléfono. Quítalo en el plugin Mictlan de tu panel y vuelve a enlazarlo."})
		}
		return terminalSize{}, "denied"
	}
	return in.terminalSize, ""
}

// run pasa bytes entre el teléfono y la terminal. Devuelve por qué terminó.
func (t *terminals) run(ctx context.Context, cancel func(), ws *websocket.Conn, pty *os.File, token, key string) string {
	var used atomic.Int64
	touch := func() { used.Store(time.Now().UnixNano()) }
	touch()
	var typed atomic.Bool
	ended := make(chan string, 3)
	go func() { // lo que se ve
		buf := make([]byte, 32<<10)
		for {
			n, err := pty.Read(buf)
			if n > 0 && ws.Write(ctx, websocket.MessageBinary, buf[:n]) != nil {
				ended <- "gone"
				return
			}
			if err != nil && !typed.Load() {
				ended <- "failed" // terminó sin que nadie escribiera nada
				return
			} else if err != nil {
				ended <- "exit"
				return
			}
		}
	}()
	go func() { // lo que se teclea
		for {
			kind, data, err := ws.Read(ctx)
			if err != nil {
				ended <- "gone"
				return
			}
			touch()
			if kind == websocket.MessageBinary {
				typed.Store(true)
				_, err = pty.Write(data)
			} else if s := (terminalSize{}); json.Unmarshal(data, &s) == nil && s.valid() {
				err = resizePTY(pty, s.Cols, s.Rows)
			}
			if err != nil {
				ended <- "exit"
				return
			}
		}
	}()
	go func() { // un teléfono sin internet o con la app cerrada no contesta
		for ctx.Err() == nil {
			time.Sleep(30 * time.Second)
			c, stop := context.WithTimeout(ctx, 45*time.Second)
			err := ws.Ping(c)
			stop()
			if err != nil {
				cancel()
			}
		}
	}()
	tick := time.NewTicker(t.every)
	defer tick.Stop()
	warned := false
	for {
		select {
		case why := <-ended:
			return why
		case <-ctx.Done():
			return "gone"
		case <-tick.C:
		}
		if d, ok := t.st.device(token); !ok || d.Terminal != key {
			return "revoked"
		}
		left := t.idle - time.Since(time.Unix(0, used.Load()))
		if left <= 0 {
			return "idle"
		}
		if near := left <= t.warn; near != warned {
			warned = near
			secs := 0 // ya no está por cerrarse
			if near {
				secs = max(1, int(left.Seconds()))
			}
			_ = writeJSON(ctx, ws, map[string]int{"closing": secs})
		}
	}
}

func writeJSON(ctx context.Context, ws *websocket.Conn, v any) error {
	data, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return ws.Write(ctx, websocket.MessageText, data)
}

// shellCommand abre la misma sesión que se tendría al entrar por SSH. El
// servicio corre encerrado, sin poder escribir en el disco, así que la sesión
// se le pide a systemd para que corra aparte. También así sobrevive lo que se
// deje en segundo plano si se actualiza Mictlan.
func shellCommand() *exec.Cmd {
	home := "/root"
	if u, err := user.LookupId(strconv.Itoa(os.Getuid())); err == nil && u.HomeDir != "" {
		home = u.HomeDir
	}
	env := []string{"TERM=xterm-256color", "COLORTERM=truecolor", "HOME=" + home, "LANG=" + systemLang()}
	shell := []string{"/bin/sh", "-c", `cd; if [ -x /bin/bash ]; then exec /bin/bash -l; else exec /bin/sh -l; fi`}
	out, err := exec.Command("systemctl", "show", "--property=Version").Output()
	if err != nil { // sin systemd, el programa no corre encerrado
		cmd := exec.Command(shell[0], shell[1:]...)
		cmd.Env = append(os.Environ(), env...)
		return cmd
	}
	args := systemdRun(systemdVersion(string(out)))
	for _, e := range env {
		args = append(args, "--setenv="+e)
	}
	cmd := exec.Command("systemd-run", append(append(args, "--"), shell...)...)
	cmd.Env = append(os.Environ(), "TERM=xterm-256color")
	return cmd
}

func systemdRun(version int) []string {
	// -t y no --pty: systemd 219, el de CentOS 7, anuncia --pty y no lo acepta.
	args := []string{"--quiet", "-t", "--description=Terminal de Mictlan"}
	if version >= 236 {
		// Al cerrar solo termina la sesión, no lo que se dejó en segundo plano.
		args = append(args, "--collect", "--property=KillMode=process", "--property=SendSIGHUP=yes")
	}
	if version >= 256 {
		args = append(args, "--background=") // sin pintar el fondo
	}
	return args
}

// systemdVersion lee "Version=255.4-1ubuntu8" o "Version=systemd 219".
func systemdVersion(s string) int {
	n, _ := strconv.Atoi(regexp.MustCompile(`\d+`).FindString(s))
	return n
}

// systemLang evita que los acentos salgan rotos.
func systemLang() string {
	for _, f := range []string{"/etc/locale.conf", "/etc/default/locale"} {
		for _, l := range strings.Split(readFile(f), "\n") {
			if v, ok := strings.CutPrefix(strings.TrimSpace(l), "LANG="); ok {
				if v = strings.Trim(v, `"'`); v != "" {
					return v
				}
			}
		}
	}
	return "C.UTF-8"
}
