package cli

import (
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"time"

	"github.com/spf13/cobra"

	"flock/internal/php"
	"flock/internal/ports"
)

func doctorCAPath(root string) string { return filepath.Join(root, "certs", "ca.crt") }

func doctorShimsOnPath(root, path string) bool {
	bin := filepath.Join(root, "bin")
	for _, dir := range filepath.SplitList(path) {
		if dir != "" && filepath.Clean(dir) == bin {
			return true
		}
	}
	return false
}

// Probe the loopback listener using a local hostname: the web server only issues TLS
// certificates for names under the configured TLD, so an IP-only handshake fails.
func doctorWebResponse(ctx context.Context, port int, tld string) error {
	addr := net.JoinHostPort("127.0.0.1", fmt.Sprint(port))
	transport := &http.Transport{
		TLSClientConfig: &tls.Config{InsecureSkipVerify: true}, // Reachability only; the CA is checked separately.
		DialContext: func(ctx context.Context, network, _ string) (net.Conn, error) {
			return (&net.Dialer{}).DialContext(ctx, network, addr)
		},
	}
	defer transport.CloseIdleConnections()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, fmt.Sprintf("https://doctor.%s:%d/", tld, port), nil)
	if err != nil {
		return err
	}
	response, err := (&http.Client{Transport: transport}).Do(request)
	if err != nil {
		return err
	}
	return response.Body.Close()
}

func newDoctorCommand() *cobra.Command {
	var fix bool

	cmd := &cobra.Command{
		Use:   "doctor",
		Short: "Check system health and diagnose common DevEz issues",
		RunE: func(cmd *cobra.Command, _ []string) error {
			s, err := load()
			if err != nil {
				return err
			}

			cmd.Println("🩺 Running DevEz Environment Diagnostics...")
			cmd.Println()

			allOk := true
			check := func(label string, pass bool, detail string) {
				if pass {
					cmd.Printf("  [✓] %-25s %s\n", label, detail)
				} else {
					allOk = false
					cmd.Printf("  [✗] %-25s %s\n", label, detail)
				}
			}

			// 1. Daemon check
			ctx, cancel := context.WithTimeout(cmd.Context(), 2*time.Second)
			defer cancel()
			st, err := s.client().Status(ctx)
			if err == nil {
				check("DevEz Daemon", true, fmt.Sprintf("Running (pid %d, %s)", st.PID, st.Version))
			} else {
				check("DevEz Daemon", false, "Not responding ("+err.Error()+")")
			}

			// 2. Local DNS check
			dnsAddr := fmt.Sprintf("127.0.0.1:%d", s.cfg.Ports.DNS)
			r := &net.Resolver{
				PreferGo: true,
				Dial: func(ctx context.Context, network, address string) (net.Conn, error) {
					d := net.Dialer{Timeout: time.Second}
					return d.DialContext(ctx, "udp", dnsAddr)
				},
			}
			dnsCtx, dnsCancel := context.WithTimeout(context.Background(), 2*time.Second)
			defer dnsCancel()
			ips, err := r.LookupHost(dnsCtx, "doctor."+s.cfg.TLD)
			if err == nil && len(ips) > 0 {
				check("Local DNS (*."+s.cfg.TLD+")", true, fmt.Sprintf("Resolving correctly via :%d", s.cfg.Ports.DNS))
			} else {
				check("Local DNS (*."+s.cfg.TLD+")", false, fmt.Sprintf("Cannot resolve on :%d", s.cfg.Ports.DNS))
			}

			// 3. Web Ports (HTTP & HTTPS)
			httpPort := s.cfg.Ports.HTTP
			httpsPort := s.cfg.Ports.HTTPS
			check("HTTP Port (:"+fmt.Sprint(httpPort)+")", ports.Free("127.0.0.1", httpPort) || st.HTTPPort == httpPort, "Port available")
			check("HTTPS Port (:"+fmt.Sprint(httpsPort)+")", ports.Free("127.0.0.1", httpsPort) || st.HTTPSPort == httpsPort, "Port available")

			// 4. SSL Root CA
			caCert := doctorCAPath(s.root)
			if _, err := os.Stat(caCert); err == nil {
				check("SSL Root Certificate", true, "Present at "+caCert)
			} else {
				check("SSL Root Certificate", false, "Missing; run `devez install` to generate")
			}

			// 5. PHP Runtimes
			installedPHP, _ := php.Installed(s.root)
			if len(installedPHP) > 0 {
				check("PHP Runtimes", true, fmt.Sprintf("%d installed (%v, default: %s)", len(installedPHP), installedPHP, s.cfg.DefaultPHP))
			} else {
				check("PHP Runtimes", false, "No PHP versions installed yet; run `devez php install <version>`")
			}

			// 6. Web Server Response
			if st.PID != 0 {
				webCtx, webCancel := context.WithTimeout(cmd.Context(), 2*time.Second)
				err := doctorWebResponse(webCtx, httpsPort, s.cfg.TLD)
				webCancel()
				if err == nil {
					check("Web Engine (Caddy)", true, "Responding on HTTPS :"+fmt.Sprint(httpsPort))
				} else {
					check("Web Engine (Caddy)", false, "No response on HTTPS :"+fmt.Sprint(httpsPort)+" ("+err.Error()+")")
				}
			}

			// 7. Shims on PATH
			binDir := filepath.Join(s.root, "bin")
			if doctorShimsOnPath(s.root, os.Getenv("PATH")) {
				check("DevEz Shims PATH", true, "DevEz bin directory configured")
			} else {
				check("DevEz Shims PATH", false, "Missing "+binDir+" from PATH")
			}

			cmd.Println()
			if allOk {
				cmd.Println("🎉 Everything is healthy and ready for development!")
			} else {
				cmd.Println("⚠️  Some diagnostics reported issues.")
				if fix {
					cmd.Println("\nAttempting automatic repairs…")
					if st.PID == 0 {
						cmd.Println("Starting background daemon…")
						_ = restartService()
					}
				} else {
					cmd.Println("Tip: Run `devez doctor --fix` or `devez restart` to resolve common issues.")
				}
			}

			return nil
		},
	}

	cmd.Flags().BoolVar(&fix, "fix", false, "automatically fix common detected problems")
	return cmd
}
