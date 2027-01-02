package main

import (
	"bytes"
	"cmp"
	"context"
	"fmt"
	"net"
	"net/netip"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Lo que hizo una sola IP en un sitio, y de qué red es.

const (
	detailPages  = 15
	detailRecent = 40
	detailAgents = 3
	// Tope de páginas y programas distintos: un escaneo prueba miles.
	detailDistinct = 5000
)

type countedText struct {
	Text  string `json:"text"`
	Count int64  `json:"count"`
}

type oneVisit struct {
	At     int64  `json:"t"`
	Method string `json:"method"`
	Path   string `json:"path"`
	Status int    `json:"status"`
}

type visitDetail struct {
	Owner  ipOwner       `json:"owner"`
	First  int64         `json:"first"`
	Status [4]int64      `json:"status"` // respuestas 2xx, 3xx, 4xx y 5xx
	Pages  []countedText `json:"pages"`
	Agents []countedText `json:"agents"`
	Recent []oneVisit    `json:"recent"`

	ip            netip.Addr
	pages, agents map[string]int64
	file          []oneVisit // las últimas del archivo que se lee
}

func newVisitDetail(ip netip.Addr) *visitDetail {
	return &visitDetail{ip: ip, pages: map[string]int64{}, agents: map[string]int64{}, Recent: []oneVisit{}}
}

func (d *visitDetail) add(v visit) {
	if d.First == 0 || v.at < d.First {
		d.First = v.at
	}
	status, _ := strconv.Atoi(string(v.rest[:3]))
	if c := status/100 - 2; c >= 0 && c < len(d.Status) {
		d.Status[c]++
	}
	method, path := splitRequest(v.request)
	count(d.pages, path)
	if ua := quotedField(v.rest, 2); len(ua) > 0 && string(ua) != "-" {
		count(d.agents, cut(cleanLine(string(ua)), 300))
	}
	if d.file = append(d.file, oneVisit{v.at, method, path, status}); len(d.file) >= 10*detailRecent {
		d.file = append(d.file[:0], d.file[len(d.file)-detailRecent:]...)
	}
}

// endFile junta lo de un archivo. Se leen del más nuevo al más viejo.
func (d *visitDetail) endFile() {
	d.Recent = append(d.Recent, d.file...)
	d.file = d.file[:0]
	// Al revés, para que en el mismo segundo quede antes la que se escribió después.
	slices.Reverse(d.Recent)
	slices.SortStableFunc(d.Recent, func(a, b oneVisit) int { return cmp.Compare(b.At, a.At) })
	d.Recent = d.Recent[:min(len(d.Recent), detailRecent)]
	slices.Reverse(d.Recent)
}

func (d *visitDetail) finish() {
	slices.Reverse(d.Recent)
	d.Pages, d.Agents = top(d.pages, detailPages), top(d.agents, detailAgents)
}

func count(m map[string]int64, key string) {
	if _, ok := m[key]; ok || len(m) < detailDistinct {
		m[key]++
	}
}

func top(m map[string]int64, n int) []countedText {
	out := make([]countedText, 0, len(m))
	for k, v := range m {
		out = append(out, countedText{k, v})
	}
	slices.SortFunc(out, func(a, b countedText) int {
		return cmp.Or(cmp.Compare(b.Count, a.Count), strings.Compare(a.Text, b.Text))
	})
	return out[:min(len(out), n)]
}

// splitRequest separa «GET /pagina?x=1 HTTP/1.1». Lo que va tras el «?» se
// quita: ahí viajan claves y correos. Si no es una petición web, path queda
// vacío.
func splitRequest(b []byte) (method, path string) {
	m, rest, ok := bytes.Cut(b, []byte(" "))
	if !ok || len(m) == 0 || len(m) > 20 || bytes.ContainsFunc(m, func(r rune) bool { return r < 'A' || r > 'Z' }) {
		return "", ""
	}
	if i := bytes.LastIndex(rest, []byte(" HTTP/")); i >= 0 {
		rest = rest[:i]
	}
	rest, _, _ = bytes.Cut(rest, []byte("?"))
	return string(m), cut(cleanLine(string(rest)), 300)
}

// quotedField da el n-ésimo campo entre comillas.
func quotedField(rest []byte, n int) []byte {
	for {
		i := bytes.IndexByte(rest, '"')
		if i < 0 {
			return nil
		}
		rest = rest[i+1:]
		end := closingQuote(rest)
		if end < 0 {
			return nil
		}
		if n--; n == 0 {
			return rest[:end]
		}
		rest = rest[end+1:]
	}
}

// ipOwner es lo que dice el DNS público de una dirección.
type ipOwner struct {
	Host string `json:"host,omitempty"`
	Net  string `json:"net,omitempty"`
	// País donde está registrada la red, que no es donde está quien visita.
	Country string `json:"country,omitempty"`
}

type resolver interface {
	LookupTXT(ctx context.Context, name string) ([]string, error)
	LookupAddr(ctx context.Context, addr string) ([]string, error)
	LookupNetIP(ctx context.Context, network, host string) ([]netip.Addr, error)
}

// lookupOwner empieza a preguntar y devuelve cómo esperar la respuesta. El
// dueño de la red lo da Team Cymru por DNS: https://team-cymru.com/ip-asn-mapping
func lookupOwner(ctx context.Context, r resolver, ip netip.Addr) func() ipOwner {
	ctx, cancel := context.WithTimeout(ctx, 4*time.Second)
	host, network := make(chan string, 1), make(chan [2]string, 1)
	go func() { host <- hostName(ctx, r, ip) }()
	go func() {
		name, country := networkOf(ctx, r, ip)
		network <- [2]string{name, country}
	}()
	return func() ipOwner {
		defer cancel()
		n := <-network
		return ipOwner{Host: <-host, Net: n[0], Country: n[1]}
	}
}

// hostName solo da el nombre si este apunta de vuelta a la IP: el inverso lo
// escribe el dueño de la IP, que puede poner «googlebot.com».
func hostName(ctx context.Context, r resolver, ip netip.Addr) string {
	names, _ := r.LookupAddr(ctx, ip.String())
	for _, name := range names[:min(len(names), 3)] {
		addrs, _ := r.LookupNetIP(ctx, "ip", name)
		for _, a := range addrs {
			if a.Unmap() == ip {
				return cut(cleanLine(strings.TrimSuffix(name, ".")), 200)
			}
		}
	}
	return ""
}

func networkOf(ctx context.Context, r resolver, ip netip.Addr) (name, country string) {
	// «23028 | 216.90.108.0/24 | US | arin | 1998-09-25»
	f := cymru(ctx, r, reversed(ip))
	if len(f) < 3 {
		return "", ""
	}
	country = f[2]
	asn, _, _ := strings.Cut(f[0], " ") // si la anuncian varias, la primera
	if _, err := strconv.ParseUint(asn, 10, 32); err != nil {
		return "", country
	}
	// «23028 | US | arin | 2002-01-04 | TEAM-CYMRU - Team Cymru Inc., US»
	if f = cymru(ctx, r, "AS"+asn+".asn.cymru.com."); len(f) < 5 {
		return "AS" + asn, country
	}
	name = f[4]
	if i := strings.LastIndex(name, ", "); i > 0 && len(name)-i == 4 {
		name = name[:i]
	}
	return cut(name, 120), country
}

func cymru(ctx context.Context, r resolver, name string) []string {
	txt, _ := r.LookupTXT(ctx, name)
	if len(txt) == 0 {
		return nil
	}
	f := strings.SplitN(cleanLine(txt[0]), "|", 5)
	for i := range f {
		f[i] = strings.TrimSpace(f[i])
	}
	return f
}

func reversed(ip netip.Addr) string {
	var b strings.Builder
	if ip.Is4() {
		a := ip.As4()
		return fmt.Sprintf("%d.%d.%d.%d.origin.asn.cymru.com.", a[3], a[2], a[1], a[0])
	}
	a := ip.As16()
	for i := 15; i >= 0; i-- {
		fmt.Fprintf(&b, "%x.%x.", a[i]&15, a[i]>>4)
	}
	return b.String() + "origin6.asn.cymru.com."
}

var _ resolver = (*net.Resolver)(nil)
