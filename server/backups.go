package main

import (
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"slices"
	"strings"
	"sync"
	"time"

	"filippo.io/age"
)

// Copias en la nube. aaPanel hace los respaldos; Mictlan cifra cada uno y sube
// el resultado. Los archivos quedan en el formato de age (age-encryption.org),
// así que se pueden abrir sin Mictlan.
//
// El servidor solo guarda la parte pública de la llave: quien entre a él, o a
// la nube, no puede leer las copias que ya se subieron.

type Backups struct {
	mu     sync.Mutex
	path   string
	state  string // carpeta de estado, donde sí se puede escribir
	source func(context.Context) string
	alerts *Alerts
	st     backupState
	kick   chan struct{}
	busy   string // qué se está subiendo
	done   int    // porcentaje
	failed map[string]time.Time
	back   restoring
	// Cambian en las pruebas.
	connect func(backupState) *cloud
	settled time.Duration
	move    func(from, to string) error
}

type backupState struct {
	URL, Login, Password, User string
	Made                       bool // Mictlan creó la contraseña, y la borra al terminar

	On        bool
	Recipient string // parte pública de la llave
	Keep      int
	Skip      []string // lo que no se sube
	Used      int64
	Total     int64
	Error     string
	Copies    []cloudCopy
}

type cloudCopy struct {
	ID        string    `json:"id"`
	Item      string    `json:"item"`
	File      string    `json:"file"`
	Size      int64     `json:"size"`
	Time      time.Time `json:"time"` // del respaldo, no de la subida
	Path      string    `json:"path"`
	Recipient string    `json:"recipient"`
}

type restoring struct {
	Copy  string `json:"copy"`
	Busy  bool   `json:"busy"`
	Path  string `json:"path,omitempty"`
	Error string `json:"error,omitempty"`
}

func OpenBackups(dir string, alerts *Alerts, source func(context.Context) string) (*Backups, error) {
	b := &Backups{path: filepath.Join(dir, "backups.json"), state: dir, source: source, alerts: alerts,
		kick: make(chan struct{}, 1), failed: map[string]time.Time{}, settled: time.Minute, move: moveOutside,
		connect: func(s backupState) *cloud { return newCloud(s.URL, s.Login, s.Password, s.User) }}
	b.st.Keep = 3
	data, err := os.ReadFile(b.path)
	if errors.Is(err, fs.ErrNotExist) {
		return b, nil
	}
	if err == nil {
		err = json.Unmarshal(data, &b.st)
	}
	return b, err
}

// change guarda antes de dar por hecho el cambio.
func (b *Backups) change(f func(*backupState)) error {
	b.mu.Lock()
	defer b.mu.Unlock()
	next := b.st
	next.Copies, next.Skip = slices.Clone(next.Copies), slices.Clone(next.Skip)
	f(&next)
	data, err := json.Marshal(next)
	if err == nil {
		err = writeAtomic(b.path, data)
	}
	if err == nil {
		b.st = next
	}
	return err
}

func (b *Backups) snapshot() backupState {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.st
}

type panelBackup struct {
	item, kind, name string
	path             string
	size             int64
	stamp            string // fecha del nombre, solo cifras
	mod              time.Time
}

// Así nombra aaPanel sus respaldos, según la versión:
// db_tienda_20260102_023000.sql.gz, tienda_2026-01-02_02-30-00_mysql_data.sql.gz
var (
	reBackupFile = regexp.MustCompile(`^(.+?)_(\d{8}_\d{6}|\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2})\D.*$`)
	notDigit     = regexp.MustCompile(`\D`)
)

func parseBackup(kind, file string) (f panelBackup, ok bool) {
	m := reBackupFile.FindStringSubmatch(file)
	if m == nil || strings.HasPrefix(file, ".") {
		return f, false
	}
	name := m[1]
	prefix := map[string]string{"site": "web_", "database": "db_", "path": "path_"}[kind]
	if rest, cut := strings.CutPrefix(strings.ToLower(name), prefix); cut && rest != "" {
		name = name[len(prefix):]
	}
	return panelBackup{item: kind + "/" + name, kind: kind, name: name, stamp: notDigit.ReplaceAllString(m[2], "")}, true
}

