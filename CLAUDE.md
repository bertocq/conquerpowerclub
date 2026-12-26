# Conquer Power Club website: notes for AI sessions

Static website for an amateur powerlifting club (AEP/IPF, HQ Oviedo). Site text is Spanish (Spain); code,
comments and this file are English.

## Hard rules

- **No Node.js, no npm, no gems.** Ruby standard library only (`erb`, `json`, `date`, `fileutils`). Output is plain
  HTML + CSS. No JavaScript unless truly necessary (currently none).
- **Never publish profile data without consent.** An athlete's own page, bio, photos and Instagram only appear with
  `"profile": true`, which the club sets only after written consent (guardian consent for minors).
  `"listed": false` removes the athlete and all their results from the public site.
- **Never publish a draft.** `./dev build --draft` writes to `tmp/preview/` (gitignored). Never copy it into `docs/`.
- All internal links are **relative** (use the `u()` / `img()` helpers). The site must work opened via `file://`
  and under the GitHub Pages sub-path `/conquerpowerclub/`. Never write `href="/..."`. Only exception: `404.html`
  (GitHub Pages serves it at the missing URL, so it is rendered with absolute links from `site.json` `basePath`).
- HTML-escape every data value in templates with `h(...)`. Only helper output that is already escaped
  (`athlete_link`, `medal_summary`, `medal_icon`, `partial`) is printed raw.
- Club organisation docs, research notes, reference PDFs and raw research data live in the private sibling repo
  `../org`; never copy them into this public repo.

## Commands

**Never use a local Ruby in this repo** (no `ruby …`, `bundle`, rbenv/asdf/Homebrew Ruby, and don't install
one). Always run the tools through `./dev`, which runs them in a `ruby:4.0-slim` container (Docker via Colima,
`TZ=Europe/Madrid`, passes `BUILD_DATE` through). If Docker isn't responding, tell the user to run `colima start`
rather than falling back to a local Ruby.

```bash
./dev check                     # validate data/ (exit 1 with clear messages on error)
./dev build                     # check data, then regenerate docs/ from scratch (this is what GitHub Pages serves)
./dev build --draft             # tmp/preview/: ALL athletes incl. no consent, yellow banner, noindex, "Borrador" badges
BUILD_DATE=2026-01-01 ./dev build   # override "today" (decides which events are upcoming)
./dev shell                     # bash inside the container
```

The image tag in `dev` is the single place the Ruby version is set. Code must work on Ruby >= 3.0.

After every change: run the check and the build, then review `git diff docs/` before committing. `docs/` is
committed output: commit it together with the source change.

## Copy tone

- Site copy speaks positively: talk about progress, technique and enjoyment, not risk, injuries or problems.

## Layout

- `build.rb`: data model (`Site`: bests, medals, records, groups, stats), view helpers (`View`) and the page list.
- `tools/check_data.rb`: validations (`CheckData.run`), also run by `build.rb`.
- `templates/layout.erb`, `templates/partials/_*.erb`, `templates/pages/*.erb` (ERB, `trim_mode: '-'`).
  Call partials with `partial('name', key: value)`.
- `assets/css/site.css` (single stylesheet), `assets/img/`, `assets/video/` (hero loop + poster; copied to
  `docs/assets/`). Photos: max 1080 px long side, JPEG q~75, metadata stripped; video muted, no audio track, < 2 MB.
- `docs/`: generated, never edit by hand. Contains `.nojekyll` and `404.html`.

## Data files (`data/`)

