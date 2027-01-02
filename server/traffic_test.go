package main

import (
	"bytes"
	"compress/gzip"
	"context"
	"fmt"
	"net/netip"
	"os"
	"strings"
	"testing"
	"time"
)

func visitLine(ip string, at time.Time, bytes int, tail string) string {
	return fmt.Sprintf("%s - - [%s] \"GET / HTTP/1.1\" 200 %d \"-\" \"Mozilla/5.0\"%s\n", ip, at.Format("02/Jan/2006:15:04:05 -0700"), bytes, tail)
}

func TestParseVisit(t *testing.T) {
	const when = `[31/Dec/2026:18:30:05 -0600] `
	for line, want := range map[string]string{
		`203.0.113.9 - - ` + when + `"GET /a HTTP/1.1" 200 512 "-" "curl"`:                        "203.0.113.9 512",
		`203.0.113.9 - ana b ` + when + `"GET /a\" 200 9 HTTP/1.1" 404 7`:                         "203.0.113.9 7",
		`2001:db8::1 - - ` + when + `"\x16\x03" 400 - "-" "-"`:                                    "2001:db8::1 0",
		`::ffff:203.0.113.9 - - ` + when + `"" 400 0 "-" "-"`:                                     "203.0.113.9 0",
		`127.0.0.1 - - ` + when + `"GET / HTTP/1.1" 200 5 "-" "curl" "198.51.100.4, 203.0.113.7"`: "203.0.113.7 5",
		`127.0.0.1 - - ` + when + `"GET / HTTP/1.1" 200 5 "-" "198.51.100.4"`:                     "127.0.0.1 5", // el navegador lo escribe quien visita
		`127.0.0.1 - - ` + when + `"GET / HTTP/1.1" 200 5 "-" "a\" \"198.51.100.4"`:               "127.0.0.1 5",
		`203.0.113.9 - - ` + when + `"GET / HTTP/1.1" 200 5 "-" "curl" "198.51.100.4"`:            "203.0.113.9 5", // sin proxy delante, esa cabecera no vale
		`2026/12/31 18:30:05 [error] 1#1: *1 open() failed`:                                       "",
		`203.0.113.9 - - [31/Dec/2026:18:30:05`:                                                   "",
		`203.0.113.9 - - [99/Dec/2026:18:30:05 -0600] "GET / HTTP/1.1" 200 5`:                     "",
		`203.0.113.9 - - ` + when + `"GET / HTTP/1.1`:                                             "",
		``: "",
	} {
		got := ""
		if v, ok := parseVisit([]byte(line), &dayCache{}); ok {
			got = fmt.Sprint(v.ip, " ", v.bytes)
			if v.at != time.Date(2027, 1, 1, 0, 30, 5, 0, time.UTC).Unix() {
				t.Error(line, v.at)
			}
		}
		if got != want {
			t.Errorf("%s: %q, no %q", line, got, want)
		}
	}
}

