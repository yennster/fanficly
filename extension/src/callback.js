/*
 * Runs only on Fanficly Cloud's /extension/signed-in page, where sign-in
 * ends. Hands the address (with its one-time code) to the extension, then
 * takes the code out of the address bar and history.
 */
(() => {
  const ext = globalThis.browser ?? globalThis.chrome;
  const href = location.href;
  history.replaceState(null, '', location.pathname);
  const say = (title) => {
    const show = () => {
      const heading = document.getElementById('extension-status');
      if (heading) heading.textContent = title;
    };
    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', show);
    else show();
  };
  ext.runtime.sendMessage({ type: 'signedIn', href }).then(
    (r) => say(r?.ok ? 'The extension is connected' : "Sign-in didn't finish. Open Fanficly and sign in again."),
    () => say("Sign-in didn't finish. Open Fanficly and sign in again."),
  );
})();
