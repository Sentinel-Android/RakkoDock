# FTP Server 0.1.2+3

- Restores the default Flutter launcher icons for Android and Windows, including
  the Windows installer entry.
- Adds Copy activity beside Clear activity. It exports all retained entries and
  current connection/check status, redacting the password and connector token.
- Shows the assigned public tunnel URL as soon as the connector registers, even
  when this device cannot verify the public route. The label clearly says it is
  not verified; online status still requires a matching server-instance response.
- Reports DNS, network, HTTPS certificate, HTTP status, unexpected page and wrong
  server-instance failures instead of silently discarding them.
- Allows Check public URL without stopping the connector or changing its URL.
- Retries transient public-route failures with delays of 2, 4, 8, 12, 20 and 30
  seconds. Stop/reconnect invalidates checks from the previous connection.
- Documents the provider's public-route restrictions for large-file delivery.

Validation: 84 independent FTP/HTTP checks, 25 tunnel lifecycle checks, 25 domain
and route checks, and 15 Flutter UI/lifecycle tests. Tests simulate delayed routes,
failed self-checks, stop/check races, full-log copying and credential redaction.
The existing connector binaries are unchanged. No live public connectivity result
is claimed from this build environment. The user's 0.1.1 log confirms a registered
connector, but does not contain the original public-check failure reason.
