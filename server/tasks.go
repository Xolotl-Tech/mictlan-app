package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// Tareas programadas de aaPanel: la app las enseña y no las cambia.

const cronDir = "/www/server/cron"

// Las columnas cambian con la versión del panel.
const tasksQuery = `import sqlite3,sys,json
c=sqlite3.connect("file:"+sys.argv[1]+"?mode=ro",uri=True,timeout=5)
c.row_factory=sqlite3.Row
keys=("name","type","where1","where_hour","where_minute","second","echo","status","sType")
print(json.dumps([{k:"" if dict(r).get(k) is None else str(dict(r)[k]) for k in keys} for r in c.execute("select * from crontab order by id desc limit 500")]))`

type taskRow struct {
	Name, Type, Where1, Second, Echo, Status, SType string

	Hour   string `json:"where_hour"`
	Minute string `json:"where_minute"`
}

type task struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Kind   string `json:"kind"`
	When   string `json:"when"`
	Active bool   `json:"active"`
	Last   int64  `json:"last,omitempty"` // cuándo escribió por última vez
}

var weekdays = []string{"domingos", "lunes", "martes", "miércoles", "jueves", "viernes", "sábados", "domingos"}

// schedule lo dice en español. Lo que no entienda no lo inventa.
func (r taskRow) schedule() string {
	number := func(s string) (int, bool) {
		n, err := strconv.Atoi(strings.TrimSpace(s))
		return n, err == nil && n >= 0
	}
	n, hasN := number(r.Where1)
	h, okH := number(r.Hour)
	m, okM := number(r.Minute)
	at := fmt.Sprintf("a las %02d:%02d", h, m)
	if h == 1 {
		at = fmt.Sprintf("a la %02d:%02d", h, m)
	}
	every := func(one, many string) string {
		if n == 1 {
			return "Cada " + one
		}
		return fmt.Sprintf("Cada %d %s", n, many)
	}
	switch {
	case r.Type == "once":
		return "Una sola vez"
	case r.Type == "minute-n" && r.Second != "":
		if s, ok := number(r.Second); ok {
			return fmt.Sprintf("Cada %d segundos", s)
		}
	case r.Type == "minute-n" && hasN && n > 0:
		return every("minuto", "minutos")
	case r.Type == "hour" && okM:
		return fmt.Sprintf("Cada hora, en el minuto %d", m)
	case r.Type == "hour-n" && hasN && n > 0 && okM:
		return every("hora", "horas") + fmt.Sprintf(", en el minuto %d", m)
	case !okH || !okM:
	case r.Type == "day":
		return "Todos los días " + at
	case r.Type == "day-n" && hasN && n > 0:
		return every("día", "días") + " " + at
	case r.Type == "week" && r.Where1 == "":
		return "Los domingos " + at
	case r.Type == "week" && hasN && n < len(weekdays):
		return "Los " + weekdays[n] + " " + at
	case r.Type == "month" && hasN && n > 0:
		return fmt.Sprintf("El día %d de cada mes %s", n, at)
	}
	return ""
}

var (
	taskID     = regexp.MustCompile(`^[0-9A-Za-z_.-]{4,80}$`)
	errNoTasks = errors.New("sin aaPanel")
)

func readTasks(ctx context.Context, panel, logs string) ([]task, error) {
	python := filepath.Join(panel, "pyenv/bin/python3")
	db := filepath.Join(panel, "data/default.db")
	for _, f := range []string{python, db} {
		if _, err := os.Stat(f); err != nil {
			return nil, errNoTasks
		}
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	data, err := exec.CommandContext(ctx, python, "-I", "-c", tasksQuery, db).Output()
	if err != nil {
		return nil, err
	}
	var rows []taskRow
	if err := json.Unmarshal(data, &rows); err != nil {
		return nil, err
	}
	out := []task{}
	for _, r := range rows {
		if !taskID.MatchString(r.Echo) {
			continue
		}
		t := task{ID: r.Echo, Name: r.Name, Kind: r.SType, When: r.schedule(), Active: r.Status != "0" && r.Status != ""}
		if st, err := os.Stat(filepath.Join(logs, r.Echo+".log")); err == nil {
			t.Last = st.ModTime().Unix()
		}
		out = append(out, t)
	}
	return out, nil
}

// lastLines devuelve el final de un archivo de texto, ya limpio.
func lastLines(path string, keep func(string) bool) ([]logLine, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return nil, err
	}
	if !st.Mode().IsRegular() {
		return nil, os.ErrNotExist
	}
	from := max(0, st.Size()-logBytes)
	data, err := io.ReadAll(io.NewSectionReader(f, from, logBytes))
	if err != nil {
		return nil, err
	}
	text := string(data)
	if from > 0 { // la primera línea está cortada
		_, text, _ = strings.Cut(text, "\n")
	}
	lines := []logLine{}
	for l := range strings.Lines(text) {
		if keep == nil || keep(l) {
			lines = append(lines, logLine{Text: cut(cleanLine(strings.TrimRight(l, "\n")), logLineMax)})
		}
	}
	return lines[max(0, len(lines)-logLines):], nil
}