// newest busca el respaldo más reciente de cada sitio, base o carpeta.
func newestBackups(root string) []panelBackup {
	found := map[string]panelBackup{}
	for _, kind := range []string{"site", "database", "path"} {
		base := filepath.Join(root, kind)
		_ = filepath.WalkDir(base, func(p string, d fs.DirEntry, err error) error {
			if err != nil {
				return nil
			}
			if d.IsDir() {
				if rel, _ := filepath.Rel(base, p); strings.Count(rel, "/") > 4 {
					return fs.SkipDir
				}
				return nil
			}
			f, ok := parseBackup(kind, d.Name())
			if !ok || !d.Type().IsRegular() {
				return nil // tampoco se siguen enlaces
			}
			if old, seen := found[f.item]; seen && old.stamp >= f.stamp {
				return nil
			}
			st, err := d.Info()
			if err != nil || st.Size() == 0 {
				return nil
			}
			if st.Size() < 1024 && emptyGzip(p) {
				return nil
			}
			f.path, f.size, f.mod = p, st.Size(), st.ModTime()
			found[f.item] = f
			return nil
		})
	}
	out := []panelBackup{}
	for _, f := range found {
		out = append(out, f)
	}
	slices.SortFunc(out, func(a, b panelBackup) int { return strings.Compare(a.item, b.item) })
	return out
}

// emptyGzip reconoce lo que deja aaPanel 6.8 cuando falla mysqldump: un archivo
// comprimido sin nada dentro. Subirlo acabaría borrando las copias buenas.
func emptyGzip(path string) bool {
	f, err := os.Open(path)
	if err != nil {
		return false
	}
	defer f.Close()
	z, err := gzip.NewReader(f)
	if err != nil {
		return false
	}
	n, err := io.ReadFull(z, make([]byte, 1))
	return n == 0 && err == io.EOF
}

func (f panelBackup) label() string {
	return map[string]string{"site": "el sitio ", "database": "la base ", "path": "la carpeta "}[f.kind] + cut(cleanLine(f.name), 80)
}

// Run sube lo nuevo. Un respaldo se da por terminado cuando deja de crecer.
func (b *Backups) Run(ctx context.Context) {
	for {
		if st := b.snapshot(); st.On {
			b.pass(ctx)
		}
		select {
		case <-ctx.Done():
			return
		case <-b.kick:
		case <-time.After(time.Minute):
		}
	}
}

func (b *Backups) wake() {
	b.mu.Lock()
	clear(b.failed)
	b.mu.Unlock()
	select {
	case b.kick <- struct{}{}:
	default:
	}
}

func (b *Backups) pass(ctx context.Context) {
	for _, f := range newestBackups(b.source(ctx)) {
		st := b.snapshot()
		if !st.On || ctx.Err() != nil {
			return
		}
		b.mu.Lock()
		wait := time.Since(b.failed[f.item]) < time.Hour
		b.mu.Unlock()
		if wait || slices.Contains(st.Skip, f.item) || time.Since(f.mod) < b.settled || st.has(f) {
			continue
		}
		err := b.upload(ctx, st, f)
		b.mu.Lock()
		b.busy = ""
		b.mu.Unlock()
		if ctx.Err() != nil {
			return
		}
		if err == nil {
			_ = b.change(func(s *backupState) { s.Error = "" })
			continue
		}
		log.Printf("nube: %s: %v", f.item, err)
		b.mu.Lock()
		b.failed[f.item] = time.Now()
		b.mu.Unlock()
		text := cloudReason(err)
		_ = b.change(func(s *backupState) { s.Error = "No se subió " + f.label() + ". " + text })
		b.alert("cloud "+f.item, 12*time.Hour, Alert{Kind: kindBackup, Level: critical,
			Title: "No se subió el respaldo de " + f.label(), Body: text + " Míralo en Más, Copias en la nube."})
		if errors.Is(err, errCloudLogin) {
			return // con los demás pasaría lo mismo, y repetirlo bloquea la cuenta
		}
	}
}

func (b *Backups) alert(key string, every time.Duration, al Alert) {
	if b.alerts != nil {
		b.alerts.Raise(time.Now(), key, every, al)
	}
}

