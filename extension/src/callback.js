/*
 * Runs only on Fanficly Cloud's /extension/signed-in page, where sign-in
 * ends. Hands the address (with its one-time code) to the extension, then
 * takes the code out of the address bar and history.
 */
(() => {
  const ext = globalThis.browser ?? globalThis.chrome;
  const href = location.href;
  history.replaceState(null, '', location.pathname);
  ext.runtime.sendMessage({ type: 'signedIn', href });
})();
