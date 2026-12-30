package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func tunnelConn(addr, ip string) (net.Conn, error) {
	ws, _, err := websocket.Dial(context.Background(), "ws://"+addr+tunnelPath,
		&websocket.DialOptions{HTTPHeader: http.Header{"CF-Connecting-IP": {ip}}})
	if err != nil {
		return nil, err
	}
	return tls.Client(websocket.NetConn(context.Background(), ws, websocket.MessageBinary), &tls.Config{InsecureSkipVerify: true}), nil
}

// Quien no está enlazado no puede dejar fuera a los demás ni quedarse.
func TestGuestsCannotFillTheTunnel(t *testing.T) {
	panel := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "panel") }))
	defer panel.Close()
	st, addr := startTunnel(t, panel.URL)
	code, _ := st.NewPairing(time.Minute)
	token, err := st.Pair(code, "x")
	if err != nil {
		t.Fatal(err)
	}
	var slow []net.Conn
	refused := 0
	for range maxGuestsPerIP + 10 {
		c, err := tunnelConn(addr, "203.0.113.9")
		if err != nil {
			refused++
			continue
		}
		if _, err := io.WriteString(c, "POST /_mictlan/pair HTTP/1.1\r\nHost: x\r\nContent-Length: 4000\r\n\r\n{"); err != nil {
			t.Fatal(err)
		}
		slow = append(slow, c)
	}
	if refused != 10 {
		t.Fatalf("rechazadas %d", refused)
	}
	phone := phoneVia(st.ID, func(context.Context) (net.Conn, error) {
		ws, _, err := websocket.Dial(context.Background(), "ws://"+addr+tunnelPath, nil)
		if err != nil {
			return nil, err
		}
		return websocket.NetConn(context.Background(), ws, websocket.MessageBinary), nil
	})
	if res, body := do(t, phone, "GET", "/", token, ""); res.StatusCode != 200 || body != "panel" {
		t.Fatal(res.Status, body)
	}
	// Mandar un byte de vez en cuando no alarga la visita.
	end := time.Now().Add(guestTime + 3*time.Second)
	for time.Now().Before(end) {
		time.Sleep(time.Second)
		for _, c := range slow {
			_, _ = io.WriteString(c, " ")
		}
	}
	if c, err := tunnelConn(addr, "203.0.113.9"); err != nil {
		t.Fatal("no se liberaron los lugares")
	} else {
		c.Close()
	}
	// El teléfono enlazado sigue, con la misma conexión.
	if res, _ := do(t, phone, "GET", "/", token, ""); res.StatusCode != 200 {
		t.Fatal(res.Status)
	}
}

func TestRevokeClosesOpenConnections(t *testing.T) {
	panel := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, b, _ := w.(http.Hijacker).Hijack()
		fmt.Fprint(c, "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: echo\r\n\r\n")
		_, _ = io.Copy(c, b)
	}))
	defer panel.Close()
	st, addr := startTunnel(t, panel.URL)
	code, _ := st.NewPairing(time.Minute)
	token, _ := st.Pair(code, "x")
	c, err := tunnelConn(addr, "")
	if err != nil {
		t.Fatal(err)
	}
	fmt.Fprintf(c, "GET /webssh HTTP/1.1\r\nHost: x\r\nConnection: Upgrade\r\nUpgrade: echo\r\n%s: %s\r\n\r\n", deviceHeader, token)
	b := bufio.NewReader(c)
	for {
		l, err := b.ReadString('\n')
		if err != nil {
			t.Fatal(err)
		}
		if l == "\r\n" {
			break
		}
	}
	echo := func() error {
		fmt.Fprint(c, "hola\n")
		_ = c.SetReadDeadline(time.Now().Add(revokeEvery * 2))
		_, err := b.ReadString('\n')
		return err
	}
	if err := echo(); err != nil {
		t.Fatal(err)
	}
	d, _ := st.Devices()
	if err := st.Revoke(d[0].ID); err != nil {
		t.Fatal(err)
	}
	time.Sleep(revokeEvery + time.Second)
	if echo() == nil {
		t.Fatal("el teléfono revocado sigue conectado")
	}
}

func TestLocalAddresses(t *testing.T) {
	for a, want := range map[string]bool{"192.168.1.5": true, "::ffff:10.0.0.2": true, "127.0.0.1": true, "fe80::1": true, "fd00::1": true,
		"8.8.8.8": false, "::ffff:8.8.8.8": false, "2806:10a::1": false, "100.64.0.1": false} {
		if isLocal(netip.MustParseAddr(a)) != want {
			t.Error(a)
		}
	}
	if k := guestKey(netip.MustParseAddr("2806:10a:1:2::9")); !strings.HasSuffix(k, "/64") {
		t.Error(k)
	}
}

func TestLANListener(t *testing.T) {
	ln, _ := net.Listen("tcp", "127.0.0.1:0")
	defer ln.Close()
	g := newGate()
	l := lanListener{ln, g}
	go func() {
		for {
			if _, err := l.Accept(); err != nil {
				return
			}
		}
	}()
	open := 0
	for range maxGuestsPerIP + 5 {
		c, err := net.Dial("tcp", ln.Addr().String())
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		_ = c.SetReadDeadline(time.Now().Add(100 * time.Millisecond))
		if _, err := c.Read(make([]byte, 1)); errors.Is(err, os.ErrDeadlineExceeded) {
			open++
		}
	}
	if open != maxGuestsPerIP {
		t.Fatal(open)
	}
}
