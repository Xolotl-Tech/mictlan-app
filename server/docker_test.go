package main

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

func frame(which byte, s string) []byte {
	b := make([]byte, 8, 8+len(s))
	b[0] = which
	binary.BigEndian.PutUint32(b[4:], uint32(len(s)))
	return append(b, s...)
}

func TestDockerLogs(t *testing.T) {
	const ts = "2026-01-02T03:04:05.123456789Z "
	var in bytes.Buffer
	in.Write(frame(1, ts+"\x1b[32mhola\x1b[0m mun"))
	in.Write(frame(2, ts+"falló\n"))
	in.Write(frame(1, "do\r\n"+ts+"10%\r50%\r100%\n"))
	in.Write(frame(1, ts+"sin salto"))
	got, err := readLogs(&in, false)
	if err != nil {
		t.Fatal(err)
	}
	when := time.Date(2026, 1, 2, 3, 4, 5, 0, time.UTC).Unix()
	want := []logLine{{when, "falló"}, {when, "hola mundo"}, {when, "100%"}, {when, "sin salto"}}
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Fatalf("%+v", got)
	}

	got, _ = readLogs(strings.NewReader(ts+"uno\r\n"+ts+"dos\r\n"), true)
	if len(got) != 2 || got[1].Text != "dos" {
		t.Fatalf("con terminal: %+v", got)
	}

	// Mucho texto: se conserva lo último, y una línea enorme se corta.
	got, _ = readLogs(strings.NewReader(strings.Repeat(ts+strings.Repeat("x", 9000)+"\n", 200)+ts+"final\n"), true)
	total := 0
	for _, l := range got {
		total += len(l.Text)
	}
	if got[len(got)-1].Text != "final" || total > logBytes || len(got[0].Text) > logLineMax+3 {
		t.Fatalf("%d líneas, %d bytes", len(got), total)
	}
}

func TestDockerHandler(t *testing.T) {
	socket := filepath.Join(t.TempDir(), "d.sock")
	d := newDocker(socket)
	d.settle = 0
	h := d.handler()
	do := func(method, path string) (int, map[string]any) {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest(method, "/_mictlan/docker/"+path, nil))
		var out map[string]any
		_ = json.Unmarshal(w.Body.Bytes(), &out)
		return w.Code, out
	}
	if code, out := do("GET", ""); code != 200 || out["installed"] != false {
		t.Fatal(code, out)
	}

	web, job := strings.Repeat("a", 64), strings.Repeat("b", 64)
	var mu sync.Mutex
	var calls []string
	states := map[string]string{web: "running", job: "exited"}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /containers/json", func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprintf(w, `[{"Id":%q,"Ports":[{"IP":"0.0.0.0","PrivatePort":80,"PublicPort":8080,"Type":"tcp"},{"IP":"::","PrivatePort":80,"PublicPort":8080,"Type":"tcp"},{"IP":"127.0.0.1","PrivatePort":81,"PublicPort":8081,"Type":"tcp"},{"PrivatePort":443,"Type":"tcp"}]},{"Id":%q},{"Id":%q}]`,
			web, job, strings.Repeat("c", 64))
	})
	mux.HandleFunc("GET /containers/{id}/json", func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		id := r.PathValue("id")
		s, ok := states[id]
		if !ok {
			w.WriteHeader(404)
			return
		}
		fmt.Fprintf(w, `{"Id":%q,"Name":"/n-%s","Config":{"Image":"img"},"State":{"Status":%q,"ExitCode":3,"StartedAt":"2026-01-02T03:04:05Z","FinishedAt":"0001-01-01T00:00:00Z","Health":{"Status":"healthy"}}}`, id, id[:1], s)
	})
	mux.HandleFunc("POST /containers/{id}/{action}", func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		calls = append(calls, r.PathValue("action")+" "+r.PathValue("id")[:1])
		if r.PathValue("action") == "restart" {
			w.WriteHeader(500)
			fmt.Fprint(w, `{"message":"driver failed: Bind for 0.0.0.0:8088 failed: port is already allocated"}`)
			return
		}
		w.WriteHeader(304)
	})
	l, err := net.Listen("unix", socket)
	if err != nil {
		t.Fatal(err)
	}
	srv := &http.Server{Handler: mux}
	go srv.Serve(l)
	defer srv.Close()

	_, out := do("GET", "")
	b, _ := json.Marshal(out["containers"])
	want := fmt.Sprintf(`[{"health":"healthy","id":%q,"image":"img","name":"n-a","ports":[{"private":80,"public":8080,"type":"tcp"},{"local":true,"private":81,"public":8081,"type":"tcp"}],"since":1767323045,"state":"running"},{"exit":3,"id":%q,"image":"img","name":"n-b","state":"exited"}]`, web, job)
	if string(b) != want {
		t.Fatalf("%s", b)
	}
	if code, _ := do("POST", web+"/stop"); code != 200 {
		t.Fatal(code)
	}
	if code, out := do("POST", job+"/start"); code != 409 || !strings.Contains(out["error"].(string), "código 3") {
		t.Fatal(code, out)
	}
	if code, out := do("POST", web+"/restart"); code != 409 || !strings.Contains(out["error"].(string), "puerto 8088 ya está ocupado") {
		t.Fatal(code, out)
	}
	n := len(calls)
	// Nada fuera de lo previsto llega a Docker.
	for _, bad := range []string{web + "/kill", web + "/exec", "json/start", "..%2Fimages/start", web[:12] + "/stop", web + "%2Fkill%3F/stop"} {
		if code, _ := do("POST", bad); code < 400 {
			t.Fatal(bad, code)
		}
	}
	if code, _ := do("DELETE", web); code < 400 {
		t.Fatal(code)
	}
	if len(calls) != n {
		t.Fatal(calls)
	}
	srv.Close()
	os.WriteFile(socket, nil, 0o600)
	if code, out := do("GET", ""); code != 502 || !strings.Contains(out["error"].(string), "no contesta") {
		t.Fatal(code, out)
	}
}
