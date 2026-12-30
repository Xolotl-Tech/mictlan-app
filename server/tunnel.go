package main

import (
	"context"
	"log"
	"net"
	"net/http"

	"github.com/coder/websocket"
)

const tunnelPath = "/_mictlan/tunnel"

// tunnelHandler recibe teléfonos que llegan por un Cloudflare Tunnel, que solo
// transporta HTTP y WebSocket. El WebSocket lleva dentro el mismo TLS que usa
// la red local, así que Cloudflare transporta bytes que no puede leer.
//
// Es lo único visible desde internet: no hay ninguna ruta hacia el panel que
// no pase por ese TLS y por la credencial de un teléfono enlazado.
func tunnelHandler(ctx context.Context, out *connListener, g *gate) http.Handler {
	mux := http.NewServeMux()
	accept := func(w http.ResponseWriter, r *http.Request) {
		leave, ok := g.enter(tunnelGuest(r))
		if !ok {
			http.Error(w, "busy", http.StatusServiceUnavailable)
			return
		}
		defer leave()
		ws, err := websocket.Accept(w, r, nil)
		if err != nil {
			return // Accept ya respondió
		}
		defer ws.CloseNow()
		// http.Server interrumpe lecturas con plazos vencidos, y eso cerraría
		// el WebSocket. El pipe los admite.
		inner, outer := net.Pipe()
		select {
		case out.conns <- g.wrap(inner, leave):
			splice(outer, websocket.NetConn(ctx, ws, websocket.MessageBinary))
		case <-out.done:
			inner.Close()
			outer.Close()
		}
	}
	mux.HandleFunc("GET "+tunnelPath, accept)
	mux.HandleFunc("GET "+oldTunnelPath, accept)
	return mux
}

func serveTunnel(ctx context.Context, addr string, out *connListener, g *gate) error {
	ln, err := net.Listen("tcp", addr)
	if err != nil {
		return err
	}
	log.Printf("túnel: %s", ln.Addr())
	srv := &http.Server{Handler: tunnelHandler(ctx, out, g), ReadHeaderTimeout: handshakeTimeout, IdleTimeout: idleTimeout}
	context.AfterFunc(ctx, func() { srv.Close() })
	go srv.Serve(ln)
	return nil
}
