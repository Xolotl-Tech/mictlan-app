package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/hmac"
	"crypto/sha256"
	"crypto/x509"
	"log"
	"net"
	"strings"
	"sync"
	"time"
)

const (
	maxConns       = 4096
	maxConnsPerIP  = 64
	maxOpenPerPeer = 32
)

type Relay struct {
	key []byte

	mu      sync.Mutex
	agents  map[string]*agentLink
	waiting map[string]*dial
	perIP   map[string]int
	total   int
}

type agentLink struct {
	conn net.Conn
	wmu  sync.Mutex
	open int // teléfonos conectados o esperando; lo protege Relay.mu
}

type dial struct {
	accepted chan net.Conn
}

func (a *agentLink) send(parts ...string) error {
	a.wmu.Lock()
	defer a.wmu.Unlock()
	return writeLine(a.conn, parts...)
}

func NewRelay(key []byte) *Relay {
	return &Relay{key: key, agents: map[string]*agentLink{}, waiting: map[string]*dial{}, perIP: map[string]int{}}
}

func (r *Relay) Serve(ctx context.Context, ln net.Listener) error {
	stop := context.AfterFunc(ctx, func() { ln.Close() })
	defer stop()
	for {
		c, err := ln.Accept()
		if err != nil {
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if ne, ok := err.(net.Error); ok && ne.Timeout() {
				continue
			}
			return err
		}
		ip, _, _ := net.SplitHostPort(c.RemoteAddr().String())
		if !r.admit(ip) {
			c.Close()
			continue
		}
		go func() {
			defer r.release(ip)
			defer c.Close()
			r.handle(c)
		}()
	}
}

func (r *Relay) admit(ip string) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.total >= maxConns || r.perIP[ip] >= maxConnsPerIP {
		return false
	}
	r.total++
	r.perIP[ip]++
	return true
}

func (r *Relay) release(ip string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.total--
	if r.perIP[ip]--; r.perIP[ip] == 0 {
		delete(r.perIP, ip)
	}
}

func (r *Relay) handle(c net.Conn) {
	line, err := readLine(c, handshakeTimeout)
	if err != nil {
		return
	}
	verb, arg, _ := strings.Cut(line, " ")
	switch verb {
	case "REG":
		r.register(c, arg)
	case "ACCEPT":
		r.accept(c, arg)
	case "DIAL":
		r.dial(c, arg)
	default:
		_ = writeLine(c, "ERR protocol")
	}
}

func (r *Relay) register(c net.Conn, encoded string) {
	der, err := b64.DecodeString(encoded)
	if err != nil {
		return
	}
	cert, err := x509.ParseCertificate(der)
	if err != nil {
		return
	}
	pub, ok := cert.PublicKey.(*ecdsa.PublicKey)
	if !ok {
		return
	}
	id, nonce := fingerprint(der), randomToken(32)
	if writeLine(c, "NONCE", nonce) != nil {
		return
	}
	line, err := readLine(c, handshakeTimeout)
	if err != nil {
		return
	}
	f := strings.Fields(line)
	if len(f) != 3 || f[0] != "AUTH" {
		return
	}
	sig, err1 := b64.DecodeString(f[1])
	mac, err2 := b64.DecodeString(f[2])
	digest := sha256.Sum256(registerMessage(nonce))
	// La firma prueba que es el dueño del id; el HMAC, que puede usar este
	// punto de encuentro.
	if err1 != nil || err2 != nil || !ecdsa.VerifyASN1(pub, digest[:], sig) ||
		!hmac.Equal(mac, registerMAC(r.key, id, nonce)) {
		_ = writeLine(c, "ERR denied")
		log.Printf("registro rechazado desde %s", c.RemoteAddr())
		return
	}

	a := &agentLink{conn: c}
	r.mu.Lock()
	old := r.agents[id]
	r.agents[id] = a
	r.mu.Unlock()
	if old != nil {
		old.conn.Close()
	}
	defer func() {
		r.mu.Lock()
		if r.agents[id] == a {
			delete(r.agents, id)
		}
		r.mu.Unlock()
		log.Printf("agente %.8s desconectado", id)
	}()
	if a.send("OK") != nil {
		return
	}
	log.Printf("agente %.8s conectado", id)

	done := make(chan struct{})
	defer close(done)
	go func() {
		t := time.NewTicker(pingEvery)
		defer t.Stop()
		for {
			select {
			case <-done:
				return
			case <-t.C:
				if a.send("PING") != nil {
					c.Close()
					return
				}
			}
		}
	}()
	for {
		if _, err := readLine(c, controlTimeout); err != nil {
			return
		}
	}
}

func (r *Relay) dial(c net.Conn, id string) {
	token := randomToken(24)
	d := &dial{accepted: make(chan net.Conn)}
	r.mu.Lock()
	a := r.agents[id]
	if a == nil || a.open >= maxOpenPerPeer {
		r.mu.Unlock()
		reason := "offline"
		if a != nil {
			reason = "busy"
		}
		_ = writeLine(c, "ERR", reason)
		return
	}
	a.open++
	r.waiting[token] = d
	r.mu.Unlock()
	defer func() {
		r.mu.Lock()
		a.open--
		delete(r.waiting, token)
		r.mu.Unlock()
	}()

	if a.send("OPEN", token) != nil {
		_ = writeLine(c, "ERR offline")
		return
	}
	timer := time.NewTimer(handshakeTimeout)
	defer timer.Stop()
	select {
	case peer := <-d.accepted:
		defer peer.Close()
		if writeLine(peer, "OK") == nil && writeLine(c, "OK") == nil {
			splice(c, peer)
		}
	case <-timer.C:
		_ = writeLine(c, "ERR offline")
	}
}

func (r *Relay) accept(c net.Conn, token string) {
	r.mu.Lock()
	d := r.waiting[token]
	delete(r.waiting, token) // un solo uso
	r.mu.Unlock()
	if d == nil {
		return
	}
	h := &handedOver{Conn: c, closed: make(chan struct{})}
	select {
	case d.accepted <- h:
		<-h.closed // Serve cierra la conexión al volver: esperar a splice.
	case <-time.After(handshakeTimeout):
	}
}

type handedOver struct {
	net.Conn
	once   sync.Once
	closed chan struct{}
}

func (h *handedOver) Close() error {
	h.once.Do(func() { close(h.closed) })
	return h.Conn.Close()
}

// splice copia en ambos sentidos hasta que uno cierre o pase el tiempo ocioso.
func splice(a, b net.Conn) {
	extend := func() {
		t := time.Now().Add(idleTimeout)
		_ = a.SetDeadline(t)
		_ = b.SetDeadline(t)
	}
	extend()
	done := make(chan struct{}, 2)
	pipe := func(dst, src net.Conn) {
		defer func() { done <- struct{}{} }()
		buf := make([]byte, 16<<10)
		for {
			n, err := src.Read(buf)
			if n > 0 {
				extend()
				if _, werr := dst.Write(buf[:n]); werr != nil {
					return
				}
			}
			if err != nil {
				return
			}
		}
	}
	go pipe(a, b)
	go pipe(b, a)
	<-done
	a.Close()
	b.Close()
	<-done
}