- `site.json`: name, tagline, description, hqCity, foundedYear, instagramHandle (club IG; DM link is
  `ig.me/m/<handle>`), gymInstagramHandle, basePath (URL path the site is served from, used only by `404.html`:
  `"/conquerpowerclub/"` on GitHub Pages; change to `"/"` if a custom domain serves the site at the root), gymWebsite,
  whatsappNumber (digits, e.g. `"34600000000"`, or `null` to hide every WhatsApp button), email (`null` hides it;
  shown in the footer when set), federation, pricing (aepLicence, firstCompAep3, gymMonthlyMin, gymMonthlyMax, coachMonthly: example figures summed by `cost_total` into the "Empieza" per-section and overall totals), openDay,
  teamPhoto (`{file, alt, eventId}` or null: group photo on the club page), pagePhotos (`{atletas|club|comunidad|empieza|eventos:
  {file, alt, eventId}}`: photo under that page's header, or for `club` in its "Cómo hacerte del club" section and for
  `comunidad` in the club page's history section (after the team-spirit paragraph); same `_photo_figure` partial and credit as teamPhoto).
- `athletes.json`: `{id, name, sex: "M"|"F", startYear, endYear (null = active), openpowerlifting, listed, profile,
  instagram (handle only, or null), bio (text, blank line = new paragraph, or null), photos: [{file, alt}]}`.
- `events.json`: `{id, name, date: "YYYY-MM-DD", city, region, level, organisedByClub, resultsUrl, notes}`. Any event
  may have `photos: [{file, alt, featured, credit}]` (`credit`: photographer's IG handle without @; omitted = the gym's) (files under `assets/img/club/`; shown in a collapsed gallery on its
  card; `featured: true` photos of the most recent past event with featured photos make the home "El club en acción" strip,
  unless site.json `homePhotos` lists event photo files, from any events, in display order).
  Organised events may also have `chronicle` (text or null) and `stats: {athletes, clubs, spectators}` or null. An
  event is "upcoming" when its date is after the build date. Photo alts describe the scene without naming people.
- `results.json`: one row per athlete per event: `{eventId, athleteId, division, weightClass, bodyweight, squat,
  bench, deadlift, total, place, event: "SBD"|"B"|..., medal: "gold"|"silver"|"bronze"|null, trophies: []}`.
  Weight classes use IPF notation: `-83`, `120+`, `84+`. Totals only count for `SBD`.
  IPF GL points (`Site#gl_points`) are computed from SBD `total` + `bodyweight` with the **classic** coefficients
  (there is no equipment field; the club competes in classic). The athletes page shows each athlete's best GL.
- `locations.json` (gyms, `hq: true` for the seat), `shop.json` (`status: "on-sale"|"past"`; current items are
  placeholders), `sponsors.json` (`tiers`, `sponsors` with `visible`).
- `gear.json`: gear on the "Empieza" page: `{checkedOn: "YYYY-MM-DD", ipfApprovedList: {name, url} (linked from the
  price note), items: [{id, section: "minimo"|"material"|"competir" (#minimo footwear, #material cards, #competir
  "Material para competir" cards), name, what, options: [{model (Spanish product name, no English), price (EUR number,
  0 = what you already have, or null), and optional tier: "recommended" (shown as
  Recomendado), store, url (plain, no tracking parameters; omitted = no link), ipfApproved (true prints
  "homologado IPF"), photos: [{file, alt, credit: {author, license, url} (shown for CC BY/BY-SA photos)}]}]}]}`.
  `options` may be empty (explanation only). Section totals read option prices from here (`gear_cost`: one-off,
  cheapest to dearest option; `#material` counts only the cheapest); items with no price are left out of the totals.
  Packshots live under `assets/img/empieza/material/` or `minimo/` (max 600 px, metadata stripped). Store prices are
  the EUR prices seen on the store's own product page (the `#minimo` deadlift shoes are an approximate figure);
  set `ipfApproved` from the IPF Approved List; update `checkedOn` whenever prices are rechecked (the page prints
  its month and year).
- Image paths in data are relative to `assets/img/` (e.g. `"shop/x.svg"`, `"athletes/<id>-1.jpg"`).

## Common tasks

**Add a competition's results**
1. Add the event to `events.json` (unique kebab-case id, ISO date, level, `resultsUrl` of the official AEP page).
2. Add one row per club athlete to `results.json` (take numbers from the official AEP table). New athletes go in
   `athletes.json` with `"listed": true, "profile": false` unless told otherwise.
3. Set `medal` from the place in the athlete's class and division (1 gold, 2 silver, 3 bronze).
4. `./dev check && ./dev build`, then review the `docs/` diff.

**Grant consent for a profile page**: set `"profile": true` (and `"listed": true`), optionally `bio`, `instagram`,
`photos` (files under `assets/img/athletes/`). Build: `docs/atletas/<id>.html` appears and the name gets linked.

**Revoke consent**: set `"profile": false` (and clear `bio`, `instagram`, `photos`), or `"listed": false` to remove
the athlete entirely. Rebuild: `build.rb` wipes `docs/` first, so the old page is deleted. Commit the deletion.

## Design

- **Mobile-first.** Base CSS targets ~360–390px phones; desktop is the enhancement (`min-width` media queries).
  Most visitors arrive from Instagram on their phone. Every layout/table/component change must work without
  horizontal page scroll at 360px first. Prefer stacked cards over wide tables on mobile (records, athletes and
  profile history render cards/lists on phones and the full table only from a breakpoint). Do not rely on `title`
  tooltips or hover: they do not work on touch.
- Brand is monochrome (black, greys, white), matching the Conquer kit and conquerfitclub.es. All colours are CSS
  custom properties in `:root` of `assets/css/site.css`; do not add hex values elsewhere. Only the draft banner
  (yellow) and the WhatsApp button (green) are off-brand on purpose.
- Fonts are **self-hosted** (`assets/fonts/*.woff2`, declared in `assets/css/fonts.css`, latin subset, SIL OFL):
  Anton (display), Barlow Condensed (nav, buttons, labels), Barlow (body). Never load fonts or any other asset from
  third-party servers (Google Fonts, CDNs): the site makes no external requests, so it needs no cookie/consent banner.

## Brand

- Club logo (crowned skull, "Power Club Conquer"): `assets/img/brand/` (`logo-160.jpg` header, `logo-480.jpg`
  footer, `favicon-48.png`, `apple-touch-icon.png`), generated from the official square JPG kept outside the repo.
