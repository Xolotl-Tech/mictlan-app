package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"
)

const (
	// aaPanel no renueva con más margen, y Let's Encrypt limita cuántos
	// certificados da por semana.
	renewWithin = 30 * 24 * time.Hour
	// aaPanel espera a que Let's Encrypt visite el sitio.
	renewTimeout = 5 * time.Minute
	// Uno vencido desde hace más es de un sitio abandonado.
	forgetAfter = 30 * 24 * time.Hour
	day         = 24 * time.Hour
)

// certificate es el que sirve un sitio de esta máquina.
type certificate struct {
	Site     string    `json:"site"`
	Domains  []string  `json:"domains"`
	Issuer   string    `json:"issuer"`
	NotAfter time.Time `json:"notAfter"`
	// Por qué no se puede renovar desde la app: "issuer" (no es de Let's
	// Encrypt), "early" (todavía falta mucho) o "panel" (no es de aaPanel).
	// Vacío si se puede.
	Problem string `json:"problem,omitempty"`

	life       time.Duration
	selfSigned bool
	panel      bool // lo administra aaPanel
	pem        []byte
	leaf       []byte
}

func (c certificate) problem(now time.Time) string {
	switch {
	case !c.panel:
		return "panel"
	case c.Issuer != "Let's Encrypt":
		return "issuer"
	// Los de una dirección IP duran 6 días, y aaPanel espera a que falten 3.
	case c.NotAfter.Sub(now) > renewWithin || c.life < 10*day && c.NotAfter.Sub(now) > 3*day:
		return "early"
	}
	return ""
}

var (
	reCertFile = regexp.MustCompile(`(?mi)^\s*(?:ssl_certificate|SSLCertificateFile)\s+["']?([^\s;"']+)`)
	// aaPanel pone el tipo de proyecto delante del nombre del sitio.
	reProject = regexp.MustCompile(`^(?:node|java|go|python|other|html|net|proxy)_`)
)

// siteCertificates lee lo que Nginx y Apache tienen configurado bajo root. Un
// archivo que no se entiende se salta: puede ser de un sitio a medio borrar.
func siteCertificates(root string, now time.Time) []certificate {
	out := []certificate{}
	seen := map[string]bool{}
	for _, src := range []struct {
		pattern string
		panel   bool
	}{
		{aaPanelDir + "/vhost/nginx/*.conf", true},
		{aaPanelDir + "/vhost/apache/*.conf", true},
		{"/etc/nginx/sites-enabled/*", false},
		{"/etc/nginx/conf.d/*.conf", false},
		{"/etc/apache2/sites-enabled/*", false},
		{"/etc/httpd/conf.d/*.conf", false},
	} {
		files, _ := filepath.Glob(filepath.Join(root, src.pattern))
		for _, file := range files {
			for _, m := range reCertFile.FindAllStringSubmatch(readFile(file), -1) {
				c, err := readCertificate(filepath.Join(root, m[1]))
				if err != nil {
					continue
				}
				c.panel = src.panel
				if c.panel {
					c.Site = reProject.ReplaceAllString(strings.TrimSuffix(filepath.Base(file), ".conf"), "")
				} else {
					c.Site = c.Domains[0]
				}
				if seen[c.Site] {
					continue
				}
				seen[c.Site] = true
				c.Problem = c.problem(now)
				out = append(out, c)
			}
		}
	}
	slices.SortFunc(out, func(a, b certificate) int { return a.NotAfter.Compare(b.NotAfter) })
	return out
}

func readCertificate(path string) (certificate, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return certificate{}, err
	}
	block, _ := pem.Decode(data)
	if block == nil || block.Type != "CERTIFICATE" {
		return certificate{}, errors.New("no es un certificado")
	}
	x, err := x509.ParseCertificate(block.Bytes)
	if err != nil {
		return certificate{}, err
	}
	c := certificate{Domains: slices.Clone(x.DNSNames), NotAfter: x.NotAfter, life: x.NotAfter.Sub(x.NotBefore),
		selfSigned: bytes.Equal(x.RawIssuer, x.RawSubject), pem: data, leaf: block.Bytes}
	for _, ip := range x.IPAddresses {
		c.Domains = append(c.Domains, ip.String())
	}
	if len(c.Domains) == 0 {
		c.Domains = []string{x.Subject.CommonName}
	}
	c.Issuer = x.Issuer.CommonName
	if len(x.Issuer.Organization) > 0 {
		c.Issuer = x.Issuer.Organization[0]
	}
	return c, nil
}

