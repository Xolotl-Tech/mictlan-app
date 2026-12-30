package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

type bench struct {
	t   *testing.T
	a   *Alerts
	m   *Monitor
	now time.Time
	s   sample
}

func newBench(t *testing.T) *bench {
	t.Helper()
	a, err := OpenAlerts(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	now := time.Date(2026, 1, 2, 3, 0, 0, 0, time.UTC)
	return &bench{t, a, NewMonitor(a, now), now, sample{online: true, disks: map[string]float64{"/": 40},
		services: map[string]bool{"nginx": true, "mysql": true}}}
}

func (b *bench) run(d time.Duration) {
	for end := b.now.Add(d); b.now.Before(end); {
		b.now = b.now.Add(sampleEvery)
		b.m.Observe(b.now, b.s)
	}
}

// take devuelve los títulos nuevos, del más viejo al más nuevo.
func (b *bench) take() (out []string) {
	b.a.mu.Lock()
	defer b.a.mu.Unlock()
	for _, al := range b.a.st.Alerts {
		out = append(out, al.Title)
	}
	b.a.st.Alerts = nil
	return out
}

func (b *bench) want(titles ...string) {
	b.t.Helper()
	if got := b.take(); fmt.Sprint(got) != fmt.Sprint(titles) {
		b.t.Fatalf("alertas %q, se esperaba %q", got, titles)
	}
}

func TestResources(t *testing.T) {
	b := newBench(t)
	b.run(time.Hour)
	b.want()

	// Un pico corto no es noticia.
	b.s.cpu = 99
	b.run(2 * time.Minute)
	b.s.cpu = 20
	b.run(time.Minute)
	b.want()

	b.s.cpu, b.s.memory, b.s.disks["/"] = 99, 95, 93
	b.run(3 * time.Hour)
	b.want("Disco casi lleno", "Memoria casi llena", "CPU muy alta")
	// Rondar el límite no repite el aviso; bajar y volver a subir, sí.
	b.s.disks["/"] = 88
	b.run(2 * time.Hour)
	b.s.disks["/"] = 91
	b.run(time.Hour)
	b.want()
	b.s.disks["/"] = 60
	b.run(time.Minute)
	b.s.disks["/"] = 91
	b.run(time.Minute)
	b.want("Disco casi lleno")
}

func TestServices(t *testing.T) {
	b := newBench(t)
	b.run(10 * time.Minute)
	delete(b.s.services, "nginx")
	b.run(30 * time.Second) // un reinicio normal
	b.s.services["nginx"] = true
	b.run(5 * time.Minute)
	b.want()

	delete(b.s.services, "nginx")
	b.run(24 * time.Hour)
	al, _ := b.a.Snapshot()
	if len(al) != 1 || al[0].Service != "nginx" || al[0].Level != critical {
		t.Fatalf("%+v", al)
	}
	b.want("Nginx se detuvo")

	// La máquina se reinicia: sigue sin Nginx, ya avisado, y MySQL tarda.
	b.m = NewMonitor(b.a, b.now)
	delete(b.s.services, "mysql")
	b.run(3 * time.Minute)
	b.s.services["mysql"] = true
	b.run(20 * time.Minute)
	b.want()
	b.s.services["nginx"] = true
	b.run(time.Minute)
	b.want("Nginx volvió")
}

func TestOutages(t *testing.T) {
	b := newBench(t)
	b.m.Started(b.now, "a")
	b.run(10 * time.Minute)
	b.s.online = false
	b.run(20 * time.Minute)
	b.want()
	b.s.online = true
	b.run(time.Minute)
	b.want("El servidor estuvo sin internet")

	b.now = b.now.Add(time.Minute)
	b.m.Started(b.now, "b")
	b.want() // un reinicio rápido
	b.now = b.now.Add(3 * time.Hour)
	b.m.Started(b.now, "c")
	b.want("El servidor estuvo caído")
	b.now = b.now.Add(time.Hour)
	b.m.Started(b.now, "c")
	b.want("Las alertas estuvieron apagadas")
}

func TestLogins(t *testing.T) {
	b := newBench(t)
	feed := func(line string, times int) {
		for range times {
			b.now = b.now.Add(time.Second)
			if f := parseSSH(line); f != nil {
				f(b.m, b.now)
			}
		}
	}
	feed("Failed password for root from 203.0.113.9 port 4021 ssh2", 4)
	b.want()
	feed("Failed password for invalid user admin from 203.0.113.9 port 4021 ssh2", 200)
	al, _ := b.a.Snapshot()
	if al[len(al)-1].IP != "203.0.113.9" {
		t.Fatalf("%+v", al)
	}
	b.want("Intentan entrar por SSH", "Ataque de contraseñas por SSH")
	feed("Accepted password for root from 203.0.113.9 port 4021 ssh2", 1)
	b.want("Entraron por SSH tras fallar varias veces", "Acceso nuevo por SSH")

	b.now = b.now.Add(2 * time.Hour)
	feed("Accepted publickey for ana from 192.168.1.5 port 50000 ssh2: ED25519 SHA256:x", 3)
	al, _ = b.a.Snapshot()
	if len(al) != 1 || al[0].IP != "" {
		t.Fatalf("no se debe ofrecer bloquear una IP local: %+v", al)
	}
	b.take()

	// Un nombre de usuario malicioso no puede culpar a otra dirección.
	feed("Failed password for invalid user x from 8.8.8.8 port 22 ssh2 from 203.0.113.50 port 99 ssh2", 10)
	feed("Failed password for invalid user x from 8.8.8.8 port 22 ssh2\nfrom", 10)
	al, _ = b.a.Snapshot()
	if len(al) != 1 || al[0].IP != "203.0.113.50" {
		t.Fatalf("%+v", al)
	}
	b.take()

	if parseAaPanel("Login success") != nil {
		t.Fatal("un acceso correcto contó como fallo")
	}
	for range 10 {
		parseAaPanel("Password is incorrect, Username:****, Password:******, Login IP:198.51.100.7")(b.m, b.now)
	}
	b.want("Intentan entrar por aaPanel")
}

func TestAttackFlood(t *testing.T) {
	b := newBench(t)
	for i := range 3000 {
		for range 10 {
			b.m.FailedLogin(b.now, fmt.Sprint("SSH", i%50), fmt.Sprintf("203.0.%d.%d", i/250, i%250))
		}
	}
	got := b.take()
	if len(got) != maxAttacksPerHour+1 || got[len(got)-1] != "Ataque desde muchos orígenes" {
		t.Fatalf("%d alertas: %q", len(got), got)
	}
	// El límite de ataques no puede callar un acceso.
	b.m.Login(b.now, "SSH0", "root", "203.0.0.0")
	b.want("Entraron por SSH0 tras fallar varias veces", "Acceso nuevo por SSH0")
	for i := range 20000 {
		b.m.WebRequest(b.now, "a", webHit{ip: fmt.Sprint(i), score: 1, status: 404})
	}
	if n := len(b.m.web.hits); n > maxKeys {
		t.Fatalf("memoria sin límite: %d claves", n)
	}
}

func TestWeb(t *testing.T) {
	line := func(ip, req, status, extra string) string {
		return ip + ` - - [02/Jan/2026:03:00:00 +0000] "` + req + `" ` + status + ` 512 "-" "Mozilla"` + extra
	}
	for _, c := range []struct {
		line, ip string
		score    int
	}{
		{line("203.0.113.1", "GET / HTTP/1.1", "200", ""), "203.0.113.1", 0},
		{line("203.0.113.1", "GET /no HTTP/1.1", "404", ""), "203.0.113.1", 1},
		{line("203.0.113.1", "POST /wp-login.php HTTP/1.1", "200", ""), "203.0.113.1", 2},
		{line("203.0.113.1", "GET /.env HTTP/1.1", "200", ""), "203.0.113.1", 4},
		{line("203.0.113.1", "GET /?a=1%20UNION%20SELECT%201 HTTP/1.1", "200", ""), "203.0.113.1", 4},
		{line("127.0.0.1", "GET / HTTP/2.0", "200", ` "1.1.1.1, 203.0.113.77"`), "203.0.113.77", 0},
		{line("127.0.0.1", "GET / HTTP/2.0", "200", ""), "127.0.0.1", 0},
	} {
		if h, ok := parseWeb(c.line); !ok || h.ip != c.ip || h.score != c.score {
			t.Errorf("%s: %+v %v", c.line, h, ok)
		}
	}
	b := newBench(t)
	for range 10 {
		b.m.WebRequest(b.now, "tienda.mx", webHit{ip: "127.0.0.1", score: 4, status: 404})
	}
	b.run(time.Minute)
	al, _ := b.a.Snapshot()
	if len(al) != 1 || al[0].IP != "" || !strings.Contains(al[0].Body, "Cloudflare") {
		t.Fatalf("%+v", al)
	}
	b.take()
	for range 1300 {
		b.m.WebRequest(b.now, "tienda.mx", webHit{ip: "203.0.113.1"})
	}
	b.want("Tráfico fuera de lo normal")
}

func TestTail(t *testing.T) {
	path := filepath.Join(t.TempDir(), "log")
	write := func(s string, flag int) {
		f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|flag, 0o600)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = f.WriteString(s)
		f.Close()
	}
	var tl tail
	check := func(want string) {
		t.Helper()
		if got := strings.Join(tl.read(path), ","); got != want {
			t.Fatalf("%q, se esperaba %q", got, want)
		}
	}
	write("viejo\n", os.O_APPEND)
	check("")
	write("a\nb\nmed", os.O_APPEND)
	check("a,b")
	write("io\n", os.O_APPEND)
	check("medio")
	write("c\n", os.O_TRUNC)
	check("c")
	_ = os.Rename(path, path+".1")
	write("nuevo archivo más largo\n", os.O_APPEND)
	check("nuevo archivo más largo")
}

