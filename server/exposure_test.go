package main

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestSecretPath(t *testing.T) {
	for in, want := range map[string]string{
		"/.env": "/.env", "/app/.env.local?x=1": "/app/.env.local", "/.git/config": "/.git/config",
		"/backup.sql.gz": "/backup.sql.gz", "/wp-config.php.bak": "/wp-config.php.bak", "/%2eenv": "/%2eenv",
		// Nada que ejecute algo, salga de la carpeta o apunte a otra parte.
		"/wp-config.php": "", "/a?file=/.env": "", "/../.env": "", "/%2e%2e/.env": "", "//otro.com/.env": "",
		"http://otro.com/.env": "", "/.env/": "", "/index.html": "", "/x.php/.env": "",
		"/" + strings.Repeat("a", 300) + "/.env": "",
	} {
		if got := secretPath(in); got != want {
			t.Errorf("%s: %q", in, got)
		}
	}
}

func TestParseWebDetail(t *testing.T) {
	const pre = `127.0.0.1 - - [25/Dec/2026:22:50:14 +0000] "`
	for line, want := range map[string]webHit{
		pre + `GET /.env HTTP/1.1" 200 629 "-" "x"`:             {ip: "127.0.0.1", score: 4, file: "/.env", status: 200, size: 629},
		pre + `GET /.env HTTP/1.1" 200 - "-" "x"`:               {ip: "127.0.0.1", score: 4, file: "/.env", status: 200},
		pre + `HEAD /.env HTTP/1.1" 200 - "-" "x"`:              {ip: "127.0.0.1", score: 4, file: "/.env", status: 200, head: true},
		pre + `GET /.env HTTP/1.1" 200`:                         {ip: "127.0.0.1", score: 4, file: "/.env", status: 200, size: -1},
		pre + `POST /xmlrpc.php HTTP/1.1" 200 400 "-" "\xff\0"`: {ip: "127.0.0.1", score: 2, login: "xmlrpc", status: 200, size: 400},
		pre + `GET /.env\"x HTTP/1.1" 404 5 "-" "x"`:            {ip: "127.0.0.1", score: 4, file: `/.env\"x`, status: 404, size: 5},
	} {
		if got, ok := parseWeb(line); !ok || got.path == "" || func() bool { got.path = ""; return got != want }() {
			t.Errorf("%s\n%+v", line, got)
		}
	}
}

const home = "<!DOCTYPE html><html><body>Portada</body></html>"

// site imita un servidor web que contesta su portada a lo que no existe.
func site(t *testing.T, files map[string]string, missing int) (*checker, *[]string) {
	var seen []string
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		seen = append(seen, r.Host+r.URL.RequestURI())
		if body, ok := files[r.URL.Path]; ok {
			fmt.Fprint(w, body)
			return
		}
		w.WriteHeader(missing)
		fmt.Fprint(w, home)
	})
	s := httptest.NewServer(h)
	t.Cleanup(s.Close)
	c := newChecker()
	c.http, c.https = s.Listener.Addr().String(), "127.0.0.1:1"
	return c, &seen
}

func TestChecker(t *testing.T) {
	files := map[string]string{
		"/.env": "APP_ENV=production\nDB_PASSWORD=ultrasecreto\n", "/.git/config": "[core]\n\tbare = false\n",
		"/.git/HEAD": "ref: refs/heads/main\n", "/.git-credentials": "https://yo:clave@github.com\n",
		"/.aws/credentials": "[default]\naws_access_key_id = X\n", "/b.sql": "-- MySQL dump 10\n",
		"/backup.sql.gz": "\x1f\x8b\x08xx", "/.env.example": "DB_HOST=\n", "/.env.vacio": "",
		"/.env.json": `{"error":"no"}`, "/.env.html": "<!-- x --><html><p>APP_KEY=1</html>",
	}
	for _, missing := range []int{200, 404} {
		c, seen := site(t, files, missing)
		for p, want := range map[string]verdict{
			"/.env": exposed, "/.git/config": exposed, "/.git/HEAD": exposed, "/.git-credentials": exposed,
			"/.aws/credentials": exposed, "/b.sql": exposed, "/backup.sql.gz": exposed,
			"/.env.example": odd, "/.env.json": odd, "/.env.vacio": clean, "/.env.html": clean,
			"/.env.local": map[int]verdict{200: clean, 404: unsure}[missing],
		} {
			if got := c.check(context.Background(), "tienda.mx", p).verdict; got != want {
				t.Errorf("%d %s: %d, se esperaba %d", missing, p, got, want)
			}
		}
		if !strings.HasPrefix((*seen)[0], "tienda.mx/") {
			t.Error((*seen)[0])
		}
	}
	c, seen := site(t, files, 200)
	if f := c.check(context.Background(), "tienda.mx", ""); len(f.page) != 2 || f.page[0] != int64(len(home)) {
		t.Errorf("%+v", f)
	}
	*seen = nil
	if c.check(context.Background(), "tus sitios", "/.env").verdict != unsure || len(*seen) > 0 {
		t.Error("nombre de sitio no válido")
	}
	// Con HTTPS solo cuenta la respuesta del sitio dueño del certificado.
	s := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, files[r.URL.Path])
	}))
	defer s.Close()
	c.http, c.https = "127.0.0.1:1", s.Listener.Addr().String()
	for name, want := range map[string]verdict{"example.com": exposed, "tienda.mx": unsure} {
		if got := c.check(context.Background(), name, "/.env").verdict; got != want {
			t.Errorf("%s: %d", name, got)
		}
	}
}

