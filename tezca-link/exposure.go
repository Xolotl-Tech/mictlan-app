package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"path"
	"regexp"
	"slices"
	"strings"
	"time"
)

// Cuando un bot pide un archivo delicado y el sitio contesta que sí, se pide lo
// mismo desde aquí para saber si de verdad se entrega: muchos sitios responden
// 200 con su portada a cualquier cosa. El contenido se mira en memoria y se
// descarta; nunca se guarda, se registra ni sale en una alerta.

type verdict int

const (
	unsure  verdict = iota // no se pudo comprobar
	clean                  // devuelve una página normal, no el archivo
	odd                    // devuelve algo que no se reconoce
	exposed                // devuelve el archivo
)

// finding es el resultado de comprobar un sitio. page son los tamaños de su
// respuesta a una dirección que no existe.
type finding struct {
	verdict verdict
	page    []int64
}

// Solo lectura de archivos: nunca se repite un ataque, ni nada que ejecute algo.
var (
	reSecret  = regexp.MustCompile(`(?i)/\.(env|git|aws|ssh)|wp-config|` + backupFile)
	reExample = regexp.MustCompile(`(?i)example|sample|template|\.dist$`)
	reRuns    = regexp.MustCompile(`(?i)\.(php\d?|phtml|cgi|pl|py|asp|aspx|jsp)(/|$)`)
	reHost    = regexp.MustCompile(`^(?i)[a-z0-9-]+(\.[a-z0-9-]+)+$`)

	reEnv   = regexp.MustCompile(`(?m)^[ \t]*(export[ \t]+)?[A-Z][A-Z0-9_]{2,}[ \t]*=`)
	reINI   = regexp.MustCompile(`(?im)^[ \t]*(\[(core|remote|user|credential|default|profile)\b|aws_(access|secret))`)
	reRef   = regexp.MustCompile(`^(ref: refs/|[0-9a-f]{40}\s)`)
	reCreds = regexp.MustCompile(`(?m)^https?://[^/\s:]+:[^@\s]+@`)
	reSQL   = regexp.MustCompile(`(?i)\b(create table|insert into|drop table)\b|-- (mysql|mariadb|postgresql)`)
)

const backupFile = `\.(sql|bak)(\.(gz|zip|bz2|xz))?(\?|$)|/(backup|dump|database|db|www|wwwroot)[^/?]*\.(zip|tar|tgz|gz|rar|7z)(\?|$)`

// secretPath da la ruta que se puede comprobar, o "" si no es un archivo.
func secretPath(target string) string {
	p, _, _ := strings.Cut(target, "?")
	u, err := url.ParseRequestURI(p)
	if err != nil || u.Host != "" || len(p) > 300 || !strings.HasPrefix(p, "/") || strings.HasPrefix(p, "//") ||
		strings.Contains(u.Path, "..") || strings.HasSuffix(p, "/") || !reSecret.MatchString(u.Path) || reRuns.MatchString(u.Path) {
		return ""
	}
	return p
}

// recognize dice si data parece el archivo que se pedía en p.
func recognize(p string, data []byte) verdict {
	head := bytes.ToLower(bytes.TrimSpace(data[:min(len(data), 2048)]))
	if len(head) == 0 || bytes.HasPrefix(head, []byte("<!doctype html")) || bytes.Contains(head, []byte("<html")) {
		return clean
	}
	if reExample.MatchString(p) {
		return odd // una plantilla no suele llevar claves
	}
	for _, magic := range []string{"\x1f\x8b", "PK\x03\x04", "BZh", "\xfd7zXZ", "Rar!", "7z\xbc\xaf"} {
		if bytes.HasPrefix(data, []byte(magic)) {
			return exposed
		}
	}
	if bytes.Contains(data, []byte("PRIVATE KEY-----")) || bytes.Contains(data, []byte("DB_PASSWORD")) {
		return exposed
	}
	for _, re := range []*regexp.Regexp{reEnv, reINI, reRef, reCreds, reSQL} {
		if re.Match(data) {
			return exposed
		}
	}
	return odd
}

