# RakkoDock 0.2.5+9

This build updates the Android and Windows editions of RakkoDock 0.2.4+8. It keeps the Android package, development signer, Windows installer upgrade family, saved settings and connection protocols.

The launcher and title bar use the RakkoDock logo. System, Light and Dark modes use violet accents. On a cold start the app shows the logo and name, then the handwritten aditusan.dev mark. Tap or click to skip. Returning to a running session skips the introduction.

## Web files

Open the Web URL printed by RakkoDock and sign in with the server username and password. The browser follows the visitor’s system theme and has its own light or dark switch. Folder cards display the host’s read-only or read/write setting. Search within a folder, sort by name and use the path above the list to go back. Select a file for details or a small text or image preview. Use Download for the original. Write access enables uploading, creating folders, renaming and deleting. Deletion affects the host device.

The app serves this page in local, tunnel and router modes. The native FTP connection and separately hosted WebRTC client have their own interfaces. The web client needs no external fonts, scripts or images.

## Settings

- Select the logo or website to open https://rakkodock.aditusan.dev/
- GitHub opens https://github.com/Sentinel-Android/RakkoDock
- Downloads lists Google Play and Microsoft Store with the current device first.
- A long press copies a link. If the operating system cannot open a link, a dialog offers a copy action.
- Select the lower wordmark to open https://aditusan.dev/

The destinations are configured in lib/branding.dart. Google Play uses the existing package ID. Microsoft Store searches by name until a product ID is supplied through the MICROSOFT_STORE_PRODUCT_ID Dart define. Store listings, websites and repositories must exist for the destinations to serve content. This build does not publish them.

## WebRTC file browser

The WebRTC signaling server and browser client are hosted separately using Spring Boot.

See [RakkoDock-Backend](https://github.com/Sentinel-Android/RakkoDock-Backend) for deployment and configuration instructions.

A full WebRTC share link connects automatically. For manual connections, enter the share ID and access key, then sign in using the device credentials.

## Distribution

Use RakkoDock-Android-0.2.5.apk and RakkoDock-Windows-x64-0.2.5.msi for testing. Android uses a development key. Windows is an unsigned x64 Flutter preview with the debug engine. For Android builds, see [SIGNING.md](SIGNING.md). This repository includes a blank configuration template. Keep all keystores and local credentials private.

---

# Server setup

Android and Windows file sharing with Local, temporary Cloudflare, Router and WebRTC modes.

See SETUP.md for configuration, hosting and domain setup. See BUILDING.md for builds.

Version 0.2.5+9. All user-controlled server addresses and domains default to empty.
