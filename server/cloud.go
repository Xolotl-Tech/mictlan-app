package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"path"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// cloud guarda archivos en Pixqui Cloud, o en otro Nextcloud, por WebDAV.
type cloud struct {
	base  string // https://app.pixqui.cloud
	login string
	pass  string // contraseña de aplicación
	user  string // el id con que guarda sus carpetas; puede no ser login
	hc    *http.Client
	chunk int64
	retry time.Duration
}

var (
	errCloudLogin = errors.New("no aceptó el usuario o la contraseña de aplicación")
	errCloudFull  = errors.New("no queda espacio")
	errCloudMint  = errors.New("no dejó crear una contraseña de aplicación")
	errCloudGone  = errors.New("el archivo ya no está en la nube")
)

const cloudChunk = 16 << 20 // Nextcloud pide 5 MB o más; Cloudflare, menos de 100

func newCloud(base, login, pass, user string) *cloud {
	return &cloud{base: base, login: login, pass: pass, user: user, chunk: cloudChunk, retry: 5 * time.Second,
		hc: &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error {
			// La contraseña no debe seguir a otro sitio.
			return http.ErrUseLastResponse
		}}}
}

// cleanCloudURL acepta lo que se copia del navegador y deja solo la raíz.
func cleanCloudURL(s string) (string, error) {
	s = strings.TrimSpace(s)
	if !strings.Contains(s, "://") {
		s = "https://" + s
	}
	u, err := url.Parse(s)
	if err != nil || u.Scheme != "https" || u.Host == "" || u.User != nil {
		return "", errors.New("la dirección debe empezar con https://")
	}
	p := u.Path
	for _, cut := range []string{"/index.php", "/remote.php", "/apps/", "/login", "/settings/", "/s/"} {
		if i := strings.Index(p, cut); i >= 0 {
			p = p[:i]
		}
	}
	return "https://" + u.Host + strings.TrimRight(p, "/"), nil
}

// davPath escapa cada parte: los nombres vienen de los respaldos.
func (c *cloud) davPath(kind string, parts ...string) string {
	all := append([]string{c.user}, parts...)
	for i, p := range all {
		all[i] = url.PathEscape(p)
	}
	return c.base + "/remote.php/dav/" + kind + "/" + strings.Join(all, "/")
}

func (c *cloud) file(name string) string { return c.davPath("files", strings.Split(name, "/")...) }

func (c *cloud) do(ctx context.Context, method, to string, body io.Reader, size int64, h map[string]string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, method, to, body)
	if err != nil {
		return nil, err
	}
	if body != nil {
		req.ContentLength = size
	}
	req.SetBasicAuth(c.login, c.pass)
	req.Header.Set("User-Agent", "Mictlan/"+version)
	req.Header.Set("OCS-APIRequest", "true")
	for k, v := range h {
		req.Header.Set(k, v)
	}
	res, err := c.hc.Do(req)
	if err != nil {
		// El error de Go trae la dirección completa, con el nombre del archivo.
		var u *url.Error
		if errors.As(err, &u) {
			err = u.Err
		}
		return nil, err
	}
	switch res.StatusCode {
	case http.StatusUnauthorized, http.StatusForbidden:
		err = errCloudLogin
	case http.StatusInsufficientStorage:
		err = errCloudFull
	case http.StatusNotFound:
		err = errCloudGone
	default:
		if res.StatusCode >= 200 && res.StatusCode < 300 {
			return res, nil
		}
		err = cloudStatus(res.StatusCode)
	}
	drain(res)
	return nil, err
}

type cloudStatus int

func (s cloudStatus) Error() string {
	return fmt.Sprintf("la nube respondió con el código %d", int(s))
}

func drain(res *http.Response) {
	_, _ = io.Copy(io.Discard, io.LimitReader(res.Body, 64<<10))
	res.Body.Close()
}