func TestAaPanelLog(t *testing.T) {
	python, err := exec.LookPath("python3")
	if err != nil {
		t.Skip("sin python3")
	}
	db := filepath.Join(t.TempDir(), "default.db")
	sql := func(s string) {
		if out, err := exec.Command(python, "-c", "import sqlite3,sys;c=sqlite3.connect(sys.argv[1]);c.executescript(sys.argv[2])", db, s).CombinedOutput(); err != nil {
			t.Fatal(string(out))
		}
	}
	sql("create table logs(id integer primary key, log text); insert into logs values(7,'viejo');")
	last, logs, err := readAaPanel(t.Context(), python, db, -1)
	if err != nil || last != 7 || parseAaPanel(logs[0]) != nil {
		t.Fatal(last, logs, err)
	}
	sql("insert into logs values(8,'uno'),(9,null),(10,'tres');")
	last, logs, err = readAaPanel(t.Context(), python, db, last)
	if err != nil || last != 10 || fmt.Sprintf("%q", logs) != `["uno" "" "tres"]` {
		t.Fatalf("%d %q %v", last, logs, err)
	}
	if last, logs, err = readAaPanel(t.Context(), python, db, last); err != nil || last != 10 || len(logs) != 0 {
		t.Fatal(last, logs, err)
	}
}

