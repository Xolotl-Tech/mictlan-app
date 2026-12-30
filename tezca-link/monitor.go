package main

import (
	"fmt"
	"maps"
	"net"
	"slices"
	"time"
)

const (
	sampleEvery = 30 * time.Second
	// Tras arrancar, los servicios tardan en levantar.
	startGrace = 5 * time.Minute
	// Menos que esto es un reinicio normal o un tropiezo de la red.
	minOutage = 3 * time.Minute
)

// sample es una foto de la máquina.
type sample struct {
	cpu, memory float64 // porcentaje
	disks       map[string]float64
	services    map[string]bool // en marcha
	online      bool
}

// Monitor decide qué merece una alerta. No lee nada del sistema: recibe fotos
// y sucesos con su hora, y por eso se puede probar sin esperar ni atacar nada.
type Monitor struct {
	a         *Alerts
	started   time.Time
	high      map[string]int  // muestras seguidas por encima del límite
	active    map[string]bool // avisado y aún sin bajar
	missing   map[string]int
	present   map[string]int
	offline   time.Time
	attackers *window
	web       *window
	traffic   *window
	bans      *window
	scans     map[string]*scan // por sitio y origen
	sites     map[string]*siteChecks
	// Encarga comprobar un archivo; el resultado vuelve por Checked.
	check func(site, file string) bool
	// Recibe cada escaneo del que se avisó.
	scanned func(scanReport)
}

func NewMonitor(a *Alerts, now time.Time) *Monitor {
	return &Monitor{a: a, started: now, high: map[string]int{}, active: map[string]bool{},
		missing: map[string]int{}, present: map[string]int{},
		attackers: newWindow(10 * time.Minute), web: newWindow(5 * time.Minute),
		traffic: newWindow(time.Minute), bans: newWindow(time.Hour),
		scans: map[string]*scan{}, sites: map[string]*siteChecks{}}
}

// Started compara con la última señal de vida guardada: una máquina caída no
// puede avisar en el momento, pero sí contarlo al volver.
func (m *Monitor) Started(now time.Time, bootID string) {
	m.a.mu.Lock()
	last, boot := m.a.st.LastAlive, m.a.st.BootID
	m.a.st.BootID, m.a.st.LastAlive = bootID, now
	m.a.save()
	m.a.mu.Unlock()
	if last.IsZero() || now.Sub(last) < minOutage {
		return
	}
	al := Alert{Kind: kindOutage, Level: critical, Title: "El servidor estuvo caído",
		Body: "Dejó de responder durante " + spell(now.Sub(last)) + " y volvió a arrancar."}
	if boot == bootID {
		al.Level, al.Title = warning, "Las alertas estuvieron apagadas"
		al.Body = "tezca-link no vigiló el servidor durante " + spell(now.Sub(last)) + "."
	}
	m.a.Raise(now, "outage", 0, al)
}

func (m *Monitor) Observe(now time.Time, s sample) {
	set := m.a.Settings()
	m.level(now, "cpu", s.cpu, set.CPU, 10, Alert{Kind: kindCPU, Level: warning, Title: "CPU muy alta",
		Body: "Lleva 5 minutos por encima del %d %%."})
	m.level(now, "memory", s.memory, set.Memory, 6, Alert{Kind: kindMemory, Level: warning, Title: "Memoria casi llena",
		Body: "Lleva 3 minutos por encima del %d %%."})
	for path, pct := range s.disks {
		title := "Disco casi lleno"
		if path != "/" {
			title = "Disco " + path + " casi lleno"
		}
		m.level(now, "disk "+path, pct, set.Disk, 2, Alert{Kind: kindDisk, Level: critical, Title: title,
			Body: "Pasó del %d %%. Si se llena, los sitios y las bases de datos pueden fallar."})
	}
	m.watchServices(now, s.services)
	m.watchInternet(now, s.online)
	m.settle(now)

	m.a.mu.Lock()
	m.a.st.LastAlive = now
	m.a.save()
	m.a.mu.Unlock()
	for _, w := range []*window{m.attackers, m.web, m.traffic, m.bans} {
		w.prune(now)
	}
}

