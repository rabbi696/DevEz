package cli

import (
	"context"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"testing"
	"time"
)

func TestDoctorFindsInstalledRootCertificate(t *testing.T) {
	root := t.TempDir()
	cert := filepath.Join(root, "certs", "ca.crt")
	if err := os.MkdirAll(filepath.Dir(cert), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(cert, []byte("certificate"), 0o600); err != nil {
		t.Fatal(err)
	}
	if got := doctorCAPath(root); got != cert {
		t.Fatalf("CA path = %q, want %q", got, cert)
	}
}

func TestDoctorProbesHTTPSWithLocalDomainSNI(t *testing.T) {
	var serverName string
	srv := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		serverName = r.TLS.ServerName
		w.WriteHeader(http.StatusNotFound)
	}))
	defer srv.Close()
	_, portText, err := net.SplitHostPort(srv.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	port, err := strconv.Atoi(portText)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	if err := doctorWebResponse(ctx, port, "test"); err != nil {
		t.Fatal(err)
	}
	if serverName != "doctor.test" {
		t.Fatalf("TLS SNI = %q, want doctor.test", serverName)
	}
}

func TestDoctorShimsNeedActualPATHEntry(t *testing.T) {
	root := filepath.Join(t.TempDir(), "DevEz")
	bin := filepath.Join(root, "bin")
	if doctorShimsOnPath(root, "/usr/bin:/bin") {
		t.Fatal("reported shims on PATH when the bin directory is absent")
	}
	if !doctorShimsOnPath(root, "/usr/bin:"+bin+":/bin") {
		t.Fatal("did not find the DevEz bin directory on PATH")
	}
}