// certStage dice qué tan urgente es: 0 nada, 1 aviso, 2 crítico, 3 vencido.
// aaPanel renueva cuando faltan 30 días, así que a los 14 ya falló varias
// veces. Los que duran menos avisan en proporción.
func certStage(c certificate, now time.Time) int {
	left := c.NotAfter.Sub(now)
	switch {
	case left <= 0:
		return 3
	case left <= min(3*day, c.life/20):
		return 2
	case left <= min(14*day, c.life/6):
		return 1
	}
	return 0
}

// Certificates avisa una vez por etapa de cada certificado, también a través
// de reinicios.
func (m *Monitor) Certificates(now time.Time, list []certificate) {
	for _, c := range list {
		if c.selfSigned || now.Sub(c.NotAfter) > forgetAfter {
			continue
		}
		stage := certStage(c, now)
		expires := c.NotAfter.Unix()
		m.a.mu.Lock()
		last := m.a.st.Certs[c.Site]
		if stage == 0 {
			delete(m.a.st.Certs, c.Site)
		} else {
			m.a.st.Certs[c.Site] = certNotice{expires, stage}
		}
		m.a.mu.Unlock()
		if stage == 0 || last.Expires == expires && last.Stage >= stage {
			continue
		}
		al := Alert{Kind: kindSSL, Level: critical}
		switch stage {
		case 3:
			al.Title = "Venció el SSL de " + c.Site
			al.Body = "Los visitantes ven un aviso de sitio no seguro, o no pueden entrar."
		case 2:
			al.Title = "El SSL de " + c.Site + " vence " + inTime(c.NotAfter.Sub(now))
			al.Body = "Al vencer, los visitantes verán un aviso de sitio no seguro."
		default:
			al.Level = warning
			al.Title = "El SSL de " + c.Site + " vence " + inTime(c.NotAfter.Sub(now))
			al.Body = "Al vencer, los visitantes verán un aviso de sitio no seguro."
		}
		switch c.problem(now) {
		case "":
			al.Cert = c.Site
			al.Body += " aaPanel ya debió renovarlo solo; puedes intentarlo desde la app."
		case "issuer":
			al.Body += " Es de " + c.Issuer + ": se renueva donde lo sacaste."
		case "panel":
			al.Body += " Revisa certbot en el servidor."
		}
		m.a.Raise(now, "ssl "+c.Site, 0, al)
	}
}

func inTime(d time.Duration) string {
	if d < time.Hour {
		return "en menos de una hora"
	}
	if d > 2*day {
		d += day / 2 // 9 días y 23 horas son 10 días
	}
	return "en " + spell(d)
}

func watchCertificates(ctx context.Context, out chan<- func(*Monitor, time.Time)) {
	for wait := time.Minute; ; wait = time.Hour {
		select {
		case <-ctx.Done():
			return
		case <-time.After(wait):
		}
		list := siteCertificates("/", time.Now())
		select {
		case out <- func(m *Monitor, now time.Time) { m.Certificates(now, list) }:
		case <-ctx.Done():
			return
		}
	}
}

// Renewer le pide a aaPanel que renueve. Lo hace el agente y no el teléfono
// porque tarda más de lo que Cloudflare deja abierta una petición, y así sigue
// aunque se cierre la app.
type Renewer struct {
	dir    aaPanel
	target *url.URL
	client *http.Client
	alerts *Alerts
	root   string

	mu      sync.Mutex
	busy    string            // sitio que se está renovando
	current certificate       // el que tenía al empezar
	results map[string]string // último error de cada sitio; vacío si salió bien
}

func newRenewer(dir aaPanel, target *url.URL, t http.RoundTripper, a *Alerts) *Renewer {
	return &Renewer{dir: dir, target: target, alerts: a, root: "/", results: map[string]string{},
		client: &http.Client{Transport: t, Timeout: renewTimeout}}
}

