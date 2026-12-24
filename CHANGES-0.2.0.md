# 0.2.0+4

- Main screen: server controls, editable file credentials, selected storage,
  connection modes and their own configuration fields.
- Removed Server/Settings tabs. The top settings button contains dark mode and
  licences only. Added a responsive two-column desktop layout.
- Named adapter selection, with physical Wi-Fi/Ethernet preferred over virtual
  VMware/VPN adapters. Manual selection remains available.
- Removed Cloudflare custom-domain/token mode; temporary public links remain.
- Added router mode with automatic IPv4 UPnP or manual forwarding, optional FTP
  mappings, user-configured domain/URL and HTTPS certificate/key support.
- Added an embedded WebRTC file host using the system web engine, device-side
  authentication/permissions and a configurable backend/ICE setup.
- Added a Node.js signaling/browser-client backend and coturn configuration
  template. No deployment domains or backend/STUN/TURN URLs are preset.
- File browsing, upload/download, rename, delete and folder creation over WebRTC
  data channels. Large listings are paginated; transfers use bounded chunks.
- See BUILDING.md and validation/RESULT.json for the exact validation limits.
