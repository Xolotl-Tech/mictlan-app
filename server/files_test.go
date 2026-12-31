package main

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"syscall"
	"testing"
)

func TestFiles(t *testing.T) {
	root, own := t.TempDir(), t.TempDir()
	put(t, own+"/state.json", "secreto")
	put(t, root+"/b.txt", "hola ñandú")
	put(t, root+"/A.bin", "x\x00y")
	put(t, root+"/largo.log", "x"+strings.Repeat("ñ", maxView))
	os.Mkdir(root+"/zeta", 0o700)
	os.Symlink(root+"/zeta", root+"/enlace")
	os.Symlink(own, root+"/trampa")
	syscall.Mkfifo(root+"/tubo", 0o600)
	h := filesHandler(own)
	get := func(what, path string) (int, string) {
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest(http.MethodGet, "/_mictlan/files/"+what+"?path="+url.QueryEscape(path), nil))
		return w.Code, w.Body.String()
	}
	_, list := get("", root)
	order := []string{"enlace", "trampa", "zeta", "A.bin", "b.txt", "largo.log"}
	at := 0
	for _, name := range order {
		i := strings.Index(list[at:], `"name":"`+name+`"`)
		if i < 0 {
			t.Fatalf("%s: %s", name, list)
		}
		at += i
	}
	if strings.Contains(list, "tubo") {
		t.Error("enseña lo que no es archivo")
	}
	if _, v := get("view", root+"/b.txt"); !strings.Contains(v, "hola ñandú") || !strings.Contains(v, `"cut":false`) {
		t.Error(v)
	}
	if _, v := get("view", root+"/A.bin"); !strings.Contains(v, `"binary":true`) {
		t.Error(v)
	}
	if _, v := get("view", root+"/largo.log"); !strings.Contains(v, `"cut":true`) || strings.Contains(v, "�") {
		t.Error("cortó mal")
	}
	if _, v := get("download", root+"/A.bin"); v != "x\x00y" {
		t.Errorf("%q", v)
	}
	for _, bad := range []string{root + "/trampa", root + "/trampa/state.json", own + "/state.json", root + "/tubo", "/proc/1/environ", "/dev/zero", "relativo", root + "/zeta/../../" + "nada"} {
		for _, what := range []string{"", "view", "download"} {
			if code, body := get(what, bad); code < 400 || strings.Contains(body, "secreto") {
				t.Errorf("%s %s: %d", what, bad, code)
			}
		}
	}
}
