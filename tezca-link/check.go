package main

import (
	"context"
	"crypto/tls"
	"errors"
	"net/http"
	"time"

	"github.com/coder/websocket"
)

var errOtherServer = errors.New("huella distinta")

// CheckTunnel recorre el mismo camino que la app: abre el WebSocket del túnel y
// comprueba, con TLS dentro, que al otro lado está el agente con esta huella.
// Devuelve "" si todo va bien, o el motivo y el código HTTP que lo delató.
func CheckTunnel(ctx context.Context, base, id string) (reason string, status int) {
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	ws, res, err := websocket.Dial(ctx, base+tunnelPath, &websocket.DialOptions{
		// Sin User-Agent propio, algunas reglas de Cloudflare toman esto por un bot.
		HTTPHeader: http.Header{"User-Agent": {"Tezcpanel"}},
		HTTPClient: &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		}},
		CompressionMode: websocket.CompressionDisabled,
	})
	if err != nil {
		if res == nil {
			return "unreachable", 0
		}
		switch c := res.StatusCode; {
		case c >= 500:
			return "offline", c // cloudflared o el agente no contestan
		case c == 404:
			return "wrong-route", c
		default:
			return "blocked", c // Access, verificación de bots o una redirección
		}
	}
	defer ws.CloseNow()
	conn := tls.Client(websocket.NetConn(ctx, ws, websocket.MessageBinary), &tls.Config{
		MinVersion: tls.VersionTLS13,
		// La confianza viene de la huella, igual que en la app.
		InsecureSkipVerify: true,
		VerifyConnection: func(s tls.ConnectionState) error {
			if fingerprint(s.PeerCertificates[0].Raw) != id {
				return errOtherServer
			}
			return nil
		},
	})
	if err := conn.HandshakeContext(ctx); errors.Is(err, errOtherServer) {
		return "other-server", 0
	} else if err != nil {
		return "offline", 0
	}
	return "", 0
}