func TestRealMachine(t *testing.T) {
	var prev cpuTimes
	readCPU(&prev)
	s := takeSample(&prev)
	if s.memory <= 0 || s.memory >= 100 || s.cpu < 0 || s.cpu > 100 {
		t.Fatalf("%+v", s)
	}
	t.Logf("%+v", s)
}

func openNotifier(t *testing.T, url string) *Notifier {
	t.Helper()
	n, err := OpenNotifier(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	n.telegramAPI, n.metaAPI, n.retry, n.host = url, url, time.Millisecond, "casa"
	return n
}

var (
	tgToken = "123456789:" + strings.Repeat("a", 35)
	waToken = "EAA" + strings.Repeat("b", 60)
)

func TestChannels(t *testing.T) {
	got := make(chan string, 20)
	var status atomic.Int32
	status.Store(http.StatusOK)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		got <- r.URL.Path + " " + r.Header.Get("Authorization") + " " + string(b)
		w.WriteHeader(int(status.Load()))
		io.WriteString(w, `{"description":"chat not found"}`)
	}))
	defer srv.Close()
	n := openNotifier(t, srv.URL)
	if err := n.Set(Channels{Telegram: Telegram{On: true, Token: tgToken, Chat: "4242"},
		WhatsApp: WhatsApp{On: true, Token: waToken, PhoneID: "106540352242922", To: "+525512345678", Template: "alerta", Language: "es_MX"}}); err != nil {
		t.Fatal(err)
	}
	if bad := n.Channels().invalid(); bad != "" {
		t.Fatal(bad)
	}
	go n.Run(t.Context())
	n.Notify(Alert{Level: critical, Title: "Nginx se detuvo", Body: "Línea\nuna"})
	if m := <-got; !strings.HasPrefix(m, "/bot"+tgToken+"/sendMessage  ") || !strings.Contains(m, "casa: Nginx se detuvo") {
		t.Fatal(m)
	}
	m := <-got
	if !strings.HasPrefix(m, "/106540352242922/messages Bearer "+waToken) || !strings.Contains(m, `"text":"Nginx se detuvo. Línea una"`) || !strings.Contains(m, `"code":"es_MX"`) {
		t.Fatal(m)
	}

	// Un rechazo se explica y no se reintenta; una caída pasajera, sí.
	status.Store(http.StatusBadRequest)
	err := n.Test(t.Context(), "telegram")
	if err == nil || !strings.Contains(err.Error(), "chat not found") || strings.Contains(err.Error(), tgToken) {
		t.Fatal(err)
	}
	<-got
	srv.Close()
	err = n.Test(t.Context(), "telegram")
	var final *rejected
	if err == nil || errors.As(err, &final) || strings.Contains(err.Error(), tgToken) {
		t.Fatalf("el error no debe llevar el token: %v", err)
	}
}