func (r *Renewer) handler() http.Handler {
	mux := http.NewServeMux()
	state := func(w http.ResponseWriter) {
		type row struct {
			certificate
			Busy  bool   `json:"busy,omitempty"`
			Error string `json:"error,omitempty"`
		}
		rows := []row{}
		list := siteCertificates(r.root, time.Now())
		r.mu.Lock()
		// aaPanel reescribe el archivo mientras renueva: si justo no se puede
		// leer, el sitio no debe desaparecer de la app.
		if r.busy != "" && !slices.ContainsFunc(list, func(c certificate) bool { return c.Site == r.busy }) {
			list = append(list, r.current)
		}
		for _, c := range list {
			rows = append(rows, row{c, c.Site == r.busy, r.results[c.Site]})
		}
		r.mu.Unlock()
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{"certificates": rows})
	}
	fail := func(w http.ResponseWriter, status int, text string) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": text})
	}
	mux.HandleFunc("GET /_mictlan/ssl/", func(w http.ResponseWriter, _ *http.Request) { state(w) })
	mux.HandleFunc("POST /_mictlan/ssl/renew", func(w http.ResponseWriter, q *http.Request) {
		var in struct{ Site string }
		if json.NewDecoder(http.MaxBytesReader(w, q.Body, 4096)).Decode(&in) != nil {
			fail(w, http.StatusBadRequest, "Datos no válidos.")
			return
		}
		list := siteCertificates(r.root, time.Now())
		i := slices.IndexFunc(list, func(c certificate) bool { return c.Site == in.Site })
		if i < 0 || list[i].Problem != "" || !r.dir.serves(r.target) {
			fail(w, http.StatusConflict, "Este certificado no se puede renovar desde la app.")
			return
		}
		r.mu.Lock()
		if r.busy != "" {
			busy := r.busy
			r.mu.Unlock()
			if busy != in.Site {
				fail(w, http.StatusConflict, "Ya se está renovando el de "+busy+". Espera a que termine.")
				return
			}
		} else {
			r.busy, r.current = in.Site, list[i]
			delete(r.results, in.Site)
			r.mu.Unlock()
			go r.run(list[i])
		}
		state(w)
	})
	return mux
}

func (r *Renewer) run(c certificate) {
	problem := r.renew(c)
	r.mu.Lock()
	r.busy = ""
	r.results[c.Site] = problem
	r.mu.Unlock()
	if r.alerts == nil {
		return
	}
	al := Alert{Kind: kindSSL, Level: info, Title: "Se renovó el SSL de " + c.Site, Body: "Quedó instalado en el sitio."}
	if problem != "" {
		al = Alert{Kind: kindSSL, Level: warning, Title: "No se pudo renovar el SSL de " + c.Site, Body: problem, Cert: c.Site}
	}
	r.alerts.Raise(time.Now(), "renew "+c.Site, 0, al)
}

const (
	cannotRenew   = "aaPanel no pudo renovarlo. "
	cannotInstall = "aaPanel sacó el certificado nuevo, pero no pudo instalarlo en el sitio. Hazlo desde el panel, en el sitio, SSL."
)

// install pone en el sitio el certificado que aaPanel ya sacó. La 6.8 no lo
// instala si Let's Encrypt cambió de intermedio, tampoco al renovar sola, y
// contesta que todo salió bien. tried es falso si no hay uno más nuevo.
func (r *Renewer) install(c certificate, saved, token string) (installed, tried bool) {
	if saved == "" {
		return false, false
	}
	next, err := readCertificate(filepath.Join(saved, "fullchain.pem"))
	if err != nil || !next.NotAfter.After(c.NotAfter) || !sameSet(next.Domains, c.Domains) {
		return false, false
	}
	key := readFile(filepath.Join(saved, "privkey.pem"))
	if _, err := tls.X509KeyPair(next.pem, []byte(key)); err != nil {
		return false, false
	}
	_, err = r.ask("/site", "SetSSL", url.Values{"type": {"1"}, "siteName": {c.Site}, "key": {key}, "csr": {string(next.pem)}}, token)
	if err != nil {
		log.Printf("ssl: %s: %v", c.Site, err)
	}
	return r.renewed(c), true
}

// renew no se fía de lo que conteste aaPanel, que según la versión no dice
// nada: solo cuenta que el sitio tenga un certificado que venza después.
func (r *Renewer) renew(c certificate) string {
	index, saved, err := r.dir.certIndex(c)
	if err != nil {
		log.Printf("ssl: %s: %v", c.Site, err)
		return "aaPanel no tiene los datos para renovar este certificado. Sácalo de nuevo desde el panel, en el sitio, SSL, Let's Encrypt."
	}
	token, problem := r.dir.token()
	if problem == "api-ip" {
		return "Falta 127.0.0.1 en las direcciones permitidas de la API de aaPanel. Pulsa «Permitir a Mictlan» en el plugin."
	} else if problem != "" {
		return "La API de aaPanel está apagada. Enciéndela con el botón del plugin."
	}
	if installed, tried := r.install(c, saved, token); installed {
		return ""
	} else if tried {
		return cannotInstall
	}
	started := time.Now()
	answer, err := r.ask("/acme", "renew_cert", url.Values{"index": {index}}, token)
	if err != nil {
		log.Printf("ssl: %s: %v", c.Site, err)
	}
	if r.renewed(c) {
		return ""
	}
	if installed, tried := r.install(c, saved, token); installed {
		return ""
	} else if tried {
		return cannotInstall
	}
	if err != nil {
		return cannotRenew + "No contestó a tiempo; revisa en unos minutos si ya cambió la fecha."
	}
	return cannotRenew + r.dir.renewReason(answer, started)
}

