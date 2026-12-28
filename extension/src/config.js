/* Where the extension signs in and saves. Shared by the background worker and the popup. */
globalThis.FANFICLY = Object.freeze({
  cloud: 'https://cloud.fanficly.app',
  clientId: 'https://fanficly.app/oauth/browser.json',
  redirect: 'https://cloud.fanficly.app/extension/signed-in',
  resource: 'https://cloud.fanficly.app/api/v1',
  scope: 'library:read library:write offline_access',
});