// has dice si ya se subió ese respaldo o uno más nuevo de lo mismo.
func (s backupState) has(f panelBackup) bool {
	for _, c := range s.Copies {
		if c.Item != f.item || c.Recipient != s.Recipient {
			continue // con otra llave hay que subirlo de nuevo
		}
		if old, ok := parseBackup(f.kind, c.File); c.File == filepath.Base(f.path) || ok && old.stamp >= f.stamp {
			return true
		}
	}
	return false
}

func cloudReason(err error) string {
	switch {
	case errors.Is(err, errCloudLogin):
		return "La nube no aceptó el usuario o la contraseña."
	case errors.Is(err, errCloudMint):
		return "Esa nube no dejó crear una contraseña de aplicación. Créala tú en Configuración, Seguridad, y escríbela aquí en lugar de la de tu cuenta."
	case errors.Is(err, errCloudFull):
		return "No cabe en el espacio que te queda. Guarda menos copias, quita algo de la lista o amplía tu plan."
	}
	var status cloudStatus
	if errors.As(err, &status) {
		return fmt.Sprintf("La nube respondió con el error %d.", int(status))
	}
	if errors.Is(err, errChanged) {
		return "El archivo cambió mientras se subía."
	}
	return "No se pudo hablar con la nube. Se vuelve a intentar en una hora."
}

var errChanged = errors.New("el archivo cambió mientras se subía")

// sealedSize dice cuánto medirá un archivo ya cifrado, para apartar el espacio.
func sealedSize(r age.Recipient, size int64) (int64, error) {
	var empty countWriter
	w, err := age.Encrypt(&empty, r)
	if err != nil {
		return 0, err
	}
	if err := w.Close(); err != nil {
		return 0, err
	}
	const block, tag = 64 << 10, 16
	blocks := max(1, (size+block-1)/block)
	return int64(empty) - tag + size + blocks*tag, nil
}

type countWriter int64

func (c *countWriter) Write(p []byte) (int, error) { *c += countWriter(len(p)); return len(p), nil }

func (b *Backups) upload(ctx context.Context, st backupState, f panelBackup) error {
	recipient, err := age.ParseX25519Recipient(st.Recipient)
	if err != nil {
		return err
	}
	total, err := sealedSize(recipient, f.size)
	if err != nil {
		return err
	}
	c := b.connect(st)
	_, used, limit, err := c.account(ctx)
	if err != nil {
		return err
	}
	if limit > 0 && limit-used < total {
		return errCloudFull
	}
	file, err := os.Open(f.path)
	if err != nil {
		return err
	}
	defer file.Close()

	r, w := io.Pipe()
	defer r.Close()
	go func() {
		seal, err := age.Encrypt(w, recipient)
		if err == nil {
			var n int64
			if n, err = io.Copy(seal, io.LimitReader(file, f.size)); err == nil && n != f.size {
				err = errChanged
			}
		}
		if err == nil {
			err = seal.Close()
		}
		w.CloseWithError(err)
	}()
	progress := func(sent int64) {
		b.mu.Lock()
		b.busy, b.done = f.item, int(sent*100/total)
		b.mu.Unlock()
	}
	progress(0)
	host, _ := os.Hostname()
	base := filepath.Base(f.path)
	// Otra llave es otra copia, aunque el respaldo sea el mismo.
	name := strings.Join([]string{"Mictlan", host, f.kind, f.name, base + "." + keyTag(st.Recipient) + ".age"}, "/")
	if err := c.put(ctx, name, r, total, progress); err != nil {
		return err
	}
	if now, err := file.Stat(); err != nil || now.Size() != f.size || !now.ModTime().Equal(f.mod) {
		_ = c.remove(ctx, name)
		return errChanged
	}
	added := cloudCopy{ID: randomToken(9), Item: f.item, File: base, Size: total, Time: f.mod.UTC(), Path: name, Recipient: st.Recipient}
	if err := b.change(func(s *backupState) { s.Copies = append(s.Copies, added) }); err != nil {
		return err
	}
	b.prune(ctx, c, f.item)
	if _, used, limit, err = c.account(ctx); err == nil {
		_ = b.change(func(s *backupState) { s.Used, s.Total = used, limit })
		if limit > 0 && used*10 >= limit*9 {
			b.alert("cloud full", 24*time.Hour, Alert{Kind: kindBackup, Level: warning, Title: "Tu nube está casi llena",
				Body: fmt.Sprintf("Lleva %d %% usado. Cuando se llene, los respaldos nuevos dejarán de subirse.", used*100/limit)})
		}
	}
	return nil
}

