package main

import (
	"net/http/httptest"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"
)

func TestSchedule(t *testing.T) {
	for want, r := range map[string]taskRow{
		"Todos los días a las 02:30":       {Type: "day", Hour: "2", Minute: "30"},
		"Cada 3 días a la 01:05":           {Type: "day-n", Where1: "3", Hour: "1", Minute: "5"},
		"Cada hora, en el minuto 0":        {Type: "hour", Minute: "0"},
		"Cada 6 horas, en el minuto 15":    {Type: "hour-n", Where1: "6", Minute: "15"},
		"Cada 5 minutos":                   {Type: "minute-n", Where1: "5"},
		"Cada 10 segundos":                 {Type: "minute-n", Where1: "1", Second: "10"},
		"Los domingos a las 03:00":         {Type: "week", Where1: "0", Hour: "3", Minute: "0"},
		"Los sábados a las 03:00":          {Type: "week", Where1: "6", Hour: "3", Minute: "0"},
		"El día 1 de cada mes a las 00:00": {Type: "month", Where1: "1", Hour: "0", Minute: "0"},
		"Una sola vez":                     {Type: "once"},
		"":                                 {Type: "week", Where1: "1,3", Hour: "3", Minute: "0"},
	} {
		if got := r.schedule(); got != want {
			t.Errorf("%+v: %q, no %q", r, got, want)
		}
	}
}

func TestTasksHandler(t *testing.T) {
	python, err := exec.LookPath("python3")
	if err != nil {
		t.Skip("sin python3")
	}
	panel, logs := t.TempDir(), t.TempDir()
	h := tasksHandler(panel, logs)
	get := func(path string) (int, string) {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("GET", "/_mictlan/tasks/"+path, nil))
		return w.Code, strings.TrimSpace(w.Body.String())
	}
	if code, _ := get(""); code != 404 {
		t.Fatal(code)
	}
	os.MkdirAll(panel+"/pyenv/bin", 0o700)
	os.MkdirAll(panel+"/data", 0o700)
	os.Symlink(python, panel+"/pyenv/bin/python3")
	// Como en aaPanel 6.8: sin la columna second, y con tipos mezclados.
	out, err := exec.Command(python, "-c", `import sqlite3,sys
c=sqlite3.connect(sys.argv[1])
c.execute("create table crontab(id integer primary key,name text,type text,where1 text,where_hour integer,where_minute integer,echo text,status integer,sType text,sBody text)")
c.execute("insert into crontab values(1,'Base tienda','day','',0,0,'abc123',1,'database','secreto')")
c.execute("insert into crontab values(2,'Limpieza','minute-n','5',null,null,'def456',0,'toShell','clave')")
c.commit()`, panel+"/data/default.db").CombinedOutput()
	if err != nil {
		t.Fatal(err, string(out))
	}
	put(t, logs+"/abc123.log", "uno\ndos\n")
	when := time.Unix(1767323045, 0)
	os.Chtimes(logs+"/abc123.log", when, when)
	want := `{"tasks":[{"id":"def456","name":"Limpieza","kind":"toShell","when":"Cada 5 minutos","active":false},` +
		`{"id":"abc123","name":"Base tienda","kind":"database","when":"Todos los días a las 00:00","active":true,"last":1767323045}]}`
	if code, body := get(""); code != 200 || body != want {
		t.Fatalf("%d %s", code, body)
	}
	if _, body := get("abc123/log"); body != `{"lines":[{"text":"uno"},{"text":"dos"}]}` {
		t.Fatal(body)
	}
	if code, body := get("def456/log"); code != 200 || body != `{"lines":[]}` {
		t.Fatal(code, body)
	}
	for _, bad := range []string{"..%2f..%2fetc%2fpasswd/log", "a%00bcd/log"} {
		if code, _ := get(bad); code != 400 {
			t.Fatal(bad, code)
		}
	}
}

