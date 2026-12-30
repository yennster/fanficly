/*
 * A stand-in for Fanficly Cloud in the end-to-end test: /authorize signs the
 * reader in at once, /oauth/token checks the PKCE verifier, and /api/v1
 * answers from a small library and records every save.
 */
import { createHash, randomBytes } from 'node:crypto';
import { createServer } from 'node:http';

export function fakeCloud({ plan = 'paid', saved = [], works = [], folders = ['Comfort reads', 'Rec’d by friends'] } = {}) {
  const codes = new Map();
  const tokens = new Set();
  const stub = (id, more = {}) => ({ key: String(id), ao3Url: `https://archiveofourown.org/works/${id}`, title: `AO3 work ${id}`, author: '', words: null, status: 'unread', progressPercent: null, lastReadAt: null, savedAt: new Date().toISOString(), wantToRead: true, folders: [], starred: false, note: '', ...more });
  const library = new Map([...saved.map((id) => [id, stub(id)]), ...works.map((w) => [Number(w.key), stub(w.key, w)])]);
  const list = (pick) => [...library.values()].filter(pick);
  const state = { plan, saves: [], authorizations: [], revoked: [] };

  const server = createServer(async (req, res) => {
    const url = new URL(req.url, 'http://x');
    const body = await new Promise((resolve) => {
      let s = '';
      req.on('data', (c) => (s += c));
      req.on('end', () => resolve(s));
    });
    const json = (status, value) => {
      res.writeHead(status, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify(value));
    };

    if (url.pathname === '/authorize') {
      const p = Object.fromEntries(url.searchParams);
      state.authorizations.push(p);
      const code = randomBytes(8).toString('hex');
      codes.set(code, p);
      res.writeHead(302, { Location: `${p.redirect_uri}?${new URLSearchParams({ code, state: p.state })}` });
      return res.end();
    }
    if (url.pathname === '/extension/signed-in') {
      res.writeHead(200, { 'Content-Type': 'text/html' });
      return res.end('<!doctype html><title>Connected</title><h1>The extension is connected</h1>');
    }
    if (url.pathname === '/oauth/token') {
      const f = Object.fromEntries(new URLSearchParams(body));
      if (!f.grant_type && f.token) {
        state.revoked.push(f);
        res.writeHead(200);
        return res.end();
      }
      if (f.grant_type === 'authorization_code') {
        const asked = codes.get(f.code);
        codes.delete(f.code);
        const challenge = createHash('sha256').update(f.code_verifier ?? '').digest('base64url');
        if (!asked || asked.code_challenge !== challenge || asked.redirect_uri !== f.redirect_uri || asked.client_id !== f.client_id) return json(400, { error: 'invalid_grant' });
      } else if (f.grant_type !== 'refresh_token' || f.refresh_token !== 'refresh-1') return json(400, { error: 'invalid_grant' });
      const access = randomBytes(8).toString('hex');
      tokens.add(access);
      return json(200, { access_token: access, refresh_token: 'refresh-1', token_type: 'bearer', expires_in: 3600 });
    }
    if (url.pathname.startsWith('/api/v1/')) {
      if (!tokens.has((req.headers.authorization ?? '').replace('Bearer ', ''))) return json(401, { error: 'invalid_token' });
      const path = url.pathname.slice('/api/v1/'.length);
      const extension = state.plan !== 'free';
      if (path === 'account') return json(200, { plan: state.plan, browserExtension: extension });
      if (!extension) return json(402, { error: 'not_on_plan', message: 'The browser extension is part of Fanficly Cloud+.' });
      if (path === 'folders') return json(200, { data: folders.map((name) => ({ name, works: 1 })) });
      if (path === 'shelves') return json(200, { data: { shelves: [{ id: 'sh1', name: 'Summer reads', smart: false }, { id: 'sh2', name: 'Long WIPs', smart: true }] } });
      if (path === 'reading_now') {
        const reading = list((w) => w.status === 'reading').sort((a, b) => (b.lastReadAt ?? '').localeCompare(a.lastReadAt ?? ''));
        return json(200, { data: { total: reading.length, works: reading.slice(0, 20) } });
      }
      if (path === 'works') {
        const p = url.searchParams;
        const words = (p.get('query') ?? '').toLowerCase().split(/\s+/).filter(Boolean);
        const found = list((w) => (p.get('want_to_read') !== 'true' || w.wantToRead) && (!p.get('status') || w.status === p.get('status')) && words.every((x) => `${w.title} ${w.author}`.toLowerCase().includes(x)));
        return json(200, { data: { total: found.length, works: found.sort((a, b) => b.savedAt.localeCompare(a.savedAt)).slice(0, Number(p.get('limit') ?? 20)) } });
      }
      if (path === 'work') {
        const ids = (url.searchParams.get('ids') ?? '').split(',').map(Number);
        return json(200, { data: { works: ids.filter((id) => library.has(id)).map((id) => library.get(id)), missing: ids.filter((id) => !library.has(id)).map(String) } });
      }
      if (path === 'save' && req.method === 'POST') {
        const input = JSON.parse(body);
        state.saves.push(input);
        if (input.resource === 'link' && !input.works && !library.has(Number(input.id))) library.set(Number(input.id), stub(input.id));
        if (input.resource === 'link' && input.works) {
          for (const w of input.works) {
            const work = library.get(w.ao3Id) ?? stub(w.ao3Id, { title: w.title, author: w.author, words: w.words });
            work.folders = [...new Set([...work.folders, ...(input.add ?? [])])];
            library.set(w.ao3Id, work);
          }
        }
        const work = library.get(Number(input.id));
        if (work && input.resource === 'star') work.starred = input.starred;
        if (work && input.resource === 'note') work.note = input.note;
        if (work && input.resource === 'folders') work.folders = [...new Set([...work.folders, ...(input.add ?? [])])].filter((f) => !(input.remove ?? []).includes(f));
        return json(200, { data: {} });
      }
      return json(404, { error: 'not_found' });
    }
    res.writeHead(404);
    res.end();
  });

  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      state.origin = `http://127.0.0.1:${server.address().port}`;
      resolve({ state, close: () => new Promise((r) => server.close(r)) });
    });
  });
}
