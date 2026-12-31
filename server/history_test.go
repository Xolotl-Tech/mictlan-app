package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"
)

func TestHistory(t *testing.T) {
	dir := t.TempDir()
	h := OpenHistory(dir)
	start := time.Unix(1_800_000_000, 0)
	start = start.Add(-time.Duration(start.Unix()%coarseStep) * time.Second)
	// 40 días a una lectura cada 20 s, con el servidor apagado el día 39.
	end := start.Add(40 * day)
	for now := start; now.Before(end); now = now.Add(20 * time.Second) {
		if d := now.Sub(start); d >= 39*day && d < 39*day+12*time.Hour {
			continue
		}
		cpu := 10.0
		if now.Unix()%coarseStep == 0 {
			cpu = 100
		}
		h.Add(now, reading{cpu: cpu, memory: 50, disk: 70, up: 1000, down: 3000})
	}
	for name, want := range map[string]int{"hour": 60, "day": 144, "week": 7*48 - 24, "month": 30*12 - 6} {
		v := ranges[name]
		got := h.Range(end, v.span, v.step)
		if len(got) < want-1 || len(got) > want+1 {
			t.Errorf("%s: %d puntos, se esperaban %d", name, len(got), want)
		}
		for i, p := range got {
			if i > 0 && p.T <= got[i-1].T || p.Memory < 49.9 || p.Memory > 50.1 || p.CPU < 10 || p.CPU > 45 || p.Dn < 2999 || p.Dn > 3001 {
				t.Fatalf("%s: %+v", name, p)
			}
		}
		if p := got[len(got)/2]; name != "hour" && name != "day" && p.Peak != 100 {
			t.Errorf("%s perdió el pico: %+v", name, p)
		}
	}
	if len(h.Fine) > fineKeep || len(h.Coarse) > coarseKeep {
		t.Fatal(len(h.Fine), len(h.Coarse))
	}

	h.Save()
	st, _ := os.Stat(h.path)
	if st.Size() > 200<<10 {
		t.Fatal("pesa demasiado:", st.Size())
	}
	again := OpenHistory(dir)
	if a, b := again.Range(end, 7*86400, 1800), h.Range(end, 7*86400, 1800); len(a) != len(b) {
		t.Fatal(len(a), len(b))
	}

	// Atrasar el reloj no deja puntos desordenados.
	for i := range 10 {
		h.Add(end.Add(-6*time.Hour+time.Duration(i)*time.Minute), reading{cpu: 1})
	}
	for i := range h.Fine[1:] {
		if h.Fine[i+1].T <= h.Fine[i].T {
			t.Fatal("desordenado")
		}
	}

	if err := os.WriteFile(h.path, []byte("{roto"), 0o600); err != nil {
		t.Fatal(err)
	}
	if h := OpenHistory(dir); len(h.Fine) != 0 {
		t.Fatal("leyó un archivo roto")
	}
}

func TestHistoryAPI(t *testing.T) {
	h := OpenHistory(t.TempDir())
	now := time.Now()
	for i := range 10 {
		h.Add(now.Add(time.Duration(i-10)*time.Minute), reading{cpu: 12.34, memory: 5, disk: 6, up: 7, down: 8})
	}
	get := func(q string) (int, string) {
		w := httptest.NewRecorder()
		h.handler().ServeHTTP(w, httptest.NewRequest("GET", "/_mictlan/metrics/?range="+q, nil))
		return w.Code, w.Body.String()
	}
	if c, _ := get("nada"); c != http.StatusBadRequest {
		t.Fatal(c)
	}
	_, body := get("hour")
	var out struct {
		Step   int64
		Points [][]float64
	}
	if err := json.Unmarshal([]byte(body), &out); err != nil || out.Step != 60 || len(out.Points) != 9 || out.Points[0][1] != 12.3 {
		t.Fatal(err, body)
	}
	if _, body := get("month"); !strings.Contains(body, `"points":[[`) {
		t.Fatal(body)
	}
}

func TestNetBytes(t *testing.T) {
	const dev = `Inter-|   Receive                                                |  Transmit
 face |bytes    packets errs drop fifo frame compressed multicast|bytes    packets errs drop fifo colls carrier compressed
    lo: 999 1 0 0 0 0 0 0 999 1 0 0 0 0 0 0
  eth0: 100 1 0 0 0 0 0 0 10 1 0 0 0 0 0 0
docker0: 50 1 0 0 0 0 0 0 50 1 0 0 0 0 0 0
veth1:70 1 0 0 0 0 0 0 70 1 0 0 0 0 0 0`
	if rx, tx := netBytes(dev, func(n string) bool { return n == "eth0" }); rx != 100 || tx != 10 {
		t.Fatal(rx, tx)
	}
	if rx, tx := netBytes(dev, func(string) bool { return false }); rx != 100 || tx != 10 {
		t.Fatal(rx, tx)
	}
}
