package main

import (
	"errors"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"
)

// Registro de errores de cada sitio: el que Nginx o Apache tienen configurado.

var (
	reErrorLog = regexp.MustCompile(`(?mi)^\s*(?:error_log|ErrorLog)\s+["']?([^\s;"']+)`)
	reHosts    = regexp.MustCompile(`(?mi)^\s*(?:server_name|ServerName|ServerAlias)\s+([^;\n]+)`)
)

var errNoSite = errors.New("no existe el sitio")

// siteErrors da las últimas líneas de errores de un sitio. El nombre viene del
// teléfono y solo se compara: las rutas salen de la configuración.
func siteErrors(root, site string) ([]logLine, error) {
	var logs []string
	known, nginx := false, false
	for _, src := range []struct {
		pattern      string
		panel, nginx bool
	}{
		{aaPanelDir + "/vhost/nginx/*.conf", true, true},
		{aaPanelDir + "/vhost/apache/*.conf", true, false},
		{"/etc/nginx/sites-enabled/*", false, true},
		{"/etc/nginx/conf.d/*.conf", false, true},
		{"/etc/apache2/sites-enabled/*", false, false},
		{"/etc/httpd/conf.d/*.conf", false, false},
	} {
		files, _ := filepath.Glob(filepath.Join(root, src.pattern))
		for _, file := range files {
			text := readFile(file)
			if src.panel {
				if reProject.ReplaceAllString(strings.TrimSuffix(filepath.Base(file), ".conf"), "") != site {
					continue
				}
			} else if !serves(text, site) {
				continue
			}
			known, nginx = true, nginx || src.nginx
			for _, m := range reErrorLog.FindAllStringSubmatch(text, -1) {
				path := strings.ReplaceAll(m[1], "${APACHE_LOG_DIR}", "/var/log/apache2")
				if filepath.IsAbs(path) && path != "/dev/null" && !strings.Contains(path, "$") {
					logs = append(logs, path)
				}
			}
		}
	}
	if !known {
		return nil, errNoSite
	}
	// Con Nginx y Apache configurados a la vez, el que está en uso escribió
	// después.
	var newest string
	var when time.Time
	for _, path := range logs {
		if st, err := os.Stat(filepath.Join(root, path)); err == nil && (newest == "" || st.ModTime().After(when)) {
			newest, when = path, st.ModTime()
		}
	}
	if newest != "" {
		return lastLines(filepath.Join(root, newest), nil)
	}
	if len(logs) == 0 && nginx {
		// Sin registro propio, Nginx escribe en el general y dice de quién es.
		return lastLines(filepath.Join(root, "/var/log/nginx/error.log"), func(l string) bool {
			return strings.Contains(l, ", server: "+site+",")
		})
	}
	return []logLine{}, nil
}

func serves(conf, site string) bool {
	for _, m := range reHosts.FindAllStringSubmatch(conf, -1) {
		for _, name := range strings.Fields(m[1]) {
			if strings.EqualFold(name, site) {
				return true
			}
		}
	}
	return false
}

func siteLogsHandler(root string) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /_mictlan/errors/{$}", func(w http.ResponseWriter, r *http.Request) {
		lines, err := siteErrors(root, r.FormValue("site"))
		switch {
		case errors.Is(err, errNoSite):
			jsonError(w, http.StatusNotFound, "No encontré la configuración de este sitio en Nginx ni en Apache.")
		case errors.Is(err, os.ErrNotExist):
			jsonReply(w, http.StatusOK, map[string]any{"lines": []logLine{}})
		case err != nil:
			log.Printf("errores de sitios: %v", err)
			jsonError(w, http.StatusBadGateway, "No se pudo leer el registro de errores.")
		default:
			jsonReply(w, http.StatusOK, map[string]any{"lines": lines})
		}
	})
	return mux
}
