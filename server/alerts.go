package main

import (
	"context"
	"encoding/json"
	"errors"
	"io/fs"
	"log"
	"maps"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"time"
)

// Tipos de alerta. La app enseña un interruptor por cada uno.
const (
	kindAttack  = "attack"
	kindLogin   = "login"
	kindService = "service"
	kindDisk    = "disk"
	kindCPU     = "cpu"
	kindMemory  = "memory"
	kindOutage  = "outage"
	kindSSL     = "ssl"
	kindBackup  = "backup"
	// Estos no se pueden apagar.
	kindRule     = "rule" // propuesta de Claude
	kindExposed  = "exposed"
	kindTerminal = "terminal"
	kindCloud    = "cloud" // cambió el destino de los respaldos
	kindTest     = "test"
)

var kinds = []string{kindOutage, kindAttack, kindLogin, kindService, kindDisk, kindCPU, kindMemory, kindSSL, kindBackup}

const (
	critical = "critical"
	warning  = "warning"
	info     = "info"

	maxAlerts = 200
	// Un ataque desde miles de direcciones no debe llenar el historial.
	maxAttacksPerHour = 8
)

type Alert struct {
	ID    int64     `json:"id"`
	Time  time.Time `json:"time"`
	Kind  string    `json:"kind"`
	Level string    `json:"level"`
	Title string    `json:"title"`
	Body  string    `json:"body"`
	// Con qué puede responder la app: bloquear IP o reiniciar Service.
	IP      string `json:"ip,omitempty"`
	Service string `json:"service,omitempty"`
	Rule    int64  `json:"rule,omitempty"`
	Cert    string `json:"cert,omitempty"` // sitio cuyo certificado se puede renovar
}

type Settings struct {
	Muted  []string `json:"muted"`
	Disk   int      `json:"disk"` // porcentajes a partir de los que avisa
	CPU    int      `json:"cpu"`
	Memory int      `json:"memory"`
}

func (s Settings) valid() bool {
	for _, k := range s.Muted {
		if !slices.Contains(kinds, k) {
			return false
		}
	}
	for _, v := range []int{s.Disk, s.CPU, s.Memory} {
		if v < 50 || v > 99 {
			return false
		}
	}
	return true
}

// alertState es lo que sobrevive a un reinicio.
type alertState struct {
	NextID    int64                 `json:"nextId"`
	Alerts    []Alert               `json:"alerts"`
	Settings  Settings              `json:"settings"`
	Services  map[string]bool       `json:"services"` // vistos alguna vez; true si están caídos
	KnownIPs  map[string]time.Time  `json:"knownIps"` // desde las que ya se entró por SSH
	LastAlive time.Time             `json:"lastAlive"`
	BootID    string                `json:"bootId"`
	Certs     map[string]certNotice `json:"certs"` // de lo que ya se avisó, por sitio
}

type certNotice struct {
	Expires int64 `json:"expires"`
	Stage   int   `json:"stage"`
}

type Alerts struct {
	mu     sync.Mutex
	path   string
	st     alertState
	last   map[string]time.Time // última vez que se avisó de cada cosa
	recent []time.Time          // ataques avisados en la última hora
	// Entrega fuera de la app. Aparte a propósito: el historial no depende de
	// ella. Se llama sin el candado tomado.
	notify func(Alert)
	fresh  chan struct{} // se cierra al llegar una alerta
}

func OpenAlerts(dir string) (*Alerts, error) {
	a := &Alerts{path: filepath.Join(dir, "alerts.json"), last: map[string]time.Time{}, fresh: make(chan struct{})}
	a.st = alertState{NextID: 1, Settings: Settings{Muted: []string{}, Disk: 90, CPU: 90, Memory: 90}}
	data, err := os.ReadFile(a.path)
	if err == nil {
		err = json.Unmarshal(data, &a.st)
	}
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		return nil, err
	}
	if a.st.Services == nil {
		a.st.Services = map[string]bool{}
	}
	if a.st.Certs == nil {
		a.st.Certs = map[string]certNotice{}
	}
	if a.st.KnownIPs == nil {
		a.st.KnownIPs = map[string]time.Time{}
	}
	return a, nil
}

func (a *Alerts) save() {
	data, err := json.Marshal(a.st)
	if err == nil {
		err = writeAtomic(a.path, data)
	}
	if err != nil {
		log.Printf("alertas: %v", err)
	}
}

// Raise guarda una alerta, salvo que su tipo esté apagado o que ya se avisara
// de lo mismo (key) hace menos de cooldown.
func (a *Alerts) Raise(now time.Time, key string, cooldown time.Duration, al Alert) bool {
	a.mu.Lock()
	if slices.Contains(a.st.Settings.Muted, al.Kind) {
		a.mu.Unlock()
		return false
	}
	if t, ok := a.last[key]; ok && now.Sub(t) < cooldown {
		a.mu.Unlock()
		return false
	}
	if al.Kind == kindAttack {
		a.recent = slices.DeleteFunc(a.recent, func(t time.Time) bool { return now.Sub(t) > time.Hour })
		if len(a.recent) > maxAttacksPerHour {
			a.mu.Unlock()
			return false
		}
		if len(a.recent) == maxAttacksPerHour {
			al = Alert{Kind: kindAttack, Level: critical, Title: "Ataque desde muchos orígenes",
				Body: "Hay más intentos de los que caben aquí. Durante la próxima hora no se avisará de cada uno."}
		}
		a.recent = append(a.recent, now)
	}
	a.last[key] = now
	maps.DeleteFunc(a.last, func(_ string, t time.Time) bool { return now.Sub(t) > 24*time.Hour })
	al.ID, al.Time = a.st.NextID, now.UTC()
	a.st.NextID++
	a.st.Alerts = append(a.st.Alerts, al)
	if n := len(a.st.Alerts) - maxAlerts; n > 0 {
		a.st.Alerts = slices.Delete(a.st.Alerts, 0, n)
	}
	a.save()
	close(a.fresh)
	a.fresh = make(chan struct{})
	notify := a.notify
	a.mu.Unlock()
	if notify != nil {
		notify(al)
	}
	return true
}

func (a *Alerts) Settings() Settings {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.st.Settings
}

func (a *Alerts) SetSettings(s Settings) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if s.Muted == nil {
		s.Muted = []string{}
	}
	a.st.Settings = s
	a.save()
}

// Snapshot es lo que pide la app: de la más nueva a la más vieja.
func (a *Alerts) Snapshot() ([]Alert, Settings) {
	a.mu.Lock()
	defer a.mu.Unlock()
	list := slices.Clone(a.st.Alerts)
	slices.Reverse(list)
	if list == nil {
		list = []Alert{}
	}
	return list, a.st.Settings
}

// Wait espera a que haya una alerta posterior a after, o a que pase d. Así la
// app se entera al momento sin preguntar a cada rato.
func (a *Alerts) Wait(ctx context.Context, after int64, d time.Duration) {
	a.mu.Lock()
	fresh, last := a.fresh, a.st.NextID-1
	a.mu.Unlock()
	if last > after {
		return
	}
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-fresh:
	case <-t.C:
	case <-ctx.Done():
	}
}
