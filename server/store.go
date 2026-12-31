package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io/fs"
	"math/big"
	"os"
	"path/filepath"
	"slices"
	"syscall"
	"time"
)

// Store guarda la identidad del agente y los teléfonos enlazados. Los comandos
// pair y devices son otros procesos: cada operación bloquea y relee el disco.
type Store struct {
	ID   string // huella SHA-256 del certificado; el teléfono la exige
	Cert tls.Certificate
	dir  string
}

type Device struct {
	ID    string    `json:"id"`
	Name  string    `json:"name"`
	Hash  string    `json:"hash"` // del token; el token solo lo tiene el teléfono
	Added time.Time `json:"added"`
	// Llaves públicas para la terminal: la permitida y la que pide permiso.
	Terminal string `json:"terminal,omitempty"`
	Ask      string `json:"ask,omitempty"`
	// La llave también firma con el código del teléfono. Lo declara la app; el
	// servidor no puede comprobarlo.
	TerminalPasscode bool `json:"terminal_passcode,omitempty"`
	AskPasscode      bool `json:"ask_passcode,omitempty"`
}

type stateFile struct {
	Devices []Device `json:"devices"`
	Pairing struct {
		Hash    string    `json:"hash"`
		Expires time.Time `json:"expires"`
	} `json:"pairing"`
}

func OpenStore(dir string) (*Store, error) {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return nil, err
	}
	s := &Store{dir: dir}
	path := filepath.Join(dir, "identity.pem")
	err := s.locked(func() error {
		data, err := os.ReadFile(path)
		if errors.Is(err, fs.ErrNotExist) {
			if data, err = newIdentity(); err == nil {
				err = writeAtomic(path, data)
			}
		}
		if err != nil {
			return err
		}
		s.Cert, err = tls.X509KeyPair(data, data)
		return err
	})
	if err != nil {
		return nil, err
	}
	s.ID = fingerprint(s.Cert.Certificate[0])
	return s, nil
}

func newIdentity() ([]byte, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 120))
	if err != nil {
		return nil, err
	}
	// Sin renovación: la confianza viene de la huella, no de la fecha.
	t := &x509.Certificate{
		SerialNumber: serial,
		Subject:      pkix.Name{CommonName: "mictlan"},
		DNSNames:     []string{"mictlan"},
		NotBefore:    time.Now().Add(-24 * time.Hour),
		NotAfter:     time.Now().AddDate(50, 0, 0),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, t, t, &key.PublicKey, key)
	if err != nil {
		return nil, err
	}
	pk, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		return nil, err
	}
	return append(
		pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}),
		pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: pk})...), nil
}

func hashToken(t string) string {
	h := sha256.Sum256([]byte(t))
	return hex.EncodeToString(h[:])
}

func same(a, b string) bool { return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1 }

func (s *Store) NewPairing(ttl time.Duration) (string, error) {
	code := randomToken(16)
	return code, s.update(func(st *stateFile) error {
		st.Pairing.Hash = hashToken(code)
		st.Pairing.Expires = time.Now().Add(ttl)
		return nil
	})
}

var errBadCode = errors.New("código no válido o vencido")

// Pair canjea un código, una sola vez, por el token permanente del teléfono.
func (s *Store) Pair(code, name string) (token string, err error) {
	err = s.update(func(st *stateFile) error {
		p := st.Pairing
		if p.Hash == "" || time.Now().After(p.Expires) || !same(p.Hash, hashToken(code)) {
			return errBadCode
		}
		st.Pairing.Hash = ""
		token = randomToken(32)
		st.Devices = append(st.Devices, Device{ID: randomToken(6), Name: name, Hash: hashToken(token), Added: time.Now().UTC()})
		return nil
	})
	return token, err
}

func (s *Store) Authorized(token string) bool {
	list, err := s.Devices()
	if err != nil || token == "" {
		return false
	}
	h, ok := hashToken(token), false
	for _, d := range list {
		ok = same(d.Hash, h) || ok
	}
	return ok
}

func (s *Store) Devices() (list []Device, err error) {
	st, err := s.read() // writeAtomic garantiza un archivo completo
	return st.Devices, err
}

func (s *Store) Revoke(id string) error {
	return s.update(func(st *stateFile) error {
		for i, d := range st.Devices {
			if d.ID == id {
				st.Devices = append(st.Devices[:i], st.Devices[i+1:]...)
				return nil
			}
		}
		return errors.New("no hay ningún teléfono con ese id")
	})
}

// Forget quita el teléfono que tiene ese token. Lo pide el mismo teléfono al
// enlazarse de nuevo, para no quedar dos veces en la lista.
func (s *Store) Forget(token string) error {
	h := hashToken(token)
	return s.update(func(st *stateFile) error {
		st.Devices = slices.DeleteFunc(st.Devices, func(d Device) bool { return same(d.Hash, h) })
		return nil
	})
}

func (s *Store) path() string { return filepath.Join(s.dir, "state.json") }

func (s *Store) read() (st stateFile, err error) {
	data, err := os.ReadFile(s.path())
	if errors.Is(err, fs.ErrNotExist) {
		return st, nil
	}
	if err == nil {
		err = json.Unmarshal(data, &st)
	}
	return st, err
}

func (s *Store) update(f func(*stateFile) error) error {
	return s.locked(func() error {
		st, err := s.read()
		if err != nil {
			return err
		}
		if err := f(&st); err != nil {
			return err
		}
		data, err := json.MarshalIndent(st, "", "  ")
		if err != nil {
			return err
		}
		return writeAtomic(s.path(), data)
	})
}

func (s *Store) locked(f func() error) error {
	l, err := os.OpenFile(filepath.Join(s.dir, "lock"), os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return err
	}
	defer l.Close() // también suelta el bloqueo
	if err := syscall.Flock(int(l.Fd()), syscall.LOCK_EX); err != nil {
		return err
	}
	return f()
}

func writeAtomic(path string, data []byte) error {
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}
