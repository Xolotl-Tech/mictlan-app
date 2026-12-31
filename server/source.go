package main

import (
	"context"
	"crypto/rand"
	"crypto/tls"
	"fmt"
	"net"
	"net/http"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// aaPanel cuenta los fallos por IP y se cree la cabecera X-Real-Ip: quien
// alcance su puerto puede fallar 20 veces haciéndose pasar por 127.0.0.1 y
// dejar fuera a la app una hora. Por eso el agente le habla desde una dirección
// de la propia máquina que elige al azar y que solo conoce quien es root.

// openSource devuelve esa dirección. El plugin la lee del mismo archivo para
// agregarla a las permitidas de la API.
func openSource(dir string) string {
	path := filepath.Join(dir, "source")
	if ip := strings.TrimSpace(readFile(path)); privateLoopback(ip) {
		return ip
	}
	var b [3]byte
	_, _ = rand.Read(b[:])
	// 127.0.x.x lo usan otros programas; los extremos pueden ser especiales.
	ip := fmt.Sprintf("127.%d.%d.%d", 1+int(b[0])%254, b[1], 1+int(b[2])%254)
	if writeAtomic(path, []byte(ip)) != nil {
		return ""
	}
	return ip
}

func privateLoopback(s string) bool {
	ip := net.ParseIP(s).To4()
	return ip != nil && ip[0] == 127 && ip[1] != 0
}

// panelTransport usa esa dirección si la API ya la permite. Si no, sigue con
// 127.0.0.1: es peor quedarse sin panel que sin esta defensa.
type panelTransport struct {
	dir        aaPanel
	source     string
	plain, own http.RoundTripper
}

func newPanelTransport(dir aaPanel, source string, local bool) http.RoundTripper {
	plain := http.DefaultTransport.(*http.Transport).Clone()
	plain.Proxy = nil
	if !local {
		return plain
	}
	// aaPanel usa un certificado propio; dentro de la máquina no hay red que
	// interceptar.
	plain.TLSClientConfig = &tls.Config{InsecureSkipVerify: true}
	if source == "" || dir == "" {
		return plain
	}
	own := plain.Clone()
	d := net.Dialer{Timeout: 10 * time.Second, LocalAddr: &net.TCPAddr{IP: net.ParseIP(source)}}
	own.DialContext = func(ctx context.Context, _, addr string) (net.Conn, error) {
		return d.DialContext(ctx, "tcp4", addr)
	}
	return &panelTransport{dir, source, plain, own}
}

func (t *panelTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	if t.dir.serves(r.URL) && slices.Contains(t.dir.config().IPs, t.source) {
		return t.own.RoundTrip(r)
	}
	return t.plain.RoundTrip(r)
}
