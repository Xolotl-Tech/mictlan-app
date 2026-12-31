package main

import (
	"errors"
	"io"
	"io/fs"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"syscall"
	"unicode/utf8"
)

// Archivos del servidor: la app los ve y los descarga, no los cambia. Solo con
// aaPanel, cuya API ya da lo mismo a un teléfono enlazado.

const (
	maxEntries = 2000
	maxView    = 256 << 10
)

type fileEntry struct {
	Name string `json:"name"`
	Dir  bool   `json:"dir"`
	Size int64  `json:"size"`
	Time int64  `json:"time"`
}

var errHidden = errors.New("no se puede leer desde aquí")

// realPath resuelve enlaces. Deja fuera lo que no son archivos de verdad y lo
// propio de Mictlan, donde están su identidad y las cuentas conectadas.
func realPath(p, own string) (string, error) {
	if !filepath.IsAbs(p) || strings.ContainsRune(p, 0) {
		return "", errHidden
	}
	p, err := filepath.EvalSymlinks(filepath.Clean(p))
	if err != nil {
		return "", err
	}
	if real, err := filepath.EvalSymlinks(own); err == nil {
		own = real
	}
	for _, no := range []string{"/proc", "/sys", "/dev", own} {
		if p == no || strings.HasPrefix(p, no+"/") {
			return "", errHidden
		}
	}
	return p, nil
}

func listFiles(dir string) (list []fileEntry, more bool, err error) {
	// O_DIRECTORY: abrir una tubería se quedaría esperando.
	f, err := os.OpenFile(dir, os.O_RDONLY|syscall.O_DIRECTORY, 0)
	if errors.Is(err, syscall.ENOTDIR) {
		err = errHidden
	}
	if err != nil {
		return nil, false, err
	}
	defer f.Close()
	names, err := f.ReadDir(maxEntries + 1)
	if err != nil && !errors.Is(err, io.EOF) {
		return nil, false, err
	}
	if more = len(names) > maxEntries; more {
		names = names[:maxEntries]
	}
	list = []fileEntry{}
	for _, n := range names {
		// Stat sigue los enlaces: así se sabe si llevan a una carpeta.
		st, err := os.Stat(filepath.Join(dir, n.Name()))
		if err != nil || !st.IsDir() && !st.Mode().IsRegular() {
			continue
		}
		e := fileEntry{Name: n.Name(), Dir: st.IsDir(), Time: st.ModTime().Unix()}
		if !e.Dir {
			e.Size = st.Size()
		}
		list = append(list, e)
	}
	slices.SortFunc(list, func(a, b fileEntry) int {
		if a.Dir != b.Dir {
			if a.Dir {
				return -1
			}
			return 1
		}
		return strings.Compare(strings.ToLower(a.Name), strings.ToLower(b.Name))
	})
	return list, more, nil
}

func openRegular(p string) (*os.File, fs.FileInfo, error) {
	f, err := os.OpenFile(p, os.O_RDONLY|syscall.O_NONBLOCK, 0)
	if err != nil {
		return nil, nil, err
	}
	st, err := f.Stat()
	if err == nil && !st.Mode().IsRegular() {
		err = errHidden
	}
	if err != nil {
		f.Close()
		return nil, nil, err
	}
	return f, st, nil
}

// asText devuelve el texto, o falso si es un archivo binario.
func asText(data []byte, whole bool) (string, bool) {
	if !whole { // pudo quedar a medio carácter
		for range utf8.UTFMax - 1 {
			if r, n := utf8.DecodeLastRune(data); r != utf8.RuneError || n != 1 {
				break
			}
			data = data[:len(data)-1]
		}
	}
	if slices.Contains(data, 0) {
		return "", false
	}
	return strings.ToValidUTF8(string(data), "�"), true
}

func filesHandler(own string) http.Handler {
	mux := http.NewServeMux()
	fail := func(w http.ResponseWriter, err error) {
		switch {
		case errors.Is(err, fs.ErrNotExist):
			jsonError(w, http.StatusNotFound, "Eso ya no existe en el servidor.")
		case errors.Is(err, errHidden):
			jsonError(w, http.StatusForbidden, "Eso no se puede abrir desde la app.")
		default:
			log.Printf("archivos: %v", err)
			jsonError(w, http.StatusBadGateway, "El servidor no pudo leerlo.")
		}
	}
	mux.HandleFunc("GET /_mictlan/files/{$}", func(w http.ResponseWriter, r *http.Request) {
		p, err := realPath(r.FormValue("path"), own)
		if err != nil {
			fail(w, err)
			return
		}
		list, more, err := listFiles(p)
		if err != nil {
			fail(w, err)
			return
		}
		jsonReply(w, http.StatusOK, map[string]any{"path": p, "entries": list, "more": more})
	})
	mux.HandleFunc("GET /_mictlan/files/view", func(w http.ResponseWriter, r *http.Request) {
		p, err := realPath(r.FormValue("path"), own)
		if err != nil {
			fail(w, err)
			return
		}
		f, st, err := openRegular(p)
		if err != nil {
			fail(w, err)
			return
		}
		defer f.Close()
		data, err := io.ReadAll(io.LimitReader(f, maxView))
		if err != nil {
			fail(w, err)
			return
		}
		text, ok := asText(data, st.Size() <= maxView)
		jsonReply(w, http.StatusOK, map[string]any{"text": text, "binary": !ok, "size": st.Size(), "cut": st.Size() > maxView})
	})
	mux.HandleFunc("GET /_mictlan/files/download", func(w http.ResponseWriter, r *http.Request) {
		p, err := realPath(r.FormValue("path"), own)
		if err != nil {
			fail(w, err)
			return
		}
		f, st, err := openRegular(p)
		if err != nil {
			fail(w, err)
			return
		}
		defer f.Close()
		w.Header().Set("Content-Type", "application/octet-stream")
		http.ServeContent(w, r, "", st.ModTime(), f)
	})
	return mux
}
