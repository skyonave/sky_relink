package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"github.com/metacubex/mihomo/adapter"
	"net"
	"net/http"
	"net/http/httptest"
	"testing"
)

// The target cannot resolve publicly. Only the selected local CONNECT proxy can answer.
func TestProbeUsesProfileAndChecksHTTPStatus(t *testing.T) {
	for _, status := range []int{204, 403} {
		proxyServer := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.Method != "CONNECT" {
				t.Errorf("expected CONNECT, got %s", r.Method)
				return
			}
			conn, rw, err := w.(http.Hijacker).Hijack()
			if err != nil {
				return
			}
			defer conn.Close()
			fmt.Fprint(rw, "HTTP/1.1 200 Connection Established\r\n\r\n")
			rw.Flush()
			req, err := http.ReadRequest(rw.Reader)
			if err != nil {
				return
			}
			if req.URL.Path != "/health" {
				t.Errorf("unexpected probe path %s", req.URL.Path)
			}
			fmt.Fprintf(rw, "HTTP/1.1 %d %s\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", status, http.StatusText(status))
			rw.Flush()
		}))
		port := proxyServer.Listener.Addr().(*net.TCPAddr).Port
		proxy, err := adapter.ParseProxy(map[string]any{"type": "http", "name": "Relink", "server": "127.0.0.1", "port": port})
		if err != nil {
			proxyServer.Close()
			t.Fatal(err)
		}
		delay := probeTargets(proxy, []string{"http://relink-check.invalid/health"})
		proxy.Close()
		proxyServer.Close()
		if (delay >= 0) != (status == 204) {
			t.Fatalf("HTTP %d produced delay %d", status, delay)
		}
	}
}

func TestHandoffPreservesTransportSettings(t *testing.T) {
	for _, section := range []string{"outbounds", "proxies"} {
		raw := "{\"" + section + "\":[{\"server\":\"192.0.2.1\",\"server_name\":\"example.test\",\"port\":443}],\"rules\":[\"MATCH,Relink\"]}"
		updated, err := withEndpoint(raw, section, "2001:db8::1")
		if err != nil {
			t.Fatal(err)
		}
		var data map[string]json.RawMessage
		var entries []struct {
			Server string
			Name   string `json:"server_name"`
			Port   int
		}
		if json.Unmarshal([]byte(updated), &data) != nil || json.Unmarshal(data[section], &entries) != nil || len(entries) != 1 {
			t.Fatal("invalid handoff config")
		}
		if entries[0].Server != "2001:db8::1" || entries[0].Name != "example.test" || entries[0].Port != 443 || string(data["rules"]) != "[\"MATCH,Relink\"]" {
			t.Fatal("lost settings")
		}
	}
}

// Parsing an invalid profile must never touch the system tunnel.
func TestRejectInvalidProfile(t *testing.T) {
	result := startEngine("{", "", t.TempDir(), func() (int, error) {
		t.Fatal("opened device before validating profile")
		return -1, nil
	})
	if result != 2 {
		t.Fatalf("unexpected stage %d", result)
	}
}

func TestMissingSystemTunnel(t *testing.T) {
	const config = `{"mode":"rule","log-level":"silent","tun":{"enable":true,"stack":"gvisor","auto-route":false,"inet4-address":["198.18.0.1/30"]},"proxies":[{"name":"Relink","type":"vless","server":"127.0.0.1","port":443,"uuid":"aaaa1111-1234-4321-8123-001122334455"}],"rules":["MATCH,Relink"]}`
	for i := 0; i < 2; i++ {
		result := startEngine(config, "", t.TempDir(), func() (int, error) { return -1, errors.New("missing test device") })
		if result != 4 || listener != nil || transport != nil {
			t.Fatalf("failed startup left state at stage %d", result)
		}
	}
}
