/*
 * The extension end to end in Chromium: sign in with PKCE, save the work on a
 * work page, then the new works on a list page, against a stand-in Fanficly
 * Cloud. AO3 pages come from the fixtures; nothing reaches AO3.
 *
 * SCREENSHOTS=<folder> also saves the popup in each state.
 */
import assert from 'node:assert/strict';
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { chromium } from 'playwright';
import { fakeCloud } from './fake-cloud.js';

const root = new URL('../../', import.meta.url).pathname;
const fixture = (name) => readFileSync(join(root, 'test/fixtures', name), 'utf8');
const shots = process.env.SCREENSHOTS;
const dark = process.env.SCREENSHOTS_DARK === '1';

/** The extension pointed at the stand-in. AO3 is a host permission here only because a test can't click the toolbar button that grants activeTab. */
function testBuild(origin) {
  const dir = mkdtempSync(join(tmpdir(), 'fanficly-ext-'));
  for (const part of ['manifest.json', 'src', 'icons', 'fonts']) cpSync(join(root, part), join(dir, part), { recursive: true });
  const config = join(dir, 'src/config.js');
  writeFileSync(config, readFileSync(config, 'utf8').replaceAll('https://cloud.fanficly.app', origin));
  const manifest = JSON.parse(readFileSync(join(dir, 'manifest.json'), 'utf8'));
  manifest.host_permissions = ['http://127.0.0.1/*', 'https://archiveofourown.org/*'];
  manifest.content_scripts[0].matches = ['http://127.0.0.1/extension/signed-in*'];
  manifest.content_security_policy.extension_pages = manifest.content_security_policy.extension_pages.replace('https://cloud.fanficly.app', origin);
  writeFileSync(join(dir, 'manifest.json'), JSON.stringify(manifest));
  return dir;
}

let cloud, ctx, dir, extensionId, ao3;

async function popup(name) {
  const page = await ctx.newPage();
  await page.setViewportSize({ width: 372, height: 640 });
  await page.goto(`chrome-extension://${extensionId}/src/popup.html`);
  await page.waitForFunction(() => !document.querySelector('.spinner'));
  if (shots && name) {
    await page.evaluate(() => document.fonts.ready);
    await shoot(page, name);
  }
  return page;
}

async function shoot(page, name) {
  if (!shots) return;
  await page.setViewportSize({ width: 372, height: 100 });
  await page.setViewportSize({ width: 372, height: await page.evaluate(() => document.documentElement.scrollHeight) });
  await page.screenshot({ path: join(shots, `${name}.png`) });
}

before(async () => {
  const day = (n) => new Date(Date.now() - n * 86_400_000).toISOString();
  cloud = await fakeCloud({
    saved: [12345],
    works: [
      { key: '48213377', title: 'The Long Way Round', author: 'wrenfield', words: 12040, status: 'reading', progressPercent: 30, lastReadAt: day(2), wantToRead: false },
      { key: '47190023', title: 'Salt and Starlight', author: 'ottermoss', words: 96210, status: 'reading', progressPercent: 88, lastReadAt: day(4), wantToRead: false },
      { key: '45550001', title: 'Paper Boats', author: 'harbor', words: 6120, status: 'unread', wantToRead: true },
    ],
  });
  dir = testBuild(cloud.state.origin);
  ctx = await chromium.launchPersistentContext('', {
    headless: true,
    channel: 'chromium',
    colorScheme: dark ? 'dark' : 'light',
    deviceScaleFactor: shots ? 2 : 1,
    args: [`--disable-extensions-except=${dir}`, `--load-extension=${dir}`],
  });
  const worker = ctx.serviceWorkers()[0] ?? (await ctx.waitForEvent('serviceworker'));
  extensionId = new URL(worker.url()).host;
  await ctx.route('https://archiveofourown.org/**', (route) => {
    const list = new URL(route.request().url()).pathname.includes('/readings');
    return route.fulfill({ contentType: 'text/html', body: fixture(list ? 'list.html' : 'work.html') });
  });
  // A popup opened as a tab would read itself: point "the active tab" at the AO3 tab.
  await ctx.addInitScript(() => {
    if (location.protocol !== 'chrome-extension:') return;
    const query = chrome.tabs.query.bind(chrome.tabs);
    chrome.tabs.query = (info) => (info.active ? query({ url: 'https://archiveofourown.org/*' }) : query(info));
  });
  ao3 = await ctx.newPage();
  await ao3.goto('https://archiveofourown.org/works/40211873/chapters/100943');
});