// level avisa una vez y no repite hasta que el valor baje de verdad.
func (m *Monitor) level(now time.Time, key string, v float64, limit, samples int, al Alert) {
	switch {
	case v >= float64(limit):
		m.high[key]++
		if m.high[key] >= samples && !m.active[key] {
			al.Body = fmt.Sprintf(al.Body, limit)
			m.a.Raise(now, key, time.Hour, al)
			m.active[key] = true
		}
	case v < float64(limit-5):
		delete(m.high, key)
		delete(m.active, key)
	default:
		delete(m.high, key)
	}
}

func (m *Monitor) watchServices(now time.Time, running map[string]bool) {
	type change struct {
		name string
		down bool
	}
	var changes []change
	m.a.mu.Lock()
	known := m.a.st.Services
	for name := range running {
		delete(m.missing, name)
		m.present[name]++
		down, seen := known[name]
		if !seen && m.present[name] >= 3 {
			known[name] = false
		}
		if down {
			known[name] = false
			changes = append(changes, change{name, false})
		}
	}
	for _, name := range slices.Sorted(maps.Keys(known)) {
		if running[name] || known[name] {
			continue
		}
		delete(m.present, name)
		m.missing[name]++
		if m.missing[name] >= 2 && now.Sub(m.started) >= startGrace {
			known[name] = true
			changes = append(changes, change{name, true})
		}
	}
	m.a.mu.Unlock()
	for _, c := range changes {
		label := serviceLabels[c.name]
		if c.down {
			m.a.Raise(now, "down "+c.name, 10*time.Minute, Alert{Kind: kindService, Level: critical, Service: c.name,
				Title: label + " se detuvo", Body: "Lo que dependa de " + label + " no está funcionando."})
		} else {
			m.a.Raise(now, "up "+c.name, 10*time.Minute, Alert{Kind: kindService, Level: info,
				Title: label + " volvió", Body: "Está en marcha otra vez."})
		}
	}
}

func (m *Monitor) watchInternet(now time.Time, online bool) {
	if !online {
		if m.offline.IsZero() {
			m.offline = now
		}
		return
	}
	if !m.offline.IsZero() && now.Sub(m.offline) >= minOutage {
		m.a.Raise(now, "internet", 0, Alert{Kind: kindOutage, Level: critical, Title: "El servidor estuvo sin internet",
			Body: "Duró " + spell(now.Sub(m.offline)) + ". En ese tiempo nadie pudo entrar desde afuera."})
	}
	m.offline = time.Time{}
}

// FailedLogin cuenta un intento fallido. where es "SSH" o "aaPanel".
func (m *Monitor) FailedLogin(now time.Time, where, ip string) {
	if n := m.attackers.add(now, where+" "+ip, 1); n >= 10 {
		m.a.Raise(now, "login "+where+" "+ip, time.Hour, Alert{Kind: kindAttack, Level: critical, IP: blockable(ip),
			Title: "Intentan entrar por " + where,
			Body:  fmt.Sprintf("%s falló la contraseña %d veces en 10 minutos.", ip, n)})
	}
	if n := m.attackers.add(now, where, 1); n >= 60 {
		m.a.Raise(now, "login "+where, time.Hour, Alert{Kind: kindAttack, Level: critical,
			Title: "Ataque de contraseñas por " + where,
			Body:  fmt.Sprintf("Van %d intentos fallidos en 10 minutos, sumando todos los orígenes.", n)})
	}
}

