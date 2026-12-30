package main

import (
	"bytes"
	"cmp"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"time"
)

// Channels son las cuentas del usuario en cada servicio. Se guardan solo en
// el servidor, en un archivo que solo lee root, y nunca se escriben en el
// registro ni se devuelven completas a la app.
type Channels struct {
	Telegram Telegram `json:"telegram"`
	WhatsApp WhatsApp `json:"whatsapp"`
	Slack    Slack    `json:"slack"`
}

type Telegram struct {
	On    bool   `json:"on"`
	Token string `json:"token"`
	Chat  string `json:"chat"`
}

// WhatsApp usa la API de Meta (Cloud API). Un aviso lo inicia el negocio, y para
// eso WhatsApp exige una plantilla aprobada, con tres variables: servidor, aviso
// y hora. La que se espera está en el README.
type WhatsApp struct {
	On       bool   `json:"on"`
	Token    string `json:"token"`
	PhoneID  string `json:"phoneId"` // identificador del número que envía
	To       string `json:"to"`
	Template string `json:"template"`
	Language string `json:"language"`
}

type Slack struct {
	On  bool   `json:"on"`
	URL string `json:"url"`
}

var (
	reTelegram = regexp.MustCompile(`^\d{5,15}:[\w-]{30,60}$`)
	reChat     = regexp.MustCompile(`^(-?\d{3,20}|@\w{4,40})$`)
	reToken    = regexp.MustCompile(`^[\w-]{30,600}$`)
	rePhoneID  = regexp.MustCompile(`^\d{8,20}$`)
	rePhone    = regexp.MustCompile(`^\+\d{8,15}$`)
	reTemplate = regexp.MustCompile(`^[a-z0-9_]{1,512}$`)
	reLanguage = regexp.MustCompile(`^[a-z]{2,3}(_[A-Z]{2})?$`)
	reSlack    = regexp.MustCompile(`^https://hooks\.slack\.com/services/[\w/]+$`)
)

// invalid devuelve el canal encendido cuyos datos no tienen la forma correcta.
// Además de avisar pronto, impide usar tezca-link para llamar a otros sitios.
func (c Channels) invalid() string {
	t, w, s := c.Telegram, c.WhatsApp, c.Slack
	switch {
	case t.On && !(reTelegram.MatchString(t.Token) && reChat.MatchString(t.Chat)):
		return "telegram"
	case w.On && !(reToken.MatchString(w.Token) && rePhoneID.MatchString(w.PhoneID) && rePhone.MatchString(w.To) &&
		reTemplate.MatchString(w.Template) && reLanguage.MatchString(w.Language)):
		return "whatsapp"
	case s.On && !reSlack.MatchString(s.URL):
		return "slack"
	}
	return ""
}

const masked = "••••"

// public tapa los secretos: la app enseña que existen, no cuáles son.
func (c Channels) public() Channels {
	hide := func(s *string) {
		if *s != "" {
			*s = masked
		}
	}
	hide(&c.Telegram.Token)
	hide(&c.WhatsApp.Token)
	hide(&c.Slack.URL)
	return c
}

// merge recupera los secretos que la app devolvió tapados, sin cambiar.
func (c Channels) merge(old Channels) Channels {
	keep := func(s *string, old string) {
		*s = strings.TrimSpace(*s)
		if *s == masked {
			*s = old
		}
	}
	keep(&c.Telegram.Token, old.Telegram.Token)
	keep(&c.WhatsApp.Token, old.WhatsApp.Token)
	keep(&c.Slack.URL, old.Slack.URL)
	return c
}

type Notifier struct {
	mu     sync.Mutex
	path   string
	c      Channels
	host   string
	queue  chan Alert
	client *http.Client
	// Direcciones de los servicios; las pruebas las sustituyen.
	telegramAPI, metaAPI string
	retry                time.Duration
}

func OpenNotifier(dir string) (*Notifier, error) {
	host, _ := os.Hostname()
	n := &Notifier{
		path: filepath.Join(dir, "channels.json"), host: host, queue: make(chan Alert, 50),
		client:      &http.Client{Timeout: 15 * time.Second},
		telegramAPI: "https://api.telegram.org", metaAPI: "https://graph.facebook.com/v25.0",
		retry: 15 * time.Second,
	}
	data, err := os.ReadFile(n.path)
	if errors.Is(err, os.ErrNotExist) {
		return n, nil
	}
	if err == nil {
		err = json.Unmarshal(data, &n.c)
	}
	return n, err
}

func (n *Notifier) Channels() Channels {
	n.mu.Lock()
	defer n.mu.Unlock()
	return n.c
}

