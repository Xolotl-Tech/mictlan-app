package main

import (
	"bufio"
	"bytes"
	"cmp"
	"compress/gzip"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"time"
)

// Tráfico de cada sitio, sumado del registro de visitas que Nginx o Apache ya
// escriben. Se lee al pedirlo y no se guarda nada aparte.

var reAccessLog = regexp.MustCompile(`(?mi)^\s*(?:access_log|CustomLog)\s+["']?([^\s;"']+)`)

var errNoAccessLog = errors.New("el sitio no guarda visitas")

const (
	// Lo más que se lee por consulta. Un registro mayor se ve desde más tarde.
	trafficBytes = 512 << 20
	trafficIPs   = 200
	// Tope de direcciones distintas que se cuentan: un ataque trae millones.
	trafficDistinct = 200_000
)

var trafficRanges = map[string]struct{ span, step int64 }{
	"hour": {3600, 60}, "day": {24 * 3600, 30 * 60}, "week": {7 * 24 * 3600, 3 * 3600}, "month": {30 * 24 * 3600, 12 * 3600},
}

type visitor struct {
	IP       string `json:"ip"`
	Requests int64  `json:"requests"`
	Bytes    int64  `json:"bytes"`
	Last     int64  `json:"last"`
	// "cloudflare" o "local" si no es la dirección de quien visita, sino la de
	// un intermediario.
	Via string `json:"via,omitempty"`
}

type siteVisits struct {
	Now  int64 `json:"now"`
	Span int64 `json:"span"`
	Step int64 `json:"step"`
	// Desde cuándo hay registro dentro de lo pedido; cero si no hay nada.
	From     int64      `json:"from"`
	Points   [][3]int64 `json:"points"` // inicio, solicitudes, bytes
	Requests int64      `json:"requests"`
	Bytes    int64      `json:"bytes"`
	Distinct int        `json:"distinct"`
	// Solicitudes que llegaron por un intermediario que tapa al visitante.
	Hidden int64     `json:"hidden"`
	IPs    []visitor `json:"ips"`

	Detail *visitDetail `json:"detail,omitempty"` // si se pidió una sola IP

	start int64
	seen  map[netip.Addr]*visitor
}

type visit struct {
	ip    netip.Addr
	at    int64
	bytes int64
	// Trozos de la línea, que solo valen hasta leer la siguiente.
	request, rest []byte
}

func siteTraffic(ctx context.Context, root, site string, now time.Time, span, step, budget int64) (*siteVisits, error) {
	return readTraffic(ctx, root, site, netip.Addr{}, now, span, step, budget)
}

// readTraffic suma las visitas de un sitio; si only es válida, solo las suyas.
func readTraffic(ctx context.Context, root, site string, only netip.Addr, now time.Time, span, step, budget int64) (*siteVisits, error) {
	confs := siteConfs(root, site)
	if len(confs) == 0 {
		return nil, errNoSite
	}
	logs := logPaths(confs, reAccessLog)
	if len(logs) == 0 {
		return nil, errNoAccessLog
	}
	t := &siteVisits{Now: now.Unix(), Span: span, Step: step, start: now.Unix() - span, seen: map[netip.Addr]*visitor{}}
	if only.IsValid() {
		t.Detail = newVisitDetail(only)
	}
	t.Points = make([][3]int64, span/step)
	for i := range t.Points {
		t.Points[i][0] = t.start + int64(i)*step
	}
	if path := newestLog(root, logs); path != "" {
		if err := t.readAll(ctx, filepath.Join(root, path), budget); err != nil {
			return nil, err
		}
	}
	t.finish()
	return t, nil
}