// ask no guarda ni enseña la respuesta: en aaPanel 6.8 trae la clave privada.
func (r *Renewer) ask(path, action string, form url.Values, token string) ([]byte, error) {
	u := r.target.JoinPath(path)
	u.RawQuery = "action=" + action
	res, err := r.client.Post(u.String(), "application/x-www-form-urlencoded", strings.NewReader(form.Encode()+signature(token)))
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	return io.ReadAll(io.LimitReader(res.Body, 64<<10))
}

func (r *Renewer) renewed(c certificate) bool {
	return slices.ContainsFunc(siteCertificates(r.root, time.Now()), func(now certificate) bool {
		return now.Site == c.Site && now.NotAfter.After(c.NotAfter)
	})
}

// renewReason busca el motivo en la respuesta y, si no lo trae, en el registro
// que aaPanel escribe al renovar.
func (dir aaPanel) renewReason(answer []byte, since time.Time) string {
	text := string(answer)
	path := filepath.Join(string(dir), "logs/letsencrypt.log")
	if st, err := os.Stat(path); err == nil && !st.ModTime().Before(since.Add(-time.Second)) {
		text += "\n" + readFile(path)
	}
	low := strings.ToLower(text)
	has := func(words ...string) bool {
		return slices.ContainsFunc(words, func(w string) bool { return strings.Contains(low, w) })
	}
	switch {
	case has("ratelimited", "too many"):
		return "Let's Encrypt no da más certificados a este dominio por ahora. Prueba mañana."
	case has("nxdomain", "no valid ip", "dns problem"):
		return "El dominio no apunta a ningún servidor; revisa su DNS."
	case has("unauthorized", "invalid response", "timeout during connect", "connection refused", "verification failed", "verify"):
		return "Let's Encrypt no pudo entrar al sitio para comprobar que es tuyo. Revisa que el dominio llegue a este servidor por http."
	}
	return "Mira el motivo en aaPanel, en el registro de Let's Encrypt."
}

// certIndex es como aaPanel llama a un certificado al renovarlo: en las
// versiones nuevas, la carpeta donde guarda su copia; antes, el número del
// pedido. saved es la carpeta donde esas de antes dejan el nuevo.
func (dir aaPanel) certIndex(c certificate) (index, saved string, err error) {
	if _, err := os.Stat(filepath.Join(string(dir), "class_v2/ssl_domainModelV2")); err == nil {
		copies, _ := filepath.Glob(filepath.Join(string(dir), "vhost/ssl_saved/*/fullchain.pem"))
		for _, file := range copies {
			if copied, err := readCertificate(file); err == nil && bytes.Equal(copied.leaf, c.leaf) {
				return filepath.Base(filepath.Dir(file)), "", nil
			}
		}
		return "", "", errors.New("aaPanel no guarda copia de este certificado")
	}
	var conf struct {
		Orders map[string]struct {
			Domains []string
			Path    string `json:"save_path"`
		}
	}
	raw, err := os.ReadFile(filepath.Join(string(dir), "config/letsencrypt.json"))
	if err != nil {
		return "", "", err
	}
	if err := json.Unmarshal(raw, &conf); err != nil {
		return "", "", err
	}
	var newest time.Time
	for id, o := range conf.Orders {
		if o.Path == "" || !sameSet(o.Domains, c.Domains) {
			continue
		}
		path := o.Path
		if !filepath.IsAbs(path) {
			path = filepath.Join(string(dir), path)
		}
		last, err := readCertificate(filepath.Join(path, "fullchain.pem"))
		if err != nil {
			continue
		}
		// Puede haber varios pedidos del mismo dominio: gana el más reciente.
		if index == "" || last.NotAfter.After(newest) {
			index, saved, newest = id, path, last.NotAfter
		}
	}
	if index != "" {
		return index, saved, nil
	}
	return "", "", fmt.Errorf("ningún pedido corresponde a %v", c.Domains)
}

func sameSet(a, b []string) bool {
	a, b = slices.Clone(a), slices.Clone(b)
	slices.Sort(a)
	slices.Sort(b)
	return slices.Equal(a, b)
}
