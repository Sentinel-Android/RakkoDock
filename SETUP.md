# RakkoDock 0.2.3

All addresses and credentials are operator/user configuration. The application
contains no default backend domain, STUN server, TURN server or user domain.
The optional temporary Cloudflare mode uses Cloudflare's own connector service.
The old Cloudflare custom-domain/token mode has been removed.

## Application

The main screen contains server controls, editable username/password, selected
locations and the connection mode. Mode-specific configuration appears beneath
the selected mode. The top settings button contains appearance and licences only.
There are no Server/Settings tabs. Appearance offers System, Light and Dark; System
follows the device theme and each choice is saved. Android’s navigation area uses
the active theme, with dark buttons in Light and light buttons in Dark. Switches respond at the control
without highlighting the whole row. The phone’s Back button returns from Settings
to the main screen; licences close back to Settings first. Mode buttons retain their icons without a
selection checkmark.

Local adapters are labelled. Physical Wi-Fi/Ethernet adapters are preferred over
VMware, VPN and other virtual adapters. You can explicitly choose another adapter.
If DHCP changes your address, refresh the adapter list and copy the current URL.

Local FTP and HTTP browser access continue to run while an Internet mode is used.
Windows must permit inbound connections for the application on the network profile
being used. The installer does not silently change firewall or router settings.

## Router mode

Choose Automatic UPnP or Manual forwarding. Automatic mode discovers an IPv4 UPnP
IGD router on the selected adapter, reads its external address, then maps the
external browser port to the local browser/HTTPS port. FTP forwarding is optional
and includes the control port and TCP 50000–50031. Existing rules are checked;
a conflicting rule is not overwritten. Rules created by this run are renewed and
removed on stop when the router remains available. Permanent-only routers are
supported; abrupt process/network failure can leave a permanent rule behind.

A router behind another router or carrier NAT can still be unreachable from the
Internet. The UI distinguishes a configured mapping from verified external access.
The route check proves that this device can reach its instance through the given
URL; an outside-network test is still needed, especially with NAT loopback.

Your domain must resolve to the public address. Use A/AAAA records, or a CNAME to
a hostname that resolves there. A DNS record does not configure port forwarding.
This automatic router implementation is IPv4; it does not configure IPv6 firewall
rules or your DNS provider. Include a nonstandard external port in the public URL.

For HTTPS directly in this app, enable HTTPS and provide a PEM certificate chain
and an unencrypted PEM private key for your hostname. These are stored with the
same encrypted device settings as passwords. The app serves TLS on the chosen
local HTTPS port. Certificate issuance/renewal is the operator's responsibility.
Alternatively choose manual routing and use your own HTTPS reverse proxy. The
provided Caddyfile reads PUBLIC_HOST and LOCAL_ORIGIN from your environment.
Domains that require HTTPS need a valid HTTPS route; HTTP forwarding alone is
insufficient. The app does not obtain certificates or change DNS automatically.

Native FTP remains unencrypted FTP; the browser's WebRTC or HTTPS transport is
the encrypted option. Ordinary FTP clients do not speak the WebRTC file protocol.

## WebRTC mode and your own backend

1. Deploy the contents of backend/ as its own Node.js application. Run npm ci,
   set a random HOST_API_TOKEN of at least 24 characters, then npm start.
2. Expose the backend over HTTPS and configure its hostname. PUBLIC_ORIGIN is the
   HTTPS origin without a trailing slash. No hostname is preset.
3. Configure ICE_SERVERS_JSON, or TURN_URLS and TURN_SHARED_SECRET for your relay.
   The latter generates temporary coturn REST credentials for each joining peer.
4. Enter the backend URL and host API key in the application's WebRTC mode.
   STUN/TURN settings may be supplied by the backend or overridden in the app.
5. Start the server and copy its WebRTC share link. Open it in another browser,
   then sign in with the username/password from the main screen.

The native app embeds the host engine using Android System WebView or Windows
Microsoft Edge WebView2 Runtime. A supported, updated system web engine is needed;
Windows reports a clear error when WebView2 Runtime is missing. No browser tab
has to remain open on the hosting device. Actual background behaviour and vendor
battery restrictions require testing on the target phone.

Files use an ordered WebRTC data channel with 16 KiB transfer chunks and bounded
pending requests. Only selected storage locations are visible; device-side login,
read-only checks and path validation apply independently of the backend. The
backend exchanges room and ICE messages; it does not receive the file payload.
The share URL carries a separate access capability in its fragment. Someone with
that link must still know the file username/password. Stop the server to revoke
all current sessions. A new automatically generated share ID is used each start.

The browser shows the actual selected candidate route: Direct connection or TURN
relay. The server app also reports this route. Relay-only can be enabled to test
TURN. No TURN configuration means no guaranteed Internet fallback.

Downloads stream through a service worker to the browser's download manager.
On a browser without service-worker support, a memory-buffered fallback is
limited to 128 MiB. File access remains dependent on both devices staying online.

## Heroku

The backend is suitable for Heroku's HTTPS/WebSocket web process. Use backend/
as the deployment root, its Procfile and package-lock.json. Start exactly ONE web
dyno: this implementation keeps live rooms in memory. Scaling requires a shared
room registry/message broker before using multiple dynos. WebSocket pings keep
connections active; dyno restarts disconnect sessions and hosts reconnect.

Add the hostname you own in the Heroku application's domain configuration, then
create the DNS record using the exact DNS target Heroku returns. Set PUBLIC_ORIGIN
to that HTTPS origin and enable/check Heroku certificate management. User domains
are supported; neither the app nor this repository presets one.

Heroku's standard ingress routes HTTP/WebSockets, not arbitrary public TCP/UDP.
It is not suitable for hosting the coturn relay itself, even if TURN uses TCP/TLS.
Run the relay on a public VM or server with the required network ports instead.

## Own TURN relay

Use deployment/ on a public Linux host. Fill its .env.example values in your own
environment and run python3 render_turn.py. Keep TURN_SHARED_SECRET identical in
coturn and the signaling backend. Run docker compose up -d. This template uses
host networking and must be adapted if your host itself is behind NAT.

Permit 3478 UDP/TCP and the configured UDP relay range 49160–49260. If TLS is
configured, permit 5349 TCP and mount its certificate/key into /certs. DNS for a
TURN hostname must resolve to this server and support the selected transport;
a normal HTTP proxy/CDN is not a TURN endpoint. TURN realm and server hostname
are supplied by the operator. The template rejects private/loopback peer targets
and requires authenticated allocations. Review quotas for your actual workload.

Official references checked for this release:
- https://devcenter.heroku.com/articles/networking
- https://devcenter.heroku.com/articles/websockets
- https://devcenter.heroku.com/articles/custom-domains
- https://devcenter.heroku.com/articles/automated-certificate-management
- https://webrtc.org/getting-started/turn-server
- https://github.com/coturn/coturn
