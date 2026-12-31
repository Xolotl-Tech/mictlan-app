package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net"
	"net/http"
	"os"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"
)

// Docker habla con el Docker de la máquina por su socket. Desde el teléfono
// solo se puede ver, iniciar, detener, reiniciar y leer registros: crear o
// borrar contenedores equivale a ser root y no se ofrece.
type Docker struct {
	socket string
	client *http.Client
	patience,
	settle time.Duration
}

func newDocker(socket string) *Docker {
	return &Docker{
		socket: socket, patience: 45 * time.Second, settle: 1500 * time.Millisecond,
		client: &http.Client{Transport: &http.Transport{
			DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
				return (&net.Dialer{Timeout: 5 * time.Second}).DialContext(ctx, "unix", socket)
			},
			IdleConnTimeout: 30 * time.Second,
		}},
	}
}

// dockerError es algo que Docker contestó, para enseñarlo tal cual.
type dockerError struct {
	status int
	text   string
}

func (e *dockerError) Error() string { return e.text }

func (d *Docker) call(ctx context.Context, method, path string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, method, "http://docker"+path, nil)
	if err != nil {
		return nil, err
	}
	res, err := d.client.Do(req)
	if err != nil {
		return nil, err
	}
	// 304: ya estaba iniciado, o ya estaba detenido.
	if res.StatusCode < 300 || res.StatusCode == http.StatusNotModified {
		return res, nil
	}
	defer res.Body.Close()
	var out struct{ Message string }
	_ = json.NewDecoder(io.LimitReader(res.Body, 64<<10)).Decode(&out)
	return nil, &dockerError{res.StatusCode, cut(cleanLine(out.Message), 300)}
}

func (d *Docker) get(ctx context.Context, path string, out any) error {
	res, err := d.call(ctx, http.MethodGet, path)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	return json.NewDecoder(io.LimitReader(res.Body, 32<<20)).Decode(out)
}

type port struct {
	Public  int    `json:"public"`
	Private int    `json:"private"`
	Type    string `json:"type"`
	Local   bool   `json:"local,omitempty"` // solo se alcanza desde el servidor
}

type container struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Image    string `json:"image"`
	Project  string `json:"project,omitempty"`
	State    string `json:"state"`
	Health   string `json:"health,omitempty"`
	ExitCode int    `json:"exit,omitempty"`
	Since    int64  `json:"since,omitempty"` // cuándo arrancó o se detuvo
	Restarts int    `json:"restarts,omitempty"`
	Ports    []port `json:"ports,omitempty"`
}

type inspected struct {
	ID, Name     string
	RestartCount int
	Config       struct {
		Image  string
		Tty    bool
		Labels map[string]string
	}
	State struct {
		Status                string
		ExitCode              int
		StartedAt, FinishedAt time.Time
		Health                *struct{ Status string }
	}
}

func (d *Docker) list(ctx context.Context) ([]container, error) {
	var rows []struct {
		ID, State string
		Ports     []struct {
			IP                      string
			PublicPort, PrivatePort int
			Type                    string
		}
	}
	if err := d.get(ctx, "/containers/json?all=1", &rows); err != nil {
		return nil, err
	}
	out := []container{}
	for _, r := range rows {
		var in inspected
		if err := d.get(ctx, "/containers/"+r.ID+"/json", &in); err != nil {
			var gone *dockerError
			if errors.As(err, &gone) && gone.status == http.StatusNotFound {
				continue // lo borraron entre una consulta y otra
			}
			return nil, err
		}
		c := container{
			ID: in.ID, Name: strings.TrimPrefix(in.Name, "/"), Image: in.Config.Image,
			Project: in.Config.Labels["com.docker.compose.project"],
			State:   in.State.Status, Restarts: in.RestartCount,
		}
		since := in.State.StartedAt
		if !active(c.State) {
			c.ExitCode, since = in.State.ExitCode, in.State.FinishedAt
		} else if h := in.State.Health; h != nil && h.Status != "none" {
			c.Health = h.Status
		}
		if since.Year() > 1 {
			c.Since = since.Unix()
		}
		for _, p := range r.Ports {
			if p.PublicPort == 0 {
				continue
			}
			ip := net.ParseIP(p.IP)
			q := port{p.PublicPort, p.PrivatePort, p.Type, ip != nil && ip.IsLoopback()}
			if !slices.Contains(c.Ports, q) { // el mismo por IPv4 y por IPv6
				c.Ports = append(c.Ports, q)
			}
		}
		slices.SortFunc(c.Ports, func(a, b port) int { return a.Public - b.Public })
		out = append(out, c)
	}
	slices.SortFunc(out, func(a, b container) int {
		if n := strings.Compare(a.Project, b.Project); n != 0 {
			return n
		}
		return strings.Compare(a.Name, b.Name)
	})
	return out, nil
}