func TestAlertsAPI(t *testing.T) {
	dir := t.TempDir()
	st, _ := OpenStore(dir)
	a, _ := OpenAlerts(dir)
	n := openNotifier(t, "http://127.0.0.1:1")
	h, err := newHandler(AgentConfig{Store: st, Target: "http://127.0.0.1:1", Alerts: a, Notifier: n})
	if err != nil {
		t.Fatal(err)
	}
	code, _ := st.NewPairing(time.Minute)
	token, _ := st.Pair(code, "iPhone")
	call := func(token, method, path, body string) (int, string) {
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		r.Header.Set(deviceHeader, token)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w.Code, w.Body.String()
	}
	for _, p := range [][2]string{{"GET", "/_mictlan/alerts/"}, {"PUT", "/_mictlan/alerts/channels"}, {"POST", "/_mictlan/alerts/test/app"}} {
		if c, _ := call("", p[0], p[1], "{}"); c != 403 {
			t.Fatalf("%v sin enlazar: %d", p, c)
		}
	}
	if c, b := call(token, "GET", "/_mictlan/alerts/", ""); c != 200 || !strings.Contains(b, `"alerts":[]`) {
		t.Fatal(c, b)
	}
	for _, bad := range []string{`{"disk":10,"cpu":90,"memory":90}`, `{"muted":["x"],"disk":90,"cpu":90,"memory":90}`, `no`} {
		if c, _ := call(token, "PUT", "/_mictlan/alerts/settings", bad); c != 400 {
			t.Fatalf("aceptó %s", bad)
		}
	}
	if c, _ := call(token, "PUT", "/_mictlan/alerts/settings", `{"muted":["cpu"],"disk":80,"cpu":90,"memory":90}`); c != 200 {
		t.Fatal(c)
	}
	if a.Raise(time.Now(), "x", 0, Alert{Kind: kindCPU}) {
		t.Fatal("avisó de algo apagado")
	}

	// Los secretos entran pero no salen.
	c, b := call(token, "PUT", "/_mictlan/alerts/channels", `{"telegram":{"on":true,"token":"`+tgToken+`","chat":"4242"}}`)
	if c != 200 || strings.Contains(b, tgToken) || !strings.Contains(b, masked) {
		t.Fatal(c, b)
	}
	var out struct{ Channels json.RawMessage }
	_ = json.Unmarshal([]byte(b), &out)
	if c, _ := call(token, "PUT", "/_mictlan/alerts/channels", string(out.Channels)); c != 200 || n.Channels().Telegram.Token != tgToken {
		t.Fatal("guardar sin cambios perdió el secreto")
	}
	if c, _ := call(token, "PUT", "/_mictlan/alerts/channels", `{"slack":{"on":true,"url":"http://127.0.0.1/"}}`); c != 400 {
		t.Fatal("aceptó una dirección que no es de Slack")
	}
	if fi, _ := os.Stat(n.path); fi.Mode().Perm() != 0o600 {
		t.Fatal(fi.Mode())
	}

	// La espera termina en cuanto llega algo.
	start := time.Now()
	time.AfterFunc(50*time.Millisecond, func() { a.Raise(time.Now(), "y", 0, Alert{Kind: kindDisk, Title: "Lleno"}) })
	if _, b := call(token, "GET", "/_mictlan/alerts/?after=0&wait=30", ""); !strings.Contains(b, "Lleno") || time.Since(start) > 5*time.Second {
		t.Fatal(b)
	}
	again, err := OpenAlerts(dir)
	if list, set := again.Snapshot(); err != nil || len(list) != 1 || set.Disk != 80 {
		t.Fatal("no sobrevivió a un reinicio", list, set, err)
	}
}

func TestMonitorRuns(t *testing.T) {
	a, _ := OpenAlerts(t.TempDir())
	ctx, cancel := context.WithTimeout(context.Background(), 300*time.Millisecond)
	defer cancel()
	RunMonitor(ctx, a, nil)
}
