package main

import (
	"net/http"
	"strings"
)

// Hasta la 1.5 esto se llamaba tezca-link. Un teléfono con la app anterior sigue
// funcionando, con los mismos permisos, hasta que se instale la nueva.
const oldTunnelPath = "/_tezca/tunnel"

func oldNames(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if rest, ok := strings.CutPrefix(r.URL.Path, "/_tezca/"); ok {
			r.URL.Path, r.URL.RawPath = "/_mictlan/"+rest, ""
		}
		if token := r.Header.Get("X-Tezca-Device"); token != "" {
			r.Header.Del("X-Tezca-Device")
			r.Header.Set(deviceHeader, token)
		}
		h.ServeHTTP(w, r)
	})
}