func (n *Notifier) Set(c Channels) error {
	data, err := json.Marshal(c)
	if err != nil {
		return err
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	if err := writeAtomic(n.path, data); err != nil {
		return err
	}
	n.c = c
	return nil
}

// Notify no espera: la vigilancia sigue aunque un servicio esté lento.
func (n *Notifier) Notify(al Alert) {
	select {
	case n.queue <- al:
	default:
		log.Printf("alertas: cola de envío llena; queda en el historial")
	}
}

// Run envía en orden. Si no hay internet reintenta, porque el aviso de que
// volvió la red es justo de los que importan.
func (n *Notifier) Run(ctx context.Context) {
	for {
		select {
		case <-ctx.Done():
			return
		case al := <-n.queue:
			for _, send := range n.senders() {
				for try := 1; ; try++ {
					err := send.f(ctx, al)
					var final *rejected
					if err == nil || errors.As(err, &final) || try == 4 || ctx.Err() != nil {
						if err != nil {
							log.Printf("alertas: %s: %v", send.name, err)
						}
						break
					}
					select {
					case <-ctx.Done():
					case <-time.After(n.retry * time.Duration(try)):
					}
				}
			}
		}
	}
}

type sender struct {
	name string
	f    func(context.Context, Alert) error
}

func (n *Notifier) senders() (out []sender) {
	c := n.Channels()
	if c.Telegram.On {
		out = append(out, sender{"telegram", func(ctx context.Context, al Alert) error { return n.telegram(ctx, c.Telegram, al) }})
	}
	if c.WhatsApp.On {
		out = append(out, sender{"whatsapp", func(ctx context.Context, al Alert) error { return n.whatsapp(ctx, c.WhatsApp, al) }})
	}
	if c.Slack.On {
		out = append(out, sender{"slack", func(ctx context.Context, al Alert) error { return n.slack(ctx, c.Slack, al) }})
	}
	return out
}

// Test envía un aviso de prueba por un canal y devuelve el motivo si falla.
func (n *Notifier) Test(ctx context.Context, name string) error {
	for _, s := range n.senders() {
		if s.name == name {
			return s.f(ctx, Alert{Time: time.Now(), Level: info, Title: "Prueba de alertas", Body: "Si lees esto, las alertas llegarán por aquí."})
		}
	}
	return &rejected{"Ese canal está apagado."}
}

// rejected es un no definitivo del servicio: reintentar no cambiaría nada.
type rejected struct{ reason string }

func (r *rejected) Error() string { return r.reason }

var icons = map[string]string{critical: "🔴", warning: "🟠", info: "🔵"}

func (n *Notifier) text(al Alert) string {
	return fmt.Sprintf("%s %s: %s\n%s", icons[al.Level], n.host, al.Title, al.Body)
}

func (n *Notifier) telegram(ctx context.Context, t Telegram, al Alert) error {
	// Sin parse_mode: el texto lleva datos del atacante y no debe dar formato.
	body, _ := json.Marshal(map[string]any{"chat_id": t.Chat, "text": n.text(al)})
	return n.post(ctx, n.telegramAPI+"/bot"+t.Token+"/sendMessage", body, "")
}

func (n *Notifier) slack(ctx context.Context, s Slack, al Alert) error {
	safe := strings.NewReplacer("&", "&amp;", "<", "&lt;", ">", "&gt;").Replace(n.text(al))
	body, _ := json.Marshal(map[string]string{"text": safe})
	return n.post(ctx, s.URL, body, "")
}

func (n *Notifier) whatsapp(ctx context.Context, w WhatsApp, al Alert) error {
	text := func(s string) map[string]string {
		// Meta rechaza saltos de línea dentro de una variable.
		return map[string]string{"type": "text", "text": strings.Join(strings.Fields(s), " ")}
	}
	body, _ := json.Marshal(map[string]any{
		"messaging_product": "whatsapp", "to": w.To, "type": "template",
		"template": map[string]any{
			"name": w.Template, "language": map[string]string{"code": w.Language},
			"components": []any{map[string]any{"type": "body", "parameters": []any{text(n.host), text(al.Title + ". " + strings.TrimSuffix(al.Body, ".")), text(al.Time.Local().Format("02/01 15:04"))}}},
		},
	})
	return n.post(ctx, n.metaAPI+"/"+w.PhoneID+"/messages", body, w.Token)
}

func (n *Notifier) post(ctx context.Context, to string, body []byte, bearer string) error {
	req, err := http.NewRequestWithContext(ctx, "POST", to, bytes.NewReader(body))
	if err != nil {
		return &rejected{"dirección no válida"}
	}
	req.Header.Set("Content-Type", "application/json")
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	res, err := n.client.Do(req)
	if err != nil {
		// El error de net/http incluye la dirección, y ahí va el token.
		var u *url.Error
		if errors.As(err, &u) {
			err = u.Err
		}
		return fmt.Errorf("sin respuesta: %w", err)
	}
	defer res.Body.Close()
	data, _ := io.ReadAll(io.LimitReader(res.Body, 64<<10))
	if res.StatusCode < 300 {
		return nil
	}
	var out struct {
		Description string                   // Telegram
		Error       struct{ Message string } // Meta
	}
	_ = json.Unmarshal(data, &out)
	reason := cmp.Or(out.Description, out.Error.Message, strings.TrimSpace(string(data[:min(len(data), 100)])))
	msg := fmt.Sprintf("El servicio lo rechazó (%d): %s", res.StatusCode, reason)
	if res.StatusCode == http.StatusTooManyRequests || res.StatusCode >= 500 {
		return errors.New(msg)
	}
	return &rejected{msg}
}
