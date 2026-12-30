package main

import (
	"encoding/json"
	"log"
	"net/http"
	"strconv"
	"time"
)

// Menos que el tiempo ocioso de mictlan y que el de Cloudflare.
const maxWait = 50 * time.Second

func alertsHandler(a *Alerts, n *Notifier, rules *Rules) http.Handler {
	mux := http.NewServeMux()
	reply := func(w http.ResponseWriter, v any) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(v)
	}
	fail := func(w http.ResponseWriter, status int, text string) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_ = json.NewEncoder(w).Encode(map[string]string{"error": text})
	}
	read := func(w http.ResponseWriter, r *http.Request, v any) bool {
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 16<<10)).Decode(v) != nil {
			fail(w, http.StatusBadRequest, "Datos no válidos.")
			return false
		}
		return true
	}
	state := func(w http.ResponseWriter) {
		list, set := a.Snapshot()
		out := map[string]any{"alerts": list, "settings": set, "channels": n.Channels().public()}
		if rules != nil {
			out["rules"] = rules.public()
		}
		reply(w, out)
	}
	if rules != nil {
		rules.routes(mux, read, fail, state)
	}

	// ?after=ID&wait=SEGUNDOS responde en cuanto haya algo más nuevo que ID.
	mux.HandleFunc("GET /_mictlan/alerts/", func(w http.ResponseWriter, r *http.Request) {
		after, _ := strconv.ParseInt(r.FormValue("after"), 10, 64)
		if wait, _ := strconv.Atoi(r.FormValue("wait")); wait > 0 {
			a.Wait(r.Context(), after, min(time.Duration(wait)*time.Second, maxWait))
		}
		state(w)
	})
	mux.HandleFunc("PUT /_mictlan/alerts/settings", func(w http.ResponseWriter, r *http.Request) {
		var s Settings
		if !read(w, r, &s) {
			return
		}
		if !s.valid() {
			fail(w, http.StatusBadRequest, "Ajustes no válidos.")
			return
		}
		a.SetSettings(s)
		state(w)
	})
	mux.HandleFunc("PUT /_mictlan/alerts/channels", func(w http.ResponseWriter, r *http.Request) {
		var c Channels
		if !read(w, r, &c) {
			return
		}
		c = c.merge(n.Channels())
		if bad := c.invalid(); bad != "" {
			fail(w, http.StatusBadRequest, "Revisa los datos: falta alguno o no tiene la forma correcta.")
			return
		}
		if err := n.Set(c); err != nil {
			log.Printf("alertas: %v", err)
			fail(w, http.StatusInternalServerError, "El servidor no pudo guardar los datos.")
			return
		}
		state(w)
	})
	mux.HandleFunc("POST /_mictlan/alerts/test/{channel}", func(w http.ResponseWriter, r *http.Request) {
		if r.PathValue("channel") == "app" {
			a.Raise(time.Now(), "test", 0, Alert{Kind: kindTest, Level: info, Title: "Prueba de alertas",
				Body: "Si lees esto en una notificación, los avisos de la app funcionan."})
			state(w)
			return
		}
		if err := n.Test(r.Context(), r.PathValue("channel")); err != nil {
			fail(w, http.StatusBadGateway, err.Error())
			return
		}
		state(w)
	})
	return mux
}
