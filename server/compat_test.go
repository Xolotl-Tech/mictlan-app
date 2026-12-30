package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestOldAppKeepsWorking(t *testing.T) {
	panel := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		for h := range r.Header {
			if strings.Contains(h, "Device") {
				t.Errorf("el panel recibió %s", h)
			}
		}
		_, _ = io.WriteString(w, "panel")
	}))
	defer panel.Close()
	st, _ := OpenStore(t.TempDir())
	code, _ := st.NewPairing(time.Minute)
	h, err := newHandler(AgentConfig{Store: st, Target: panel.URL})
	if err != nil {
		t.Fatal(err)
	}
	ask := func(method, path, token, body string) *httptest.ResponseRecorder {
		r := httptest.NewRequest(method, path, strings.NewReader(body))
		r.Header.Set("X-Tezca-Device", token)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w
	}
	w := ask("POST", "/_tezca/pair", "", `{"code":"`+code+`","name":"x"}`)
	_, token, _ := strings.Cut(strings.TrimSuffix(strings.TrimSpace(w.Body.String()), `"}`), `:"`)
	if w.Code != 200 || !st.Authorized(token) {
		t.Fatal(w.Code, w.Body)
	}
	if w := ask("GET", "/", token, ""); w.Code != 200 || w.Body.String() != "panel" {
		t.Fatal(w.Code, w.Body)
	}
	if w := ask("GET", "/", "otro", ""); w.Code != 403 || w.Header().Get("X-Tezca-Link") != "unpaired" {
		t.Fatal(w.Code, w.Header())
	}
}