func TestSiteTraffic(t *testing.T) {
	root := t.TempDir()
	now := time.Date(2027, 1, 1, 12, 0, 0, 0, time.UTC)
	ago := func(h float64) time.Time { return now.Add(-time.Duration(h * float64(time.Hour))) }
	logs := root + "/www/wwwlogs/"
	put(t, root+aaPanelDir+"/vhost/nginx/node_tienda.com.conf", "server {\n location ~ x { access_log off; }\n #access_log /x.log;\n access_log  /www/wwwlogs/tienda.com.log;\n}")
	put(t, root+aaPanelDir+"/vhost/apache/tienda.com.conf", `    CustomLog "/www/wwwlogs/tienda.com-access_log" combined`)
	put(t, root+aaPanelDir+"/vhost/nginx/callado.com.conf", "access_log off;")
	put(t, root+aaPanelDir+"/vhost/nginx/nuevo.com.conf", "access_log /www/wwwlogs/nuevo.com.log;")
	put(t, root+"/etc/nginx/conf.d/dos.conf", "server {\n server_name uno.com;\n access_log /var/log/uno.log;\n}\nserver {\n server_name dos.com;\n access_log /var/log/dos.log;\n}\n")
	put(t, root+"/var/log/uno.log", visitLine("203.0.113.1", ago(1), 1, ""))
	put(t, root+"/var/log/dos.log", visitLine("203.0.113.2", ago(1), 2, "")+visitLine("203.0.113.2", ago(1), 2, ""))

	get := func(site, span string, budget int64) *siteVisits {
		t.Helper()
		r := trafficRanges[span]
		got, err := siteTraffic(context.Background(), root, site, now, r.span, r.step, budget)
		if err != nil {
			t.Fatal(site, err)
		}
		return got
	}

	put(t, logs+"tienda.com.log", visitLine("203.0.113.9", ago(5), 100, "")+
		visitLine("203.0.113.9", ago(.1), 50, "")+"basura\n"+
		visitLine("104.16.1.1", ago(.2), 7, "")+visitLine("10.0.0.3", ago(0), 1, ""))
	var gz bytes.Buffer
	z := gzip.NewWriter(&gz)
	fmt.Fprint(z, visitLine("198.51.100.4", ago(30), 1000, ""), visitLine("198.51.100.4", ago(20), 1000, ""))
	z.Close()
	old := logs + "tienda.com.log_2027-01-01_070000.log.gz"
	put(t, old, gz.String())
	os.Chtimes(old, ago(5), ago(5))

	hour := get("tienda.com", "hour", trafficBytes)
	if hour.Requests != 3 || hour.Bytes != 58 || hour.Distinct != 3 || hour.Hidden != 2 || len(hour.Points) != 60 || hour.From != hour.start {
		t.Errorf("%+v", hour)
	}
	day := get("tienda.com", "day", trafficBytes)
	if day.Requests != 5 || day.From != day.start || day.IPs[0].IP != "203.0.113.9" || day.IPs[0].Requests != 2 || day.IPs[0].Last != ago(.1).Unix() {
		t.Errorf("%+v", day)
	}
	var sum int64
	for _, p := range day.Points {
		sum += p[1]
	}
	if sum != 5 || len(day.Points) != 48 {
		t.Error(day.Points)
	}
	// El registro empieza hace 30 horas: antes no se sabe, y no se pinta cero.
	week := get("tienda.com", "week", trafficBytes)
	if week.Requests != 6 || week.From != ago(30).Unix() || len(week.Points) != 10 {
		t.Errorf("%+v", week)
	}
	// Si no cabe, se ve lo más nuevo y se dice desde cuándo.
	tight := get("tienda.com", "day", 100)
	if tight.Requests != 1 || tight.From != now.Unix() {
		t.Errorf("%+v", tight)
	}
	for _, v := range day.IPs {
		want := map[string]string{"104.16.1.1": "cloudflare", "10.0.0.3": "local"}[v.IP]
		if v.Via != want {
			t.Error(v)
		}
	}
	if got := get("dos.com", "day", trafficBytes); got.Requests != 2 || got.IPs[0].IP != "203.0.113.2" {
		t.Errorf("mezcló sitios del mismo archivo: %+v", got)
	}
	if got := get("nuevo.com", "day", trafficBytes); got.Requests != 0 || len(got.Points) != 0 || got.IPs == nil {
		t.Errorf("%+v", got)
	}
	for site, want := range map[string]error{"callado.com": errNoAccessLog, "otra.com": errNoSite, "": errNoSite, "../x": errNoSite} {
		if _, err := siteTraffic(context.Background(), root, site, now, 3600, 60, trafficBytes); err != want {
			t.Error(site, err)
		}
	}
}

// En un registro grande, pedir una hora no lee el resto.
func TestTrafficSeeks(t *testing.T) {
	root := t.TempDir()
	now := time.Date(2027, 1, 1, 12, 0, 0, 0, time.UTC)
	put(t, root+aaPanelDir+"/vhost/nginx/a.com.conf", "access_log /a.log;")
	var b strings.Builder
	for i := 40_000; i > 0; i-- {
		b.WriteString(visitLine("203.0.113.9", now.Add(-time.Duration(i)*10*time.Second), 10, ""))
	}
	put(t, root+"/a.log", b.String())
	got, err := siteTraffic(context.Background(), root, "a.com", now, 3600, 60, 200<<10)
	if err != nil || got.Requests != 360 || got.From != got.start {
		t.Fatal(got.Requests, got.From, err)
	}
}

func BenchmarkParseVisit(b *testing.B) {
	line := []byte(visitLine("203.0.113.9", time.Now(), 5316, ""))
	b.SetBytes(int64(len(line)))
	var days dayCache
	for b.Loop() {
		parseVisit(line, &days)
	}
}

