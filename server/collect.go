package main

import (
	"bufio"
	"context"
	"encoding/json"
	"io"
	"log"
	"net"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
)

var serviceLabels = map[string]string{
	"nginx": "Nginx", "apache": "Apache", "mysql": "MySQL", "php": "PHP", "redis": "Redis",
	"pgsql": "PostgreSQL", "mongodb": "MongoDB", "memcached": "Memcached", "pure-ftpd": "Pure-FTPd",
	"docker": "Docker", "named": "DNS (BIND)", "dovecot": "Dovecot", "cloudflared": "Cloudflare Tunnel",
}

// Se vigilan los procesos y no systemd porque aaPanel arranca los suyos con
// scripts propios, y así vale igual para los dos paneles.
var processes = map[string]string{
	"nginx": "nginx", "apache2": "apache", "httpd": "apache", "mysqld": "mysql", "mariadbd": "mysql",
	"redis-server": "redis", "postgres": "pgsql", "mongod": "mongodb", "memcached": "memcached",
	"pure-ftpd": "pure-ftpd", "dockerd": "docker", "named": "named", "dovecot": "dovecot", "cloudflared": "cloudflared",
}

// RunMonitor vigila la máquina hasta que ctx termine.
func RunMonitor(ctx context.Context, a *Alerts, scanned func(scanReport)) {
	m := NewMonitor(a, time.Now())
	m.scanned = scanned
	m.Started(time.Now(), strings.TrimSpace(readFile("/proc/sys/kernel/random/boot_id")))

	events := make(chan func(*Monitor, time.Time), 256)
	go followSSH(ctx, events)
	c := newChecker()
	go followFiles(ctx, c.agent, events)
	jobs := make(chan [2]string, 256)
	m.check = func(site, file string) bool {
		select {
		case jobs <- [2]string{site, file}:
			return true
		default:
			return false
		}
	}
	// De una en una: comprobar no debe cargar un sitio que ya está atacado.
	go func() {
		for {
			select {
			case <-ctx.Done():
				return
			case j := <-jobs:
				f := c.check(ctx, j[0], j[1])
				select {
				case events <- func(m *Monitor, _ time.Time) { m.Checked(j[0], j[1], f) }:
				case <-ctx.Done():
				}
				time.Sleep(time.Second)
			}
		}
	}()
	go followAaPanel(ctx, events)
	go watchCertificates(ctx, events)
	go followBackups(ctx, events)
	samples := make(chan sample)
	go func() {
		var prev cpuTimes
		readCPU(&prev)
		t := time.NewTicker(sampleEvery)
		defer t.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-t.C:
				samples <- takeSample(&prev)
			}
		}
	}()
	for {
		select {
		case <-ctx.Done():
			return
		case f := <-events:
			f(m, time.Now())
		case s := <-samples:
			m.Observe(time.Now(), s)
		}
	}
}

func readFile(path string) string {
	b, _ := os.ReadFile(path)
	return string(b)
}

type cpuTimes struct{ busy, total uint64 }

// readCPU da el uso desde la lectura anterior.
func readCPU(prev *cpuTimes) float64 {
	line, _, _ := strings.Cut(readFile("/proc/stat"), "\n")
	var now cpuTimes
	for i, f := range strings.Fields(line) {
		v, err := strconv.ParseUint(f, 10, 64)
		if i == 0 || i > 8 || err != nil { // guest ya va incluido en user
			continue
		}
		now.total += v
		if i != 4 && i != 5 { // idle, iowait
			now.busy += v
		}
	}
	d := now.total - prev.total
	busy := now.busy - prev.busy
	*prev = now
	if d == 0 {
		return 0
	}
	return float64(busy) / float64(d) * 100
}

func memoryUsed(meminfo string) float64 {
	v := map[string]float64{}
	for _, l := range strings.Split(meminfo, "\n") {
		if f := strings.Fields(l); len(f) >= 2 {
			v[f[0]], _ = strconv.ParseFloat(f[1], 64)
		}
	}
	if v["MemTotal:"] == 0 {
		return 0
	}
	return (1 - v["MemAvailable:"]/v["MemTotal:"]) * 100
}