func TestScanOutcome(t *testing.T) {
	type result struct {
		file string
		v    verdict
	}
	const ip = "127.0.0.1"
	probe := func(file string) webHit { return webHit{ip: ip, score: 4, file: file, status: 200, size: 629} }
	attack := func(size int64) webHit { return webHit{ip: ip, score: 4, status: 200, size: size} }
	for name, c := range map[string]struct {
		hits    []webHit
		results []result
		titles  []string // de la más vieja a la más nueva
		level   string
		body    string
	}{
		"rechazado": {[]webHit{{ip: ip, score: 4, file: "/.env", status: 404, size: 9}, {ip: ip, score: 4, file: "/.env", status: 200}},
			nil, []string{"no encontraron nada"}, info, "No tienes que hacer nada"},
		"portada": {[]webHit{probe("/.env"), attack(629)}, []result{{"/.env", clean}},
			[]string{"no encontraron nada"}, info, "página normal"},
		"expuesto": {[]webHit{probe("/.env"), probe("/x.sql")}, []result{{"/.env", exposed}, {"/x.sql", clean}},
			[]string{"Archivo expuesto en t.mx", "Un bot encontró algo en t.mx"}, critical, "Descargable: /.env. "},
		"raro": {[]webHit{probe("/.env")}, []result{{"/.env", odd}},
			[]string{"revisa una dirección"}, warning, "Abre /.env"},
		"sin respuesta": {[]webHit{probe("/.env")}, []result{{"/.env", unsure}},
			[]string{"falta comprobar"}, warning, "No se pudo saber"},
		"otra página": {[]webHit{attack(5000)}, nil,
			[]string{"falta comprobar"}, warning, "No se pudo saber"},
		"wordpress": {[]webHit{{ip: ip, score: 2, login: "wp-login", status: 302}}, nil,
			[]string{"revisa WordPress"}, warning, "Si no fuiste tú"},
		"contraseña mala": {[]webHit{{ip: ip, score: 2, login: "wp-login", status: 200, size: 9000}}, nil,
			[]string{"no encontraron nada"}, info, ""},
		"xmlrpc": {[]webHit{{ip: ip, score: 2, login: "xmlrpc", status: 200, size: 400}}, nil,
			[]string{"falta comprobar"}, warning, "xmlrpc.php"},
	} {
		t.Run(name, func(t *testing.T) {
			b := newBench(t)
			var asked []string
			b.m.check = func(_, file string) bool { asked = append(asked, file); return true }
			for range 10 {
				b.m.WebRequest(b.now, "t.mx", webHit{ip: ip, score: 4, status: 403})
			}
			for range 3 {
				for _, h := range c.hits {
					b.m.WebRequest(b.now, "t.mx", h)
				}
			}
			seen := map[string]bool{}
			for _, f := range asked {
				if seen[f] {
					t.Errorf("%q se comprobó dos veces", f)
				}
				seen[f] = true
			}
			if al, _ := b.a.Snapshot(); len(al) > 0 {
				t.Fatal("avisó sin comprobar")
			}
			b.m.Checked("t.mx", "", finding{page: []int64{629}})
			for _, r := range c.results {
				b.m.Checked("t.mx", r.file, finding{verdict: r.v})
			}
			b.run(30 * time.Minute)
			al, _ := b.a.Snapshot()
			if len(al) != len(c.titles) {
				t.Fatalf("%+v", al)
			}
			for i, want := range c.titles {
				if got := al[len(al)-1-i].Title; !strings.Contains(got, want) {
					t.Errorf("%q, se esperaba %q", got, want)
				}
			}
			if al[0].Level != c.level || !strings.Contains(al[0].Body, c.body) {
				t.Errorf("%+v", al[0])
			}
			if len(b.m.scans) != 0 {
				t.Error("el escaneo no se olvidó")
			}
		})
	}
}

// Una sola petición basta si el archivo está ahí, y apagar los ataques no lo calla.
func TestExposedAlone(t *testing.T) {
	b := newBench(t)
	set := b.a.Settings()
	set.Muted = []string{kindAttack}
	b.a.SetSettings(set)
	b.m.check = func(_, _ string) bool { return true }
	for i := range 3 {
		b.m.WebRequest(b.now, "t.mx", webHit{ip: fmt.Sprint("203.0.113.", i), score: 4, file: "/.env", status: 200, size: 40})
		b.m.Checked("t.mx", "/.env", finding{verdict: exposed})
		b.run(2 * time.Hour)
	}
	b.want("Archivo expuesto en t.mx")
}

func TestCheckLimits(t *testing.T) {
	b := newBench(t)
	n := 0
	b.m.check = func(_, _ string) bool { n++; return true }
	for i := range 500 {
		b.m.WebRequest(b.now, "t.mx", webHit{ip: "127.0.0.1", score: 4, file: fmt.Sprintf("/%d.sql", i), status: 200, size: 629})
	}
	if n != maxChecks {
		t.Errorf("%d comprobaciones", n)
	}
	b.run(5 * time.Minute) // nadie contesta: avisa igual, sin afirmar nada
	al, _ := b.a.Snapshot()
	if len(al) != 1 || !strings.Contains(al[0].Body, "en 500 de sus intentos") {
		t.Errorf("%+v", al)
	}
}