after(async () => {
  await ctx?.close();
  await cloud?.close();
  if (dir) rmSync(dir, { recursive: true, force: true });
});

test('signs in with PKCE and comes back to the reader', async () => {
  const page = await popup('1-signed-out');
  assert.match(await page.textContent('h1'), /Save works to Fanficly/);
  const closed = page.waitForEvent('close');
  await page.click('button.primary');
  await closed;
  await assert.doesNotReject(async () => {
    for (let i = 0; i < 50 && ctx.pages().some((p) => p.url().includes('/extension/signed-in')); i++) await new Promise((r) => setTimeout(r, 100));
  });
  const [asked] = cloud.state.authorizations;
  assert.equal(asked.client_id, 'https://fanficly.app/oauth/browser.json');
  assert.equal(asked.code_challenge_method, 'S256');
  assert.equal(asked.resource, `${cloud.state.origin}/api/v1`);
  assert.equal(asked.scope, 'library:read library:write offline_access');
  assert.ok(!ctx.pages().some((p) => p.url().includes('/extension/signed-in')), 'the sign-in tab closes');
});

test('saves the work on a work page with a folder, a star, a shelf and a note', async () => {
  const page = await popup('2-work');
  assert.equal((await page.textContent('.card .title')).trim(), "The Lighthouse Keeper's Almanac");
  assert.equal(await page.textContent('#plan'), 'Cloud+');
  await page.click('#folders button:text("Comfort reads")');
  await page.click('#star');
  await page.selectOption('#shelf', 'sh1');
  assert.deepEqual(await page.$$eval('#shelf option', (o) => o.map((x) => x.textContent)), ['Add to shelf', 'Summer reads']);
  await page.fill('#note', 'Re-read in winter');
  await shoot(page, '3-work-filled');
  await page.click('#save');
  await page.waitForSelector('.in-library:not([hidden])');
  assert.equal(await page.isVisible('#save'), false, 'the badge says it is saved, not the button');
  assert.match(await page.textContent('.card .when'), /^Saved today/);
  await shoot(page, '4-work-saved');
  const [link, star, note, shelf] = cloud.state.saves;
  assert.equal(link.resource, 'link');
  assert.deepEqual(link.add, ['Comfort reads']);
  assert.equal(link.works[0].ao3Id, 40211873);
  assert.equal(link.works[0].words, 84210);
  assert.doesNotMatch(JSON.stringify(link), /Story text/);
  assert.deepEqual(star, { resource: 'star', id: 40211873, starred: true });
  assert.deepEqual(note, { resource: 'note', id: 40211873, note: 'Re-read in winter' });
  assert.deepEqual(shelf, { resource: 'shelf', shelf: 'sh1', id: [40211873] });
});

test('opens a saved work as saved, and saves only what changed', async () => {
  cloud.state.saves.length = 0;
  const page = await popup('4-work-in-library');
  assert.equal(await page.isVisible('.in-library'), true);
  assert.equal(await page.isVisible('#save'), false);
  assert.equal(await page.getAttribute('#folders button:text("Comfort reads")', 'aria-pressed'), 'true');
  assert.equal(await page.inputValue('#note'), 'Re-read in winter');
  await page.click('#folders button:text("Comfort reads")');
  await page.click('#star');
  assert.equal(await page.textContent('#save'), 'Save changes');
  await page.click('#save');
  await page.waitForSelector('#save', { state: 'hidden' });
  assert.deepEqual(cloud.state.saves.map((s) => s.resource), ['link', 'folders', 'star']);
  assert.deepEqual(cloud.state.saves[1], { resource: 'folders', id: 40211873, remove: ['Comfort reads'] });
  assert.equal(cloud.state.saves[2].starred, false);
});

test('saves the new works on a list page in one call', async () => {
  cloud.state.saves.length = 0;
  await ao3.goto('https://archiveofourown.org/users/reader/readings?show=to-read');
  const page = await popup('5-list');
  assert.equal(await page.textContent('#new-count'), '2 new on this page');
  assert.equal(await page.textContent('#saved-count'), '1 saved');
  assert.equal(await page.textContent('#save'), 'Save 2 works');
  await page.selectOption('#folder', 'Comfort reads');
  await page.click('#save');
  await page.waitForSelector('#save.done');
  await shoot(page, '6-list-saved');
  assert.equal(cloud.state.saves.length, 1);
  assert.deepEqual(cloud.state.saves[0].works.map((w) => w.ao3Id), [67890, 555]);
  assert.deepEqual(cloud.state.saves[0].add, ['Comfort reads']);
  assert.equal(await page.textContent('#new-count'), 'All saved');
});