func diskUsage(mounts string) map[string]float64 {
	out, seen := map[string]float64{}, map[string]bool{}
	for _, l := range strings.Split(mounts, "\n") {
		f := strings.Fields(l)
		// Lo montado solo para lectura siempre está «lleno» y no importa.
		if len(f) < 4 || seen[f[0]] || f[3] == "ro" || strings.HasPrefix(f[3], "ro,") {
			continue
		}
		switch f[2] {
		case "ext4", "ext3", "xfs", "btrfs", "zfs", "f2fs":
		default:
			continue
		}
		path := strings.ReplaceAll(f[1], `\040`, " ")
		// Un disco montado en varias rutas cuenta una vez, por la primera.
		seen[f[0]] = true
		var st syscall.Statfs_t
		if syscall.Statfs(path, &st) != nil || st.Blocks == 0 {
			continue
		}
		used := st.Blocks - st.Bfree
		if n := used + st.Bavail; n > 0 {
			out[path] = float64(used) / float64(n) * 100
		}
	}
	return out
}

func runningServices(proc string) map[string]bool {
	out := map[string]bool{}
	files, _ := filepath.Glob(filepath.Join(proc, "[0-9]*", "comm"))
	for _, f := range files {
		name := strings.TrimSpace(readFile(f))
		if strings.HasPrefix(name, "php-fpm") {
			out["php"] = true
		} else if s := processes[name]; s != "" {
			out[s] = true
		}
	}
	return out
}

func takeSample(prev *cpuTimes) sample {
	// Los montajes de la máquina, no los de este servicio: systemd se los
	// enseña de solo lectura.
	mounts := readFile("/proc/1/mounts")
	if mounts == "" {
		mounts = readFile("/proc/self/mounts")
	}
	return sample{
		cpu: readCPU(prev), memory: memoryUsed(readFile("/proc/meminfo")),
		disks: diskUsage(mounts), services: runningServices("/proc"), online: online(),
	}
}

// Basta con abrir la conexión; no se envía nada.
func online() bool {
	for _, addr := range []string{"1.1.1.1:443", "8.8.8.8:443"} {
		if c, err := net.DialTimeout("tcp", addr, 4*time.Second); err == nil {
			c.Close()
			return true
		}
	}
	return false
}

// El usuario lo elige quien ataca, y puede escribir ahí «from 1.2.3.4 port 5»
// para culpar a otro: por eso el patrón exige que la dirección sea la última.
var (
	reFailed   = regexp.MustCompile(`^Failed \S+ for .* from (\S+) port \d+(?: ssh2)?$`)
	reClosed   = regexp.MustCompile(`^Connection (?:closed|reset) by (?:invalid|authenticating) user .* (\S+) port \d+ \[preauth\]$`)
	reAccepted = regexp.MustCompile(`^Accepted (\S+) for (\S+) from (\S+) port \d+`)
	reSyslog   = regexp.MustCompile(`^.*? sshd(?:-session)?\[\d+\]: `)
	reBan      = regexp.MustCompile(`NOTICE\s+\[([^\]]+)\] Ban (\S+)\s*$`)
)

func parseSSH(line string) func(*Monitor, time.Time) {
	if f := reAccepted.FindStringSubmatch(line); f != nil && net.ParseIP(f[3]) != nil {
		return func(m *Monitor, now time.Time) { m.Login(now, "SSH", f[2], f[3]) }
	}
	f := reFailed.FindStringSubmatch(line)
	if f == nil {
		f = reClosed.FindStringSubmatch(line)
	}
	if f != nil && net.ParseIP(f[1]) != nil {
		return func(m *Monitor, now time.Time) { m.FailedLogin(now, "SSH", f[1]) }
	}
	return nil
}

func followSSH(ctx context.Context, out chan<- func(*Monitor, time.Time)) {
	if _, err := exec.LookPath("journalctl"); err != nil {
		return // followFiles lee auth.log
	}
	for ctx.Err() == nil {
		cmd := exec.CommandContext(ctx, "journalctl", "-f", "-n", "0", "-o", "cat", "-t", "sshd", "-t", "sshd-session")
		if pipe, err := cmd.StdoutPipe(); err == nil && cmd.Start() == nil {
			sc := bufio.NewScanner(pipe)
			for sc.Scan() {
				if f := parseSSH(sc.Text()); f != nil {
					out <- f
				}
			}
			_ = cmd.Wait()
		}
		select {
		case <-ctx.Done():
		case <-time.After(10 * time.Second):
		}
	}
}

