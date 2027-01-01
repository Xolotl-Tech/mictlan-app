package main

import (
	"errors"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"time"
)

// Registro de errores de cada sitio: el que Nginx o Apache tienen configurado.

var (
	reErrorLog = regexp.MustCompile(`(?mi)^\s*(?:error_log|ErrorLog)\s+["']?([^\s;"']+)`)
	reBlock    = regexp.MustCompile(`(?mi)^[ \t]*(?:server\s*\{|<VirtualHost\b)`)
	reHosts    = regexp.MustCompile(`(?mi)^\s*(?:server_name|ServerName|ServerAlias)\s+([^;\n]+)`)
)

var errNoSite = errors.New("no existe el sitio")

// siteConf es lo que un servidor web tiene configurado para un sitio.
type siteConf struct {
	text  string
	nginx bool
}

// siteConfs busca la configuración de un sitio. El nombre viene del teléfono y
// solo se compara: las rutas salen de la configuración.
func siteConfs(root, site string) (found []siteConf) {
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
			if src.panel {
				if reProject.ReplaceAllString(strings.TrimSuffix(filepath.Base(file), ".conf"), "") == site {
					found = append(found, siteConf{readFile(file), src.nginx})
				}
				continue
			}
			for _, text := range serverBlocks(readFile(file)) {
				if serves(text, site) {
					found = append(found, siteConf{text, src.nginx})
				}
			}
		}
	}
	return found
}

// serverBlocks separa los sitios que comparten archivo, para no dar los
// registros de uno como si fueran de otro.
func serverBlocks(text string) (out []string) {
	from := 0
	for _, m := range reBlock.FindAllStringIndex(text, -1) {
		out, from = append(out, text[from:m[0]]), m[0]
	}
	return append(out, text[from:])
}

// logPaths da los registros que nombra re en esa configuración.
func logPaths(confs []siteConf, re *regexp.Regexp) (logs []string) {
	for _, c := range confs {
		for _, m := range re.FindAllStringSubmatch(c.text, -1) {
			path := strings.ReplaceAll(m[1], "${APACHE_LOG_DIR}", "/var/log/apache2")
			if filepath.IsAbs(path) && path != "/dev/null" && !strings.Contains(path, "$") {
				logs = append(logs, path)
			}
		}
	}
	return logs
}

// newestLog elige el registro en uso: con Nginx y Apache configurados a la vez,
// es el que se escribió después. Vacío si no existe ninguno.
func newestLog(root string, logs []string) (newest string) {
	var when time.Time
	for _, path := range logs {
		if st, err := os.Stat(filepath.Join(root, path)); err == nil && (newest == "" || st.ModTime().After(when)) {
			newest, when = path, st.ModTime()
		}
	}
	return newest
}

// siteErrors da las últimas líneas de errores de un sitio.
func siteErrors(root, site string) ([]logLine, error) {
	confs := siteConfs(root, site)
	if len(confs) == 0 {
		return nil, errNoSite
	}
	logs := logPaths(confs, reErrorLog)
	if newest := newestLog(root, logs); newest != "" {
		return lastLines(filepath.Join(root, newest), nil)
	}
	nginx := slices.ContainsFunc(confs, func(c siteConf) bool { return c.nginx })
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