// account comprueba el acceso y dice cuánto espacio hay. total es 0 si no hay
// un límite.
func (c *cloud) account(ctx context.Context) (user string, used, total int64, err error) {
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	res, err := c.do(ctx, "GET", c.base+"/ocs/v2.php/cloud/user?format=json", nil, 0, nil)
	if err != nil {
		return "", 0, 0, err
	}
	defer res.Body.Close()
	var out struct {
		OCS struct {
			Data struct {
				ID    string
				Quota struct {
					// Según la versión llegan como número o como texto.
					Used, Free, Quota json.RawMessage
				}
			}
		}
	}
	if json.NewDecoder(io.LimitReader(res.Body, 1<<20)).Decode(&out) != nil || out.OCS.Data.ID == "" {
		return "", 0, 0, errors.New("esa dirección no es un Nextcloud")
	}
	num := func(r json.RawMessage) int64 {
		f, _ := strconv.ParseFloat(strings.Trim(string(r), `"`), 64)
		return int64(f)
	}
	q := out.OCS.Data.Quota
	used = num(q.Used)
	if limit := num(q.Quota); limit > 0 { // negativo: sin límite
		total = limit
	}
	return out.OCS.Data.ID, used, total, nil
}

// Las contraseñas de aplicación que crea Nextcloud: a mano, o para una app.
var appPassword = regexp.MustCompile(`^([A-Za-z0-9]{5}(-[A-Za-z0-9]{5}){4}|[A-Za-z0-9]{72})$`)

// exchange cambia la contraseña de la cuenta por una de aplicación, que solo
// sirve para Mictlan y se puede quitar en la nube. user es el id de la cuenta. made dice si la creó, o si
// lo que había ya era una. La de la cuenta no debe guardarse nunca.
func (c *cloud) exchange(ctx context.Context, user string) (made bool, err error) {
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, "GET", c.base+"/ocs/v2.php/core/getapppassword?format=json", nil)
	if err != nil {
		return false, err
	}
	req.SetBasicAuth(c.login, c.pass)
	req.Header.Set("User-Agent", "Mictlan") // con este nombre sale en la nube
	req.Header.Set("OCS-APIRequest", "true")
	res, err := c.hc.Do(req)
	if err != nil {
		return false, err
	}
	defer drain(res)
	switch {
	case res.StatusCode == http.StatusUnauthorized:
		return false, errCloudLogin
	case res.StatusCode == http.StatusForbidden && appPassword.MatchString(c.pass):
		return false, nil // con una de aplicación no se puede pedir otra
	case res.StatusCode == http.StatusForbidden:
		return false, errCloudMint
	case res.StatusCode != http.StatusOK:
		return false, cloudStatus(res.StatusCode)
	}
	var out struct {
		OCS struct{ Data struct{ AppPassword string } }
	}
	if json.NewDecoder(io.LimitReader(res.Body, 64<<10)).Decode(&out) != nil || out.OCS.Data.AppPassword == "" {
		return false, errors.New("esa dirección no es un Nextcloud")
	}
	c.pass = out.OCS.Data.AppPassword
	if _, _, _, err = c.account(ctx); errors.Is(err, errCloudLogin) && user != c.login {
		// Quien entró con su correo recibe una que solo sirve con el id.
		c.login = user
		_, _, _, err = c.account(ctx)
	}
	if err != nil {
		return true, errCloudMint
	}
	return true, nil
}

// revoke borra en la nube la contraseña de aplicación con que entra.
func (c *cloud) revoke(ctx context.Context) {
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	res, err := c.do(ctx, "DELETE", c.base+"/ocs/v2.php/core/apppassword?format=json", nil, 0, nil)
	if err != nil {
		log.Printf("nube: no se borró la contraseña de aplicación: %v", err)
		return
	}
	drain(res)
}

func (c *cloud) mkdirs(ctx context.Context, dir string) error {
	done := ""
	for p := range strings.SplitSeq(dir, "/") {
		done = path.Join(done, p)
		res, err := c.do(ctx, "MKCOL", c.file(done), nil, 0, nil)
		if errors.Is(err, cloudStatus(http.StatusMethodNotAllowed)) {
			continue // ya existe
		}
		if err != nil {
			return err
		}
		drain(res)
	}
	return nil
}

