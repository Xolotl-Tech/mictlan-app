package main

import (
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"testing"
)

func TestOwnAddress(t *testing.T) {
	state := t.TempDir()
	source := openSource(state)
	if !privateLoopback(source) || openSource(state) != source {
		t.Fatal(source)
	}
	if openSource(t.TempDir()) == source {
		t.Fatal("no es al azar")
	}
	os.WriteFile(filepath.Join(state, "source"), []byte("10.0.0.1"), 0o600)
	if source = openSource(state); !privateLoopback(source) {
		t.Fatal(source)
	}

	var from string
	panel := httptest.NewTLSServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		from, _, _ = net.SplitHostPort(r.RemoteAddr)
	}))
	defer panel.Close()
	u, _ := url.Parse(panel.URL)
	dir := t.TempDir()
	os.MkdirAll(dir+"/data", 0o700)
	os.MkdirAll(dir+"/config", 0o700)
	os.WriteFile(dir+"/data/port.pl", []byte(u.Port()), 0o600)
	client := http.Client{Transport: newPanelTransport(aaPanel(dir), source, true)}
	for _, c := range []struct{ allowed, want string }{
		{`"127.0.0.1"`, "127.0.0.1"},
		{`"127.0.0.1","` + source + `"`, source},
		{`"127.0.0.1"`, "127.0.0.1"}, // la quitaron desde el panel
	} {
		os.WriteFile(dir+"/config/api.json", []byte(`{"open":true,"token":"x","limit_addr":[`+c.allowed+`]}`), 0o600)
		res, err := client.Get(panel.URL)
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
		if from != c.want {
			t.Fatalf("%s: llegó desde %s", c.allowed, from)
		}
	}
}
