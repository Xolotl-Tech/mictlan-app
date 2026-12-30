package main

import (
	"crypto/md5"
	"encoding/hex"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestSignsForPairedPhones(t *testing.T) {
	const token = "0123456789abcdef0123456789abcdef"
	var got url.Values
	var query, header string
	panel := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if err := r.ParseForm(); err != nil {
			t.Error(err)
		}
		got, query, header = r.PostForm, r.URL.RawQuery, r.Header.Get(signHeader)
	}))
	defer panel.Close()
	u, _ := url.Parse(panel.URL)

	dir := t.TempDir()
	write := func(name, text string) {
		t.Helper()
		path := filepath.Join(dir, name)
		if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	write("data/port.pl", u.Port()+"\n")
	write("config/api.json", `{"open":true,"token":"`+token+`","limit_addr":["127.0.0.1"]}`)

	st, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	h, err := newHandler(AgentConfig{Store: st, Target: panel.URL, Panel: aaPanel(dir)})
	if err != nil {
		t.Fatal(err)
	}
	ask := func(method, body, device string) *httptest.ResponseRecorder {
		got, query, header = nil, "", ""
		r := httptest.NewRequest(method, "/system?action=GetNetWork", strings.NewReader(body))
		r.Header.Set("Content-Type", "application/x-www-form-urlencoded; charset=utf-8")
		r.Header.Set(signHeader, "1")
		r.Header.Set(deviceHeader, device)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}

	if w := ask("POST", "", "nadie"); w.Header().Get("X-Mictlan-Link") != "unpaired" || got != nil {
		t.Fatalf("firmó para un teléfono sin enlazar: %v", w.Header())
	}

	code, err := st.NewPairing(time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, httptest.NewRequest("POST", "/_mictlan/pair", strings.NewReader(`{"code":"`+code+`","name":"x"}`)))
	if !strings.Contains(w.Body.String(), `"panel":"aapanel"`) {
		t.Fatalf("al enlazar no dijo que puede firmar: %s", w.Body)
	}
	device := strings.Split(strings.Split(w.Body.String(), `"token":"`)[1], `"`)[0]

	for _, body := range []string{"", "a=1&b=%26"} {
		if w := ask("POST", body, device); w.Code != 200 {
			t.Fatal(w.Code, w.Header())
		}
		sum := md5.Sum([]byte(got.Get("request_time") + token))
		if got.Get("request_time") == "" || got.Get("request_token") != hex.EncodeToString(sum[:]) {
			t.Fatalf("firma mala: %v", got)
		}
		if query != "action=GetNetWork" || header != "" {
			t.Fatalf("la firma no debe salir del formulario: %q %q", query, header)
		}
		if body != "" && (got.Get("a") != "1" || got.Get("b") != "&") {
			t.Fatalf("cambió el formulario: %v", got)
		}
	}
	if w := ask("GET", "", device); w.Header().Get("X-Mictlan-Link") != "bad-request" {
		t.Fatal(w.Header())
	}

	for _, config := range []string{`{"open":false,"token":"` + token + `"}`, `{"open":true,"token":""}`, `{`} {
		write("config/api.json", config)
		if w := ask("POST", "", device); w.Header().Get("X-Mictlan-Link") != "api-off" || got != nil {
			t.Fatalf("%s: %v", config, w.Header())
		}
	}
	write("config/api.json", `{"open":true,"token":"`+token+`","limit_addr":["*","203.0.113.7"]}`)
	if w := ask("POST", "", device); w.Header().Get("X-Mictlan-Link") != "api-ip" || got != nil {
		t.Fatal(w.Header())
	}
	// El panel de esta máquina es otro: su firma no se manda.
	write("data/port.pl", "1")
	if w := ask("POST", "", device); w.Header().Get("X-Mictlan-Link") != "no-sign" || got != nil {
		t.Fatal(w.Header())
	}
}
