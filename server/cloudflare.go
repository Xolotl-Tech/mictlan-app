package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strings"
	"time"
)

// shape es una forma de bloqueo conocida y segura. Las reglas solo se arman con
// estas: ni quien ataca ni Claude pueden escribir una expresión.
type shape struct {
	id, label string
	about     string // para Claude
	warn      string // para el usuario, antes de aplicar
	expr      string
	like      string // lo mismo, para contar visitas
	match     func(path string) bool
}

func containing(text string) (string, string, func(string) bool) {
	return `(http.request.uri.path contains "` + text + `")`, "%" + text + "%",
		func(p string) bool { return strings.Contains(p, text) }
}
func ending(text string) (string, string, func(string) bool) {
	return `(ends_with(http.request.uri.path, "` + text + `"))`, "%" + text,
		func(p string) bool { return strings.HasSuffix(p, text) }
}

var shapes = func() (out []shape) {
	add := func(id, label, about, warn string, f func(string) (string, string, func(string) bool), text string) {
		s := shape{id: id, label: label, about: about, warn: warn}
		s.expr, s.like, s.match = f(text)
		out = append(out, s)
	}
	add("env", "/.env", "archivos .env con claves", "", containing, "/.env")
	add("git", "/.git", "repositorios git expuestos", "", containing, "/.git")
	add("aws", "/.aws", "credenciales de AWS", "", containing, "/.aws")
	add("ssh", "/.ssh", "llaves de SSH", "", containing, "/.ssh")
	add("wpconfig", "/wp-config.php.*", "copias de la configuración de WordPress", "", containing, "/wp-config.php.")
	add("sql", "*.sql", "volcados de bases de datos", "Si ofreces archivos .sql para descargar, dejarán de abrir.", ending, ".sql")
	add("sqlgz", "*.sql.gz", "volcados comprimidos de bases de datos", "Si ofreces archivos .sql.gz para descargar, dejarán de abrir.", ending, ".sql.gz")
	add("bak", "*.bak", "copias de seguridad de archivos", "", ending, ".bak")
	add("phpunit", "/phpunit", "ejecución de código por phpunit", "", containing, "/phpunit")
	add("xmlrpc", "/xmlrpc.php", "ataques de contraseñas a WordPress por xmlrpc",
		"No la apliques si usas Jetpack o la app móvil de WordPress.", containing, "/xmlrpc.php")
	return
}()

func shapeByID(id string) *shape {
	for i := range shapes {
		if shapes[i].id == id {
			return &shapes[i]
		}
	}
	return nil
}

// expression une las formas siempre en el mismo orden.
func expression(ids []string) string {
	var parts []string
	for _, s := range shapes {
		if slices.Contains(ids, s.id) {
			parts = append(parts, s.expr)
		}
	}
	return strings.Join(parts, " or ")
}

// parseExpression es la inversa: falla si alguien cambió la regla a mano.
func parseExpression(e string) (ids []string, ok bool) {
	for _, part := range strings.Split(e, " or ") {
		i := slices.IndexFunc(shapes, func(s shape) bool { return s.expr == part })
		if i < 0 {
			return nil, false
		}
		ids = append(ids, shapes[i].id)
	}
	return ids, expression(ids) == e
}

// La descripción identifica la única regla que Mictlan crea y cambia.
const (
	ruleName    = "Mictlan: bloquear escaneos (no editar)"
	oldRuleName = "Tezcpanel: bloquear escaneos (no editar)" // hasta la 1.5
)

type cloudflare struct {
	base, token string
	client      *http.Client
}

type cfError struct {
	status int
	text   string
}

func (e *cfError) Error() string {
	switch e.status {
	case 401, 403:
		return "Cloudflare no dio permiso. Revisa que el token incluya ese dominio y los permisos que pide la app."
	case 429:
		return "Cloudflare pidió esperar. Vuelve a intentar en unos minutos."
	}
	return "Cloudflare no aceptó el cambio: " + e.text
}

