package main

import (
	"debug/buildinfo"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

// Con qué está hecho cada sitio. El panel solo sabe cómo se creó: un sitio PHP
// o estático con un proxy inverso puede ser en realidad una app de Node.

var (
	reLocation   = regexp.MustCompile(`location\s+(?:(=|~\*?|\^~)\s*)?([^\s{]+)\s*\{|proxy_pass\s+([^\s;]+)`)
	reApacheRoot = regexp.MustCompile(`(?mi)^\s*ProxyPass\s+/\s+["']?([^\s"']+)`)
	reDocRoot    = regexp.MustCompile(`(?mi)^\s*(?:root|DocumentRoot)\s+["']?([^\s;"']+)`)
	reComment    = regexp.MustCompile(`(?m)^\s*#.*$`)
)

type siteTech struct {
	Name string `json:"name"`
	Tech string `json:"tech"`
}

// siteTechs solo nombra los sitios de los que averigua algo más que el panel.
func siteTechs(root string) []siteTech {
	out := []siteTech{}
	seen := map[string]bool{}
	targets := map[string]int{} // sitio → puerto local; 0 si va a otra parte
	var proxied []string
	for _, web := range []string{"nginx", "apache"} {
		dir := filepath.Join(root, aaPanelDir, "vhost", web)
		files, _ := filepath.Glob(filepath.Join(dir, "*.conf"))
		for _, file := range files {
			base := strings.TrimSuffix(filepath.Base(file), ".conf")
			site := reProject.ReplaceAllString(base, "")
			if seen[site] {
				continue
			}
			text := readFile(file)
			more, _ := filepath.Glob(filepath.Join(dir, "proxy", base, "*.conf"))
			for _, f := range more {
				text += "\n" + readFile(f)
			}
			text = reComment.ReplaceAllString(text, "")
			if target := rootProxy(text); target != "" {
				seen[site] = true
				proxied = append(proxied, site)
				targets[site] = localPort(target)
			} else if m := reDocRoot.FindStringSubmatch(text); m != nil {
				if _, err := os.Stat(filepath.Join(root, m[1], "wp-config.php")); err == nil {
					seen[site] = true
					out = append(out, siteTech{site, "wordpress"})
				}
			}
		}
	}
	owners := portOwners(root, targets)
	for _, site := range proxied {
		tech := owners[targets[site]]
		if tech == "" {
			tech = "proxy"
		}
		out = append(out, siteTech{site, tech})
	}
	return out
}

// rootProxy da a dónde manda el sitio todas sus visitas. Un proxy en /api u
// otra ruta no cambia lo que es el sitio.
func rootProxy(conf string) string {
	whole := false
	for _, m := range reLocation.FindAllStringSubmatch(conf, -1) {
		if m[3] == "" {
			whole = m[2] == "/" && (m[1] == "" || m[1] == "^~")
		} else if whole {
			return m[3]
		}
	}
	if m := reApacheRoot.FindStringSubmatch(conf); m != nil && m[1] != "!" {
		return m[1]
	}
	return ""
}

func localPort(target string) int {
	u, err := url.Parse(target)
	if err != nil {
		return 0
	}
	switch u.Hostname() {
	case "localhost", "127.0.0.1", "0.0.0.0", "::1":
		port, _ := strconv.Atoi(u.Port())
		return port
	}
	return 0
}

// portOwners dice qué programa atiende cada puerto.
func portOwners(root string, targets map[string]int) map[int]string {
	wanted := map[int]bool{}
	for _, p := range targets {
		if p > 0 {
			wanted[p] = true
		}
	}
	owners := map[int]string{}
	if len(wanted) == 0 {
		return owners
	}
	sockets := map[string]int{}
	for _, f := range []string{"/proc/net/tcp", "/proc/net/tcp6"} {
		for _, line := range strings.Split(readFile(filepath.Join(root, f)), "\n") {
			v := strings.Fields(line)
			if len(v) < 10 || v[3] != "0A" {
				continue
			}
			port, err := strconv.ParseInt(v[1][strings.LastIndex(v[1], ":")+1:], 16, 32)
			if err == nil && wanted[int(port)] {
				sockets["socket:["+v[9]+"]"] = int(port)
			}
		}
	}
	if len(sockets) == 0 {
		return owners
	}
	procs, _ := filepath.Glob(filepath.Join(root, "/proc/[0-9]*"))
	for _, proc := range procs {
		fds, _ := os.ReadDir(filepath.Join(proc, "fd"))
		for _, fd := range fds {
			link, err := os.Readlink(filepath.Join(proc, "fd", fd.Name()))
			if err != nil {
				continue
			}
			if port, ok := sockets[link]; ok && owners[port] == "" {
				owners[port] = programTech(filepath.Join(proc, "exe"))
			}
		}
	}
	return owners
}

func programTech(exe string) string {
	path, err := os.Readlink(exe)
	if err != nil {
		return ""
	}
	name := strings.TrimSuffix(filepath.Base(path), " (deleted)")
	switch {
	case name == "node" || name == "nodejs" || name == "bun" || name == "deno":
		return "node"
	case strings.HasPrefix(name, "python") || name == "uwsgi":
		return "python"
	case name == "java":
		return "java"
	case name == "docker-proxy":
		return "docker"
	case strings.HasPrefix(name, "php"):
		return "php"
	}
	if _, err := buildinfo.ReadFile(exe); err == nil {
		return "go"
	}
	return ""
}

func siteTechHandler(root string) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /_mictlan/tech/{$}", func(w http.ResponseWriter, _ *http.Request) {
		jsonReply(w, http.StatusOK, map[string]any{"sites": siteTechs(root)})
	})
	return mux
}