// Lo que buscan los programas que barren sitios en busca de fallos.
var (
	reRequest = regexp.MustCompile(`^(\S+) .*?"([A-Z]+) (\S+)(?: [^"]*)?" (\d{3})(?: (\d+|-))?(?: |$)`)
	reProbe   = regexp.MustCompile(`(?i)/\.(env|git|aws|ssh)|wp-config|\.\./|%2e%2e|union(\+|%20|\s)+(all(\+|%20|\s)+)?select|/etc/passwd|(<|%3c)script|/cgi-bin/|phpunit|eval-stdin|` + backupFile)
	reLogin   = regexp.MustCompile(`(?i)/(wp-login|xmlrpc)\.php`)
	reForward = regexp.MustCompile(`"([0-9a-fA-F:., ]+)"\s*$`)
)

func parseWeb(line string) (h webHit, ok bool) {
	f := reRequest.FindStringSubmatch(line)
	if f == nil {
		return h, false
	}
	h.ip, h.head, h.size = f[1], f[2] == "HEAD", -1
	h.status, _ = strconv.Atoi(f[4])
	if f[5] == "-" {
		h.size = 0
	} else if n, err := strconv.ParseInt(f[5], 10, 64); err == nil {
		h.size = n
	}
	if blockable(h.ip) == "" {
		// Detrás de un proxy, el visitante es el último que añadió el proxy.
		if x := reForward.FindStringSubmatch(line); x != nil {
			parts := strings.Split(x[1], ",")
			if last := strings.TrimSpace(parts[len(parts)-1]); net.ParseIP(last) != nil {
				h.ip = last
			}
		}
	}
	path := f[3]
	if p, err := url.PathUnescape(path); err == nil {
		path += " " + p
	}
	login := reLogin.FindStringSubmatch(path)
	switch {
	case reProbe.MatchString(path):
		h.score = 4
		h.file = secretPath(f[3])
	case f[2] == "POST" && login != nil:
		h.score = 2
		h.login = strings.ToLower(login[1])
	case h.status == 401 || h.status == 403 || h.status == 404:
		h.score = 1
	}
	if h.score > 1 {
		h.path = f[3]
	}
	return h, true
}

var webLogs = []string{
	"/www/wwwlogs/*.log", "/www/wwwlogs/*-access_log", "/var/log/nginx/*access*.log",
	"/var/log/apache2/*access*.log", "/var/log/httpd/*access_log",
}

func siteName(path string) string {
	name := filepath.Base(path)
	for _, s := range []string{".log", ".access", "-access_log", "access_log", "_access"} {
		name = strings.TrimSuffix(name, s)
	}
	if name == "" || name == "access" {
		return "tus sitios"
	}
	return name
}

type tail struct {
	offset int64
	info   os.FileInfo
}

const maxRead = 4 << 20

// read da las líneas completas nuevas. La primera vez empieza por el final:
// lo anterior a la instalación no es noticia.
func (t *tail) read(path string) []string {
	f, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return nil
	}
	if t.info == nil {
		t.info, t.offset = st, st.Size()
		return nil
	}
	if !os.SameFile(t.info, st) || st.Size() < t.offset {
		t.offset = 0 // rotado
	}
	t.info = st
	if st.Size()-t.offset > maxRead {
		t.offset = st.Size() - maxRead
	}
	if _, err := f.Seek(t.offset, io.SeekStart); err != nil {
		return nil
	}
	data, _ := io.ReadAll(io.LimitReader(f, maxRead))
	end := strings.LastIndexByte(string(data), '\n') + 1
	t.offset += int64(end)
	if end == 0 {
		return nil
	}
	return strings.Split(string(data[:end-1]), "\n")
}

