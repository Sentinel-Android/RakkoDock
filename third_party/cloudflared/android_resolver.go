//go:build android

// Android integration for the FTP Server app. Upstream cloudflared 2026.12.2.
// Android has no /etc/resolv.conf. Use the active network's DNS addresses supplied
// by the Android host, with an explicit Cloudflare resolver fallback.
package main

import (
	"context"
	"fmt"
	"net"
	"os"
	"strings"
	"time"
)

func init() {
	servers := []string{}
	for _, value := range strings.Split(os.Getenv("FTP_TUNNEL_DNS"), ",") {
		host, port, err := net.SplitHostPort(value)
		if err == nil && port == "53" && net.ParseIP(strings.Split(host, "%")[0]) != nil {
			servers = append(servers, value)
		}
	}
	servers = append(servers, "1.1.1.1:53", "1.0.0.1:53")
	// Preserve the resolver object: upstream captures its bound methods while
	// initializing edge discovery before main's init functions execute.
	net.DefaultResolver.PreferGo = true
	net.DefaultResolver.Dial = func(ctx context.Context, network, _ string) (net.Conn, error) {
		var last error
		for _, server := range servers {
			attempt, cancel := context.WithTimeout(ctx, 3*time.Second)
			connection, err := (&net.Dialer{}).DialContext(attempt, network, server)
			cancel()
			if err == nil {
				return connection, nil
			}
			last = err
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
		}
		return nil, fmt.Errorf("Android DNS connection failed: %w", last)
	}
}
