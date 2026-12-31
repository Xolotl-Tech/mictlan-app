package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/md5"
	"crypto/rand"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"math/big"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

var sslTestKey, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)

func sslTestCert(t *testing.T, issuer string, from, to time.Time, names ...string) []byte {
	t.Helper()
	ca := &x509.Certificate{SerialNumber: big.NewInt(1), Subject: pkix.Name{Organization: []string{issuer}, CommonName: "R1"}}
	serial, _ := rand.Int(rand.Reader, big.NewInt(1<<60))
	der, err := x509.CreateCertificate(rand.Reader, &x509.Certificate{SerialNumber: serial, NotBefore: from, NotAfter: to,
		DNSNames: names, Subject: pkix.Name{CommonName: names[0]}}, ca, &sslTestKey.PublicKey, sslTestKey)
	if err != nil {
		t.Fatal(err)
	}
	return pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})
}

func sslTestKeyPEM(t *testing.T) string {
	t.Helper()
	der, err := x509.MarshalECPrivateKey(sslTestKey)
	if err != nil {
		t.Fatal(err)
	}
	return string(pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: der}))
}

func put(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
}

const testVhost = "/vhost/nginx/"

// putSite deja un sitio como lo escribe aaPanel.
func putSite(t *testing.T, root, name string, cert []byte) {
	t.Helper()
	file := aaPanelDir + "/vhost/cert/" + name + "/fullchain.pem"
	put(t, filepath.Join(root, file), string(cert))
	put(t, filepath.Join(root, aaPanelDir+testVhost+name+".conf"), `server {
    listen 443 ssl;
    #ssl_certificate /no/existe.pem;
    ssl_certificate    `+file+`;
    ssl_certificate_key    /www/server/panel/vhost/cert/`+name+`/privkey.pem;
}`)
}

func TestSiteCertificates(t *testing.T) {
	root, now := t.TempDir(), time.Now()
	le := "Let's Encrypt"
	from := now.Add(-80 * day)
	putSite(t, root, "tienda.com", sslTestCert(t, le, from, now.Add(10*day), "tienda.com", "www.tienda.com"))
	putSite(t, root, "node_api.com", sslTestCert(t, le, from, now.Add(60*day), "api.com"))
	putSite(t, root, "pagado.com", sslTestCert(t, "DigiCert Inc", from, now.Add(5*day), "pagado.com"))
	putSite(t, root, "roto.com", []byte("nada"))
	// El mismo sitio también está en Apache.
	put(t, filepath.Join(root, aaPanelDir+"/vhost/apache/tienda.com.conf"), "  SSLCertificateFile "+aaPanelDir+"/vhost/cert/tienda.com/fullchain.pem\n")
	put(t, filepath.Join(root, aaPanelDir+testVhost+"plano.com.conf"), "server { listen 80; }")
	put(t, filepath.Join(root, "/etc/letsencrypt/live/blog.com/fullchain.pem"), string(sslTestCert(t, le, from, now.Add(12*day), "blog.com")))
	put(t, filepath.Join(root, "/etc/nginx/sites-enabled/blog.com"), "ssl_certificate /etc/letsencrypt/live/blog.com/fullchain.pem; # managed by Certbot")

	var got []string
	for _, c := range siteCertificates(root, now) {
		got = append(got, c.Site+":"+c.Problem)
	}
	if s := strings.Join(got, " "); s != "pagado.com:issuer tienda.com: blog.com:panel api.com:early" {
		t.Fatal(s)
	}
}

