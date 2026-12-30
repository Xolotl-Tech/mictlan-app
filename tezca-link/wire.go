package main

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net"
	"strings"
	"time"
)

// Protocolo con el punto de encuentro: una línea de texto por mensaje.
//
//	agente    REG <cert>            -> NONCE <n> -> AUTH <firma> <hmac> -> OK
//	          luego recibe OPEN <t> y PING; contesta PONG
//	agente    ACCEPT <t>            -> OK, y desde ahí bytes de un teléfono
//	teléfono  DIAL <id>             -> OK, y desde ahí bytes hacia el agente
//
// Tras el OK, los extremos hablan TLS entre sí: el punto de encuentro
// transporta bytes cifrados que no puede leer ni alterar.
const (
	maxLine          = 4096
	handshakeTimeout = 10 * time.Second
	pingEvery        = 25 * time.Second
	controlTimeout   = 70 * time.Second
	idleTimeout      = 2 * time.Minute
)

var b64 = base64.RawURLEncoding

func randomToken(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b) // nunca falla desde Go 1.24
	return b64.EncodeToString(b)
}

func fingerprint(cert []byte) string {
	h := sha256.Sum256(cert)
	return b64.EncodeToString(h[:])
}

func registerMessage(nonce string) []byte {
	return []byte("tezca-link/1 register\n" + nonce)
}

func registerMAC(key []byte, id, nonce string) []byte {
	m := hmac.New(sha256.New, key)
	fmt.Fprintf(m, "tezca-link/1 join\n%s\n%s", id, nonce)
	return m.Sum(nil)
}

// Lee de byte en byte a propósito: no debe tragarse nada de lo que siga.
func readLine(c net.Conn, timeout time.Duration) (string, error) {
	_ = c.SetReadDeadline(time.Now().Add(timeout))
	defer c.SetReadDeadline(time.Time{})
	var sb strings.Builder
	var b [1]byte
	for sb.Len() < maxLine {
		if _, err := io.ReadFull(c, b[:]); err != nil {
			return "", err
		}
		if b[0] == '\n' {
			return sb.String(), nil
		}
		sb.WriteByte(b[0])
	}
	return "", errors.New("línea demasiado larga")
}

func writeLine(c net.Conn, parts ...string) error {
	_ = c.SetWriteDeadline(time.Now().Add(handshakeTimeout))
	defer c.SetWriteDeadline(time.Time{})
	_, err := io.WriteString(c, strings.Join(parts, " ")+"\n")
	return err
}
