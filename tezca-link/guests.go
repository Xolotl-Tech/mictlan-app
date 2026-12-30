package main

import (
	"context"
	"crypto/tls"
	"net"
	"net/http"
	"net/netip"
	"sync"
	"time"
)

// Una conexión empieza como invitada y deja de serlo con la primera petición de
// un teléfono enlazado. Las invitadas son pocas, pocas por dirección y duran
// poco: quien no está enlazado no puede ocupar el sitio de los que sí.
const (
	maxGuests      = 256
	maxGuestsPerIP = 16
	guestTime      = 15 * time.Second
	revokeEvery    = 5 * time.Second
)

type gate struct {
	mu     sync.Mutex
	guests int
	perIP  map[string]int
	paired map[*gateConn]string // token de cada conexión abierta
	life   time.Duration
}

func newGate() *gate {
	return &gate{perIP: map[string]int{}, paired: map[*gateConn]string{}, life: guestTime}
}

// enter pide un lugar de invitado. Un ip vacío solo cuenta para el total.
func (g *gate) enter(ip string) (leave func(), ok bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.guests >= maxGuests || ip != "" && g.perIP[ip] >= maxGuestsPerIP {
		return nil, false
	}
	g.guests++
	g.perIP[ip]++
	return sync.OnceFunc(func() {
		g.mu.Lock()
		defer g.mu.Unlock()
		g.guests--
		if g.perIP[ip]--; g.perIP[ip] == 0 {
			delete(g.perIP, ip)
		}
	}), true
}

type gateConn struct {
	net.Conn
	gate  *gate
	leave func()
	timer *time.Timer
}

func (g *gate) wrap(c net.Conn, leave func()) *gateConn {
	return &gateConn{c, g, leave, time.AfterFunc(g.life, func() { c.Close() })}
}

func (c *gateConn) Close() error {
	c.timer.Stop()
	c.leave()
	c.gate.mu.Lock()
	delete(c.gate.paired, c)
	c.gate.mu.Unlock()
	return c.Conn.Close()
}

type gateKey struct{}

// connContext deja la conexión al alcance de las peticiones.
func connContext(ctx context.Context, c net.Conn) context.Context {
	if t, ok := c.(*tls.Conn); ok {
		if gc, ok := t.NetConn().(*gateConn); ok {
			return context.WithValue(ctx, gateKey{}, gc)
		}
	}
	return ctx
}

// admit se llama tras comprobar el token de una petición.
func admit(r *http.Request, token string) {
	c, ok := r.Context().Value(gateKey{}).(*gateConn)
	if !ok {
		return
	}
	c.timer.Stop()
	c.leave()
	c.gate.mu.Lock()
	c.gate.paired[c] = token
	c.gate.mu.Unlock()
}

// watch cierra lo que tenga abierto un teléfono al que se le quitó el acceso.
// Se revisa el disco porque el acceso lo quita otro proceso.
func (g *gate) watch(ctx context.Context, st *Store, every time.Duration) {
	t := time.NewTicker(every)
	defer t.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
		g.mu.Lock()
		open := map[*gateConn]string{}
		for c, token := range g.paired {
			open[c] = token
		}
		g.mu.Unlock()
		for c, token := range open {
			if !st.Authorized(token) {
				c.Close()
			}
		}
	}
}

// lanListener solo acepta direcciones privadas: en un servidor con IP pública,
// el puerto de la red local no debe atender a internet.
type lanListener struct {
	net.Listener
	gate *gate
}

func (l lanListener) Accept() (net.Conn, error) {
	for {
		c, err := l.Listener.Accept()
		if err != nil {
			return nil, err
		}
		if a, err := netip.ParseAddrPort(c.RemoteAddr().String()); err == nil && isLocal(a.Addr()) {
			if leave, ok := l.gate.enter(guestKey(a.Addr())); ok {
				return l.gate.wrap(c, leave), nil
			}
		}
		c.Close()
	}
}

func isLocal(a netip.Addr) bool {
	a = a.Unmap()
	return a.IsPrivate() || a.IsLoopback() || a.IsLinkLocalUnicast()
}

// guestKey agrupa cada red IPv6, porque quien tiene una dirección las tiene todas.
func guestKey(a netip.Addr) string {
	a = a.Unmap().WithZone("")
	if a.Is6() {
		p, _ := a.Prefix(64)
		return p.String()
	}
	return a.String()
}

// tunnelGuest usa la dirección que anota Cloudflare. A este puerto solo llega
// cloudflared, y Cloudflare reemplaza la cabecera si alguien la manda.
func tunnelGuest(r *http.Request) string {
	a, err := netip.ParseAddr(r.Header.Get("CF-Connecting-IP"))
	if err != nil {
		return ""
	}
	return guestKey(a)
}
