package main

import (
	"context"
	"encoding/json"
	"errors"
	"io/fs"
	"log"
	"math"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

// reading es lo que se mide cada vez. Red en bytes por segundo.
type reading struct {
	cpu, memory, disk, up, down float64
}

// point resume un intervalo que empieza en T: promedios, y además el pico de
// CPU, que un promedio de varios minutos escondería.
type point struct {
	T                               int64
	CPU, Peak, Memory, Disk, Up, Dn float64
}

// Como lista y no como objeto: son miles, y la app los pide con datos móviles.
func (p point) MarshalJSON() ([]byte, error) {
	r := func(v float64) float64 { return math.Round(v*10) / 10 }
	return json.Marshal([]any{p.T, r(p.CPU), r(p.Peak), r(p.Memory), r(p.Disk), int64(p.Up), int64(p.Dn)})
}

func (p *point) UnmarshalJSON(b []byte) error {
	var v []float64
	if err := json.Unmarshal(b, &v); err != nil {
		return err
	}
	if len(v) != 7 {
		return errors.New("punto incompleto")
	}
	*p = point{int64(v[0]), v[1], v[2], v[3], v[4], v[5], v[6]}
	return nil
}

const (
	fineStep, fineKeep     = 60, 24 * 60      // un día, minuto a minuto
	coarseStep, coarseKeep = 30 * 60, 30 * 48 // un mes, cada media hora
	saveHistoryEvery       = 10 * time.Minute
)

// ranges son las vistas de la app: cuánto abarca y cada cuánto hay un punto.
var ranges = map[string]struct{ span, step int64 }{
	"hour": {3600, 60}, "day": {24 * 3600, 5 * 60}, "week": {7 * 24 * 3600, 30 * 60}, "month": {30 * 24 * 3600, 2 * 3600},
}

// History guarda en memoria lo que usa la máquina, y cada rato en disco: un
// corte de luz cuesta diez minutos de gráfica, no desgastar el disco.
type History struct {
	mu     sync.Mutex
	path   string
	Fine   []point `json:"fine"`
	Coarse []point `json:"coarse"`
	open   []point // lecturas del minuto en curso
}

func OpenHistory(dir string) *History {
	h := &History{path: filepath.Join(dir, "history.json")}
	data, err := os.ReadFile(h.path)
	if err == nil {
		err = json.Unmarshal(data, h)
	}
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		// Es solo una gráfica: no vale dejar el servidor sin alertas.
		log.Printf("historial: se empieza de cero: %v", err)
		h.Fine, h.Coarse = nil, nil
	}
	return h
}

func (h *History) Add(now time.Time, r reading) {
	p := point{now.Unix(), r.cpu, r.cpu, r.memory, r.disk, r.up, r.down}
	h.mu.Lock()
	defer h.mu.Unlock()
	if n := len(h.open); n > 0 && slot(h.open[n-1].T, fineStep) != slot(p.T, fineStep) {
		h.close()
	}
	h.open = append(h.open, p)
}

func slot(t, step int64) int64 { return t - t%step }

// close pasa el minuto en curso al historial, y con él la media hora.
func (h *History) close() {
	m := merge(h.open, fineStep)
	h.open = h.open[:0]
	if len(m) == 0 {
		return
	}
	last := m[len(m)-1]
	// Si atrasan el reloj, lo que quedó en el futuro no vale.
	for len(h.Fine) > 0 && h.Fine[len(h.Fine)-1].T >= last.T {
		h.Fine = h.Fine[:len(h.Fine)-1]
	}
	half := slot(last.T, coarseStep)
	for len(h.Coarse) > 0 && h.Coarse[len(h.Coarse)-1].T >= half {
		h.Coarse = h.Coarse[:len(h.Coarse)-1]
	}
	h.Fine = append(h.Fine, last)
	i := len(h.Fine)
	for i > 0 && h.Fine[i-1].T >= half {
		i--
	}
	h.Coarse = append(h.Coarse, merge(h.Fine[i:], coarseStep)...)
	h.Fine = newest(h.Fine, fineKeep)
	h.Coarse = newest(h.Coarse, coarseKeep)
}

func newest(p []point, n int) []point {
	if len(p) > n {
		return append([]point(nil), p[len(p)-n:]...)
	}
	return p
}

