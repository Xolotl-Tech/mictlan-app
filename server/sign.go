package main

import (
	"crypto/md5"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"mime"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"
)

// signHeader pide que el agente firme la petición con la clave de API de
// aaPanel. Así el teléfono no necesita la clave. Quitarle el acceso corta sus
// peticiones, pero con la API pudo leer la clave o cambiar el panel antes.
const signHeader = "X-Mictlan-Sign"

// aaPanel es la carpeta del panel instalado en esta máquina.
type aaPanel string

// serves dice si target es este mismo aaPanel. La firma de uno no debe
// mandarse a otro programa ni a otra máquina.
func (dir aaPanel) serves(target *url.URL) bool {
	if dir == "" {
		return false
	}
	ip := net.ParseIP(target.Hostname())
	if target.Hostname() != "localhost" && (ip == nil || !ip.IsLoopback()) {
		return false
	}
	port, err := os.ReadFile(filepath.Join(string(dir), "data/port.pl"))
	return err == nil && target.Port() == strings.TrimSpace(string(port))
}

type apiConfig struct {
	Open  bool
	Token string
	IPs   []string `json:"limit_addr"`
}

func (dir aaPanel) config() apiConfig {
	var c apiConfig
	if json.Unmarshal([]byte(readFile(filepath.Join(string(dir), "config/api.json"))), &c) != nil {
		return apiConfig{}
	}
	return c
}

// token lee lo que aaPanel compara al recibir una petición: md5(clave). Se lee
// cada vez, porque la clave y el interruptor se cambian desde el panel.
//
// Si no se puede usar devuelve el motivo, sin preguntarle a aaPanel: con 20
// rechazos bloquea a 127.0.0.1 una hora, aunque después se corrija.
func (dir aaPanel) token() (token, problem string) {
	c := dir.config()
	if !c.Open || c.Token == "" {
		return "", "api-off"
	}
	// Literal: aaPanel 6.8 no entiende comodines.
	if !slices.Contains(c.IPs, "127.0.0.1") {
		return "", "api-ip"
	}
	return c.Token, ""
}

func signature(token string) string {
	now := strconv.FormatInt(time.Now().UnixMilli(), 10)
	sum := md5.Sum([]byte(now + token))
	return fmt.Sprintf("&request_time=%s&request_token=%s", now, hex.EncodeToString(sum[:]))
}

// signed agrega la firma al final del formulario. Va ahí y no en la dirección
// porque aaPanel guarda las direcciones en su registro y una firma no caduca.
func signed(dir aaPanel, target *url.URL, h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get(signHeader) == "" {
			h.ServeHTTP(w, r)
			return
		}
		r.Header.Del(signHeader)
		if !dir.serves(target) {
			linkError(w, http.StatusConflict, "no-sign")
			return
		}
		kind, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
		if r.Method != http.MethodPost || kind != "application/x-www-form-urlencoded" {
			linkError(w, http.StatusBadRequest, "bad-request")
			return
		}
		token, problem := dir.token()
		if problem != "" {
			linkError(w, http.StatusConflict, problem)
			return
		}
		tail := signature(token)
		body := r.Body
		r.Body = struct {
			io.Reader
			io.Closer
		}{io.MultiReader(body, strings.NewReader(tail)), body}
		if r.ContentLength >= 0 {
			r.ContentLength += int64(len(tail))
			r.Header.Set("Content-Length", strconv.FormatInt(r.ContentLength, 10))
		}
		h.ServeHTTP(w, r)
	})
}