// readAll va del registro en uso hacia los ya recortados, hasta cubrir lo
// pedido o agotar budget.
func (t *siteVisits) readAll(ctx context.Context, path string, budget int64) error {
	for i, file := range append([]string{path}, rotated(path)...) {
		st, err := os.Stat(file)
		if err != nil || !st.Mode().IsRegular() {
			continue
		}
		if st.ModTime().Unix() < t.start {
			if i > 0 && t.From > 0 {
				t.From = t.start // lo anterior existe, solo que es más viejo
			}
			if i > 0 {
				return nil
			}
		}
		first, read, whole, err := t.readFile(ctx, file, budget)
		if t.Detail != nil {
			t.Detail.endFile()
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if err != nil {
			if i == 0 {
				return err
			}
			log.Printf("tráfico: %s: %v", filepath.Base(file), err)
			return nil
		}
		if first > 0 {
			t.From = max(first, t.start)
		}
		// Un recorte sin visitas legibles deja un hueco: no se salta.
		if budget -= read; !whole || first == 0 && i > 0 || t.From == t.start {
			return nil
		}
	}
	return nil
}

// rotated da las partes ya recortadas de un registro, de la más nueva a la más
// vieja: las de aaPanel (x.log_2026-12-31_000000.log.gz) y las de logrotate.
func rotated(path string) []string {
	dir, name := filepath.Split(path)
	when := map[string]time.Time{}
	for _, p := range []string{path + "_20*", path + ".[0-9]*", path + "-20*", dir + "history_backups/*/" + name + "_20*"} {
		files, _ := filepath.Glob(p)
		for _, f := range files {
			switch filepath.Ext(f) {
			case ".zip", ".bz2", ".xz", ".zst":
				continue
			}
			if st, err := os.Stat(f); err == nil {
				when[f] = st.ModTime()
			}
		}
	}
	out := make([]string, 0, len(when))
	for f := range when {
		out = append(out, f)
	}
	slices.SortFunc(out, func(a, b string) int {
		return cmp.Or(when[b].Compare(when[a]), strings.Compare(a, b))
	})
	return out
}

// readFile suma un archivo. first es la fecha de su primera visita, o el inicio
// de lo pedido si empieza antes; whole dice si cupo en budget.
func (t *siteVisits) readFile(ctx context.Context, path string, budget int64) (first, read int64, whole bool, err error) {
	f, err := os.Open(path)
	if err != nil {
		return 0, 0, false, err
	}
	defer f.Close()
	st, err := f.Stat()
	if err != nil {
		return 0, 0, false, err
	}
	size := st.Size()
	var in io.Reader
	whole = true
	skip := false
	if strings.HasSuffix(path, ".gz") {
		// gzip anota al final cuánto mide descomprimido.
		var tail [4]byte
		if _, err := f.ReadAt(tail[:], size-4); err != nil {
			return 0, 0, false, err
		}
		if size = int64(binary.LittleEndian.Uint32(tail[:])); size > budget {
			return 0, 0, false, nil
		}
		z, err := gzip.NewReader(f)
		if err != nil {
			return 0, 0, false, err
		}
		in, read = io.LimitReader(z, size), size
	} else {
		from := seekTime(f, size, t.start)
		if from > 0 {
			first = t.start
		}
		if size-from > budget {
			from, whole, first = size-budget, false, 0
		}
		skip = from > 0 // cae a media línea
		in, read = io.NewSectionReader(f, from, size-from), size-from
	}
	sc := bufio.NewReaderSize(in, 1<<20)
	var days dayCache
	for n := 0; ; n++ {
		if n%4096 == 0 && ctx.Err() != nil {
			return 0, 0, false, ctx.Err()
		}
		line, err := sc.ReadSlice('\n')
		if err == bufio.ErrBufferFull { // una línea de más de 1 MB no es una visita
			for err == bufio.ErrBufferFull {
				_, err = sc.ReadSlice('\n')
			}
			line = nil
		}
		if err != nil && err != io.EOF {
			return 0, 0, false, err
		}
		if skip {
			skip, line = false, nil
		}
		if v, ok := parseVisit(line, &days); ok {
			if first == 0 {
				first = v.at
			}
			t.add(v)
		}
		if err == io.EOF {
			return first, read, whole, nil
		}
	}
}

// seekTime busca por mitades dónde empieza lo de start, para no leer meses de
// registro cuando se pide una hora. Deja un minuto de margen: las líneas se
// escriben al terminar cada visita y no van en orden exacto.
func seekTime(f io.ReaderAt, size, start int64) int64 {
	const window = 64 << 10
	var days dayCache
	buf := make([]byte, window)
	lo, hi := int64(0), size // antes de lo todo es viejo
	for hi-lo > window {
		mid := lo + (hi-lo)/2
		n, _ := f.ReadAt(buf, mid)
		_, rest, _ := bytes.Cut(buf[:n], []byte("\n"))
		at := int64(0)
		for at == 0 && len(rest) > 0 {
			var line []byte
			line, rest, _ = bytes.Cut(rest, []byte("\n"))
			if v, ok := parseVisit(line, &days); ok {
				at = v.at
			}
		}
		if at == 0 || at >= start-60 {
			hi = mid
		} else {
			lo = mid
		}
	}
	return lo
}

func (t *siteVisits) add(v visit) {
	if v.at < t.start || v.at > t.Now {
		return
	}
	if t.Detail != nil {
		if v.ip != t.Detail.ip {
			return
		}
		t.Detail.add(v)
	}
	p := &t.Points[min((v.at-t.start)/t.Step, int64(len(t.Points)-1))]
	p[1]++
	p[2] += v.bytes
	t.Requests++
	t.Bytes += v.bytes
	s := t.seen[v.ip]
	if s == nil {
		if len(t.seen) >= trafficDistinct {
			return
		}
		s = &visitor{}
		t.seen[v.ip] = s
	}
	s.Requests++
	s.Bytes += v.bytes
	s.Last = max(s.Last, v.at)
}

func (t *siteVisits) finish() {
	if t.Detail != nil {
		t.Detail.finish()
	}
	t.Distinct = len(t.seen)
	all := make([]*visitor, 0, len(t.seen))
	for ip, v := range t.seen {
		v.IP, v.Via = ip.String(), via(ip)
		if v.Via != "" {
			t.Hidden += v.Requests
		}
		all = append(all, v)
	}
	slices.SortFunc(all, func(a, b *visitor) int {
		return cmp.Or(cmp.Compare(b.Requests, a.Requests), strings.Compare(a.IP, b.IP))
	})
	t.IPs = []visitor{}
	for _, v := range all[:min(len(all), trafficIPs)] {
		t.IPs = append(t.IPs, *v)
	}
	// Antes de que empiece el registro no hubo cero visitas: no se sabe.
	if t.From == 0 {
		t.Points = t.Points[:0]
		return
	}
	i := sort.Search(len(t.Points), func(i int) bool { return t.Points[i][0]+t.Step > t.From })
	t.Points = t.Points[i:]
}

// https://www.cloudflare.com/ips/
var cloudflareNets = func() (out []netip.Prefix) {
	for _, s := range strings.Fields(`
	173.245.48.0/20 103.21.244.0/22 103.22.200.0/22 103.31.4.0/22 141.101.64.0/18
	108.162.192.0/18 190.93.240.0/20 188.114.96.0/20 197.234.240.0/22 198.41.128.0/17
	162.158.0.0/15 104.16.0.0/13 104.24.0.0/14 172.64.0.0/13 131.0.72.0/22
	2400:cb00::/32 2606:4700::/32 2803:f800::/32 2405:b500::/32 2405:8100::/32
	2a06:98c0::/29 2c0f:f248::/32`) {
		out = append(out, netip.MustParsePrefix(s))
	}
	return out
}()

func internal(ip netip.Addr) bool {
	return ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsUnspecified()
}

func via(ip netip.Addr) string {
	if internal(ip) {
		return "local"
	}
	for _, n := range cloudflareNets {
		if n.Contains(ip) {
			return "cloudflare"
		}
	}
	return ""
}

// dayCache recuerda el último día leído: casi todas las líneas lo repiten.
type dayCache struct {
	text [17]byte // «02/Jan/2026» y la zona
	unix int64
}

// unixTime lee «02/Jan/2006:15:04:05 -0700».
func (d *dayCache) unixTime(b []byte) (int64, bool) {
	if len(b) < 26 || b[11] != ':' || b[14] != ':' || b[17] != ':' || b[20] != ' ' {
		return 0, false
	}
	var key [17]byte
	copy(key[:], b[:11])
	copy(key[12:], b[21:26])
	if key != d.text {
		day, err := time.Parse("02/Jan/2006 -0700", string(b[:11])+string(b[20:26]))
		if err != nil {
			return 0, false
		}
		d.text, d.unix = key, day.Unix()
	}
	secs := int64(0)
	for _, i := range [3]int{12, 15, 18} {
		x, y := b[i]-'0', b[i+1]-'0'
		if x > 9 || y > 9 {
			return 0, false
		}
		secs = secs*60 + int64(x)*10 + int64(y)
	}
	return d.unix + secs, true
}

// parseVisit entiende el formato «combined» de Nginx y Apache, que es el de
// aaPanel, con o sin campos después. No usa parseWeb: aquí son millones de
// líneas.
func parseVisit(line []byte, days *dayCache) (v visit, ok bool) {
	addr, rest, ok := bytes.Cut(line, []byte(" "))
	if !ok {
		return v, false
	}
	ip, err := netip.ParseAddr(string(addr))
	if err != nil {
		return v, false
	}
	_, rest, ok = bytes.Cut(rest, []byte("["))
	if !ok {
		return v, false
	}
	if v.at, ok = days.unixTime(rest); !ok || len(rest) < 30 || rest[28] != '"' {
		return v, false
	}
	// La petición la escribe quien visita: las comillas suyas van escapadas.
	rest = rest[29:]
	end := closingQuote(rest)
	if end < 0 || len(rest) < end+6 || rest[end+1] != ' ' || rest[end+5] != ' ' {
		return v, false
	}
	v.request, v.rest = rest[:end], rest[end+2:]
	rest = rest[end+6:] // detrás de «" 200 »
	for _, c := range rest {
		if c < '0' || c > '9' {
			break
		}
		v.bytes = v.bytes*10 + int64(c-'0')
	}
	v.ip = ip.Unmap().WithZone("")
	if internal(v.ip) {
		if real, ok := forwardedFor(rest); ok {
			v.ip = real
		}
	}
	return v, true
}

func closingQuote(b []byte) int {
	for i := 0; i < len(b); i++ {
		switch b[i] {
		case '\\':
			i++
		case '"':
			return i
		}
	}
	return -1
}

// forwardedFor lee al visitante detrás de un proxy local: un tercer campo entre
// comillas, después de la procedencia y el navegador. Esos dos los escribe
// quien visita, así que no sirven aunque parezcan una dirección.
func forwardedFor(rest []byte) (ip netip.Addr, ok bool) {
	var last []byte
	n := 0
	for {
		i := bytes.IndexByte(rest, '"')
		if i < 0 {
			break
		}
		rest = rest[i+1:]
		end := closingQuote(rest)
		if end < 0 {
			break
		}
		last, rest, n = rest[:end], rest[end+1:], n+1
	}
	if n < 3 {
		return ip, false
	}
	// El último es el que añadió el proxy.
	last = bytes.TrimSpace(last[bytes.LastIndexByte(last, ',')+1:])
	ip, err := netip.ParseAddr(string(last))
	return ip.Unmap().WithZone(""), err == nil
}

func trafficHandler(root string) http.Handler {
	// De una en una: leer registros grandes ocupa disco y procesador.
	busy := make(chan struct{}, 1)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /_mictlan/traffic/{$}", func(w http.ResponseWriter, r *http.Request) {
		v, ok := trafficRanges[r.FormValue("range")]
		if !ok {
			linkError(w, http.StatusBadRequest, "bad-request")
			return
		}
		var only netip.Addr
		if text := r.FormValue("ip"); text != "" {
			var err error
			if only, err = netip.ParseAddr(text); err != nil {
				linkError(w, http.StatusBadRequest, "bad-request")
				return
			}
			only = only.Unmap().WithZone("")
		}
		select {
		case busy <- struct{}{}:
			defer func() { <-busy }()
		case <-r.Context().Done():
			return
		}
		var owner func() ipOwner
		if only.IsValid() && via(only) == "" {
			owner = lookupOwner(r.Context(), net.DefaultResolver, only)
		}
		t, err := readTraffic(r.Context(), root, r.FormValue("site"), only, time.Now(), v.span, v.step, trafficBytes)
		if err == nil && owner != nil {
			t.Detail.Owner = owner()
		}
		switch {
		case r.Context().Err() != nil:
		case errors.Is(err, errNoSite):
			jsonError(w, http.StatusNotFound, "No encontré la configuración de este sitio en Nginx ni en Apache.")
		case errors.Is(err, errNoAccessLog):
			jsonError(w, http.StatusNotFound, "Este sitio no guarda un registro de visitas propio. Actívalo en su configuración para ver el tráfico.")
		case err != nil:
			log.Printf("tráfico de sitios: %v", err)
			jsonError(w, http.StatusBadGateway, "No se pudo leer el registro de visitas.")
		default:
			jsonReply(w, http.StatusOK, t)
		}
	})
	return mux
}
