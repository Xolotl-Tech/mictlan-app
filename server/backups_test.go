package main

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"filippo.io/age"
)

func TestParseBackup(t *testing.T) {
	for _, c := range [][4]string{
		{"database", "db_tienda_20260102_023000.sql.gz", "database/tienda", "20260102023000"},
		{"database", "tienda_mx_2026-01-02_02-30-00_mysql_data.sql.gz", "database/tienda_mx", "20260102023000"},
		{"site", "web_tienda.com_20260102_023000_aB3xYz.tar.gz", "site/tienda.com", "20260102023000"},
		{"site", "Web_tienda.com_20260102_023000.zip", "site/tienda.com", "20260102023000"},
		{"path", "path_datos_20260102_023000.tar.gz", "path/datos", "20260102023000"},
	} {
		if f, ok := parseBackup(c[0], c[1]); !ok || f.item != c[2] || f.stamp != c[3] {
			t.Errorf("%s: %+v", c[1], f)
		}
	}
	for _, bad := range []string{"notas.txt", ".x_20260102_023000.gz", "x_20260102.sql"} {
		if _, ok := parseBackup("site", bad); ok {
			t.Error(bad)
		}
	}
}

func TestNewestSkipsEmptyDump(t *testing.T) {
	root := t.TempDir()
	dump := func(day, text string) {
		var buf bytes.Buffer
		z := gzip.NewWriter(&buf)
		z.Write([]byte(text))
		z.Close()
		put(t, root+"/database/db_tienda_202601"+day+"_023000.sql.gz", buf.String())
	}
	dump("02", "create table a;")
	dump("03", "")
	got := newestBackups(root)
	if len(got) != 1 || got[0].stamp != "20260102023000" {
		t.Fatalf("%+v", got)
	}
}

func TestCleanCloudURL(t *testing.T) {
	for in, want := range map[string]string{
		"pixqui.cloud": "https://pixqui.cloud", " https://pixqui.cloud/index.php/apps/files/ ": "https://pixqui.cloud",
		"https://a.mx/nube/apps/dashboard/": "https://a.mx/nube", "http://a.mx": "", "https://u:p@a.mx": "",
	} {
		if got, _ := cleanCloudURL(in); got != want {
			t.Errorf("%q: %q", in, got)
		}
	}
}

func TestSealedSize(t *testing.T) {
	k, _ := age.GenerateX25519Identity()
	for _, n := range []int64{1, 65535, 65536, 65537, 3 << 16} {
		var out bytes.Buffer
		w, _ := age.Encrypt(&out, k.Recipient())
		w.Write(make([]byte, n))
		w.Close()
		if got, _ := sealedSize(k.Recipient(), n); got != int64(out.Len()) {
			t.Errorf("%d: %d, no %d", n, got, out.Len())
		}
	}
}