func TestCertificateAlerts(t *testing.T) {
	dir := t.TempDir()
	a, err := OpenAlerts(dir)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now()
	m := NewMonitor(a, now)
	c := certificate{Site: "tienda.com", Issuer: "Let's Encrypt", NotAfter: now.Add(90 * day), life: 90 * day, panel: true}
	titles := func(at time.Duration, m *Monitor, a *Alerts) string {
		before, _ := a.Snapshot()
		for range 3 {
			m.Certificates(now.Add(at), []certificate{c})
		}
		after, _ := a.Snapshot()
		var out []string
		for _, al := range after[:len(after)-len(before)] {
			out = append(out, al.Level+" "+al.Title+" "+al.Cert)
		}
		return strings.Join(out, "|")
	}
	for _, step := range []struct {
		at   time.Duration
		want string
	}{
		{0, ""}, {75 * day, ""},
		{77 * day, "warning El SSL de tienda.com vence en 13 días tienda.com"},
		{80 * day, ""},
		{88 * day, "critical El SSL de tienda.com vence en 2 días tienda.com"},
		{90*day + time.Hour, "critical Venció el SSL de tienda.com tienda.com"},
		{95 * day, ""},
	} {
		if got := titles(step.at, m, a); got != step.want {
			t.Fatalf("a los %v: %q", step.at, got)
		}
	}
	// Reiniciar el agente no repite el aviso.
	a.mu.Lock()
	a.save()
	a.mu.Unlock()
	a2, err := OpenAlerts(dir)
	if err != nil {
		t.Fatal(err)
	}
	if got := titles(95*day, NewMonitor(a2, now), a2); got != "" {
		t.Fatal(got)
	}
	// Renovado, y vuelve a empezar.
	c.NotAfter = now.Add(180 * day)
	if got := titles(95*day, m, a) + titles(170*day, m, a); !strings.HasPrefix(got, "warning") {
		t.Fatal(got)
	}
	// Un certificado de 6 días no avisa toda su vida.
	c = certificate{Site: "ip", Issuer: "Let's Encrypt", NotAfter: now.Add(6 * day), life: 6 * day, panel: true}
	if got := titles(4*day, m, a); got != "" {
		t.Fatal(got)
	}
	c = certificate{Site: "viejo", NotAfter: now.Add(-40 * day), life: 90 * day}
	if got := titles(0, m, a); got != "" {
		t.Fatal(got)
	}
	c = certificate{Site: "propio", NotAfter: now.Add(day), life: 90 * day, selfSigned: true}
	if got := titles(0, m, a); got != "" {
		t.Fatal(got)
	}
}

func TestRenew(t *testing.T) {
	const token = "0123456789abcdef0123456789abcdef"
	for _, old := range []bool{false, true} {
		root, now := t.TempDir(), time.Now()
		dir := filepath.Join(root, aaPanelDir)
		cert := sslTestCert(t, "Let's Encrypt", now.Add(-80*day), now.Add(10*day), "tienda.com")
		putSite(t, root, "tienda.com", cert)
		putSite(t, root, "nuevo.com", sslTestCert(t, "Let's Encrypt", now, now.Add(89*day), "nuevo.com"))
		index := "a1b2c3"
		if old {
			index = "pedido1"
			put(t, dir+"/vhost/letsencrypt/tienda.com/fullchain.pem", string(cert))
			put(t, dir+"/config/letsencrypt.json", `{"orders":{"otro":{"domains":["x.com"]},"pedido1":{"domains":["tienda.com"],"save_path":"vhost/letsencrypt/tienda.com"}}}`)
		} else {
			put(t, dir+"/class_v2/ssl_domainModelV2/model.py", "")
			put(t, dir+"/vhost/ssl_saved/a1b2c3/fullchain.pem", string(cert))
			put(t, dir+"/vhost/ssl_saved/otro/fullchain.pem", string(sslTestCert(t, "Let's Encrypt", now, now.Add(day), "x.com")))
		}
		var works atomic.Bool
		panel := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			sum := md5.Sum([]byte(r.PostFormValue("request_time") + token))
			if r.PostFormValue("request_token") != hex.EncodeToString(sum[:]) {
				t.Error("sin firma")
			}
			if old && r.URL.String() == "/site?action=SetSSL" {
				if r.PostFormValue("siteName") != "tienda.com" || r.PostFormValue("key") != sslTestKeyPEM(t) {
					t.Errorf("%v", r.PostForm)
				}
				putSite(t, root, "tienda.com", []byte(r.PostFormValue("csr")))
				return
			}
			if r.URL.String() != "/acme?action=renew_cert" || r.PostFormValue("index") != index {
				t.Errorf("petición inesperada: %v %v", r.URL, r.PostForm)
			}
			if works.Load() {
				next := sslTestCert(t, "Let's Encrypt", now, now.Add(90*day), "tienda.com")
				if old { // 6.8 lo saca y no lo instala
					put(t, dir+"/vhost/letsencrypt/tienda.com/fullchain.pem", string(next))
					put(t, dir+"/vhost/letsencrypt/tienda.com/privkey.pem", sslTestKeyPEM(t))
				} else {
					putSite(t, root, "tienda.com", next)
				}
			} else {
				put(t, dir+"/logs/letsencrypt.log", "|-Error: urn:ietf:params:acme:error:unauthorized Invalid response from http://tienda.com")
			}
			_, _ = w.Write([]byte("null"))
		}))
		defer panel.Close()
		u, _ := url.Parse(panel.URL)
		put(t, dir+"/data/port.pl", u.Port())
		put(t, dir+"/config/api.json", `{"open":true,"token":"`+token+`","limit_addr":["127.0.0.1"]}`)
		a, err := OpenAlerts(t.TempDir())
		if err != nil {
			t.Fatal(err)
		}
		r := newRenewer(aaPanel(dir), u, http.DefaultTransport, a)
		r.root = root
		h := r.handler()
		type row struct {
			Site, Problem, Error string
			Busy                 bool
		}
		ask := func(method, path, body string) (int, map[string]row) {
			w := httptest.NewRecorder()
			h.ServeHTTP(w, httptest.NewRequest(method, path, strings.NewReader(body)))
			var out struct{ Certificates []row }
			_ = json.Unmarshal(w.Body.Bytes(), &out)
			rows := map[string]row{}
			for _, x := range out.Certificates {
				rows[x.Site] = x
			}
			return w.Code, rows
		}
		finish := func() row {
			t.Helper()
			for range 200 {
				if _, rows := ask("GET", "/_mictlan/ssl/", ""); !rows["tienda.com"].Busy {
					return rows["tienda.com"]
				}
				time.Sleep(10 * time.Millisecond)
			}
			t.Fatal("no terminó")
			return row{}
		}
		for _, site := range []string{"nuevo.com", "nadie.com", "../etc"} {
			if code, _ := ask("POST", "/_mictlan/ssl/renew", `{"site":"`+site+`"}`); code != http.StatusConflict {
				t.Fatal(site, code)
			}
		}
		if code, _ := ask("POST", "/_mictlan/ssl/renew", `{"site":"tienda.com"}`); code != 200 {
			t.Fatal(code)
		}
		if got := finish(); !strings.Contains(got.Error, "no pudo entrar al sitio") {
			t.Fatalf("%+v", got)
		}
		works.Store(true)
		ask("POST", "/_mictlan/ssl/renew", `{"site":"tienda.com"}`)
		if got := finish(); got.Error != "" || got.Problem != "early" {
			t.Fatalf("%+v", got)
		}
		time.Sleep(20 * time.Millisecond)
		list, _ := a.Snapshot()
		if len(list) != 2 || list[0].Title != "Se renovó el SSL de tienda.com" || list[1].Cert != "tienda.com" {
			t.Fatalf("%+v", list)
		}
	}
}

