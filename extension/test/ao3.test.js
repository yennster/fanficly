import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';

const source = readFileSync(new URL('../src/ao3.js', import.meta.url), 'utf8');
const fixture = (name) => readFileSync(new URL(`fixtures/${name}`, import.meta.url), 'utf8');

function read(html, url) {
  const dom = new JSDOM(html, { url, runScripts: 'outside-only' });
  dom.window.eval(source);
  return JSON.parse(JSON.stringify(dom.window.FanficlyAO3.read(dom.window.document, url)));
}

test('reads a work page, from any chapter', () => {
  for (const url of ['https://archiveofourown.org/works/40211873', 'https://archiveofourown.org/works/40211873/chapters/100943?view_adult=true#main', 'https://archiveofourown.org/collections/sea/works/40211873']) {
    const page = read(fixture('work.html'), url);
    assert.equal(page.kind, 'work');
    assert.deepEqual(page.works[0], {
      ao3Id: 40211873,
      title: "The Lighthouse Keeper's Almanac",
      author: 'harbor (quill and), tide',
      authorUsername: 'quill and',
      summary: 'Mira keeps the light.\nJuno keeps everything else.',
      rating: 'Mature',
      warnings: ['No Archive Warnings Apply'],
      categories: ['M/M', 'F/M'],
      fandoms: ['Starfall Academy (TV)'],
      relationships: ['Mira Vance/Juno Hale'],
      characters: ['Mira Vance', 'Juno Hale'],
      freeforms: ['Slow Burn', 'Found Family'],
      language: 'English',
      words: 84210,
      chaptersWritten: 18,
      chaptersTotal: 18,
      complete: true,
      kudos: 3402,
      hits: 23456,
      bookmarks: 100,
      comments: 234,
      published: '2024-01-15T00:00:00Z',
      updated: '2024-03-12T00:00:00Z',
    });
  }
});

test('never sends the story itself', () => {
  const page = read(fixture('work.html'), 'https://archiveofourown.org/works/40211873');
  assert.doesNotMatch(JSON.stringify(page), /Story text|First Light/);
});

test('reads every work on a list page once, and skips series, deleted works, repeats and blurbs planted in a summary', () => {
  const page = read(fixture('list.html'), 'https://archiveofourown.org/users/reader/readings?show=to-read');
  assert.equal(page.kind, 'list');
  assert.deepEqual(page.works.map((w) => w.ao3Id), [12345, 67890, 555]);
  const [first, anonymous, bookmark] = page.works;
  assert.equal(first.title, 'Seven Ways to Say Stay');
  assert.equal(first.author, 'tidepoolwriter');
  assert.equal(first.rating, 'Teen And Up Audiences');
  assert.deepEqual(first.warnings, ['Graphic Depictions Of Violence', 'Major Character Death']);
  assert.deepEqual(first.categories, ['F/M', 'M/M']);
  assert.deepEqual(first.fandoms, ['Starfall Academy (TV)']);
  assert.equal(first.words, 12900);
  assert.equal(first.kudos, 1234, 'markup in a summary never stands in for the stats');
  assert.equal(first.chaptersWritten, 7);
  assert.equal(first.complete, true);
  assert.equal(first.updated, '2024-03-12T00:00:00Z');
  assert.equal(anonymous.author, 'Anonymous');
  assert.equal(anonymous.chaptersTotal, null);
  assert.equal(anonymous.complete, false);
  assert.equal(bookmark.author, 'ember (moss)');
  assert.equal(bookmark.authorUsername, 'moss');
  assert.equal(bookmark.complete, true);
});

test('reads nothing anywhere but AO3, or on a page without works', () => {
  assert.equal(read(fixture('work.html'), 'https://archiveofourown.org.example.com/works/1').kind, 'none');
  assert.equal(read(fixture('work.html'), 'http://archiveofourown.org/works/1').kind, 'none');
  assert.equal(read(fixture('list.html'), 'https://example.com/works').kind, 'none');
  assert.equal(read('<html><body><p>This work could have adult content.</p></body></html>', 'https://archiveofourown.org/works/1').kind, 'none');
  assert.equal(read('<html><body></body></html>', 'https://archiveofourown.org/').kind, 'none');
});

test('reads dates and chapter counts as AO3 writes them', () => {
  const dom = new JSDOM('', { runScripts: 'outside-only' });
  dom.window.eval(source);
  const { date, chapters } = dom.window.FanficlyAO3;
  assert.equal(date('05 Feb 2019'), '2019-02-05T00:00:00Z');
  assert.equal(date('2019-02-05'), '2019-02-05T00:00:00Z');
  assert.equal(date('soon'), null);
  assert.deepEqual({ ...chapters('5/?') }, { chaptersWritten: 5, chaptersTotal: null });
  assert.deepEqual({ ...chapters('1,204/1,204') }, { chaptersWritten: 1204, chaptersTotal: 1204 });
});