func active(state string) bool {
	return state == "running" || state == "paused" || state == "restarting"
}

// act termina lo que empezó aunque el teléfono se desconecte: Docker abandona
// una parada a medias si se corta la petición.
func (d *Docker) act(id, action string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	defer cancel()
	res, err := d.call(ctx, http.MethodPost, "/containers/"+id+"/"+action)
	if err != nil {
		return err
	}
	res.Body.Close()
	if action == "stop" {
		return nil
	}
	// Docker da por bueno un arranque aunque el programa se caiga enseguida.
	time.Sleep(d.settle)
	var in inspected
	if err := d.get(ctx, "/containers/"+id+"/json", &in); err != nil {
		return err
	}
	if s := in.State; s.Status == "restarting" || (!active(s.Status) && s.ExitCode != 0) {
		return &dockerError{0, fmt.Sprintf("Arrancó y se detuvo enseguida, con código %d. Mira sus registros.", s.ExitCode)}
	}
	return nil
}

type logLine struct {
	Time int64  `json:"t,omitempty"`
	Text string `json:"text"`
}

const (
	logLines   = 300
	logBytes   = 256 << 10
	logLineMax = 4 << 10
)

func (d *Docker) logs(ctx context.Context, id string) ([]logLine, error) {
	var in inspected
	if err := d.get(ctx, "/containers/"+id+"/json", &in); err != nil {
		return nil, err
	}
	res, err := d.call(ctx, http.MethodGet, "/containers/"+id+"/logs?stdout=1&stderr=1&timestamps=1&tail="+strconv.Itoa(logLines))
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	return readLogs(res.Body, in.Config.Tty)
}

// readLogs se queda con lo último que quepa en logBytes. Sin terminal, Docker
// parte la salida en trozos con una cabecera que dice de dónde vienen.
func readLogs(r io.Reader, tty bool) ([]logLine, error) {
	lines := []logLine{}
	size := 0
	add := func(raw []byte) {
		var l logLine
		text := string(raw)
		if stamp, rest, ok := strings.Cut(text, " "); ok {
			if t, err := time.Parse(time.RFC3339Nano, stamp); err == nil {
				l.Time, text = t.Unix(), rest
			}
		}
		l.Text = cut(cleanLine(text), logLineMax)
		lines = append(lines, l)
		size += len(l.Text) + 32
		for size > logBytes {
			size -= len(lines[0].Text) + 32
			lines = lines[1:]
		}
	}
	in := bufio.NewReader(r)
	var part [2][]byte // la salida normal y la de errores se cruzan a media línea
	feed := func(which int, chunk []byte) {
		for {
			before, after, found := bytes.Cut(chunk, []byte("\n"))
			if room := 2*logLineMax - len(part[which]); room > 0 {
				part[which] = append(part[which], before[:min(room, len(before))]...)
			}
			if !found {
				return
			}
			add(part[which])
			part[which], chunk = part[which][:0], after
		}
	}
	buf := make([]byte, 32<<10)
	left, which := 0, 0
	for {
		if !tty && left == 0 {
			var head [8]byte
			if _, err := io.ReadFull(in, head[:]); err == io.EOF {
				break
			} else if err != nil {
				return nil, err
			}
			which = 0
			if head[0] == 2 {
				which = 1
			}
			left = int(binary.BigEndian.Uint32(head[4:]))
			continue
		}
		want := len(buf)
		if !tty {
			want = min(want, left)
		}
		n, err := in.Read(buf[:want])
		feed(which, buf[:n])
		left -= n
		if err == io.EOF {
			break
		} else if err != nil {
			return nil, err
		}
	}
	for _, p := range part {
		if len(p) > 0 {
			add(p)
		}
	}
	return lines, nil
}