test('says the extension comes with Cloud+ on the free plan', async () => {
  cloud.state.plan = 'free';
  const page = await popup('7-free');
  assert.match(await page.textContent('h1'), /comes with Cloud\+/);
  assert.equal(await page.getAttribute('a.primary', 'href'), `${cloud.state.origin}/pricing`);
  cloud.state.plan = 'paid';
});

test('anywhere else shows reading now, searches the library and saves a pasted link', async () => {
  cloud.state.saves.length = 0;
  await ao3.goto('https://archiveofourown.org/');
  await ctx.unroute('https://archiveofourown.org/**');
  await ctx.route('https://archiveofourown.org/**', (route) => route.fulfill({ contentType: 'text/html', body: '<html><body><h1>Welcome</h1></body></html>' }));
  await ao3.reload();
  const page = await popup('8-home');
  assert.deepEqual(await page.$$eval('#home section h2', (h) => h.map((x) => x.textContent)), ['Reading now', 'Read later']);
  assert.deepEqual(await page.$$eval('#home section:first-child .t', (t) => t.map((x) => x.textContent)), ['The Long Way Round', 'Salt and Starlight']);
  assert.equal(await page.textContent('#home section:first-child .s'), '30% read · read 2 days ago');
  assert.equal(await page.getAttribute('#home .row-link', 'href'), 'https://archiveofourown.org/works/48213377');
  assert.equal(await page.textContent('#foot-count'), '2 in progress');
  assert.equal(await page.evaluate(() => document.activeElement?.id), 'find');

  await page.fill('#find', 'salt');
  await page.waitForSelector('#home h2:text("Your library")');
  assert.deepEqual(await page.$$eval('#home .t', (t) => t.map((x) => x.textContent)), ['Salt and Starlight']);
  assert.equal(await page.textContent('#home .tag'), 'Reading');
  await shoot(page, '9-search');

  await page.fill('#find', 'nothing like this');
  await page.waitForSelector('#home .empty');

  await page.fill('#find', 'https://archiveofourown.org/works/50001234/chapters/1');
  await page.waitForSelector('#save-link');
  assert.equal(await page.textContent('.paste-title'), 'AO3 work 50001234');
  await page.selectOption('#paste-folder', 'Rec’d by friends');
  await shoot(page, '10-paste');
  await page.click('#save-link');
  await page.waitForSelector('#home h2:text("In your library")');
  assert.deepEqual(cloud.state.saves, [
    { resource: 'link', id: 50001234 },
    { resource: 'folders', id: 50001234, add: ['Rec’d by friends'] },
  ]);
  assert.equal(await page.textContent('#home .tag'), 'Read later');
  await shoot(page, '11-paste-saved');

  await page.fill('#find', '');
  await page.waitForSelector('#home h2:text("Reading now")');
  assert.equal(await page.textContent('#home section:nth-child(2) .t'), 'AO3 work 50001234', 'Read later has the link just saved');

  cloud.state.saves.length = 0;
  await page.fill('#find', 'archiveofourown.org/works/48213377');
  await page.waitForSelector('#home h2:text("In your library")');
  assert.equal(await page.textContent('#home .t'), 'The Long Way Round');
  assert.equal(await page.isVisible('#save-link'), false);
  assert.equal(cloud.state.saves.length, 0);
});

test('signs out', async () => {
  const page = await popup();
  await page.click('#menu-button');
  await page.click('#sign-out');
  assert.match(await page.textContent('h1'), /Save works to Fanficly/);
  for (let i = 0; i < 50 && cloud.state.revoked.length === 0; i++) await new Promise((r) => setTimeout(r, 100));
  assert.deepEqual(cloud.state.revoked.map((r) => [r.token, r.token_type_hint, r.client_id]), [['refresh-1', 'refresh_token', 'https://fanficly.app/oauth/browser.json']], 'sign-out ends the connection on Fanficly Cloud');
});