func TestRenewNeedsPairing(t *testing.T) {
	st, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	h, err := newHandler(AgentConfig{Store: st, Target: "http://127.0.0.1:1"})
	if err != nil {
		t.Fatal(err)
	}
	for _, r := range []*http.Request{httptest.NewRequest("GET", "/_mictlan/ssl/", nil),
		httptest.NewRequest("POST", "/_mictlan/ssl/renew", strings.NewReader(`{"site":"x"}`))} {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != http.StatusForbidden {
			t.Fatal(w.Code)
		}
	}
}

// aaPanel 6.8 renovó solo, pero dejó el sitio con el certificado viejo: basta
// con instalar el que ya sacó.
func TestInstallsPendingCertificate(t *testing.T) {
	root, now := t.TempDir(), time.Now()
	dir := filepath.Join(root, aaPanelDir)
	putSite(t, root, "a.com", sslTestCert(t, "Let's Encrypt", now.Add(-80*day), now.Add(10*day), "a.com", "www.a.com"))
	put(t, dir+"/vhost/letsencrypt/a.com/fullchain.pem", string(sslTestCert(t, "Let's Encrypt", now, now.Add(80*day), "a.com", "www.a.com")))
	put(t, dir+"/vhost/letsencrypt/a.com/privkey.pem", sslTestKeyPEM(t))
	put(t, dir+"/config/letsencrypt.json", `{"orders":{"p":{"domains":["www.a.com","a.com"],"save_path":"vhost/letsencrypt/a.com"}}}`)
	put(t, dir+"/config/api.json", `{"open":true,"token":"x","limit_addr":["127.0.0.1"]}`)
	var asked []string
	panel := httptest.NewServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		asked = append(asked, r.URL.String())
		putSite(t, root, "a.com", []byte(r.PostFormValue("csr")))
	}))
	defer panel.Close()
	u, _ := url.Parse(panel.URL)
	r := newRenewer(aaPanel(dir), u, http.DefaultTransport, nil)
	r.root = root
	if problem := r.renew(siteCertificates(root, now)[0]); problem != "" {
		t.Fatal(problem)
	}
	if len(asked) != 1 || asked[0] != "/site?action=SetSSL" {
		t.Fatal(asked)
	}
}