func TestBackupFailures(t *testing.T) {
	dir := t.TempDir()
	const python = "/www/server/panel/pyenv/bin/python3 -u /www/server/panel/"
	put(t, dir+"/db1", "#!/bin/bash\n"+python+"script/backup.py database tienda 3 0123abcd\n")
	put(t, dir+"/all", "#!/bin/bash\n"+python+"plugin/alioss/alioss_main.py site ALL 3 0123abcd")
	put(t, dir+"/sh1", "#!/bin/bash\necho hola\n")
	failed := "|-Start backup[2026-01-02 02:30:01]\n|-Error：The specified database [ tienda ] does not exist\n"
	put(t, dir+"/db1.log", failed)
	b := backupLogs{dir: dir}
	add := func(name, text string) {
		put(t, dir+"/"+name, readFile(dir+"/"+name)+text)
	}
	if got := b.check(); got != nil {
		t.Fatalf("lo de antes de instalar no es noticia: %+v", got)
	}
	add("db1.log", "|-Directory size: 1 MB\n|-Backup completed[2026-01-03 02:30:09]\n")
	add("sh1.log", "|-Error：esto no es un respaldo\n")
	if got := b.check(); got != nil {
		t.Fatalf("%+v", got)
	}
	add("db1.log", "======\n|-Error：The available disk space of the target partition is less than 3 GB\n|-Err")
	add("all.log", "|-Error：File upload failed, skip this backup!\n|-Error：algo raro\n|-Error：otro\n") // primera vez que corre
	got := b.check()
	if len(got) != 2 || got[0].title != "Falló un respaldo de tus sitios" || len(got[0].errors) != 3 ||
		got[1].title != "Falló el respaldo de la base tienda" || got[1].errors[0] != "No hay espacio suficiente en el disco." {
		t.Fatalf("%+v", got)
	}
	if b.check() != nil {
		t.Fatal("se repitió")
	}
	add("db1.log", "or：Compression failed!\n") // la línea que quedó a medias
	if got := b.check(); len(got) != 1 || got[0].errors[0] != "No se pudieron comprimir los archivos." {
		t.Fatalf("%+v", got)
	}
	// aaPanel recorta el registro y deja el final, que ya se contó.
	put(t, dir+"/db1.log", failed)
	if got := b.check(); got != nil {
		t.Fatalf("%+v", got)
	}
	// Vaciado desde el panel: el siguiente cuenta desde el principio.
	os.Remove(dir + "/db1.log")
	b.check()
	put(t, dir+"/db1.log", failed)
	if got := b.check(); len(got) != 1 {
		t.Fatalf("%+v", got)
	}

	// Si el sitio ya no existe, el programa de aaPanel se cae sin decirlo.
	add("all.log", "Traceback (most recent call last):\n  File \"x.py\", line 1\nIndexError: list index out of range\n")
	if got := b.check(); len(got) != 1 || len(got[0].errors) != 1 || !strings.Contains(got[0].errors[0], "ya no existe") {
		t.Fatalf("%+v", got)
	}

	a, err := OpenAlerts(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	m := NewMonitor(a, time.Now())
	m.BackupFailed(time.Now(), backupFailure{"x", "Falló", []string{"Uno.", "Dos.", "Tres."}})
	m.BackupFailed(time.Now(), backupFailure{"x", "Falló", []string{"Uno."}})
	if list := a.st.Alerts; len(list) != 1 || list[0].Body != "Uno. Hay otros 2 errores en el registro. Míralo en Más, Tareas programadas." {
		t.Fatalf("%+v", list)
	}
}

func TestSiteErrors(t *testing.T) {
	root := t.TempDir()
	vhost := root + aaPanelDir + "/vhost/"
	put(t, vhost+"nginx/tienda.com.conf", "server {\n  location ~ x { error_log /dev/null; }\n        error_log /dev/null;\n    access_log  /www/wwwlogs/tienda.com.log;\n    error_log  /www/wwwlogs/tienda.com.error.log;\n}")
	put(t, vhost+"apache/tienda.com.conf", `    ErrorLog "/www/wwwlogs/tienda.com-error_log"`)
	put(t, vhost+"nginx/node_api.conf", "error_log /www/wwwlogs/api.error.log;")
	put(t, root+"/etc/nginx/sites-enabled/blog", "server_name blog.com www.blog.com;\n")
	put(t, root+"/www/wwwlogs/tienda.com-error_log", "viejo\n")
	old := time.Now().Add(-time.Hour)
	os.Chtimes(root+"/www/wwwlogs/tienda.com-error_log", old, old)
	put(t, root+"/www/wwwlogs/tienda.com.error.log", strings.Repeat("relleno\n", 500)+"PHP Fatal error\n")
	put(t, root+"/var/log/nginx/error.log", "a, server: blog.com, request\nb, server: otro.com, request\n")

	got, err := siteErrors(root, "tienda.com")
	if err != nil || len(got) != logLines || got[len(got)-1].Text != "PHP Fatal error" {
		t.Fatal(len(got), err)
	}
	if got, err = siteErrors(root, "blog.com"); err != nil || len(got) != 1 {
		t.Fatal(got, err)
	}
	if got, err = siteErrors(root, "api"); err != nil || len(got) != 0 {
		t.Fatal(got, err)
	}
	for _, bad := range []string{"", "otra.com", "../../etc/passwd", "*"} {
		if _, err := siteErrors(root, bad); err != errNoSite {
			t.Fatal(bad, err)
		}
	}
}