// checker pregunta a los sitios de esta máquina, sin salir a internet.
type checker struct {
	agent       string // para no contarse a sí mismo como atacante
	http, https string
}

func newChecker() *checker {
	id := make([]byte, 12)
	_, _ = rand.Read(id)
	return &checker{"tezca-link-" + hex.EncodeToString(id), "127.0.0.1:80", "127.0.0.1:443"}
}

type answer struct {
	status int
	size   int64 // -1 si es más de lo que se lee
	sum    [32]byte
	data   []byte
}

func (c *checker) get(ctx context.Context, scheme, site, p string, gzip bool) (answer, error) {
	u, err := url.ParseRequestURI(p)
	if err != nil {
		return answer{}, err
	}
	u.Scheme, u.Host = scheme, site
	addr := c.http
	if scheme == "https" {
		addr = c.https
	}
	tr := &http.Transport{
		DisableCompression: true, DisableKeepAlives: true,
		DialContext: func(ctx context.Context, _, _ string) (net.Conn, error) {
			return (&net.Dialer{Timeout: 3 * time.Second}).DialContext(ctx, "tcp", addr)
		},
		// Es esta misma máquina, y el certificado puede ser propio. Sí importa
		// que sea el de este sitio: si no, contestaría otro.
		TLSClientConfig: &tls.Config{InsecureSkipVerify: true, VerifyConnection: func(cs tls.ConnectionState) error {
			return cs.PeerCertificates[0].VerifyHostname(site)
		}},
	}
	client := http.Client{Transport: tr, Timeout: 8 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	req := (&http.Request{Method: "GET", URL: u, Header: http.Header{"User-Agent": {c.agent}}}).WithContext(ctx)
	if gzip {
		req.Header.Set("Accept-Encoding", "gzip")
	}
	res, err := client.Do(req)
	if err != nil {
		return answer{}, err
	}
	defer res.Body.Close()
	const limit = 256 << 10
	data, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil {
		return answer{}, err
	}
	a := answer{res.StatusCode, int64(len(data)), sha256.Sum256(data), data}
	if a.size > limit {
		a.size = -1
	}
	return a, nil
}

// check comprueba p, o solo cómo es una página que no existe si p es "".
func (c *checker) check(ctx context.Context, site, p string) (out finding) {
	if !reHost.MatchString(site) {
		return
	}
	dir, ext := "/", ""
	if p != "" {
		dir, ext = path.Dir(p), path.Ext(p)
	}
	missing := path.Join(dir, "no-existe-"+c.agent+ext)
	for _, scheme := range []string{"https", "http"} {
		page, err := c.get(ctx, scheme, site, missing, false)
		if err != nil {
			continue
		}
		if page.status == 200 && p == "" {
			out.page = append(out.page, page.size)
			if z, err := c.get(ctx, scheme, site, missing, true); err == nil {
				out.page = append(out.page, z.size)
			}
		}
		if p == "" {
			continue
		}
		got, err := c.get(ctx, scheme, site, p, false)
		// Al bot se le contestó que sí. Si aquí es que no, puede que conteste
		// otro sitio: no se afirma nada.
		if err != nil || got.status != 200 {
			continue
		}
		v := clean
		if page.status != 200 || page.sum != got.sum {
			v = recognize(p, got.data)
		}
		out.verdict = max(out.verdict, v)
	}
	return
}

// webHit es una línea del registro de un sitio.
type webHit struct {
	ip     string
	score  int    // lo sospechosa que es; las normales valen 0
	file   string // el archivo delicado que pide, si pide uno
	login  string // "wp-login" o "xmlrpc", si es un intento de entrar
	status int
	size   int64 // -1 si el registro no lo dice
	head   bool
	path   string // tal como se pidió, solo si es sospechosa
}

// answered: el sitio entregó algo, o confirmó que existe.
func (h webHit) answered() bool {
	return h.status == 200 || h.status == 206 || h.status == 304
}
func (h webHit) empty() bool { return h.size == 0 && !h.head && h.status != 304 }

const (
	maxScans  = 500
	maxChecks = 60 // por sitio y hora
	checkTTL  = time.Hour
)

// scan es lo que un origen le está haciendo a un sitio.
type scan struct {
	site, ip     string
	hot          time.Time // cuándo se confirmó como ataque
	last         time.Time
	reported     bool
	files        map[string]bool
	sizes        map[int64]int // respuestas a ataques que no son un archivo
	extra        int           // lo que no se pudo comprobar
	entered, xml bool
	shapes       map[string]int // lo que Cloudflare podría bloquear
	samples      []string
}

type checked struct {
	at       time.Time
	done     bool
	verdict  verdict
	reported bool
}

type siteChecks struct {
	files map[string]*checked
	page  []int64
	base  time.Time // cuándo se pidió la página que no existe
	ready bool
}

func (m *Monitor) track(now time.Time, site string, h webHit) *scan {
	key := site + " " + h.ip
	s := m.scans[key]
	if s != nil && s.reported && now.Sub(s.hot) >= time.Hour {
		s = nil // sigue atacando: otro resumen
		delete(m.scans, key)
	}
	if s == nil {
		if len(m.scans) >= maxScans {
			return nil
		}
		s = &scan{site: site, ip: h.ip, files: map[string]bool{}, sizes: map[int64]int{}}
		m.scans[key] = s
	}
	s.last = now
	s.note(h.path)
	if h.login == "" && (!h.answered() || h.empty()) {
		return s
	}
	switch {
	case h.login == "wp-login":
		s.entered = s.entered || h.status == 302
	case h.login == "xmlrpc":
		s.xml = s.xml || h.status == 200
	case h.score < 4:
	case h.file == "":
		if h.size < 0 || len(s.sizes) >= maxChecks && s.sizes[h.size] == 0 {
			s.extra++
		} else {
			s.sizes[h.size]++
		}
		m.want(now, site, "")
	case m.want(now, site, h.file):
		s.files[h.file] = true
	default:
		s.extra++
	}
	return s
}

// want pide comprobar un archivo si no se hizo hace poco. Dice si se hará.
func (m *Monitor) want(now time.Time, site, file string) bool {
	sc := m.sites[site]
	if sc == nil {
		if len(m.sites) >= maxScans {
			return false
		}
		sc = &siteChecks{files: map[string]*checked{}}
		m.sites[site] = sc
	}
	if file == "" {
		if now.Sub(sc.base) >= checkTTL && m.check != nil && m.check(site, "") {
			sc.base, sc.ready = now, false
		}
		return true
	}
	if sc.files[file] != nil {
		return true
	}
	if len(sc.files) >= maxChecks || m.check == nil || !m.check(site, file) {
		return false
	}
	sc.files[file] = &checked{at: now}
	return true
}

// Checked recibe el resultado de una comprobación.
func (m *Monitor) Checked(site, file string, f finding) {
	sc := m.sites[site]
	if sc == nil {
		return
	}
	if file == "" {
		sc.page, sc.ready = f.page, true
	} else if c := sc.files[file]; c != nil {
		c.done, c.verdict = true, f.verdict
	}
}

// settle avisa de lo expuesto en cuanto se sabe, y resume cada escaneo cuando
// se calma, para que una sola alerta diga cómo terminó.
func (m *Monitor) settle(now time.Time) {
	for site, sc := range m.sites {
		var found []string
		for file, c := range sc.files {
			if c.done && c.verdict == exposed && !c.reported {
				c.reported = true
				found = append(found, file)
			}
		}
		if len(found) > 0 {
			slices.Sort(found)
			m.a.Raise(now, "exposed "+site+found[0], 0, Alert{Kind: kindExposed, Level: critical,
				Title: "Archivo expuesto en " + site,
				Body: "Cualquiera puede descargar " + listPaths(found) + ", y un bot ya lo pidió. Bórralo de la carpeta pública o " +
					"bloquéalo ahora, y cambia las contraseñas y claves que contenga."})
		}
	}
	for key, s := range m.scans {
		quiet := now.Sub(s.last)
		if !s.hot.IsZero() && !s.reported && (now.Sub(s.hot) >= 3*time.Minute || quiet >= 30*time.Second && !m.pending(s)) {
			s.reported = true
			m.summarize(now, s)
		}
		if quiet > 10*time.Minute {
			delete(m.scans, key)
		}
	}
	for site, sc := range m.sites {
		for file, c := range sc.files {
			if now.Sub(c.at) > checkTTL && (c.verdict != exposed || now.Sub(c.at) > 24*time.Hour) {
				delete(sc.files, file)
			}
		}
		if len(sc.files) == 0 && now.Sub(sc.base) > checkTTL {
			delete(m.sites, site)
		}
	}
}

func (m *Monitor) pending(s *scan) bool {
	sc := m.sites[s.site]
	if sc == nil {
		return false
	}
	for f := range s.files {
		if c := sc.files[f]; c != nil && !c.done {
			return true
		}
	}
	return len(s.sizes) > 0 && !sc.ready
}

func (m *Monitor) summarize(now time.Time, s *scan) {
	from, ip := s.ip, blockable(s.ip)
	if ip == "" {
		from = "Alguien, a través de Cloudflare,"
	}
	body := from + " probó direcciones y accesos típicos de un ataque."
	var found, look []string
	missed := s.extra
	sc := m.sites[s.site]
	if sc == nil {
		sc = &siteChecks{}
	}
	for f := range s.files {
		c := sc.files[f]
		switch {
		case c == nil || !c.done || c.verdict == unsure:
			missed++
		case c.verdict == exposed:
			found = append(found, f)
		case c.verdict == odd:
			look = append(look, f)
		}
	}
	for size, n := range s.sizes {
		if !slices.Contains(sc.page, size) {
			missed += n
		}
	}
	slices.Sort(found)
	slices.Sort(look)

	al := Alert{Kind: kindAttack, Level: warning, IP: ip}
	switch {
	case len(found) > 0:
		al.Level, al.Title = critical, "Un bot encontró algo en "+s.site
	case s.entered:
		al.Title = "Buscan fallos en " + s.site + ": revisa WordPress"
	case len(look) > 0:
		al.Title = "Buscan fallos en " + s.site + ": revisa una dirección"
	case missed > 0 || s.xml:
		al.Title = "Buscan fallos en " + s.site + ": falta comprobar"
	default:
		al.Level, al.Title = info, "Buscaron fallos en "+s.site+" y no encontraron nada"
		body += " El sitio lo rechazó o contestó con su página normal. No tienes que hacer nada."
	}
	if len(found) > 0 {
		body += " Descargable: " + listPaths(found) + ". Quítalo ya y cambia sus claves."
	}
	if s.entered {
		body += " Hubo un acceso a WordPress que parece correcto. Si no fuiste tú, cambia la contraseña."
	}
	if len(look) > 0 {
		body += " Abre " + listPaths(look) + ": contesta algo que no es tu página normal."
	}
	if missed > 0 {
		body += fmt.Sprintf(" No se pudo saber qué obtuvo en %d de sus intentos.", missed)
	}
	if s.xml {
		body += " Usó xmlrpc.php, y el registro no dice si acertó una contraseña."
	}
	al.Body = body
	if m.a.Raise(now, "web "+s.site+" "+s.ip, time.Hour, al) && m.scanned != nil {
		m.scanned(s.report())
	}
}

func listPaths(paths []string) string {
	var out []string
	for _, p := range paths[:min(len(paths), 3)] {
		if len(p) > 60 {
			p = p[:60] + "…"
		}
		out = append(out, p)
	}
	s := strings.Join(out, ", ")
	if n := len(paths) - 3; n > 0 {
		s += fmt.Sprintf(" y %d más", n)
	}
	return s
}
