package main

import (
	"context"
	"encoding/json"
	"errors"
	"runtime/debug"
	"sync"
	"time"

	"github.com/metacubex/mihomo/common/utils"
	configpkg "github.com/metacubex/mihomo/config"
	core "github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/executor"
	"github.com/metacubex/mihomo/listener/sing_tun"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/tunnel/statistic"
	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter/certificate"
	"github.com/sagernet/sing-box/adapter/endpoint"
	"github.com/sagernet/sing-box/adapter/inbound"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/adapter/service"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport/local"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/naive"
	"github.com/sagernet/sing-box/protocol/socks"
)

var guard sync.Mutex
var listener *sing_tun.Listener
var transport *box.Box

func startEngine(config, naiveJSON, directory string, openDevice func() (int, error)) int {
	guard.Lock()
	defer guard.Unlock()
	if listener != nil {
		return 1
	}
	cfg, stage := prepareEngine(config, naiveJSON, directory)
	if stage != 0 {
		return stage
	}
	opts := cfg.General.Tun
	cfg.General.Tun.Enable = false
	fd, err := openDevice()
	if err != nil {
		closeTransport()
		return 4
	}
	executor.ApplyConfig(cfg, true)
	opts.FileDescriptor = fd
	listener, err = sing_tun.New(opts, tunnel.Tunnel)
	if err != nil {
		stop()
		return 5
	}
	return 0
}

func prepareEngine(config, naiveJSON, directory string) (*configpkg.Config, int) {
	debug.SetMemoryLimit(32 << 20)
	core.SetHomeDir(directory)
	cfg, err := executor.ParseWithBytes([]byte(config))
	if err != nil {
		return nil, 2
	}
	if raw := naiveJSON; raw != "" {
		in, out := inbound.NewRegistry(), outbound.NewRegistry()
		socks.RegisterInbound(in)
		naive.RegisterOutbound(out)
		resolvers := dns.NewTransportRegistry()
		local.RegisterTransport(resolvers)
		ctx := box.Context(context.Background(), in, out, endpoint.NewRegistry(), resolvers, service.NewRegistry(), certificate.NewRegistry())
		var options option.Options
		if err := options.UnmarshalJSONContext(ctx, []byte(raw)); err != nil {
			return nil, 3
		}
		transport, err = box.New(box.Options{Options: options, Context: ctx})
		if err != nil {
			return nil, 3
		}
		if err := transport.Start(); err != nil {
			transport.Close()
			transport = nil
			return nil, 3
		}
	}
	return cfg, 0
}

// Preserve all transport options and TLS names while updating the physical endpoint.
func withEndpoint(raw, section, ip string) (string, error) {
	return withEntryValue(raw, section, "server", ip)
}

func withEntryValue(raw, section, key string, value any) (string, error) {
	var config map[string]json.RawMessage
	if err := json.Unmarshal([]byte(raw), &config); err != nil {
		return "", err
	}
	var entries []map[string]json.RawMessage
	if json.Unmarshal(config[section], &entries) != nil || len(entries) != 1 || entries[0][key] == nil {
		return "", errors.New("invalid endpoint")
	}
	encoded, err := json.Marshal(value)
	if err != nil {
		return "", err
	}
	entries[0][key] = encoded
	config[section], _ = json.Marshal(entries)
	output, err := json.Marshal(config)
	return string(output), err
}

func stop() {
	if listener != nil {
		listener.Close()
		listener = nil
	}
	statistic.DefaultManager.Range(func(c statistic.Tracker) bool { c.Close(); return true })
	executor.Shutdown()
	closeTransport()
}

func closeTransport() {
	if transport != nil {
		transport.Close()
		transport = nil
	}
}

func stopEngine() { guard.Lock(); defer guard.Unlock(); stop() }

func measureDelay() int {
	guard.Lock()
	defer guard.Unlock()
	if listener == nil {
		return -1
	}
	proxy := tunnel.Proxies()["Relink"]
	if proxy == nil {
		return -1
	}
	return checkInternet(proxy)
}

func checkInternet(proxy core.Proxy) int {
	return probeTargets(proxy, []string{"https://connectivitycheck.gstatic.com/generate_204", "https://cp.cloudflare.com/generate_204"})
}

func probeTargets(proxy core.Proxy, urls []string) int {
	expected, _ := utils.NewUnsignedRanges[uint16]("204")
	for _, url := range urls {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		delay, err := proxy.URLTest(ctx, url, expected)
		cancel()
		if err == nil && proxy.AliveForTestUrl(url) {
			return int(delay)
		}
	}
	return -1
}