var escapes = regexp.MustCompile("\x1b(\\[[0-9;:?<=>]*[ -/]*[@-~]|\\][^\x07\x1b]*(\x07|\x1b\\\\)?|[@-Z\\\\^_()][0-9A-B]?)")

// cleanLine quita los colores de terminal y lo que no se puede dibujar.
func cleanLine(s string) string {
	s = strings.TrimRight(escapes.ReplaceAllString(strings.ToValidUTF8(s, "�"), ""), "\r")
	// Una barra de progreso se reescribe a sí misma: queda lo último.
	s = s[strings.LastIndexByte(s, '\r')+1:]
	return strings.Map(func(r rune) rune {
		if r == '\t' {
			return ' '
		}
		if unicode.IsControl(r) || unicode.Is(unicode.Bidi_Control, r) {
			return -1
		}
		return r
	}, s)
}

func cut(s string, limit int) string {
	if len(s) <= limit {
		return s
	}
	return strings.ToValidUTF8(s[:limit], "") + "…"
}

var portTaken = regexp.MustCompile(`:(\d+)(?: failed: port is already allocated|: bind: address already in use)`)

var containerID = regexp.MustCompile(`^[0-9a-f]{64}$`)

func (d *Docker) handler() http.Handler {
	reply := func(w http.ResponseWriter, status int, v any) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(v)
	}
	fail := func(w http.ResponseWriter, err error) {
		status, text := http.StatusBadGateway, "Docker no contesta. Revisa que esté corriendo en el servidor."
		var de *dockerError
		if errors.As(err, &de) {
			switch {
			case de.status == http.StatusNotFound:
				status, text = http.StatusNotFound, "Ese contenedor ya no existe."
			case de.status == 0:
				status, text = http.StatusConflict, de.text
			case portTaken.MatchString(de.text):
				status, text = http.StatusConflict, "El puerto "+portTaken.FindStringSubmatch(de.text)[1]+" ya está ocupado en el servidor."
			case strings.Contains(de.text, "does not support reading"):
				status, text = http.StatusConflict, "Este contenedor manda sus registros a otro lado y Docker no los puede leer."
			default:
				status, text = http.StatusConflict, "Docker contestó: "+de.text
			}
		} else {
			log.Printf("docker: %v", err)
		}
		reply(w, status, map[string]string{"error": text})
	}
	state := func(w http.ResponseWriter, r *http.Request) {
		if _, err := os.Stat(d.socket); errors.Is(err, fs.ErrNotExist) {
			reply(w, http.StatusOK, map[string]any{"installed": false, "containers": []container{}})
			return
		}
		ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
		defer cancel()
		list, err := d.list(ctx)
		if err != nil {
			fail(w, err)
			return
		}
		reply(w, http.StatusOK, map[string]any{"installed": true, "containers": list})
	}
	withID := func(h func(w http.ResponseWriter, r *http.Request, id string)) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			id := r.PathValue("id")
			if !containerID.MatchString(id) {
				reply(w, http.StatusBadRequest, map[string]string{"error": "Datos no válidos."})
				return
			}
			h(w, r, id)
		}
	}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /_mictlan/docker/{$}", state)
	mux.HandleFunc("GET /_mictlan/docker/{id}/logs", withID(func(w http.ResponseWriter, r *http.Request, id string) {
		ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
		defer cancel()
		lines, err := d.logs(ctx, id)
		if err != nil {
			fail(w, err)
			return
		}
		reply(w, http.StatusOK, map[string]any{"lines": lines})
	}))
	for _, action := range []string{"start", "stop", "restart"} {
		mux.HandleFunc("POST /_mictlan/docker/{id}/"+action, withID(func(w http.ResponseWriter, r *http.Request, id string) {
			done := make(chan error, 1)
			go func() { done <- d.act(id, action) }()
			select {
			case err := <-done:
				if err != nil {
					fail(w, err)
					return
				}
				state(w, r)
			case <-time.After(d.patience):
				reply(w, http.StatusConflict, map[string]string{"error": "Está tardando. Docker sigue en ello; actualiza en un momento para ver cómo quedó."})
			}
		}))
	}
	return mux
}