// Contra un Nextcloud real: MICTLAN_NEXTCLOUD=http://127.0.0.1:8099
// MICTLAN_NEXTCLOUD_LOGIN=usuario:contraseña. Usar una cuenta de prueba.
func TestBackupsNextcloud(t *testing.T) {
	base := os.Getenv("MICTLAN_NEXTCLOUD")
	if base == "" {
		t.Skip("define MICTLAN_NEXTCLOUD")
	}
	login, pass, _ := strings.Cut(os.Getenv("MICTLAN_NEXTCLOUD_LOGIN"), ":")
	root, state := t.TempDir(), t.TempDir()
	alerts, _ := OpenAlerts(state)
	b, err := OpenBackups(state, alerts, func(context.Context) string { return root })
	if err != nil {
		t.Fatal(err)
	}
	b.settled = 0
	b.move = os.Rename
	b.connect = func(s backupState) *cloud {
		c := newCloud(base, s.Login, s.Password, s.User)
		c.chunk, c.retry = 5<<20, 10*time.Millisecond
		return c
	}
	srv := httptest.NewServer(b.handler())
	defer srv.Close()
	call := func(method, path string, in any) map[string]any {
		t.Helper()
		body, _ := json.Marshal(in)
		req, _ := http.NewRequest(method, srv.URL+"/_mictlan/backups/"+path, bytes.NewReader(body))
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		out := map[string]any{}
		json.NewDecoder(res.Body).Decode(&out)
		return out
	}
	big := make([]byte, 12<<20+123)
	rng := rand.NewChaCha8([32]byte{1})
	rng.Read(big)
	write := func(name string, data []byte, day int) {
		p := filepath.Join(root, name)
		os.MkdirAll(filepath.Dir(p), 0o700)
		if err := os.WriteFile(p, data, 0o600); err != nil {
			t.Fatal(err)
		}
		at := time.Date(2026, 1, day, 2, 30, 0, 0, time.UTC)
		os.Chtimes(p, at, at)
	}
	write("site/ñandú.mx/web_ñandú.mx_20260101_023000.tar.gz", big, 1)
	write("database/db_tienda_20260101_023000.sql.gz", []byte("uno"), 1)
	write("database/db_nada_20260101_023000.sql.gz", []byte("no"), 1)

	account := map[string]any{"url": "https://pixqui.cloud", "login": login, "password": "mala"}
	if out := call("PUT", "account", account); !strings.Contains(out["error"].(string), "contraseña de aplicación") {
		t.Fatal(out)
	}
	account["password"] = pass
	out := call("PUT", "account", account)
	key, _ := out["key"].(string)
	if !strings.HasPrefix(key, "AGE-SECRET-KEY-1") || out["on"] != false {
		t.Fatal(out)
	}
	if raw := readFile(b.path); strings.Contains(raw, "SECRET") {
		t.Fatal("la llave quedó en el servidor")
	}
	call("PUT", "settings", map[string]any{"keep": 2, "skip": []string{"database/nada"}})
	if out = call("POST", "start", map[string]any{"recipient": out["recipient"]}); out["on"] != true || out["key"] != nil {
		t.Fatal(out)
	}
	ctx := context.Background()
	b.pass(ctx)
	st := b.snapshot()
	if len(st.Copies) != 2 || st.Error != "" {
		t.Fatalf("%+v", st)
	}
	b.pass(ctx) // nada nuevo, nada que subir
	for day, text := range []string{"dos", "tres"} {
		write("database/db_tienda_2026010"+string(rune('2'+day))+"_023000.sql.gz", []byte(text), 2+day)
		b.pass(ctx)
	}
	st = b.snapshot()
	c := b.connect(st)
	var bases []cloudCopy
	for _, copy := range st.Copies {
		if copy.Item == "database/tienda" {
			bases = append(bases, copy)
		}
	}
	if len(st.Copies) != 3 || len(bases) != 2 || !strings.Contains(bases[0].File, "20260102") {
		t.Fatalf("%+v", st.Copies)
	}
	if _, err := c.get(ctx, strings.ReplaceAll(bases[0].Path, "20260102", "20260101")); err != errCloudGone {
		t.Fatalf("la copia vieja sigue: %v", err)
	}

	// Recuperar: con otra llave no, y de vuelta es idéntico.
	other, _ := age.GenerateX25519Identity()
	site := st.Copies[0]
	if site.Item != "site/ñandú.mx" {
		site = st.Copies[1]
	}
	if out := call("POST", "restore", map[string]any{"id": site.ID, "key": other.String()}); !strings.Contains(out["error"].(string), "no es la llave") {
		t.Fatal(out)
	}
	os.RemoveAll(filepath.Join(root, "site/ñandú.mx"))
	call("POST", "restore", map[string]any{"id": site.ID, "key": key})
	var back map[string]any
	for range 200 {
		if back = call("GET", "", nil)["restore"].(map[string]any); back["busy"] == false {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	path, _ := back["path"].(string)
	if data, _ := os.ReadFile(path); !bytes.Equal(data, big) {
		t.Fatalf("%+v", back)
	}
	b.pass(ctx)
	if n := len(b.snapshot().Copies); n != 3 {
		t.Fatalf("lo recuperado se volvió a subir: %d", n)
	}
	for _, copy := range b.snapshot().Copies {
		c.remove(ctx, copy.Path)
	}
	if call("POST", "stop", nil)["login"] != "" || strings.Contains(readFile(b.path), pass) {
		t.Fatal("la contraseña se quedó")
	}
}
