package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestCheckTunnel(t *testing.T) {
	st, addr := startTunnel(t, "http://127.0.0.1:1")
	ws := func(u string) string { return "ws" + strings.TrimPrefix(u, "http") }
	answer := func(status int) string {
		s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if status == 302 {
				w.Header().Set("Location", "https://access.example.com/login")
			}
			w.WriteHeader(status)
		}))
		t.Cleanup(s.Close)
		return ws(s.URL)
	}
	for _, c := range []struct{ name, base, id, reason string }{
		{"funciona", "ws://" + addr, st.ID, ""},
		{"otro servidor", "ws://" + addr, strings.Repeat("A", 43), "other-server"},
		{"cloudflared apagado", answer(530), st.ID, "offline"},
		{"otra ruta", answer(404), st.ID, "wrong-route"},
		{"Access", answer(302), st.ID, "blocked"},
		{"bots", answer(403), st.ID, "blocked"},
		{"sin red", "ws://127.0.0.1:1", st.ID, "unreachable"},
	} {
		if reason, status := CheckTunnel(context.Background(), c.base, c.id); reason != c.reason {
			t.Errorf("%s: %q (%d), se esperaba %q", c.name, reason, status, c.reason)
		}
	}
}