// put sube total bytes de r. Va por partes, para que un corte no obligue a
// empezar de nuevo.
func (c *cloud) put(ctx context.Context, name string, r io.Reader, total int64, progress func(int64)) error {
	if err := c.mkdirs(ctx, path.Dir(name)); err != nil {
		return err
	}
	dest := c.file(name)
	size := max(c.chunk, (total+9999)/10000) // Nextcloud admite 10 000 partes
	buf := make([]byte, min(size, total))
	send := func(method, to string, body []byte, h map[string]string) error {
		wait := c.retry
		for try := 1; ; try++ {
			var rd io.Reader
			if body != nil {
				rd = bytes.NewReader(body)
			}
			// Juntar las partes de un archivo grande también tarda.
			once, cancel := context.WithTimeout(ctx, 15*time.Minute)
			res, err := c.do(once, method, to, rd, int64(len(body)), h)
			if err == nil {
				drain(res)
				cancel()
				return nil
			}
			cancel()
			if try == 4 || ctx.Err() != nil || errors.Is(err, errCloudLogin) || errors.Is(err, errCloudFull) || errors.Is(err, errCloudGone) {
				return err
			}
			select {
			case <-ctx.Done():
				return ctx.Err()
			case <-time.After(wait):
			}
			wait *= 3
		}
	}
	if total <= size {
		if _, err := io.ReadFull(r, buf); err != nil {
			return err
		}
		if err := send("PUT", dest, buf, nil); err != nil {
			return err
		}
		progress(total)
		return c.verify(ctx, dest, total)
	}

	folder := "mictlan-" + randomToken(12)
	h := map[string]string{"Destination": dest, "OC-Total-Length": strconv.FormatInt(total, 10)}
	if err := send("MKCOL", c.davPath("uploads", folder), nil, h); err != nil {
		return err
	}
	err := func() error {
		sent := int64(0)
		for part := 1; sent < total; part++ {
			b := buf[:min(size, total-sent)]
			if _, err := io.ReadFull(r, b); err != nil {
				return err
			}
			if err := send("PUT", c.davPath("uploads", folder, fmt.Sprintf("%05d", part)), b, h); err != nil {
				return err
			}
			sent += int64(len(b))
			progress(sent)
		}
		return send("MOVE", c.davPath("uploads", folder, ".file"), nil, h)
	}()
	if err != nil {
		// Las partes ocupan espacio hasta que se borran.
		clean, cancel := context.WithTimeout(context.WithoutCancel(ctx), 30*time.Second)
		defer cancel()
		if res, e := c.do(clean, "DELETE", c.davPath("uploads", folder), nil, 0, nil); e == nil {
			drain(res)
		}
		// Si se cortó justo al terminar, puede estar completo.
		if ctx.Err() != nil || c.verify(ctx, dest, total) != nil {
			return err
		}
		return nil
	}
	return c.verify(ctx, dest, total)
}

// verify comprueba que lo que quedó en la nube mide lo que se mandó.
func (c *cloud) verify(ctx context.Context, dest string, total int64) error {
	ctx, cancel := context.WithTimeout(ctx, time.Minute)
	defer cancel()
	res, err := c.do(ctx, "HEAD", dest, nil, 0, nil)
	if err != nil {
		return err
	}
	res.Body.Close()
	if res.ContentLength != total {
		return errors.New("la copia llegó incompleta")
	}
	return nil
}

func (c *cloud) get(ctx context.Context, name string) (io.ReadCloser, error) {
	res, err := c.do(ctx, "GET", c.file(name), nil, 0, nil)
	if err != nil {
		return nil, err
	}
	return res.Body, nil
}

func (c *cloud) remove(ctx context.Context, name string) error {
	ctx, cancel := context.WithTimeout(ctx, time.Minute)
	defer cancel()
	res, err := c.do(ctx, "DELETE", c.file(name), nil, 0, nil)
	if errors.Is(err, errCloudGone) {
		return nil
	}
	if err == nil {
		drain(res)
	}
	return err
}
