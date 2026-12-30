package main

import (
	"context"
	"log"
	"net"
	"net/http"

	"github.com/coder/websocket"
)

const (
	tunnelPath = "/_tezca/tunnel"
	maxTunnel  = 64
)

// tunnelHandler recibe teléfonos que llegan por un Cloudflare Tunnel, que solo
// transporta HTTP y WebSocket. El WebSocket lleva dentro el mismo TLS que usa
// la red local, así que Cloudflare transporta bytes que no puede leer.
//
// Es lo único visible desde internet: no hay ninguna ruta hacia el panel que
// no pase por ese TLS y por la credencial de un teléfono enlazado.
func tunnelHandler(ctx context.Context, out *connListener) http.Handler {
	slots := make(chan struct{}, maxTunnel)
	mux := http.NewServeMux()
	mux.HandleFunc("GET "+tunnelPath, func(w http.ResponseWriter, r *http.Request) {
		select {
		case slots <- struct{}{}:
			defer func() { <-slots }()
		default:
			http.Error(w, "busy", http.StatusServiceUnavailable)
			return
		}
		ws, err := websocket.Accept(w, r, nil)
		if err != nil {
			return // Accept ya respondió
		}
		defer ws.CloseNow()
		// http.Server interrumpe lecturas con plazos vencidos, y eso cerraría
		// el WebSocket. El pipe los admite.
		inner, outer := net.Pipe()
		select {
		case out.conns <- inner:
			splice(outer, websocket.NetConn(ctx, ws, websocket.MessageBinary))
		case <-out.done:
			inner.Close()
			outer.Close()
		}
	})
	return mux
}

func serveTunnel(ctx context.Context, addr string, out *connListener) error {
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		return err
	}
	log.Printf("túnel: %s", ln.Addr())
	srv := &http.Server{Handler: tunnelHandler(ctx, out), ReadHeaderTimeout: handshakeTimeout, IdleTimeout: idleTimeout}
	context.AfterFunc(ctx, func() { srv.Close() })
	go srv.Serve(ln)
	return nil
}
