/*
 * The toolbar popup. On a work's page it shows that work as a card to save
 * with folders, a star, a shelf and a note; on a list page it lists every
 * work there to save at once. Everything from AO3 or the library is set with
 * textContent, never as HTML.
 */
(() => {
  const ext = globalThis.browser ?? globalThis.chrome;
  const { cloud } = globalThis.FANFICLY;
  const view = document.getElementById('view');
  const problem = document.getElementById('problem');
  const isSafari = /Safari\//.test(navigator.userAgent) && !/Chrome\/|Chromium\/|Edg\//.test(navigator.userAgent);
  const n = (x) => x.toLocaleString('en');
  const plural = (x, one, many) => `${n(x)} ${x === 1 ? one : many}`;

  const send = (message) => ext.runtime.sendMessage(message);

  class ApiError extends Error {
    constructor(status, body) {
      super(body?.message || (status === 0 ? body?.message : '') || 'Fanficly Cloud could not do that. Try again.');
      this.status = status;
      this.kind = body?.error;
    }
  }

  async function api(method, path, body) {
    const res = await send({ type: 'api', method, path, body });
    if (res.status >= 200 && res.status < 300) return res.body;
    throw new ApiError(res.status, res.body);
  }

  function el(tag, attrs = {}, text) {
    const node = document.createElement(tag);
    for (const [k, v] of Object.entries(attrs)) {
      if (v === false || v === null || v === undefined) continue;
      if (k === 'class') node.className = v;
      else node.setAttribute(k, v === true ? '' : v);
    }
    if (text !== undefined) node.textContent = text;
    return node;
  }

  function show(templateId) {
    view.replaceChildren(document.getElementById(templateId).content.cloneNode(true));
  }

  function say(text) {
    problem.textContent = text ?? '';
    problem.hidden = !text;
  }

  function message(title, line, actions = []) {
    show('t-message');
    view.querySelector('h1').textContent = title;
    const p = view.querySelector('p');
    p.textContent = line ?? '';
    p.hidden = !line;
    view.querySelector('.actions').replaceChildren(...actions);
  }

  // --- Header --------------------------------------------------------------

  const menuButton = document.getElementById('menu-button');
  const menu = document.getElementById('menu');
  menuButton.addEventListener('click', () => {
    const open = menu.hidden;
    menu.hidden = !open;
    menuButton.setAttribute('aria-expanded', String(open));
  });
  document.getElementById('open-library').href = `${cloud}/library`;
  document.getElementById('sign-out').addEventListener('click', async () => {
    await send({ type: 'signOut' });
    menu.hidden = true;
    signedOut();
  });

  function header(account) {
    const plan = document.getElementById('plan');
    plan.hidden = !account;
    menuButton.hidden = !account;
    if (!account) return;
    plan.textContent = account.plan === 'trial' ? 'Trial' : account.plan === 'paid' ? 'Cloud+' : 'Free';
    plan.classList.toggle('plain', account.plan === 'free');
  }

  // --- States ---------------------------------------------------------------

  function signedOut() {
    header(null);
    const button = el('button', { type: 'button', class: 'primary' }, 'Sign in to Fanficly Cloud');
    button.addEventListener('click', async () => {
      // Safari grants no site access until asked: the sign-in page must be readable to finish.
      const allowed = await ext.permissions.request({ origins: [`${cloud}/*`] }).catch(() => false);
      if (!allowed) return say('Allow Fanficly to open Fanficly Cloud, then sign in again.');
      const [tab] = await ext.tabs.query({ active: true, currentWindow: true });
      await send({ type: 'signIn', returnTabId: tab?.id });
      window.close();
    });
    message('Save works to Fanficly', null, [button]);
  }

  function needsCloudPlus() {
    const actions = isSafari ? [] : [el('a', { class: 'primary', href: `${cloud}/pricing`, target: '_blank', rel: 'noopener' }, 'See Cloud+')];
    message('The extension comes with Cloud+', isSafari ? 'Get Cloud+ in the Fanficly app, then open this again.' : null, actions);
  }

  // --- Anywhere else: the library -----------------------------------------------

  const AO3_WORK = /^(?:https?:\/\/)?(?:www\.)?(?:archiveofourown\.org|ao3\.org)\/(?:collections\/[^/\s]+\/)?works\/0*([1-9]\d{0,11})(?:[/?#]\S*)?$/i;
  const ao3Href = (w) => (/^https:\/\/(?:www\.)?archiveofourown\.org\/works\/\d+/.test(w.ao3Url ?? '') ? w.ao3Url : `https://archiveofourown.org/works/${encodeURIComponent(w.key)}`);
  const STATUS = { reading: 'Reading', finished: 'Finished' };

  function when(iso) {
    const t = iso ? new Date(iso) : null;
    if (!t || Number.isNaN(t.getTime())) return null;
    const day = (d) => new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
    const days = Math.round((day(new Date()) - day(t)) / 86_400_000);
    if (days <= 0) return 'today';
    if (days === 1) return 'yesterday';
    if (days < 7) return `${days} days ago`;
    return t.toLocaleDateString(undefined, { day: 'numeric', month: 'short', ...(t.getFullYear() === new Date().getFullYear() ? {} : { year: 'numeric' }) });
  }

  const percent = (w) => (typeof w.progressPercent === 'number' ? Math.max(0, Math.min(100, Math.round(w.progressPercent))) : null);

  function workRow(w, line, aside) {
    const a = el('a', { class: 'row-link', href: /^\d+$/.test(w.key) ? ao3Href(w) : null, target: '_blank', rel: 'noopener' });
    const text = el('span', { class: 'grow' });
    text.append(el('span', { class: 't' }, w.title), el('span', { class: 's' }, line));
    const p = percent(w);
    if (p !== null && w.status === 'reading') {
      const bar = el('span', { class: 'bar', role: 'progressbar', 'aria-valuenow': String(p), 'aria-valuemin': '0', 'aria-valuemax': '100', 'aria-label': `${p}% read` });
      const fill = el('i');
      fill.style.width = `${p}%`;
      bar.append(fill);
      text.append(bar);
    }
    a.append(text, aside ?? el('span', { class: 'go', 'aria-hidden': 'true' }, '↗'));
    const li = el('li');
    li.append(a);
    return li;
  }

  function section(title, rows) {
    const part = el('section');
    part.append(el('h2', { class: 'section' }, title));
    const list = el('ul', { class: 'rows' });
    list.append(...rows);
    part.append(list);
    return part;
  }

  const readingLine = (w) => [percent(w) === null ? null : `${percent(w)}% read`, when(w.lastReadAt) && `read ${when(w.lastReadAt)}`].filter(Boolean).join(' · ') || w.author;
  const byLine = (w) => [w.author || null, wordsFact(w)].filter(Boolean).join(' · ');
  const statusTag = (w) => {
    if (STATUS[w.status]) return el('span', { class: w.status === 'reading' ? 'tag ok' : 'tag' }, STATUS[w.status]);
    return el('span', { class: 'tag' }, w.wantToRead ? 'Read later' : 'Saved');
  };

  async function home(folders) {
    const load = () => Promise.all([api('GET', 'reading_now'), api('GET', 'works?want_to_read=true&status=unread&sort=saved&limit=10')]);
    let [reading, later] = await load();
    show('t-home');
    const find = view.querySelector('#find');
    const box = view.querySelector('#home');
    const count = view.querySelector('#foot-count');
    view.querySelector('#foot-library').href = `${cloud}/library`;

    function lists() {
      const now = reading.data.works.slice(0, 4);
      const next = later.data.works.filter((w) => !now.some((x) => x.key === w.key)).slice(0, 3);
      const parts = [];
      if (now.length) parts.push(section('Reading now', now.map((w) => workRow(w, readingLine(w)))));
      if (next.length) parts.push(section('Read later', next.map((w) => workRow(w, byLine(w)))));
      if (!parts.length) parts.push(el('p', { class: 'empty' }, 'Open a work or a list on AO3'));
      box.replaceChildren(...parts);
      count.textContent = reading.data.total ? `${n(reading.data.total)} in progress` : '';
    }

    async function pasted(id, mine) {
      const lookup = await api('GET', `work?ids=${id}`);
      if (mine !== seq) return;
      const have = lookup.data.works[0];
      count.textContent = '';
      if (have) {
        box.replaceChildren(section('In your library', [workRow(have, have.status === 'reading' ? readingLine(have) : `Saved ${when(have.savedAt) ?? ''}`.trim(), statusTag(have))]));
        return;
      }
      const panel = el('div', { class: 'paste' });
      const title = el('p', { class: 'paste-title' }, `AO3 work ${id}`);
      const row = el('div', { class: 'row spread' });
      const label = el('label', { class: 'quiet', for: 'paste-folder' }, 'Folder');
      const folder = el('select', { id: 'paste-folder' });
      folder.append(el('option', { value: '' }, 'None'), ...folders.map((f) => el('option', { value: f.name }, f.name)));
      row.append(label, folder);
      const save = el('button', { type: 'button', class: 'primary', id: 'save-link' }, 'Save to read later');
      save.addEventListener('click', async () => {
        say(null);
        save.disabled = true;
        save.textContent = 'Saving…';
        try {
          await api('POST', 'save', { resource: 'link', id });
        } catch (e) {
          failed(e);
          save.disabled = false;
          save.textContent = 'Save to read later';
          return;
        }
        try {
          if (folder.value) await api('POST', 'save', { resource: 'folders', id, add: [folder.value] });
          [reading, later] = await load();
        } catch (e) {
          failed(e);
        }
        await update().catch(failed);
      });
      panel.append(title, row, save);
      box.replaceChildren(panel);
    }

    let seq = 0;
    let timer;
    async function update() {
      const q = find.value.trim();
      const mine = ++seq;
      const stale = () => mine !== seq;
      say(null);
      if (!q) return lists();
      const link = q.match(AO3_WORK);
      if (link) return pasted(Number(link[1]), mine).catch((e) => { if (!stale()) throw e; });
      let found;
      try {
        found = await api('GET', `works?${new URLSearchParams({ query: q, limit: '8' })}`);
      } catch (e) {
        if (!stale()) throw e;
        return;
      }
      if (stale()) return;
      const { works, total } = found.data;
      box.replaceChildren(works.length ? section('Your library', works.map((w) => workRow(w, byLine(w), statusTag(w)))) : el('p', { class: 'empty' }, 'No works match'));
      count.textContent = works.length ? (total > works.length ? `${n(works.length)} of ${n(total)}` : plural(total, 'result', 'results')) : 'No results';
    }
    find.addEventListener('input', () => {
      clearTimeout(timer);
      timer = setTimeout(() => update().catch(failed), 200);
    });
    lists();
    find.focus();
  }

  // --- A work's page ---------------------------------------------------------

  const wordsFact = (w) => (w.words === null ? null : `${n(w.words)} words`);
  const chaptersFact = (w) => (w.chaptersWritten === null ? null : `${w.chaptersWritten}/${w.chaptersTotal ?? '?'}${w.complete ? ' · Complete' : ''}`);
  const RATING_SHORT = { 'General Audiences': 'General', 'Teen And Up Audiences': 'Teen', Mature: 'Mature', Explicit: 'Explicit', 'Not Rated': 'Not rated' };

  function workView(work, saved, folders, shelves) {
    show('t-work');
    view.querySelector('.title').textContent = work.title;
    view.querySelector('.by').textContent = `by ${work.author || 'Anonymous'}`;
    const fandom = view.querySelector('.fandom');
    fandom.textContent = work.fandoms.length > 1 ? `${work.fandoms[0]} +${work.fandoms.length - 1}` : (work.fandoms[0] ?? '');
    fandom.hidden = !work.fandoms.length;
    const facts = [wordsFact(work), chaptersFact(work), RATING_SHORT[work.rating]].filter(Boolean);
    view.querySelector('.facts').replaceChildren(...facts.map((f) => el('li', {}, f)));

    const badge = view.querySelector('.in-library');
    const whenLine = view.querySelector('.when');
    const save = view.querySelector('#save');
    const chips = view.querySelector('#folders');
    const star = view.querySelector('#star');
    const shelf = view.querySelector('#shelf');
    const note = view.querySelector('#note');

    const had = { folders: new Set(saved?.folders ?? []), starred: Boolean(saved?.starred), note: saved?.note ?? '' };
    const picked = new Set(had.folders);
    let starred = had.starred;

    function chip(name) {
      const b = el('button', { type: 'button', class: 'chip', 'aria-pressed': String(picked.has(name)) }, name);
      b.addEventListener('click', () => {
        if (picked.has(name)) picked.delete(name);
        else picked.add(name);
        b.setAttribute('aria-pressed', String(picked.has(name)));
        changed();
      });
      return b;
    }
    const names = [...new Set([...folders.map((f) => f.name), ...had.folders])];
    const add = el('button', { type: 'button', class: 'chip' }, '+ New');
    add.addEventListener('click', () => {
      const input = el('input', { type: 'text', class: 'chip-input', maxlength: '100', 'aria-label': 'New folder' });
      add.replaceWith(input);
      input.focus();
      const done = () => {
        const name = input.value.trim();
        if (name && !names.includes(name)) {
          names.push(name);
          picked.add(name);
          input.replaceWith(chip(name), add);
        } else input.replaceWith(add);
        changed();
      };
      input.addEventListener('keydown', (e) => {
        if (e.key === 'Enter') done();
        if (e.key === 'Escape') input.replaceWith(add);
      });
      input.addEventListener('blur', done);
    });
    chips.replaceChildren(...names.map(chip), add);

    const paintStar = () => {
      star.setAttribute('aria-pressed', String(starred));
      star.textContent = starred ? '★ Starred' : '☆ Star';
    };
    paintStar();
    star.addEventListener('click', () => {
      starred = !starred;
      paintStar();
      changed();
    });

    for (const s of shelves.filter((s) => !s.smart)) shelf.append(el('option', { value: s.id }, s.name));
    shelf.closest('label').hidden = !shelves.some((s) => !s.smart);
    shelf.addEventListener('change', changed);

    note.value = had.note;
    note.addEventListener('input', changed);

    let isSaved = Boolean(saved);
    let savedAt = saved?.savedAt ?? null;
    function paint() {
      badge.hidden = !isSaved;
      const p = percent(saved ?? {});
      const line = isSaved ? [when(savedAt) && `Saved ${when(savedAt)}`, p ? `${p}% read` : null].filter(Boolean).join(' · ') : '';
      whenLine.textContent = line;
      whenLine.hidden = !line;
    }
    function changed() {
      save.hidden = false;
      save.disabled = false;
      save.textContent = isSaved ? 'Save changes' : 'Save to library';
    }
    paint();
    save.hidden = isSaved;

    save.addEventListener('click', async () => {
      say(null);
      save.disabled = true;
      save.textContent = 'Saving…';
      try {
        const added = [...picked].filter((f) => !had.folders.has(f));
        const removed = [...had.folders].filter((f) => !picked.has(f));
        await api('POST', 'save', { resource: 'link', works: [work], ...(added.length ? { add: added } : {}) });
        if (removed.length) await api('POST', 'save', { resource: 'folders', id: work.ao3Id, remove: removed });
        if (starred !== had.starred) await api('POST', 'save', { resource: 'star', id: work.ao3Id, starred });
        if (note.value !== had.note) await api('POST', 'save', { resource: 'note', id: work.ao3Id, note: note.value });
        if (shelf.value) await api('POST', 'save', { resource: 'shelf', shelf: shelf.value, id: [work.ao3Id] });
        had.folders = new Set(picked);
        had.starred = starred;
        had.note = note.value;
        shelf.value = '';
        if (!isSaved) savedAt = new Date().toISOString();
        isSaved = true;
        paint();
        save.hidden = true;
        badge.focus();
      } catch (e) {
        failed(e);
        changed();
      }
    });
  }

  // --- A list page ------------------------------------------------------------

  function listView(works, savedIds, folders) {
    show('t-list');
    const list = view.querySelector('#list');
    const all = view.querySelector('#all');
    const save = view.querySelector('#save');
    const folder = view.querySelector('#folder');
    const saved = new Set(savedIds);
    const picked = new Set(works.filter((w) => !saved.has(w.ao3Id)).map((w) => w.ao3Id));

    folder.append(el('option', { value: '' }, 'None'), ...folders.map((f) => el('option', { value: f.name }, f.name)));

    function row(w) {
      const isSaved = saved.has(w.ao3Id);
      const box = el('input', { type: 'checkbox', checked: isSaved || picked.has(w.ao3Id), disabled: isSaved });
      box.addEventListener('change', () => {
        if (box.checked) picked.add(w.ao3Id);
        else picked.delete(w.ao3Id);
        paint();
      });
      const line = isSaved ? 'In your library' : [w.author || 'Anonymous', wordsFact(w), w.complete ? null : chaptersFact(w)].filter(Boolean).join(' · ');
      const label = el('label');
      const text = el('span');
      text.append(el('span', { class: 't' }, w.title), el('span', { class: 's' }, line));
      label.append(box, text);
      const li = el('li', { class: isSaved ? 'saved' : null });
      li.append(label);
      return li;
    }

    function paint() {
      const fresh = works.filter((w) => !saved.has(w.ao3Id));
      view.querySelector('#new-count').textContent = fresh.length ? `${n(fresh.length)} new on this page` : 'All saved';
      view.querySelector('#saved-count').textContent = saved.size ? `${n(saved.size)} saved` : '';
      all.checked = fresh.length > 0 && picked.size === fresh.length;
      all.indeterminate = picked.size > 0 && picked.size < fresh.length;
      all.disabled = fresh.length === 0;
      save.disabled = picked.size === 0;
      save.classList.remove('done');
      save.textContent = picked.size ? `Save ${plural(picked.size, 'work', 'works')}` : fresh.length ? 'Pick works to save' : 'Saved';
    }

    all.addEventListener('change', () => {
      for (const w of works) if (!saved.has(w.ao3Id)) all.checked ? picked.add(w.ao3Id) : picked.delete(w.ao3Id);
      list.replaceChildren(...works.map(row));
      paint();
    });

    save.addEventListener('click', async () => {
      say(null);
      const chosen = works.filter((w) => picked.has(w.ao3Id));
      save.disabled = true;
      save.textContent = 'Saving…';
      try {
        await api('POST', 'save', { resource: 'link', works: chosen, ...(folder.value ? { add: [folder.value] } : {}) });
        for (const w of chosen) saved.add(w.ao3Id);
        picked.clear();
        list.replaceChildren(...works.map(row));
        paint();
        save.textContent = `Saved ${plural(chosen.length, 'work', 'works')}`;
        save.classList.add('done');
      } catch (e) {
        failed(e);
        paint();
      }
    });

    list.replaceChildren(...works.map(row));
    paint();
  }

  // --- Start ----------------------------------------------------------------

  function failed(e) {
    if (e?.status === 401) return signedOut();
    if (e?.status === 402) return needsCloudPlus();
    say(e?.message || 'Something went wrong. Try again.');
  }

  async function readTab() {
    const [tab] = await ext.tabs.query({ active: true, currentWindow: true });
    if (!tab?.id || !/^https:\/\/(?:www\.)?(?:archiveofourown\.org|ao3\.org)\//i.test(tab.url ?? '')) return { kind: 'none', works: [] };
    await ext.scripting.executeScript({ target: { tabId: tab.id }, files: ['src/ao3.js'] });
    const [result] = await ext.scripting.executeScript({ target: { tabId: tab.id }, func: () => globalThis.FanficlyAO3.read(document, location.href) });
    return result?.result ?? { kind: 'none', works: [] };
  }

  async function start() {
    show('t-loading');
    const { signedIn } = await send({ type: 'signedInNow' });
    if (!signedIn) return signedOut();
    const account = await api('GET', 'account');
    header(account);
    if (!account.browserExtension) return needsCloudPlus();
    const page = await readTab().catch(() => ({ kind: 'none', works: [] }));
    if (page.kind === 'none') return home((await api('GET', 'folders')).data);
    const ids = page.works.map((w) => w.ao3Id).join(',');
    const [lookup, folders, shelves] = await Promise.all([
      api('GET', `work?ids=${ids}`),
      api('GET', 'folders'),
      page.kind === 'work' ? api('GET', 'shelves') : Promise.resolve({ data: { shelves: [] } }),
    ]);
    const found = lookup.data.works;
    if (page.kind === 'work') workView(page.works[0], found[0] ?? null, folders.data, shelves.data.shelves);
    else listView(page.works, found.map((w) => Number(w.key)), folders.data);
  }

  start().catch((e) => {
    if (e instanceof ApiError) return failed(e);
    message("Couldn't open Fanficly", e?.message || 'Try again.');
  });
})();