// own marca las peticiones propias, que no son de un visitante.
func followFiles(ctx context.Context, own string, out chan<- func(*Monitor, time.Time)) {
	_, err := exec.LookPath("journalctl")
	noJournal := err != nil
	tails := map[string]*tail{}
	lines := func(path string) []string {
		if tails[path] == nil {
			tails[path] = &tail{}
		}
		return tails[path].read(path)
	}
	t := time.NewTicker(5 * time.Second)
	defer t.Stop()
	for {
		for _, l := range lines("/var/log/fail2ban.log") {
			if f := reBan.FindStringSubmatch(l); f != nil && net.ParseIP(f[2]) != nil {
				out <- func(m *Monitor, now time.Time) { m.Banned(now, f[1], f[2]) }
			}
		}
		if noJournal {
			for _, path := range []string{"/var/log/auth.log", "/var/log/secure"} {
				for _, l := range lines(path) {
					if p := reSyslog.FindString(l); p != "" {
						if f := parseSSH(l[len(p):]); f != nil {
							out <- f
						}
					}
				}
			}
		}
		for _, pattern := range webLogs {
			files, _ := filepath.Glob(pattern)
			for _, path := range files[:min(len(files), 200)] {
				if strings.Contains(filepath.Base(path), "error") {
					continue
				}
				var hits []webHit
				for _, l := range lines(path) {
					if strings.Contains(l, own) {
						continue
					}
					if h, ok := parseWeb(l); ok {
						hits = append(hits, h)
					}
				}
				if len(hits) > 0 {
					site := siteName(path)
					out <- func(m *Monitor, now time.Time) {
						for _, h := range hits {
							m.WebRequest(now, site, h)
						}
					}
				}
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

const aaPanelDir = "/www/server/panel"

// aaPanel guarda los accesos en SQLite y siempre trae su propio Python. Solo
// se lee, y solo lo posterior al último visto.
const aaPanelQuery = `import sqlite3,sys,json
c=sqlite3.connect("file:"+sys.argv[1]+"?mode=ro",uri=True,timeout=5)
last=int(sys.argv[2])
if last<0: print(json.dumps([[c.execute("select coalesce(max(id),0) from logs").fetchone()[0],""]]))
else: print(json.dumps(c.execute("select id,log from logs where id>? order by id limit 2000",(last,)).fetchall()))`

// Los accesos correctos no llevan la IP, así que solo se cuentan los fallos.
var rePanelFail = regexp.MustCompile(`(?i)incorrect.*Login IP:\s*([0-9a-fA-F.:]+)`)

func parseAaPanel(text string) func(*Monitor, time.Time) {
	if f := rePanelFail.FindStringSubmatch(text); f != nil && net.ParseIP(f[1]) != nil {
		return func(m *Monitor, now time.Time) { m.FailedLogin(now, "aaPanel", f[1]) }
	}
	return nil
}

func readAaPanel(ctx context.Context, python, db string, last int64) (int64, []string, error) {
	ctx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	data, err := exec.CommandContext(ctx, python, "-I", "-c", aaPanelQuery, db, strconv.FormatInt(last, 10)).Output()
	if err != nil {
		return last, nil, err
	}
	var rows [][2]json.RawMessage
	if err := json.Unmarshal(data, &rows); err != nil {
		return last, nil, err
	}
	var logs []string
	for _, r := range rows {
		var text string
		_ = json.Unmarshal(r[0], &last)
		_ = json.Unmarshal(r[1], &text)
		logs = append(logs, text)
	}
	return max(last, 0), logs, nil
}

func followAaPanel(ctx context.Context, out chan<- func(*Monitor, time.Time)) {
	db := aaPanelDir + "/data/default.db"
	python := aaPanelDir + "/pyenv/bin/python3"
	last, failed := int64(-1), false
	for ctx.Err() == nil {
		_, err1 := os.Stat(db)
		_, err2 := os.Stat(python)
		if err1 == nil && err2 == nil {
			next, logs, err := readAaPanel(ctx, python, db, last)
			if err != nil && !failed {
				log.Printf("alertas: no se pudo leer el registro de aaPanel: %v", err)
			}
			failed = err != nil
			last = next
			for _, l := range logs {
				if f := parseAaPanel(l); f != nil {
					out <- f
				}
			}
		}
		select {
		case <-ctx.Done():
		case <-time.After(30 * time.Second):
		}
	}
}