func keyTag(recipient string) string {
	return recipient[max(0, len(recipient)-6):]
}

// prune deja las Keep copias más nuevas. Solo borra lo que subió Mictlan.
func (b *Backups) prune(ctx context.Context, c *cloud, item string) {
	st := b.snapshot()
	var mine []cloudCopy
	for _, copy := range st.Copies {
		if copy.Item == item {
			mine = append(mine, copy)
		}
	}
	slices.SortStableFunc(mine, func(a, b cloudCopy) int { return b.Time.Compare(a.Time) })
	for _, old := range mine[min(len(mine), max(1, st.Keep)):] {
		if err := c.remove(ctx, old.Path); err != nil {
			log.Printf("nube: no se pudo borrar una copia vieja: %v", err)
			continue // se vuelve a intentar con la próxima
		}
		_ = b.change(func(s *backupState) {
			s.Copies = slices.DeleteFunc(s.Copies, func(c cloudCopy) bool { return c.ID == old.ID })
		})
	}
}

// restore trae una copia y la descifra en la carpeta de respaldos del panel.
func (b *Backups) restore(ctx context.Context, st backupState, copy cloudCopy, key *age.X25519Identity) (string, error) {
	body, err := b.connect(st).get(ctx, copy.Path)
	if err != nil {
		return "", err
	}
	defer body.Close()
	plain, err := age.Decrypt(body, key)
	if err != nil {
		return "", err
	}
	dir := filepath.Join(b.state, "recuperados")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return "", err
	}
	here := filepath.Join(dir, filepath.Base(copy.File))
	f, err := os.OpenFile(here+".tmp", os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o600)
	if err != nil {
		return "", err
	}
	defer os.Remove(here + ".tmp")
	_, err = io.Copy(f, plain) // age comprueba que nada haya cambiado
	if e := f.Close(); err == nil {
		err = e
	}
	if err == nil {
		err = os.Rename(here+".tmp", here)
	}
	if err != nil {
		return "", err
	}
	kind, _, _ := strings.Cut(copy.Item, "/")
	to := filepath.Join(b.source(ctx), kind, filepath.Base(copy.File))
	if err := b.move(here, to); err != nil {
		log.Printf("nube: la copia recuperada se queda en %s: %v", here, err)
		return here, nil
	}
	return to, nil
}

// moveOutside mueve sin pisar nada. El servicio corre sin permiso de escribir
// fuera de su carpeta, así que lo hace systemd.
func moveOutside(from, to string) error {
	if _, err := os.Lstat(to); err == nil {
		return fs.ErrExist
	}
	if out, err := exec.Command("systemd-run", "--quiet", "--wait", "mv", "-nT", "--", from, to).CombinedOutput(); err != nil {
		return fmt.Errorf("%w: %s", err, cut(cleanLine(string(out)), 200))
	}
	if _, err := os.Stat(to); err != nil {
		return err
	}
	return nil
}

func (b *Backups) reply(w http.ResponseWriter, r *http.Request, key string) {
	type item struct {
		ID   string `json:"id"`
		Kind string `json:"kind"`
		Name string `json:"name"`
		Size int64  `json:"size"`
		Time int64  `json:"time"`
		Skip bool   `json:"skip"`
	}
	st, items := b.snapshot(), []item{}
	for _, f := range newestBackups(b.source(r.Context())) {
		items = append(items, item{f.item, f.kind, f.name, f.size, f.mod.Unix(), slices.Contains(st.Skip, f.item)})
	}
	copies := []map[string]any{}
	for _, c := range st.Copies {
		copies = append(copies, map[string]any{"id": c.ID, "item": c.Item, "file": c.File, "size": c.Size, "time": c.Time.Unix(), "recipient": c.Recipient})
	}
	b.mu.Lock()
	busy, done, back := b.busy, b.done, b.back
	b.mu.Unlock()
	out := map[string]any{"on": st.On, "url": st.URL, "login": st.Login, "recipient": st.Recipient, "keep": st.Keep,
		"used": st.Used, "total": st.Total, "error": st.Error, "busy": busy, "done": done, "items": items, "copies": copies,
		"exchange": true} // se puede escribir la contraseña de la cuenta
	if back.Copy != "" {
		out["restore"] = back
	}
	if key != "" {
		out["key"] = key
	}
	w.Header().Set("Cache-Control", "no-store")
	jsonReply(w, http.StatusOK, out)
}

