package main

import (
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestPairingAgainLeavesOneDevice(t *testing.T) {
	st, err := OpenStore(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	h, err := newHandler(AgentConfig{Store: st, Target: "http://127.0.0.1:1"})
	if err != nil {
		t.Fatal(err)
	}
	pair := func() string {
		t.Helper()
		code, _ := st.NewPairing(time.Minute)
		token, err := st.Pair(code, "iPhone")
		if err != nil {
			t.Fatal(err)
		}
		return token
	}
	forget := func(device, token string) int {
		r := httptest.NewRequest("POST", "/_mictlan/forget", strings.NewReader(`{"token":"`+token+`"}`))
		r.Header.Set(deviceHeader, device)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		return w.Code
	}
	other, old, now := pair(), pair(), pair()
	if forget("nadie", old) != 403 || forget(now, now) != 400 || !st.Authorized(old) {
		t.Fatal("quitó un teléfono sin deber")
	}
	if forget(now, old) != 200 || st.Authorized(old) || !st.Authorized(now) || !st.Authorized(other) {
		t.Fatal("debía quitar solo el anterior")
	}
}