func TestVisitDetail(t *testing.T) {
	root := t.TempDir()
	now := time.Date(2027, 1, 1, 12, 0, 0, 0, time.UTC)
	put(t, root+aaPanelDir+"/vhost/nginx/a.com.conf", "access_log /a.log;")
	line := func(ip string, min int, request string, status int, ua string) string {
		at := now.Add(-time.Duration(min) * time.Minute)
		return fmt.Sprintf("%s - - [%s] \"%s\" %d 10 \"-\" \"%s\"\n", ip, at.Format("02/Jan/2006:15:04:05 -0700"), request, status, ua)
	}
	put(t, root+"/a.log.1", line("203.0.113.9", 200, "GET /vieja HTTP/1.1", 200, "curl"))
	os.Chtimes(root+"/a.log.1", now.Add(-time.Hour), now.Add(-time.Hour))
	put(t, root+"/a.log", line("198.51.100.1", 9, "GET /ajena HTTP/1.1", 200, "otro")+
		line("203.0.113.9", 8, "GET /entrar?clave=secreta HTTP/1.1", 302, "curl")+
		line("203.0.113.9", 8, "POST /entrar HTTP/2.0", 200, "raro \\x22x")+
		line("203.0.113.9", 7, `\x16\x03`, 400, "-")+
		line("203.0.113.9", 6, "GET /a HTTP/1.1", 502, "curl"))
	got, err := readTraffic(context.Background(), root, "a.com", netip.MustParseAddr("203.0.113.9"), now, 86400, 1800, trafficBytes)
	if err != nil {
		t.Fatal(err)
	}
	d := got.Detail
	if got.Requests != 5 || got.Distinct != 1 || d.First != now.Add(-200*time.Minute).Unix() || d.Status != [4]int64{2, 1, 1, 1} {
		t.Errorf("%+v %+v", got, d)
	}
	if d.Pages[0] != (countedText{"/entrar", 2}) || d.Agents[0] != (countedText{"curl", 3}) || len(d.Agents) != 2 {
		t.Error(d.Pages, d.Agents)
	}
	recent := ""
	for _, v := range d.Recent {
		recent += fmt.Sprint(v.Method, v.Path, v.Status, " ")
	}
	if recent != "GET/a502 400 POST/entrar200 GET/entrar302 GET/vieja200 " {
		t.Error(recent)
	}
}

type fakeDNS map[string]string

func (f fakeDNS) LookupTXT(_ context.Context, name string) ([]string, error) { return f.get(name) }
func (f fakeDNS) LookupAddr(_ context.Context, a string) ([]string, error)   { return f.get(a) }
func (f fakeDNS) LookupNetIP(_ context.Context, _, host string) ([]netip.Addr, error) {
	s, err := f.get(host)
	if err != nil {
		return nil, err
	}
	return []netip.Addr{netip.MustParseAddr(s[0])}, nil
}
func (f fakeDNS) get(name string) ([]string, error) {
	if s, ok := f[name]; ok {
		return []string{s}, nil
	}
	return nil, os.ErrNotExist
}

func TestLookupOwner(t *testing.T) {
	dns := fakeDNS{
		"216.90.108.31":                       "a.ejemplo.net.",
		"a.ejemplo.net.":                      "216.90.108.31",
		"31.108.90.216.origin.asn.cymru.com.": "23028 701 | 216.90.108.0/24 | US | arin | 1998-09-25",
		"AS23028.asn.cymru.com.":              "23028 | US | arin | 2002-01-04 | TEAM-CYMRU - Team Cymru Inc., US",
		"203.0.113.9":                         "crawl.googlebot.com.", // no apunta de vuelta
		"crawl.googlebot.com.":                "192.0.2.1",
		"7.6.5.4.3.2.1.0.f.e.d.c.b.a.9.8.7.6.5.4.3.2.1.0.8.b.d.0.1.0.0.2.origin6.asn.cymru.com.": "64500 | 2001:db8::/32 | MX | lacnic | 2005-03-14",
	}
	for ip, want := range map[string]ipOwner{
		"216.90.108.31":                        {"a.ejemplo.net", "TEAM-CYMRU - Team Cymru Inc.", "US"},
		"203.0.113.9":                          {},
		"2001:db8:123:4567:89ab:cdef:123:4567": {"", "AS64500", "MX"},
	} {
		if got := lookupOwner(context.Background(), dns, netip.MustParseAddr(ip))(); got != want {
			t.Errorf("%s: %+v", ip, got)
		}
	}
}
