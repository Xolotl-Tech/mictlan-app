package main

import (
	"fmt"
	"net"
	"os"
	"path/filepath"
	"testing"
)

func TestSiteTechs(t *testing.T) {
	root := t.TempDir()
	put := func(path, text string) {
		path = filepath.Join(root, path)
		if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte(text), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	nginx := aaPanelDir + "/vhost/nginx/"
	// Un sitio estático con el proxy inverso en un archivo aparte.
	put(nginx+"tienda.mx.conf", "server {\n root /www/wwwroot/tienda.mx;\n include enable-php-00.conf;\n}")
	put(nginx+"proxy/tienda.mx/x_tienda.mx.conf",
		"location ^~ /\n{\n proxy_pass http://127.0.0.1:3000;\n location ~* \\.(js|css)$ { expires 1h; }\n}")
	put(nginx+"api.mx.conf", "location / {\n proxy_pass http://localhost:8000;\n}")
	put(nginx+"lejos.mx.conf", "location / {\n proxy_pass https://otro.mx;\n}")
	put(nginx+"apagada.mx.conf", "location / {\n proxy_pass http://127.0.0.1:4000;\n}")
	// El proxy de /api no cambia lo que es el sitio, ni uno comentado.
	put(nginx+"blog.mx.conf", "root /www/wwwroot/blog.mx;\nlocation / { try_files $uri /index.php; }\nlocation /api { proxy_pass http://127.0.0.1:3000; }\n#location / { proxy_pass http://127.0.0.1:3000; }")
	put("/www/wwwroot/blog.mx/wp-config.php", "<?php")
	put(nginx+"php.mx.conf", "root /www/wwwroot/php.mx;")
	put(aaPanelDir+"/vhost/apache/php.mx.conf", "DocumentRoot \"/www/wwwroot/php.mx\"")
	put(aaPanelDir+"/vhost/apache/viejo.mx.conf", "ProxyPass /a !\nProxyPass / http://127.0.0.1:8000/")

	put("/proc/net/tcp", "  sl local\n"+
		"   0: 0100007F:0BB8 00000000:0000 0A 00000000:00000000 00:00000000 00000000 0 0 111 1\n"+
		"   1: 0100007F:0FA0 00000000:0000 01 00000000:00000000 00:00000000 00000000 0 0 333 1\n")
	put("/proc/net/tcp6", "   0: 00000000000000000000000000000000:1F40 0:0 0A 0:0 0:0 0 0 0 222 1\n")
	for pid, p := range map[string][2]string{"10": {"/usr/bin/node", "111"}, "20": {"/usr/bin/python3.12", "222"}} {
		dir := filepath.Join(root, "proc", pid)
		_ = os.MkdirAll(filepath.Join(dir, "fd"), 0o755)
		_ = os.Symlink(p[0], filepath.Join(dir, "exe"))
		_ = os.Symlink("socket:["+p[1]+"]", filepath.Join(dir, "fd", "3"))
	}

	got := map[string]string{}
	for _, s := range siteTechs(root) {
		got[s.Name] = s.Tech
	}
	want := map[string]string{"tienda.mx": "node", "api.mx": "python", "lejos.mx": "proxy",
		"apagada.mx": "proxy", "blog.mx": "wordpress", "viejo.mx": "python"}
	if fmt.Sprint(got) != fmt.Sprint(want) {
		t.Errorf("%v\nesperaba %v", got, want)
	}
}

// Con el /proc de verdad: este mismo programa es de Go.
func TestPortOwnersReal(t *testing.T) {
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	port := l.Addr().(*net.TCPAddr).Port
	if got := portOwners("/", map[string]int{"a": port})[port]; got != "go" {
		t.Errorf("%q", got)
	}
}
