# RakkoDock WebRTC

This backend serves the WebRTC visitor page and exchanges connection details between browsers and a RakkoDock host. The phone or PC authenticates visitors and enforces folder permissions. File operations use the existing ordered `files-v1` WebRTC data channel. The page displays the selected route after connection.

## Updating a deployment

Deploy the contents of this directory together. The changed runtime files are `server.mjs`, `public/index.html`, `public/style.css`, `public/client.js` and `public/logo.png`. Keep `public/download-worker.js` in place for streamed downloads. Keep the site's existing hostname and private environment configuration. Restart the Node service and reload the browser. Existing RakkoDock 0.2.5 apps can use the updated backend.

The Web URL page bundled with the app is independent. Updating this backend only changes the WebRTC page.

## Run locally

1. Use Node.js 24. Run `npm ci --ignore-scripts` and `npm test`.
2. Supply `HOST_API_TOKEN` through the deployment environment. For local testing, copy `.env.example` to `.env` and fill in a private, randomly generated token of at least 24 characters. Run `node --env-file=.env server.mjs`. With environment variables already set, run `npm start`.
3. Open `http://localhost:8080/` for a local check. For a deployment, use HTTPS at the domain root with WebSocket forwarding on `/signal`. Set `PUBLIC_ORIGIN` to the HTTPS origin without a trailing slash. Keep any configured STUN and TURN settings.
4. In RakkoDock, set the WebRTC backend URL and matching publishing token. Start the share. Open the full share link or enter the share ID and access key manually. Then sign in with the username and password set on the device.

The publishing token is for the hosting app. Visitors only need the share details and their device login. Keep tokens, share links and TURN credentials out of Git. See `.env.example` for supported options.

## Visitor controls

The Web URL and WebRTC pages use matching themes, folder cards, search, sorting, previews and file actions. Older hosts report write access only inside a folder. Read-only folders hide upload and editing controls. Sign out ends the file session. Disconnect closes the WebRTC connection.

