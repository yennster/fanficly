/*
 * The extension's only holder of tokens. It signs in to Fanficly Cloud with
 * OAuth and PKCE, keeps the tokens in the browser's extension storage, and
 * makes every API call for the popup, so a refresh never races another.
 */
importScripts('config.js');

const ext = globalThis.browser ?? globalThis.chrome;
const { cloud, clientId, redirect, resource, scope } = globalThis.FANFICLY;
const store = ext.storage.local;
// Tokens stay out of reach of content scripts, where the browser allows it.
store.setAccessLevel?.({ accessLevel: 'TRUSTED_CONTEXTS' }).catch(() => {});
const PENDING_MS = 10 * 60 * 1000;
/** Counts sign-outs, so a refresh that was out during one doesn't sign back in. */
let signOuts = 0;

const base64url = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const random = (n) => base64url(crypto.getRandomValues(new Uint8Array(n)));

async function signIn(returnTabId) {
  const verifier = random(48);
  const state = random(24);
  const challenge = base64url(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier)));
  await store.set({ pending: { verifier, state, at: Date.now(), returnTabId: Number.isInteger(returnTabId) ? returnTabId : null } });
  const url = new URL('/authorize', cloud);
  url.search = new URLSearchParams({
    response_type: 'code',
    client_id: clientId,
    redirect_uri: redirect,
    scope,
    state,
    code_challenge: challenge,
    code_challenge_method: 'S256',
    resource,
  }).toString();
  await ext.tabs.create({ url: url.toString() });
}

async function tokenRequest(fields) {
  const res = await fetch(new URL('/oauth/token', cloud), {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: clientId, resource, ...fields }),
    credentials: 'omit',
  });
  const body = await res.json().catch(() => ({}));
  if (!res.ok || typeof body.access_token !== 'string') {
    const error = new Error(body.error_description || 'Sign-in failed.');
    // Only a refused grant signs the reader out; a server error or a rate limit is tried again next time.
    error.signedOut = body.error === 'invalid_grant' || res.status === 401;
    throw error;
  }
  return body;
}

async function keep(tokens, previousRefresh) {
  await store.set({
    tokens: {
      access: tokens.access_token,
      refresh: tokens.refresh_token ?? previousRefresh ?? null,
      expiresAt: Date.now() + Math.max(60, Number(tokens.expires_in) || 3600) * 1000 - 60_000,
    },
  });
}

/** The callback page's address: checks the state, trades the code, returns to the reader's tab. */
async function finishSignIn(href, tabId) {
  const { pending } = await store.get('pending');
  await store.remove('pending');
  const url = new URL(href);
  if (!pending || Date.now() - pending.at > PENDING_MS) return { ok: false };
  if (url.origin + url.pathname !== redirect || url.searchParams.get('state') !== pending.state) return { ok: false };
  const code = url.searchParams.get('code');
  if (!code) return { ok: false };
  try {
    await keep(await tokenRequest({ grant_type: 'authorization_code', code, redirect_uri: redirect, code_verifier: pending.verifier }));
  } catch {
    return { ok: false };
  }
  if (pending.returnTabId !== null) {
    await ext.tabs.update(pending.returnTabId, { active: true }).catch(() => {});
    if (Number.isInteger(tabId)) await ext.tabs.remove(tabId).catch(() => {});
  }
  return { ok: true };
}

/**
 * Signs out here and ends the connection on Fanficly Cloud too (RFC 7009), so
 * a copy of the refresh token stops working. Sign-out here never waits on it.
 */
async function signOut() {
  signOuts++;
  const { tokens } = await store.get('tokens');
  await store.remove(['tokens', 'pending']);
  const token = tokens?.refresh ?? tokens?.access;
  if (!token) return;
  fetch(new URL('/oauth/token', cloud), {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ client_id: clientId, token, token_type_hint: tokens.refresh ? 'refresh_token' : 'access_token' }),
    credentials: 'omit',
    signal: AbortSignal.timeout(5000),
  }).catch(() => {});
}

let refreshing = null;

async function accessToken() {
  const { tokens } = await store.get('tokens');
  if (!tokens) return null;
  if (Date.now() < tokens.expiresAt) return tokens.access;
  if (!tokens.refresh) return null;
  const generation = signOuts;
  refreshing ??= tokenRequest({ grant_type: 'refresh_token', refresh_token: tokens.refresh })
    .then((t) => (signOuts === generation ? keep(t, tokens.refresh) : undefined))
    .catch(async (e) => {
      if (e.signedOut) await store.remove('tokens');
      throw e;
    })
    .finally(() => {
      refreshing = null;
    });
  await refreshing;
  return (await store.get('tokens')).tokens?.access ?? null;
}

const PATHS = /^(?:account|folders|shelves|reading_now|work(?:\?ids=[\d,]+)?|works\?[\w%+.~*=&-]{1,3200}|save)$/;

/** One API call for the popup. Only the few paths the popup uses, and only to Fanficly Cloud. */
async function api(method, path, body) {
  if (!PATHS.test(path) || (method !== 'GET' && method !== 'POST')) return { status: 400, body: { error: 'invalid' } };
  for (let attempt = 0; attempt < 2; attempt++) {
    const token = await accessToken();
    if (!token) return { status: 401, body: { error: 'signed_out' } };
    const res = await fetch(new URL(`/api/v1/${path}`, cloud), {
      method,
      headers: { Authorization: `Bearer ${token}`, ...(body ? { 'Content-Type': 'application/json' } : {}) },
      body: body ? JSON.stringify(body) : undefined,
      credentials: 'omit',
    });
    if (res.status === 401 && attempt === 0) {
      const { tokens } = await store.get('tokens');
      if (tokens) await store.set({ tokens: { ...tokens, expiresAt: 0 } });
      continue;
    }
    return { status: res.status, body: await res.json().catch(() => ({})) };
  }
  return { status: 401, body: { error: 'signed_out' } };
}

ext.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.id !== ext.runtime.id) return false;
  const fromCallback = typeof sender.url === 'string' && sender.url.startsWith(redirect);
  const fromPopup = typeof sender.url === 'string' && sender.url.startsWith(ext.runtime.getURL(''));
  let work;
  if (message?.type === 'signedIn' && fromCallback) work = finishSignIn(String(message.href), sender.tab?.id);
  else if (!fromPopup) return false;
  else if (message?.type === 'signIn') work = signIn(message.returnTabId).then(() => ({}));
  else if (message?.type === 'signOut') work = signOut().then(() => ({}));
  else if (message?.type === 'signedInNow') work = store.get('tokens').then(({ tokens }) => ({ signedIn: Boolean(tokens) }));
  else if (message?.type === 'api') work = api(message.method, String(message.path), message.body);
  else return false;
  work.then(reply, (e) => reply({ status: 0, body: { error: 'failed', message: e?.message || 'Something went wrong.' } }));
  return true;
});
