# FTP Server 0.1.1+2

- Uses Device Controller 0.2.38's app layout, blue seed, cards and outlined inputs.
  Removes the custom launcher logo and promotional headings from app and browser.
- Bundles cloudflared 2026.12.2 for public HTTPS browser access on Windows x64 and
  Android ARM32/ARM64. No separate connector installation is required.
- Default public-link mode creates a temporary trycloudflare.com address.
- My domain mode uses a named Cloudflare Tunnel with the user's connector token.
  The token is saved in the existing encrypted settings store.
- A public address appears only after a registered connector and a successful
  instance-ID route check. It is never replaced with localhost on failure.
- Multiple connectors, reconnects, cancellations, timeouts and shutdown are
  managed. Windows uses a kill-on-close Job Object for the helper. Android
  packages its executable in the extracted native library directory and supplies
  active-network DNS and system certificate roots.
- Local FTP and browser access remain available. Native FTP is not transported
  through the HTTP tunnel. Direct-domain configuration is retained.
- Browser uploads use 8 MiB chunks with checked offsets, including empty files.

Validation: 84 independent FTP/HTTP checks, 25 tunnel lifecycle checks, 10 Flutter
tests, seven domain checks, JavaScript syntax and native compilation. The public
edge could not be contacted from the build environment (network unreachable), so
no live public-tunnel success is claimed. Physical Android/Windows tests remain.