func (b *Backups) handler() http.Handler {
	mux := http.NewServeMux()
	read := func(w http.ResponseWriter, r *http.Request, v any) bool {
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 64<<10)).Decode(v) != nil {
			jsonError(w, http.StatusBadRequest, "Datos no válidos.")
			return false
		}
		return true
	}
	save := func(w http.ResponseWriter, r *http.Request, key string, f func(*backupState)) {
		if err := b.change(f); err != nil {
			log.Printf("nube: %v", err)
			jsonError(w, http.StatusInternalServerError, "El servidor no pudo guardar los datos.")
			return
		}
		b.reply(w, r, key)
	}
	mux.HandleFunc("GET /_mictlan/backups/{$}", func(w http.ResponseWriter, r *http.Request) { b.reply(w, r, "") })

	// Conectar la cuenta. La llave se crea aquí, se entrega una sola vez y no
	// se guarda. Nada se sube hasta que la persona confirma que la tiene.
	mux.HandleFunc("PUT /_mictlan/backups/account", func(w http.ResponseWriter, r *http.Request) {
		var in struct {
			URL, Login, Password string
			NewKey               bool
		}
		if !read(w, r, &in) {
			return
		}
		base, err := cleanCloudURL(in.URL)
		if err != nil || in.Login == "" || in.Password == "" {
			jsonError(w, http.StatusBadRequest, "Revisa los datos: la dirección debe empezar con https://, y hacen falta el usuario y la contraseña.")
			return
		}
		next := backupState{URL: base, Login: strings.TrimSpace(in.Login), Password: strings.TrimSpace(in.Password)}
		c := b.connect(next)
		user, used, total, err := c.account(r.Context())
		made := false
		if err == nil {
			made, err = c.exchange(r.Context(), user)
		}
		if err != nil {
			text := cloudReason(err)
			if errors.Is(err, errCloudLogin) {
				text += " Si usas verificación en dos pasos, crea una contraseña de aplicación en la nube y escríbela aquí."
			} else if !errors.Is(err, errCloudMint) {
				text = "No se pudo entrar a " + base + ". Revisa la dirección: tiene que ser la de Pixqui Cloud u otro Nextcloud."
			}
			jsonError(w, http.StatusBadGateway, text)
			return
		}
		old, secret, public := b.snapshot(), "", ""
		if public = old.Recipient; public == "" || in.NewKey || !old.On {
			k, err := age.GenerateX25519Identity()
			if err != nil {
				jsonError(w, http.StatusInternalServerError, "El servidor no pudo crear la llave.")
				return
			}
			secret, public = k.String(), k.Recipient().String()
		}
		b.alert("cloud account "+randomToken(6), 0, Alert{Kind: kindCloud, Level: warning, Title: "Cambió a dónde van tus respaldos",
			Body: "Ahora se copian, cifrados, en " + strings.TrimPrefix(base, "https://") + ", en la cuenta " + cut(cleanLine(next.Login), 80) + ". Si no fuiste tú, revisa qué teléfonos están enlazados."})
		save(w, r, secret, func(s *backupState) {
			if s.URL != base || s.User != user {
				s.Copies = nil // siguen en la otra cuenta, fuera de nuestro alcance
			}
			s.URL, s.Login, s.Password, s.User, s.Made = base, c.login, c.pass, user, made
			s.Used, s.Total, s.Error, s.Recipient = used, total, "", public
			s.On = secret == ""
		})
		if old.Made && b.snapshot().Password != old.Password {
			go b.connect(old).revoke(context.Background())
		}
		b.wake()
	})
	mux.HandleFunc("POST /_mictlan/backups/start", func(w http.ResponseWriter, r *http.Request) {
		var in struct{ Recipient string }
		if !read(w, r, &in) {
			return
		}
		if st := b.snapshot(); st.Recipient == "" || in.Recipient != st.Recipient {
			jsonError(w, http.StatusConflict, "La llave cambió. Vuelve a conectar la cuenta.")
			return
		}
		save(w, r, "", func(s *backupState) { s.On = true })
		b.wake()
	})
	mux.HandleFunc("PUT /_mictlan/backups/settings", func(w http.ResponseWriter, r *http.Request) {
		var in struct {
			Keep int
			Skip []string
		}
		if !read(w, r, &in) {
			return
		}
		if in.Keep < 1 || in.Keep > 30 || len(in.Skip) > 1000 {
			jsonError(w, http.StatusBadRequest, "Se pueden guardar de 1 a 30 copias de cada cosa.")
			return
		}
		save(w, r, "", func(s *backupState) { s.Keep, s.Skip = in.Keep, in.Skip })
		b.wake()
	})
	mux.HandleFunc("POST /_mictlan/backups/run", func(w http.ResponseWriter, r *http.Request) {
		b.wake()
		b.reply(w, r, "")
	})
	mux.HandleFunc("POST /_mictlan/backups/stop", func(w http.ResponseWriter, r *http.Request) {
		old := b.snapshot()
		if old.Made {
			go b.connect(old).revoke(context.Background())
		}
		save(w, r, "", func(s *backupState) {
			// Las copias se quedan anotadas por si se vuelve a conectar la cuenta.
			*s = backupState{Keep: s.Keep, Skip: s.Skip, Copies: s.Copies, URL: s.URL, User: s.User}
		})
	})
	mux.HandleFunc("POST /_mictlan/backups/restore", func(w http.ResponseWriter, r *http.Request) {
		var in struct{ ID, Key string }
		if !read(w, r, &in) {
			return
		}
		st := b.snapshot()
		i := slices.IndexFunc(st.Copies, func(c cloudCopy) bool { return c.ID == in.ID })
		if i < 0 {
			jsonError(w, http.StatusNotFound, "Esa copia ya no está en la lista.")
			return
		}
		key, err := age.ParseX25519Identity(strings.TrimSpace(in.Key))
		if err != nil || key.Recipient().String() != st.Copies[i].Recipient {
			jsonError(w, http.StatusBadRequest, "Esa no es la llave de esta copia.")
			return
		}
		b.mu.Lock()
		if b.back.Busy {
			b.mu.Unlock()
			jsonError(w, http.StatusConflict, "Ya se está recuperando otra copia.")
			return
		}
		b.back = restoring{Copy: in.ID, Busy: true}
		b.mu.Unlock()
		go func() { // sigue aunque se cierre la app
			path, err := b.restore(context.Background(), st, st.Copies[i], key)
			out := restoring{Copy: in.ID, Path: path}
			if err != nil {
				log.Printf("nube: recuperar: %v", err)
				out.Error = restoreReason(err)
			}
			b.mu.Lock()
			b.back = out
			b.mu.Unlock()
		}()
		b.reply(w, r, "")
	})
	return mux
}

func restoreReason(err error) string {
	switch {
	case errors.Is(err, errCloudGone):
		return "Esa copia ya no está en la nube."
	case errors.Is(err, errCloudLogin):
		return cloudReason(err)
	case strings.Contains(err.Error(), "no space left"):
		return "No hay espacio suficiente en el disco del servidor."
	}
	return "No se pudo traer la copia. Vuelve a intentar."
}

const backupPathQuery = `import sqlite3,sys
c=sqlite3.connect("file:"+sys.argv[1]+"?mode=ro",uri=True,timeout=5)
print(c.execute("select backup_path from config where id=1").fetchone()[0])`

// backupRoot es la carpeta donde aaPanel deja los respaldos; se puede cambiar
// en sus ajustes.
func backupRoot(panel string) func(context.Context) string {
	return func(ctx context.Context) string {
		ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
		defer cancel()
		out, err := exec.CommandContext(ctx, filepath.Join(panel, "pyenv/bin/python3"), "-I", "-c", backupPathQuery,
			filepath.Join(panel, "data/default.db")).Output()
		if p := strings.TrimSpace(string(out)); err == nil && filepath.IsAbs(p) {
			return filepath.Clean(p)
		}
		return "/www/backup"
	}
}