func (c *cloudflare) call(ctx context.Context, method, path string, in, out any) error {
	var body io.Reader
	if in != nil {
		data, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(data)
	}
	req, err := http.NewRequestWithContext(ctx, method, c.base+path, body)
	if err != nil {
		return err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("Content-Type", "application/json")
	res, err := c.client.Do(req)
	if err != nil {
		return errors.New("No se pudo conectar con Cloudflare desde el servidor.")
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, 4<<20))
	if err != nil {
		return errors.New("Se cortó la conexión con Cloudflare.")
	}
	var env struct {
		Success bool
		Errors  []struct{ Message string }
		Result  json.RawMessage
	}
	jsonErr := json.Unmarshal(data, &env)
	if res.StatusCode >= 300 || jsonErr != nil || (!env.Success && path != "/graphql") {
		text := http.StatusText(res.StatusCode)
		if len(env.Errors) > 0 {
			text = env.Errors[0].Message
		}
		return &cfError{res.StatusCode, clip(text, 200)}
	}
	if path == "/graphql" {
		return json.Unmarshal(data, out)
	}
	if out == nil {
		return nil
	}
	return json.Unmarshal(env.Result, out)
}

type cfZone struct{ ID, Name string }

func (c *cloudflare) zones(ctx context.Context) (out []cfZone, err error) {
	err = c.call(ctx, "GET", "/zones?per_page=50", nil, &out)
	return
}

// zone busca el dominio al que pertenece un sitio.
func (c *cloudflare) zone(ctx context.Context, site string) (*cfZone, error) {
	for name := site; strings.Contains(name, "."); _, name, _ = strings.Cut(name, ".") {
		var found []cfZone
		if err := c.call(ctx, "GET", "/zones?name="+url.QueryEscape(name), nil, &found); err != nil {
			return nil, err
		}
		if len(found) > 0 && found[0].Name == name {
			return &found[0], nil
		}
	}
	return nil, nil
}

type cfRule struct {
	ID          string `json:"id,omitempty"`
	Description string `json:"description"`
	Expression  string `json:"expression"`
	Action      string `json:"action"`
	Enabled     bool   `json:"enabled"`
}

type cfRuleset struct {
	ID    string
	Rules []cfRule
}

const cfPhase = "http_request_firewall_custom"

// ruleset da las reglas del dominio; vacío si aún no tiene ninguna.
func (c *cloudflare) ruleset(ctx context.Context, zone string) (*cfRuleset, error) {
	var rs cfRuleset
	err := c.call(ctx, "GET", "/zones/"+zone+"/rulesets/phases/"+cfPhase+"/entrypoint", nil, &rs)
	var e *cfError
	if errors.As(err, &e) && e.status == 404 {
		return &rs, nil
	}
	return &rs, err
}

var errEdited = errors.New("Alguien cambió la regla de Mictlan en Cloudflare. No la toco: bórrala o déjala como estaba y vuelve a intentar.")

// own busca la regla propia. Devuelve nil si no existe.
func (rs *cfRuleset) own() (*cfRule, []string, error) {
	for i := range rs.Rules {
		if r := &rs.Rules[i]; r.Description == ruleName || r.Description == oldRuleName {
			ids, ok := parseExpression(r.Expression)
			if !ok || r.Action != "block" || !r.Enabled {
				return r, nil, errEdited
			}
			return r, ids, nil
		}
	}
	return nil, nil, nil
}

// Una condición simple, la única que covered entiende además de las de shapes.
var reSimple = regexp.MustCompile(`^[a-z_.]+ (eq|ne|contains|==|!=) "[^"]*"$`)