// merge junta puntos ordenados en intervalos de step segundos. Donde no hubo
// lecturas no inventa nada.
func merge(in []point, step int64) (out []point) {
	n := 0.0
	flush := func() {
		if n > 0 {
			p := &out[len(out)-1]
			p.CPU, p.Memory, p.Disk, p.Up, p.Dn = p.CPU/n, p.Memory/n, p.Disk/n, p.Up/n, p.Dn/n
		}
	}
	for _, p := range in {
		t := slot(p.T, step)
		if len(out) == 0 || out[len(out)-1].T != t {
			flush()
			out, n = append(out, point{T: t}), 0
		}
		s := &out[len(out)-1]
		s.CPU += p.CPU
		s.Memory += p.Memory
		s.Disk += p.Disk
		s.Up += p.Up
		s.Dn += p.Dn
		s.Peak = max(s.Peak, p.Peak)
		n++
	}
	flush()
	return out
}

func (h *History) Range(now time.Time, span, step int64) []point {
	h.mu.Lock()
	defer h.mu.Unlock()
	src := h.Fine
	if span > fineKeep*fineStep {
		src = h.Coarse
	}
	from, to := slot(now.Unix()-span, step), now.Unix()
	var in []point
	for _, p := range src {
		if p.T >= from && p.T <= to {
			in = append(in, p)
		}
	}
	out := merge(in, step)
	if out == nil {
		out = []point{}
	}
	return out
}

func (h *History) Save() {
	h.mu.Lock()
	data, err := json.Marshal(h)
	h.mu.Unlock()
	if err == nil {
		err = writeAtomic(h.path, data)
	}
	if err != nil {
		log.Printf("historial: %v", err)
	}
}

// Run mide hasta que ctx termine.
func (h *History) Run(ctx context.Context) {
	defer func() {
		h.mu.Lock()
		h.close() // el minuto a medias también cuenta
		h.mu.Unlock()
		h.Save()
	}()
	var cpu cpuTimes
	var net netTotals
	readCPU(&cpu)
	net.rate(time.Now())
	t := time.NewTicker(20 * time.Second)
	defer t.Stop()
	saved := time.Now()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		now := time.Now()
		mounts := readFile("/proc/1/mounts")
		if mounts == "" {
			mounts = readFile("/proc/self/mounts")
		}
		r := reading{cpu: readCPU(&cpu), memory: memoryUsed(readFile("/proc/meminfo")), disk: rootDisk(diskUsage(mounts))}
		r.up, r.down = net.rate(now)
		h.Add(now, r)
		if now.Sub(saved) >= saveHistoryEvery {
			saved = now
			h.Save()
		}
	}
}

func rootDisk(d map[string]float64) float64 {
	if v, ok := d["/"]; ok {
		return v
	}
	top := 0.0
	for _, v := range d {
		top = max(top, v)
	}
	return top
}

type netTotals struct {
	at       time.Time
	rx, tx   uint64
	sys, dev string // para las pruebas
}

// rate da bytes por segundo de subida y bajada desde la lectura anterior.
func (n *netTotals) rate(now time.Time) (up, down float64) {
	dev, sys := n.dev, n.sys
	if dev == "" {
		dev, sys = "/proc/net/dev", "/sys/class/net"
	}
	rx, tx := netBytes(readFile(dev), func(name string) bool {
		_, err := os.Stat(filepath.Join(sys, name, "device"))
		return err == nil
	})
	secs := now.Sub(n.at).Seconds()
	// Los contadores vuelven a cero si se reinicia la interfaz.
	if !n.at.IsZero() && secs > 0 && rx >= n.rx && tx >= n.tx {
		up, down = float64(tx-n.tx)/secs, float64(rx-n.rx)/secs
	}
	n.at, n.rx, n.tx = now, rx, tx
	return up, down
}

// netBytes suma las tarjetas de red. Las virtuales (Docker, puentes, VPN)
// repiten tráfico que ya pasó por una física; solo cuentan si no hay ninguna,
// como dentro de un contenedor.
func netBytes(dev string, physical func(string) bool) (rx, tx uint64) {
	var vrx, vtx uint64
	found := false
	for _, l := range strings.Split(dev, "\n") {
		name, rest, ok := strings.Cut(strings.TrimSpace(l), ":")
		f := strings.Fields(rest)
		if !ok || len(f) < 9 || name == "lo" {
			continue
		}
		r, _ := strconv.ParseUint(f[0], 10, 64)
		t, _ := strconv.ParseUint(f[8], 10, 64)
		if physical(name) {
			found = true
			rx, tx = rx+r, tx+t
		} else if strings.HasPrefix(name, "e") || strings.HasPrefix(name, "venet") {
			vrx, vtx = vrx+r, vtx+t
		}
	}
	if !found {
		return vrx, vtx
	}
	return rx, tx
}

func (h *History) handler() http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		v, ok := ranges[r.FormValue("range")]
		if !ok || r.Method != http.MethodGet {
			linkError(w, http.StatusBadRequest, "bad-request")
			return
		}
		now := time.Now()
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"now": now.Unix(), "span": v.span, "step": v.step, "points": h.Range(now, v.span, v.step)})
	})
}
