/*
 * Reads the AO3 page the reader has open, in their own browser: the work on a
 * work page, or every work blurb on a list page (search, tags, bookmarks,
 * Marked for Later, history, series, collections). It only reads the page
 * already loaded and never asks AO3 for anything. The markup follows AO3's
 * own views, as the apps' parsers do (apple/Fanficly/Networking/HTMLParsers).
 *
 * Injected into the tab with scripting.executeScript, so it is a plain script
 * that sets one global.
 */
(() => {
  const AO3_HOSTS = /^(?:www\.)?(?:archiveofourown\.org|ao3\.org)$/i;
  const RATINGS = ['General Audiences', 'Teen And Up Audiences', 'Mature', 'Explicit', 'Not Rated'];
  const WARNINGS = [
    'No Archive Warnings Apply',
    'Creator Chose Not To Use Archive Warnings',
    'Graphic Depictions Of Violence',
    'Major Character Death',
    'Rape/Non-Con',
    'Underage',
  ];
  const CATEGORIES = ['F/F', 'F/M', 'Gen', 'M/M', 'Multi', 'Other'];
  const MONTHS = { Jan: 0, Feb: 1, Mar: 2, Apr: 3, May: 4, Jun: 5, Jul: 6, Aug: 7, Sep: 8, Oct: 9, Nov: 10, Dec: 11 };
  const MAX = { text: 1000, tag: 500, summary: 20000, tags: 300 };

  const EMPTY = { querySelector: () => null, querySelectorAll: () => [] };
  const clean = (s, max = MAX.text) => (s ?? '').replace(/\s+/g, ' ').trim().slice(0, max);
  /** A summary's text, a line per paragraph. */
  const blockText = (el) => {
    if (!el) return '';
    const paragraphs = [...el.querySelectorAll('p')].map((p) => clean(p.textContent, MAX.summary)).filter(Boolean);
    return (paragraphs.length ? paragraphs.join('\n') : clean(el.textContent, MAX.summary)).slice(0, MAX.summary);
  };
  const texts = (root, selector, limit = MAX.tags) =>
    [...root.querySelectorAll(selector)].map((el) => clean(el.textContent, MAX.tag)).filter(Boolean).slice(0, limit);
  const count = (root, selector) => {
    const digits = (root.querySelector(selector)?.textContent ?? '').replace(/[^\d]/g, '');
    return digits ? Number(digits) : null;
  };

  /** 12345 from /works/12345, /works/12345/chapters/6 or a full link; null for anything else. */
  function workId(href) {
    const m = /\/works\/(\d+)(?:[/?#]|$)/.exec(href ?? '');
    return m ? Number(m[1]) : null;
  }

  /** The AO3 login from /users/<login>/pseuds/<pseud>; "" for anonymous works. */
  function authorLogin(href) {
    const m = /\/users\/([^/?#]+)/.exec(href ?? '');
    if (!m) return '';
    try {
      return decodeURIComponent(m[1]);
    } catch {
      return m[1];
    }
  }

  /** "18/18" → 18 and 18; "5/?" → 5 and null. */
  function chapters(text) {
    const [written, total] = (text ?? '').split('/').map((p) => p.replace(/[^\d?]/g, ''));
    const w = /^\d+$/.test(written ?? '') ? Number(written) : null;
    const t = total === undefined ? w : /^\d+$/.test(total) ? Number(total) : null;
    return { chaptersWritten: w, chaptersTotal: t };
  }

  /** 2024-03-12 (work pages) or 12 Mar 2024 (blurbs) as an ISO date at midnight UTC. */
  function date(text) {
    const s = clean(text);
    let m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
    if (m) return valid(Date.UTC(+m[1], +m[2] - 1, +m[3]));
    m = /^(\d{1,2}) ([A-Z][a-z]{2}) (\d{4})$/.exec(s);
    if (m && m[2] in MONTHS) return valid(Date.UTC(+m[3], MONTHS[m[2]], +m[1]));
    return null;
  }
  const valid = (t) => (Number.isFinite(t) ? new Date(t).toISOString().replace('.000Z', 'Z') : null);

  function authors(root) {
    const anchors = [...root.querySelectorAll('a[rel="author"]')];
    return {
      author: clean(anchors.map((a) => a.textContent.trim()).join(', '), 500) || (anchors.length ? '' : 'Anonymous'),
      authorUsername: clean(authorLogin(anchors[0]?.getAttribute('href')), 200),
    };
  }

  function complete(chapterCounts) {
    return chapterCounts.chaptersWritten !== null && chapterCounts.chaptersWritten === chapterCounts.chaptersTotal;
  }

  /** A work page (any chapter of it, or the entire work). */
  function readWork(doc, id) {
    const meta = doc.querySelector('dl.work.meta');
    const preface = doc.querySelector('#workskin .preface.group') ?? doc.querySelector('.preface.group');
    const title = clean(preface?.querySelector('h2.title')?.textContent);
    if (!meta || !preface || !title) return null;
    const stats = meta.querySelector('dl.stats') ?? meta;
    const counts = chapters(stats.querySelector('dd.chapters')?.textContent);
    const statusLabel = clean(stats.querySelector('dt.status')?.textContent).toLowerCase();
    const published = date(stats.querySelector('dd.published')?.textContent);
    return {
      ao3Id: id,
      title,
      ...authors(preface.querySelector('.byline') ?? preface),
      summary: blockText(preface.querySelector('.summary blockquote')),
      rating: texts(meta, 'dd.rating a.tag', 1)[0] ?? '',
      warnings: texts(meta, 'dd.warning a.tag', 10),
      categories: texts(meta, 'dd.category a.tag', 10),
      fandoms: texts(meta, 'dd.fandom a.tag', 100),
      relationships: texts(meta, 'dd.relationship a.tag', 200),
      characters: texts(meta, 'dd.character a.tag', 200),
      freeforms: texts(meta, 'dd.freeform a.tag', 300),
      language: clean(meta.querySelector('dd.language')?.textContent, 100),
      words: count(stats, 'dd.words'),
      ...counts,
      complete: statusLabel.startsWith('completed') || complete(counts),
      kudos: count(stats, 'dd.kudos'),
      hits: count(stats, 'dd.hits'),
      bookmarks: count(stats, 'dd.bookmarks'),
      comments: count(stats, 'dd.comments'),
      published,
      updated: date(stats.querySelector('dd.status')?.textContent) ?? published,
    };
  }

  /** One work blurb on a list page; null for series, external and deleted works. */
  function readBlurb(li) {
    const head = li.querySelector(':scope > div.header') ?? li;
    const heading = head.querySelector('h4.heading');
    const titleLink = [...(heading?.querySelectorAll('a') ?? [])].find((a) => workId(a.getAttribute('href')) !== null);
    const fromId = /^work_(\d+)$/.exec(li.id ?? '');
    const id = fromId ? Number(fromId[1]) : workId(titleLink?.getAttribute('href'));
    const title = clean(titleLink?.textContent);
    if (!id || !title) return null;
    const required = texts(head, 'ul.required-tags span.text', 20).flatMap((t) => t.split(/,\s*/));
    const stats = li.querySelector(':scope > dl.stats') ?? EMPTY;
    const counts = chapters(stats.querySelector('dd.chapters')?.textContent);
    const updated = date(head.querySelector('p.datetime')?.textContent);
    return {
      ao3Id: id,
      title,
      ...authors(heading),
      summary: blockText(li.querySelector(':scope > blockquote.summary')),
      rating: required.find((t) => RATINGS.includes(t)) ?? '',
      warnings: required.filter((t) => WARNINGS.includes(t)),
      categories: required.filter((t) => CATEGORIES.includes(t)),
      fandoms: texts(head, 'h5.fandoms a.tag', 100),
      relationships: texts(li, ':scope > ul.tags li.relationships a.tag', 200),
      characters: texts(li, ':scope > ul.tags li.characters a.tag', 200),
      freeforms: texts(li, ':scope > ul.tags li.freeforms a.tag', 300),
      language: clean(stats.querySelector('dd.language')?.textContent, 100),
      words: count(stats, 'dd.words'),
      ...counts,
      complete: required.includes('Complete Work') || complete(counts),
      kudos: count(stats, 'dd.kudos'),
      hits: count(stats, 'dd.hits'),
      bookmarks: count(stats, 'dd.bookmarks'),
      comments: count(stats, 'dd.comments'),
      published: null,
      updated,
    };
  }

  /**
   * What the page shows: { kind: "work", works: [one] }, { kind: "list",
   * works }, or { kind: "none" } on any other page, AO3's adult-content
   * notice, or a site that isn't AO3.
   */
  function read(doc, href) {
    let url;
    try {
      url = new URL(href);
    } catch {
      return { kind: 'none', works: [] };
    }
    if (url.protocol !== 'https:' || !AO3_HOSTS.test(url.hostname)) return { kind: 'none', works: [] };
    const id = /^\/(?:collections\/[^/]+\/)?works\/(\d+)(?:\/|$)/.exec(url.pathname);
    if (id) {
      const work = readWork(doc, Number(id[1]));
      return work ? { kind: 'work', works: [work] } : { kind: 'none', works: [] };
    }
    const seen = new Set();
    const works = [];
    for (const li of doc.querySelectorAll('li.work.blurb, li.bookmark.blurb, li.reading.blurb')) {
      // A blurb inside another (say, markup in a summary or a bookmark note) is never a work of its own.
      if (li.parentElement?.closest('li.blurb')) continue;
      const work = readBlurb(li);
      if (!work || seen.has(work.ao3Id)) continue;
      seen.add(work.ao3Id);
      works.push(work);
      if (works.length === 100) break;
    }
    return works.length ? { kind: 'list', works } : { kind: 'none', works: [] };
  }

  globalThis.FanficlyAO3 = { read, workId, authorLogin, chapters, date };
})();