// covered dice qué formas ya bloquea alguna regla, también las hechas a mano.
// Solo cuenta condiciones simples unidas con «or»: con cualquier otra cosa no es
// seguro que bloqueen siempre.
func (rs *cfRuleset) covered() (out []string) {
	flat := strings.NewReplacer("(", "", ")", "")
	for _, r := range rs.Rules {
		if !r.Enabled || r.Action != "block" {
			continue
		}
		var found []string
		for _, part := range strings.Split(flat.Replace(r.Expression), " or ") {
			part = strings.TrimSpace(part)
			i := slices.IndexFunc(shapes, func(s shape) bool { return flat.Replace(s.expr) == part })
			if i >= 0 {
				found = append(found, shapes[i].id)
			} else if !reSimple.MatchString(part) {
				found = nil
				break
			}
		}
		out = append(out, found...)
	}
	return
}

// setOwn deja la regla propia bloqueando exactamente ids; sin ids, la borra.
func (c *cloudflare) setOwn(ctx context.Context, zone string, rs *cfRuleset, own *cfRule, ids []string) error {
	path := "/zones/" + zone + "/rulesets"
	rule := cfRule{Description: ruleName, Expression: expression(ids), Action: "block", Enabled: true}
	switch {
	case own != nil && len(ids) == 0:
		return c.call(ctx, "DELETE", path+"/"+rs.ID+"/rules/"+own.ID, nil, nil)
	case own != nil:
		return c.call(ctx, "PATCH", path+"/"+rs.ID+"/rules/"+own.ID, rule, nil)
	case len(ids) == 0:
		return nil
	case rs.ID != "":
		return c.call(ctx, "POST", path+"/"+rs.ID+"/rules", rule, nil)
	}
	return c.call(ctx, "POST", path, map[string]any{"name": "default", "kind": "zone", "phase": cfPhase, "rules": []cfRule{rule}}, nil)
}

type traffic struct{ Matched, Total, Days int64 }

// traffic cuenta las visitas de los últimos días que la regla habría parado.
func (c *cloudflare) traffic(ctx context.Context, zone string, ids []string, now time.Time) (*traffic, error) {
	var likes []map[string]string
	for _, id := range ids {
		likes = append(likes, map[string]string{"clientRequestPath_like": shapeByID(id).like})
	}
	const query = `query($zone: string, $all: ZoneHttpRequestsAdaptiveGroupsFilter_InputObject, $hit: ZoneHttpRequestsAdaptiveGroupsFilter_InputObject) {
viewer { zones(filter: {zoneTag: $zone}) {
all: httpRequestsAdaptiveGroups(limit: 1, filter: $all) { count }
hit: httpRequestsAdaptiveGroups(limit: 1, filter: $hit) { count } } } }`
	var last error
	for _, days := range []int64{29, 1} {
		filter := func() map[string]any {
			return map[string]any{"datetime_geq": now.UTC().AddDate(0, 0, int(-days)).Format(time.RFC3339), "datetime_leq": now.UTC().Format(time.RFC3339)}
		}
		hit := filter()
		hit["OR"] = likes
		type groups []struct{ Count int64 }
		var out struct {
			Data struct {
				Viewer struct{ Zones []struct{ All, Hit groups } }
			}
			Errors []struct{ Message string }
		}
		last = c.call(ctx, "POST", "/graphql", map[string]any{"query": query, "variables": map[string]any{"zone": zone, "all": filter(), "hit": hit}}, &out)
		if last == nil && (len(out.Errors) > 0 || len(out.Data.Viewer.Zones) == 0) {
			last = fmt.Errorf("sin datos de tráfico")
		}
		if last != nil {
			continue
		}
		t := &traffic{Days: days}
		z := out.Data.Viewer.Zones[0]
		if len(z.All) > 0 {
			t.Total = z.All[0].Count
		}
		if len(z.Hit) > 0 {
			t.Matched = z.Hit[0].Count
		}
		return t, nil
	}
	return nil, last
}

func clip(s string, n int) string {
	r := []rune(strings.Join(strings.Fields(strings.ToValidUTF8(s, "")), " "))
	if len(r) > n {
		return string(r[:n]) + "…"
	}
	return string(r)
}