func jsonReply(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func jsonError(w http.ResponseWriter, status int, text string) {
	jsonReply(w, status, map[string]string{"error": text})
}

func tasksHandler(panel, logs string) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /_mictlan/tasks/{$}", func(w http.ResponseWriter, r *http.Request) {
		list, err := readTasks(r.Context(), panel, logs)
		if errors.Is(err, errNoTasks) {
			jsonError(w, http.StatusNotFound, "Por ahora las tareas programadas solo se ven en servidores con aaPanel.")
			return
		}
		if err != nil {
			log.Printf("tareas: %v", err)
			jsonError(w, http.StatusBadGateway, "No se pudieron leer las tareas de aaPanel.")
			return
		}
		jsonReply(w, http.StatusOK, map[string]any{"tasks": list})
	})
	mux.HandleFunc("GET /_mictlan/tasks/{id}/log", func(w http.ResponseWriter, r *http.Request) {
		id := r.PathValue("id")
		if !taskID.MatchString(id) {
			jsonError(w, http.StatusBadRequest, "Datos no válidos.")
			return
		}
		lines, err := lastLines(filepath.Join(logs, id+".log"), nil)
		if errors.Is(err, os.ErrNotExist) {
			lines, err = []logLine{}, nil // todavía no corre
		}
		if err != nil {
			log.Printf("tareas: %v", err)
			jsonError(w, http.StatusBadGateway, "No se pudo leer el registro de la tarea.")
			return
		}
		jsonReply(w, http.StatusOK, map[string]any{"lines": lines})
	})
	return mux
}

// Respaldos. aaPanel no guarda en ningún lado si uno programado falló, pero su
// programa lo escribe en el registro de la tarea.
var (
	reBackupTask  = regexp.MustCompile(`(?m)\.py (site|database|path) (.+?) \d+(?: \S+)*\s*$`)
	reBackupError = regexp.MustCompile(`(?m)^(?:\|-(?:Error|错误|خطا)\s*[：:]\s*(.*)|(Traceback \(most recent call last\):.*))$`)
)

type backupFailure struct {
	task, title string
	errors      []string
}

// backupLogs recuerda hasta dónde leyó cada registro.
type backupLogs struct {
	dir  string
	seen map[string]int64
}

func (b *backupLogs) check() []backupFailure {
	first := b.seen == nil
	if first {
		b.seen = map[string]int64{}
	}
	var out []backupFailure
	files, _ := filepath.Glob(filepath.Join(b.dir, "*.log"))
	exists := map[string]bool{}
	for _, file := range files {
		exists[file] = true
		st, err := os.Stat(file)
		if err != nil {
			continue
		}
		from, size := b.seen[file], st.Size()
		// aaPanel recorta los registros largos y deja el final: ya se leyó.
		if first || size <= from {
			b.seen[file] = size
			continue
		}
		task := strings.TrimSuffix(filepath.Base(file), ".log")
		kind := reBackupTask.FindStringSubmatch(readFile(filepath.Join(b.dir, task)))
		if kind == nil {
			b.seen[file] = size
			continue
		}
		text := readRange(file, max(from, size-maxRead), size)
		end := strings.LastIndexByte(text, '\n') + 1
		b.seen[file] = size - int64(len(text)-end) // lo que quede a media línea, a la próxima
		f := backupFailure{task: task, title: backupTitle(kind[1], kind[2])}
		for _, m := range reBackupError.FindAllStringSubmatch(text[:end], -1) {
			if m[2] != "" { // el programa de aaPanel se cayó sin decir por qué
				f.errors = append(f.errors, "El programa de aaPanel se detuvo a la mitad. Pasa cuando ya no existe lo que había que respaldar.")
				continue
			}
			f.errors = append(f.errors, backupReason(m[1]))
		}
		if len(f.errors) > 0 {
			out = append(out, f)
		}
	}
	for file := range b.seen {
		if !exists[file] {
			delete(b.seen, file) // lo vaciaron desde el panel
		}
	}
	return out
}

func readRange(path string, from, to int64) string {
	f, err := os.Open(path)
	if err != nil {
		return ""
	}
	defer f.Close()
	data, _ := io.ReadAll(io.NewSectionReader(f, from, to-from))
	return string(data)
}

func backupTitle(kind, name string) string {
	name = cut(cleanLine(name), 80)
	switch {
	case kind == "site" && name == "ALL":
		return "Falló un respaldo de tus sitios"
	case kind == "database" && name == "ALL":
		return "Falló un respaldo de tus bases de datos"
	case kind == "site":
		return "Falló el respaldo del sitio " + name
	case kind == "database":
		return "Falló el respaldo de la base " + name
	}
	return "Falló el respaldo de " + name
}

// backupReason traduce los fallos comunes; los demás van como los da aaPanel.
func backupReason(text string) string {
	text = cleanLine(text)
	low := strings.ToLower(text)
	for _, r := range [][2]string{
		{"available disk space", "No hay espacio suficiente en el disco."},
		{"available inode", "El disco ya no admite más archivos."},
		{"upload failed", "No se pudo subir la copia a la nube."},
		{"export failed", "No se pudo exportar la base de datos."},
		{"compression failed", "No se pudieron comprimir los archivos."},
		{"has no data", "La base de datos está vacía."},
		{"does not exist", "Ya no existe lo que había que respaldar."},
	} {
		if strings.Contains(low, r[0]) {
			return r[1]
		}
	}
	return "aaPanel dice: " + cut(text, 200)
}

func (m *Monitor) BackupFailed(now time.Time, f backupFailure) {
	body := f.errors[0]
	if n := len(f.errors) - 1; n == 1 {
		body += " Hay otro error en el registro."
	} else if n > 1 {
		body += fmt.Sprintf(" Hay otros %d errores en el registro.", n)
	}
	// Una tarea larga puede leerse en varias partes.
	m.a.Raise(now, "backup "+f.task, time.Hour, Alert{Kind: kindBackup, Level: critical, Title: f.title,
		Body: body + " Míralo en Más, Tareas programadas."})
}

func followBackups(ctx context.Context, out chan<- func(*Monitor, time.Time)) {
	b := backupLogs{dir: cronDir}
	for {
		for _, f := range b.check() {
			select {
			case out <- func(m *Monitor, now time.Time) { m.BackupFailed(now, f) }:
			case <-ctx.Done():
				return
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Minute):
		}
	}
}
