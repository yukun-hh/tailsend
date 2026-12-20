package core

import (
	"bytes"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestFetchAndDownload(t *testing.T) {
	big := bytes.Repeat([]byte("tailsend"), 300_000) // 2.4 MB
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/latest.json":
			w.Write([]byte(`{"versionCode":2}`))
		case "/app.apk", "/too-big":
			w.Write(big)
		default:
			http.NotFound(w, r)
		}
	}))
	defer srv.Close()

	e, err := NewEngine(t.TempDir(), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()

	if s, err := e.Fetch(srv.URL + "/latest.json"); err != nil || s != `{"versionCode":2}` {
		t.Fatalf("Fetch = %q, %v", s, err)
	}
	if _, err := e.Fetch(srv.URL + "/nope"); err == nil || !strings.Contains(err.Error(), "404") {
		t.Fatalf("404 应该报错，得到 %v", err)
	}
	if _, err := e.Fetch(srv.URL + "/too-big"); err == nil {
		t.Fatal("超过 1 MB 应该报错")
	}

	path := filepath.Join(t.TempDir(), "app.apk")
	f, _ := os.Create(path)
	fd, _ := dupFd(f)
	f.Close()
	if err := e.Download(srv.URL+"/app.apk", fd); err != nil {
		t.Fatal(err)
	}
	if got, _ := os.ReadFile(path); !bytes.Equal(got, big) {
		t.Fatalf("下载的内容不对：%d 字节", len(got))
	}

	f2, _ := os.Create(filepath.Join(t.TempDir(), "x"))
	fd2, _ := dupFd(f2)
	f2.Close()
	if err := e.Download(srv.URL+"/nope", fd2); err == nil {
		t.Fatal("404 应该报错")
	}
}