func (m *Monitor) Login(now time.Time, where, user, ip string) {
	if n := m.attackers.count(now, where+" "+ip); n >= 5 {
		m.a.Raise(now, "breach "+where+" "+ip, time.Minute, Alert{Kind: kindLogin, Level: critical, IP: blockable(ip),
			Title: "Entraron por " + where + " tras fallar varias veces",
			Body:  fmt.Sprintf("%s entró como %s después de %d intentos fallidos. Si no fuiste tú, cambia la contraseña ya.", ip, user, n)})
	}
	key := where + " " + ip
	m.a.mu.Lock()
	_, known := m.a.st.KnownIPs[key]
	m.a.st.KnownIPs[key] = now
	if len(m.a.st.KnownIPs) > 200 {
		oldest := key
		for k, t := range m.a.st.KnownIPs {
			if t.Before(m.a.st.KnownIPs[oldest]) {
				oldest = k
			}
		}
		delete(m.a.st.KnownIPs, oldest)
	}
	m.a.mu.Unlock()
	if !known {
		m.a.Raise(now, "new "+key, time.Hour, Alert{Kind: kindLogin, Level: warning, IP: blockable(ip),
			Title: "Acceso nuevo por " + where, Body: fmt.Sprintf("Entró %s desde %s, que no se había visto antes.", user, ip)})
	}
}

// WebRequest recibe cada línea del registro de un sitio.
func (m *Monitor) WebRequest(now time.Time, site string, h webHit) {
	if n := m.traffic.add(now, site, 1); n >= 1200 {
		m.a.Raise(now, "flood "+site, time.Hour, Alert{Kind: kindAttack, Level: critical,
			Title: "Tráfico fuera de lo normal", Body: fmt.Sprintf("%s recibió %d peticiones en un minuto. Puede ser un ataque para saturarlo.", site, n)})
	}
	if h.score == 0 {
		return
	}
	n := m.web.add(now, site+" "+h.ip, h.score)
	if s := m.track(now, site, h); s != nil && n >= 40 && s.hot.IsZero() {
		s.hot = now
	}
}

func (m *Monitor) Banned(now time.Time, jail, ip string) {
	n := m.bans.add(now, "ban", 1)
	m.a.Raise(now, "ban", time.Hour, Alert{Kind: kindAttack, Level: info, Title: "fail2ban bloqueó un ataque",
		Body: fmt.Sprintf("Bloqueó %s (%s). Bloqueos en la última hora: %d.", ip, jail, n)})
}

// Bloquear una dirección local dejaría fuera al propio usuario, o a todo lo
// que llega por el túnel.
func blockable(ip string) string {
	p := net.ParseIP(ip)
	if p == nil || p.IsLoopback() || p.IsPrivate() || p.IsLinkLocalUnicast() || p.IsUnspecified() {
		return ""
	}
	return p.String()
}

func spell(d time.Duration) string {
	unit := func(n int, one, many string) string {
		if n == 1 {
			return "1 " + one
		}
		return fmt.Sprintf("%d %s", n, many)
	}
	switch m := int(d.Minutes()); {
	case m < 60:
		return unit(m, "minuto", "minutos")
	case m < 48*60:
		return unit(m/60, "hora", "horas")
	default:
		return unit(m/60/24, "día", "días")
	}
}

// window suma puntos por clave en los últimos minutos.
type window struct {
	span time.Duration
	hits map[string][]hit
}
type hit struct {
	at time.Time
	n  int
}

const maxKeys = 5000

func newWindow(span time.Duration) *window { return &window{span, map[string][]hit{}} }

func (w *window) add(now time.Time, key string, n int) int {
	h := w.hits[key]
	if h == nil && len(w.hits) >= maxKeys {
		return 0
	}
	// Agrupar por segundo acota la memoria aunque lleguen miles.
	if len(h) > 0 && now.Sub(h[len(h)-1].at) < time.Second {
		h[len(h)-1].n += n
	} else {
		h = append(h, hit{now, n})
	}
	w.hits[key] = h
	return w.count(now, key)
}

func (w *window) count(now time.Time, key string) (total int) {
	h := w.hits[key]
	for len(h) > 0 && now.Sub(h[0].at) > w.span {
		h = h[1:]
	}
	if len(h) == 0 {
		delete(w.hits, key)
		return 0
	}
	w.hits[key] = h
	for _, x := range h {
		total += x.n
	}
	return total
}

func (w *window) prune(now time.Time) {
	for k := range w.hits {
		w.count(now, k)
	}
}
