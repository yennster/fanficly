# OAuth client documents

The Fanficly apps sign in to [Fanficly Cloud](https://cloud.fanficly.app) as
OAuth public clients whose client id is the URL of one of these files (a Client
ID Metadata Document). Fanficly Cloud fetches the file to learn the app's name
and where it may send the sign-in code, and trusts only the apps' clients under
`https://fanficly.app/oauth/` to sync a whole library (`isFanficlyApp` in
fanficly-cloud's `src/auth/clients.ts`). The browser extension's client can
save works but never sync.

| File | App | Redirect |
| --- | --- | --- |
| `apple.json` | iPhone, iPad and Mac (`apple/Fanficly/Cloud/FanficlyCloud.swift`) | `io.github.yennster.fanficly:/oauth/callback`, a private-use scheme (RFC 8252) |
| `windows.json` | Windows (`windows/src/Fanficly.Core/Cloud/FanficlyCloud.cs`) | `http://127.0.0.1/oauth/callback` on any port (RFC 8252 loopback) |
| `browser.json` | The extension for Safari, Chrome and Opera (`extension/src/config.js`) | `https://cloud.fanficly.app/extension/signed-in`, a page on Fanficly Cloud the extension's content script reads; the code is useless without the extension's PKCE verifier |

Changing a redirect here changes where codes may go: keep each app's own
constants in step, and never add a redirect the app doesn't own.
