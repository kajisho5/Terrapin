# Terrapin design system

[日本語](#terrapin-のデザインシステム)

This folder collects the design that is already decided and shipped: the app's screens, the Finder badges, the app icon (S2 "The Shell Log"), the logo (L2 "git log") and the introduction site (option D "Menu and Shell", https://kajisho5.github.io/Terrapin/ ). Nothing here is new design. Every value is copied from the real files, and where the app and the site disagree, the disagreement is listed below instead of being smoothed over.

| File | What it is |
|---|---|
| `tokens.json` | The values. Each token names the file and the exact text it came from (`source.file`, `source.find`). Edit this file first. |
| `build.py` | Generates the files below from `tokens.json` (Python standard library only). `--check` writes nothing and fails if an output is stale or a source text has moved. |
| `tokens.css` | Generated. CSS custom properties (`--tp-…`), dark by default, light through `data-theme="light"` or the system setting (the same selectors as `site/src/styles/site.css`). |
| `theme-map.md` | Generated. Which name in `App/Sources/UI/Theme.swift` (and `LogColors`, `BadgeIcon`) is which token. `Theme.swift` itself is not changed. |
| `index.html` | The specimen page. One file, no external requests: `tokens.css`, the icon, logo, badge images and screenshots are inlined by `build.py`. Open it in a browser. |
| `capture.mjs` | Takes two review images: `docs/design/design-system.png` (desktop 1440px, light) and `docs/design/design-system-phone.png` (phone 390px, dark). Each shows the top of the page; open `index.html` for the whole page |
| `test_build.py` | Tests: sources still match, generated files are up to date, badge images match the tokens, the page loads nothing from outside. |

```sh
python3 design-system/build.py            # regenerate after editing tokens.json
python3 -m unittest discover -s design-system -p 'test_*.py'
node design-system/capture.mjs            # review image (Playwright is already installed)
```

None of this is part of the app build (`project.yml` does not include `design-system/`) or the site build (`site/` does not import it yet).

Token counts:

<!-- BEGIN generated:counts -->
| Group | Tokens |
|---|---|
| color | 49 |
| font | 9 |
| font-size | 22 |
| line-height / letter-spacing | 7 |
| space | 20 |
| size | 20 |
| radius | 9 |
| border | 4 |
| shadow | 1 |
| motion | 5 |
| breakpoint | 3 |
| total | 149 |
<!-- END generated:counts -->

## Principles

- **A plate is a commit.** The icon is a shell seen from above. The plates along the back are commits; the front one is HEAD.
- **Yellow is HEAD, and only HEAD.** `#F7CB46` is used for the front plate, the dot of the i in the logo, the site's current menu item, and the HEAD label in the app's Log and Revision Graph. It is never a text colour (on the light ground it would be 1.31:1).
- **Stay in Finder.** The entry points are the hexagonal badges and the real wording of the Finder shortcut menu. The app's windows use macOS system colours and standard controls; only the diff colours and the badges are Terrapin's own (`Theme.swift`: "基本は macOS 標準の色に任せ、差分とバッジだけ自前で決める").
- **Motion has a meaning.** On the site, each chapter you read lights one plate, from the back to the front, and the last one makes the app icon. Only the fill colour changes. With reduced motion, nothing moves and the finished icon is shown.

## Colour

Brand colours (from `docs/design/logo/README.md`, also in the icon SVG):

| Name | Value | Used for |
|---|---|---|
| sumi 墨 | `#25262B` | Logo text and logo tile on light grounds, bottom of the icon tile, site text (light) |
| sumi-ground 墨の地 | `#1C1D21` | Site ground (dark), OGP image. Not a logo colour |
| kinari 生成り | `#F2ECDF` | Shell plates, logo text on dark grounds, site ground (light) |
| head 黄 | `#F7CB46` | HEAD only |
| icon-tile-top | `#393B42` | Top of the icon tile's vertical gradient (to sumi). The only gradient anywhere |

Site colours by appearance (`site.css` `:root`, light block): bg, surface, ink, ink2, rule, plate-dim, plate-lit, head, on-head, chip-bg, chip-ink, shot-edge, focus. Values are in `tokens.json` and `tokens.css`.

App colours: the six status colours (below), the diff colours (`Theme.addedBackground` … `Theme.inlineChange`, light and dark), and macOS system colours with no fixed value (`controlBackgroundColor` for panels, `separatorColor`, `selectedContentBackgroundColor` for selection, `accentColor`, `systemGreen`/`systemPurple`/`systemOrange` for ref labels, `.red`/`.orange`/`.green` for error, warning and success text). The HEAD label in Log and Revision Graph uses the brand yellow with sumi text (`Theme.head`, `Theme.onHead`), and the graph lanes are seven system colours plus one fixed brown in place of yellow (`Theme.graphLaneBrown`). See `theme-map.md`.

## Typography

| Role | Site | App |
|---|---|---|
| Headings | System sans (SF Pro on Apple devices), h1 600, h2 700, tracking −0.04em / −0.03em. Japanese headings: no tracking, `palt` | `Font.system` 14 semibold (window headers) |
| Body | System sans 17px / 1.55 (19px desktop). Japanese 16px / 1.85, `line-break: strict` | `Font.system` 12 (rows), 11 (secondary), 10 semibold (labels), 13 (message field) |
| Monospace | JetBrains Mono 2.304 (subset, 400–700, served by the site): menu items, chips, the HEAD line | SF Mono 12 (`Theme.monospaced`): paths, diff, hashes, git output |
| Logo | JetBrains Mono Bold, outlined into paths (never set as live text) | — |

The site loads no Japanese web font; Apple devices use Hiragino Sans. The app uses fixed point sizes rather than Dynamic Type styles, except a few `.footnote`, `.callout`, `.caption` and `.headline`.

## Space, size and radius

- App spacing steps in use (pt): 2, 3, 4, 6, 8, 10, 12, 14, 16, 20. 14 is the usual window inset; 10 the usual vertical padding. There is no named scale in the code.
- App sizes (pt): badge 16, Log row 24, list row 22, diff row 20, diff line-number column 46, ref label height 16, toolbar 46, diff header 34, commit message field 104, commit buttons 190 wide. Commit window: file list 260–560 (ideal 372) on the left, diff at least 320 on the right, message below.
- Site: no spacing scale (about 30 distinct values in `site.css`). Layout values: gutter 20px (56px from 1024px), section padding 56px (96px), right rail 392px (420px from 1600px) with a gap of 88px (120px), max width 1360px (1520px), text measure 34em.
- Breakpoints (site): 1024px (desktop layout), 1600px (wider margins), 700px (the Commit screenshot is cropped below this).
- Radius: app 3 (ref labels, marks), 4, 6 (text fields, branch pill, framed boxes). Site 3 (HEAD tag), 4 (chips, tags), 6 (segmented control, menu items), 8 (download button), 10 (menu panel, screenshot frame). Icon tile 185.4 on an 824 body (1024 canvas).
- Borders: 1px hairlines (`separatorColor` in the app, `--rule` on the site); site button 1.5px; badge edge 9% of the badge size.
- Shadow: none in the app UI and none in `site.css`. The only shadow is baked into the icon (down 12, blur 28, black 50% on the 1024 canvas).

## Icon

S2 "The Shell Log", built into the app. Details and the reasons for each size: `docs/design/icons/README.md`; sheet: `docs/design/icon-final.png`.

- 1024 canvas, 824×824 rounded tile (100 margin), tile gradient `#393B42` → `#25262B`, kinari shell, yellow front plate, plate seams 36.
- 128px and up: the 1024 drawing scaled. 64px and 32px: dedicated drawings (2px seams, larger yellow plate at 32). 16px: hand-placed pixels.
- Menu bar and Finder toolbar: template image (black and transparent), 16pt; HEAD is shown by shape only.
- The `.icon` (Icon Composer) format is not used; whether macOS 26 puts the classic icon in a grey frame is not verified.

## Logo

L2 "git log": JetBrains Mono Bold lowercase `terrapin`, with the dot of the i replaced by the yellow HEAD hexagon; the symbol is the S2 shell. `docs/design/logo/README.md` is the rule book; in short:

- Light grounds: `*-light` (kinari shell on a sumi rounded tile, sumi text). Dark grounds: `*-dark` (bare kinari shell, kinari text). One colour only where colour is impossible; white one-colour on coloured grounds.
- Clear space: one quarter of the logo's height on every side.
- Minimum: horizontal 20px high; at 32px and below use `horizontal-small-*` / `symbol-small-*`; symbol alone down to 16px; stacked needs a 48px symbol.
- Don't stretch, slant, re-space or retype the word (kerning and the i dot are tuned); don't recolour, add gradients, shadows or outlines; don't use yellow for text; don't swap the light and dark versions; don't use a bare sumi shell on light grounds (it reads as a football).

## Finder badges

Hexagon ("shell") badges, 16pt with @1x and @2x images in `FinderSyncExtension/Resources/Assets.xcassets`, drawn in the app by `BadgeIcon` with the same colours. A folder shows the highest-priority state inside it.

| Priority | State | Colour | Symbol | English | Japanese |
|---|---|---|---|---|---|
| 1 | conflict | `#E5484D` | `!` (exclamationmark) | Conflicted | 競合 |
| 2 | modified | `#F08A24` | pencil | Modified | 変更 |
| 3 | added | `#2F81F7` | `+` (plus) | Added | 追加 |
| 4 | untracked | `#8B93A1` | `?` (questionmark) | Untracked | 未追跡 |
| 5 | clean | `#2FA84F` | checkmark | Unchanged | 変更なし |
| 6 | ignored | `#6F6F76` | `−` (minus) | Ignored | 無視 |

- Not by colour alone: every state has its own white symbol, so the badges can be told apart without colour. Two greys (untracked, ignored) are separated by `?` and `−`.
- White edge: 9% of the size (`lineWidth: size * 0.09`, 1.44pt at 16pt; `docs/DESIGN.md` 7.4 says 1.5px).
- Shape of the Finder images (@2x, 32×32): a hexagon 28 wide and 32 high, white edge 3px. The site draws the same shape (`Home.astro`: outer hexagon 28×32, edge 2.88 = 9%, symbols as paths traced from the images) in priority order. `BadgeIcon` in the app draws its hexagon as wide as tall (see differences, 9).
- `conflict`, `modified` and `added` always propagate to parent folders; `untracked` by setting (default on); `clean` only when nothing higher; `ignored` never.

## Components

Only parts that exist. App parts are standard SwiftUI/AppKit controls; the specimen page draws approximations of their system colours and says so.

| Part | Where it is | Facts |
|---|---|---|
| Button | `CommitWindow.swift` (`CommitBottomBar`) | Primary action `.borderedProminent`, `.controlSize(.large)`, 190 wide, title semibold with the shortcut at 11pt, 75% opacity (`⌘↩`, `⇧⌘↩`) |
| List row | `CommitFileRow` | Height 22, spacing 8: checkbox, `BadgeIcon` 16, path in 12pt mono (folder part secondary), `+n` / `−n` in 11pt mono diff colours |
| Selection | `LogRowView`, `Theme.rowText` | `selectedContentBackgroundColor` when the list has focus, `unemphasizedSelectedContentBackgroundColor` when not; text switches to `alternateSelectedControlTextColor` |
| Diff row | `DiffViews.swift` | Row 20, line numbers 46 wide, marker column 16 (`+` / `−`), added/removed backgrounds and text from `Theme`, word changes highlighted with `inlineChange`, hunk header on `controlBackgroundColor` |
| Status mark | `BadgeIcon`, `RefLabel` | Badge as above. Ref labels: 10pt semibold, height 16, radius 3; HEAD filled yellow with sumi text and a sumi edge at 60%, the current branch filled green with white text, others tinted 16% with a 60% border |
| Text field | `MessageEditor`, `TextField(.roundedBorder)` | Message field 104 high, radius 6, `textBackgroundColor`, 1px separator border, placeholder 13pt tertiary |
| Branch pill | `BranchPill` | Height 24, radius 6, accent text, panel fill, 1px border |
| Confirm dialog | `NSAlert` (`DailyAlert.confirm`) | Action button first, "キャンセル" second; `.warning` for destructive actions, `.informational` otherwise |
| Window header | `HistoryHeader` | Title 14 semibold, subtitle 11 secondary, padding 14 × 10 |
| Site menu and shell | `site/src/components/Home.astro` | One item = one chapter = one plate. Panel radius 10, items radius 6, JetBrains Mono, hexagon 11×12 per item. States: unread `--dim`, read `--lit`, current yellow fill with `--on-head` text |
| Site strip | same | Phone only, sticky, 46px: small shell, yellow HEAD tag, current item, "n/7" |
| Site chip, tag, button, segmented control | `site.css` | Chip: chip-bg, radius 4, mono 13px. Tag: 12px outline, radius 4. Download: 1.5px outline, radius 8. Segmented: 1px rule, radius 6, selected = chip colours |

## Motion

| Where | What | Duration / easing | Reduced motion |
|---|---|---|---|
| Site shell and menu | Fill of the plates and the current item change when a chapter's top crosses 45% of the viewport (IntersectionObserver) | 0.35s ease (fill only) | `prefers-reduced-motion: reduce`, no JavaScript or no IntersectionObserver: no motion, finished icon and all items shown |
| App merge editor | Scroll to the current conflict | 0.15s ease-in-out | Reduce Motion on (`accessibilityReduceMotion`): moves without animation |

The site never moves position or size, and never hijacks scrolling.

## Wording

These rules are taken from `README.md`, `README.ja.md`, `CONTRIBUTING.md`, `docs/site/DESIGN.md` 1.4 and the site copy. The glossary of the app's English and Japanese is in `docs/LOCALIZATION.md`.

English:
- The menu is the "shortcut menu"; the action is "Control-click" (README adds "or click with two fingers on a trackpad or with the secondary mouse button").
- Operation names stay as they are in the menu: Commit, Pull, Push, Sync, Diff, Show Log, Settings... (with the ellipsis), Terrapin ▸.
- Sentence case; no all-caps small headings (they break words like "macOS").
- Facts only: "not released yet", "not yet verified". No promises of features that do not exist.

Japanese (details in the Japanese half below):
- 「ショートカットメニュー」 and 「Control キーを押しながらクリック」.
- Never 「版」; always 「バージョン」 (comments included).
- Operation names stay in English (Commit, Pull and so on).
- A half-width space between Japanese and Latin letters or digits; headings break at phrase boundaries.
- Japanese sentences are edited with the Yomiyasu procedure (https://github.com/nanaism/yomiyasu ).
- Example names are fictitious (sample-shop, feature/payment, Test User, example.com).

Badge words: Conflicted / 競合, Modified / 変更, Added / 追加, Untracked / 未追跡, Unchanged / 変更なし, Ignored / 無視. The same words are used in the app (`BadgeState.label`, the String Catalog), the site, the READMEs and `tokens.json`. Compared with Git's own words in `git status`: modified, added ("new file" in the long format), untracked and ignored are the same; Git says "unmerged" ("both modified") for conflicted and "unmodified" for unchanged.

## Accessibility

Contrast, computed with the WCAG 2.x formula by `build.py` (text 4.5:1, focus ring and non-text marks 3:1; "shape, not text" rows are read by shape):

<!-- BEGIN generated:contrast -->
| Appearance | Pair (foreground / background) | Colours | Ratio | Target |
|---|---|---|---|---|
| dark | site text / ground | `#F2ECDF` on `#1C1D21` | 14.30:1 | 4.5:1 pass |
| dark | site secondary text / ground | `#B4AEA2` on `#1C1D21` | 7.63:1 | 4.5:1 pass |
| dark | site secondary text / surface | `#B4AEA2` on `#24252A` | 6.93:1 | 4.5:1 pass |
| dark | site current item (on-head / head) | `#1C1D21` on `#F7CB46` | 10.89:1 | 4.5:1 pass |
| dark | site chip text / chip | `#F2ECDF` on `#2E3036` | 11.20:1 | 4.5:1 pass |
| dark | site focus ring / ground | `#F7CB46` on `#1C1D21` | 10.89:1 | 3.0:1 pass |
| dark | site HEAD plate / ground | `#F7CB46` on `#1C1D21` | 10.89:1 | shape, not text |
| dark | site HEAD plate / unread plate | `#F7CB46` on `#383A41` | 7.34:1 | shape, not text |
| light | site text / ground | `#25262B` on `#F2ECDF` | 12.83:1 | 4.5:1 pass |
| light | site secondary text / ground | `#5B5C63` on `#F2ECDF` | 5.65:1 | 4.5:1 pass |
| light | site secondary text / surface | `#5B5C63` on `#FAF7F0` | 6.22:1 | 4.5:1 pass |
| light | site current item (on-head / head) | `#25262B` on `#F7CB46` | 9.77:1 | 4.5:1 pass |
| light | site chip text / chip | `#F2ECDF` on `#25262B` | 12.83:1 | 4.5:1 pass |
| light | site focus ring / ground | `#25262B` on `#F2ECDF` | 12.83:1 | 3.0:1 pass |
| light | site HEAD plate / ground | `#F7CB46` on `#F2ECDF` | 1.31:1 | shape, not text |
| light | site HEAD plate / unread plate | `#F7CB46` on `#D8D0BF` | 1.01:1 | shape, not text |
| light | app diff added text / added row | `#116329` on `#DDF4E4` | 6.38:1 | 4.5:1 pass |
| light | app diff removed text / removed row | `#A11B1B` on `#FFE3E3` | 6.45:1 | 4.5:1 pass |
| dark | app diff added text / added row | `#7EE2A0` on `#12351F` | 8.54:1 | 4.5:1 pass |
| dark | app diff removed text / removed row | `#FF9A9A` on `#40191B` | 7.53:1 | 4.5:1 pass |
| both | badge symbol (white) / conflict (non-text) | `#FFFFFF` on `#E5484D` | 3.91:1 | 3.0:1 pass |
| both | badge symbol (white) / modified (non-text) | `#FFFFFF` on `#F08A24` | 2.51:1 | 3.0:1 FAIL |
| both | badge symbol (white) / added (non-text) | `#FFFFFF` on `#2F81F7` | 3.75:1 | 3.0:1 pass |
| both | badge symbol (white) / untracked (non-text) | `#FFFFFF` on `#8B93A1` | 3.09:1 | 3.0:1 pass |
| both | badge symbol (white) / clean (non-text) | `#FFFFFF` on `#2FA84F` | 3.07:1 | 3.0:1 pass |
| both | badge symbol (white) / ignored (non-text) | `#FFFFFF` on `#6F6F76` | 4.99:1 | 3.0:1 pass |
| both | app HEAD label text (sumi) / HEAD label (yellow) | `#25262B` on `#F7CB46` | 9.77:1 | 4.5:1 pass |
| light | app graph lane brown / Log ground (textBackgroundColor, about #FFFFFF) | `#8B6A3E` on `#FFFFFF` | 4.97:1 | 3.0:1 pass |
| dark | app graph lane brown / Log ground (textBackgroundColor, about #1E1E1E) | `#C29A6B` on `#1E1E1E` | 6.45:1 | 3.0:1 pass |
| both | HEAD yellow / kinari (logo i dot on light; it has a sumi ring) | `#F7CB46` on `#F2ECDF` | 1.31:1 | shape, not text |
| both | HEAD yellow / sumi (icon) | `#F7CB46` on `#25262B` | 9.77:1 | shape, not text |
<!-- END generated:contrast -->

- Badge symbols are white on the badge colour. On `modified` (`#F08A24`) the symbol is 2.51:1, under the 3:1 guide for non-text contrast; `clean` and `untracked` are just over 3:1. The badge is still told apart by its symbol and the white edge. Changing the colour would change the Finder images, so it is left for the owner.
- Yellow on the light ground is 1.31:1 and on the light unread plate 1.01:1. That is why yellow is never text; plates are separated by seams, and the current chapter is also shown by the "HEAD → …" line and the yellow menu row.
- Focus: site 2px outline, offset 2px, yellow on dark and sumi on light (10.89:1 and 12.83:1). The app uses the system focus ring.
- Reduced motion: the site stops all motion (see Motion). The app's one animation (the merge editor's scroll to the current conflict) is skipped when Reduce Motion is on.
- Labels: `BadgeIcon` has an accessibility label (`BadgeState.label`); the site marks decorative SVGs `aria-hidden` and gives the shell an `aria-label`.

## Don't

- Purple gradients, or any gradient without a reason (the icon tile's two-stop gradient is the only one).
- Grids of glassy cards.
- Cards with a coloured stripe on one side.
- Heavy rounding and shadows (radius stays 3–6 in the app and 3–10 on the site; no shadows).
- Yellow as text or ground; yellow on anything that is not HEAD.
- `mix-blend-mode: difference` on a cursor; scroll hijacking.
- Badges told apart by colour alone (removing or changing the symbols).

## Differences between the app and the site

The owner agreed to fix 1, 2, 3 and 5. They are fixed below. On a Mac (the screenshot gallery of run 46395316112), the yellow HEAD label with sumi text is seen in Log and Revision Graph in both appearances; the brown lane is not, because no captured window has a third lane. The others have not been looked at on a Mac. The others are listed, not fixed, with a suggestion for which side should move.

### Fixed

1. **HEAD colour.** It was `systemRed` in the app (`LogColors.ref(.head)`), and `systemYellow` was one of the eight graph lane colours. Now the HEAD label in Log and Revision Graph is filled with `#F7CB46` with `#25262B` text (9.77:1) and a sumi edge at 60%, like the sumi ring of the logo's i dot (`Theme.head`, `Theme.onHead`). The yellow lane is replaced by a brown, `Theme.graphLaneBrown`: `#8B6A3E` in light (4.97:1 on the white Log ground) and `#C29A6B` in dark (6.45:1 on about `#1E1E1E`). It was chosen by computing, against the other seven lanes (Apple's published system colour values), the smallest CIEDE2000 difference: 26.6 in light and 15.3 in dark (both to orange), more than the closest pair already in the palette (pink and red, 10.4 and 11.0). The system brown (3.50:1 in light) and indigo (3.29:1 in dark, 15.3 and 16.8 to blue) were the other candidates.
2. **Badge names in English.** The app said "Conflict" and "Clean". Now all six are Conflicted, Modified, Added, Untracked, Unchanged, Ignored in `BadgeState.label` (the Finder badge label and the `BadgeIcon` accessibility label), the String Catalog (`変更なし` is "Unchanged"; `競合` was already "Conflicted"; the keys are unchanged), the site, the READMEs and `tokens.json`. See Wording for Git's words.
3. **Badge drawing.** The site drew a narrower 20×22 hexagon with an edge of about 6%, `!` and `?` as `sans-serif` text, and put ignored before unchanged. Now it draws the shape of the Finder images (28×32 in a 32 square, edge 9%), with the symbols as paths traced from the images, in the app's priority order.
5. **Reduced motion.** `MergeEditorView` now reads `accessibilityReduceMotion` and, when it is on, moves to the current conflict without the 0.15s animation.

### Not fixed

4. **Two kinds of 墨, and the app's own greys.** Logo and icon 墨 is `#25262B`; the site's dark ground and dark `on-head` are `#1C1D21`, while light `on-head` is `#25262B`. The app windows use macOS system backgrounds, not either 墨. *Suggestion:* keep both values under separate names (sumi = marks and text, sumi-ground = page ground), as `tokens.json` does; optionally use `#25262B` for `on-head` in both site appearances (9.77:1 / 10.89:1 either way). Leave the app on system colours (`docs/DESIGN.md` 8.1).
6. **Monospace.** App SF Mono 12; site and logo JetBrains Mono. *Suggestion:* keep — the app follows the platform, the logo is outlined.
7. **Selection colour.** App selection is the system accent (blue); the site's current menu item is yellow, presented as the macOS menu highlight. *Suggestion:* keep; the yellow is HEAD, not selection. Say so wherever the site is described.
8. **Spacing and radius.** No shared spacing scale; the site uses about 30 values, the app 10 steps. Radius: app 3/4/6, site 3/4/6/8/10. *Suggestion:* if the site is ever tidied, snap its small spacing to the app's steps; keep the site's 10px panel (it imitates a macOS menu).
9. **`BadgeIcon` and the Finder images.** Found while fixing 3: `BadgeIcon` (the badge drawn inside the app's windows) makes a hexagon as wide as tall (6% inset), while the Finder images are 28 wide and 32 high. *Suggestion:* draw `BadgeIcon` from the image's shape. Not part of the agreed fixes.
10. **Info window, added state.** The Info window names the added state with the key `追加`, which is also the key of the "Add" buttons, so it reads "Add" in English, not "Added". A key cannot have two English values; fixing it needs a separate key for the state.
11. **White symbol on modified.** 2.51:1 (Accessibility). Changing it changes the image shown in Finder, so it is left for the owner.

## Pointing the site at tokens.css (not done)

1. Import the file from `site/src/layouts/BaseLayout.astro` (`import '../../../design-system/tokens.css';`) or copy it into `site/src/styles/` with a check that the copy matches.
2. In `site/src/styles/site.css`, replace the colour lines of the three blocks (`:root`, `:root[data-theme="light"]`, the `prefers-color-scheme: light` block; lines 13–41) by aliases: `--bg: var(--tp-site-bg); --surface: var(--tp-site-surface); … --focus: var(--tp-site-focus);` and `--sans: var(--tp-font-site-sans); --mono: var(--tp-font-site-mono);`. Keep `--f1`…`--f7` and `.live` in `site.css` (they are page state, not tokens).
3. In `Home.astro`, replace the six hex values in `badges` with `var(--tp-status-…)`.
4. Expected difference: in `site.css` the two light blocks (about 14 lines) go away because `tokens.css` already switches the modes, and the 13 colour and 2 font lines of `:root` become aliases; 6 lines change in `Home.astro`. No visual change is expected, because every site colour in `tokens.json` is the same value and `tokens.css` uses the same selectors. Until the switch, `build.py --check` fails if a site value in `site.css` changes. After the switch, `tokens.json` is the source of the site colours, so their `source` entries must be pointed at `docs/site/DESIGN.md` 3.6.5 in the same change.
5. Not verified: whether Astro/Vite accepts an import from outside `site/` in the Pages workflow (if not, copy the file).

## Publishing the specimen page (owner's decision; not done)

1. Copy `design-system/index.html` to `site/public/design-system/index.html` (Astro copies `public/` as is), or add that copy to the site build.
2. The page would be at https://kajisho5.github.io/Terrapin/design-system/ after the Pages workflow runs (`pages.yml` runs on changes under `site/`).
3. The page makes no external requests and sets no storage, matching the site's rules. It is about 380 KB because the images are inlined.
4. Decide whether to link it from the site footer, and whether search engines should index it.

---

# Terrapin のデザインシステム

[English](#terrapin-design-system)

このフォルダは、すでに決まって実装されているデザインを 1 か所にまとめたものです。対象はアプリの画面、Finder のバッジ、アプリのアイコン（S2「甲板の履歴」）、ロゴ（L2「git log」）、紹介サイト（案 D「メニューと甲羅」、https://kajisho5.github.io/Terrapin/ ）です。新しいデザインはありません。値はすべて実物のファイルから写したもので、アプリとサイトで値が食い違う所は、そろえずに下の「アプリとサイトの食い違い」に書きました。

| ファイル | 中身 |
|---|---|
| `tokens.json` | 値の元。トークンごとに、写したファイルと文字列（`source.file`、`source.find`）を書いてある。値を変えるときは、まずここを直す |
| `build.py` | `tokens.json` から下のファイルを作る（Python の標準ライブラリだけ）。`--check` は何も書かず、生成物が古いときや、出どころの文字列がファイルから消えたときに失敗する |
| `tokens.css` | 生成物。CSS の変数（`--tp-…`）。既定は暗い表示で、`data-theme="light"` か端末の設定で明るい表示になる（`site/src/styles/site.css` と同じセレクター） |
| `theme-map.md` | 生成物。`App/Sources/UI/Theme.swift`（と `LogColors`、`BadgeIcon`）のどの名前がどのトークンかの対応表。`Theme.swift` は書き換えない |
| `index.html` | 見本のページ。1 ファイルで完結し、外から何も読み込まない（`tokens.css`、アイコン・ロゴ・バッジの画像、画面の絵は `build.py` が埋め込む）。ブラウザで開いて見る |
| `capture.mjs` | 確認用の画像を 2 枚撮る: `docs/design/design-system.png`（パソコン幅 1440px・明るい表示）と `docs/design/design-system-phone.png`（スマートフォン幅 390px・暗い表示）。どちらもページの上の部分。全体は `index.html` を開いて見る |
| `test_build.py` | テスト。出どころの文字列が今もあるか、生成物が最新か、バッジの画像の色がトークンと同じか、ページが外から読み込んでいないかを確かめる |

使い方は英語の節のコマンドと同じです。`design-system/` はアプリのビルド（`project.yml`）にもサイトのビルド（`site/`）にも入っていません。

## 考え方

- **甲板＝コミット**: アイコンは上から見た甲羅です。背に並ぶ甲板がコミットで、いちばん前の 1 枚が HEAD です。
- **黄は HEAD の 1 色**: 黄 `#F7CB46` は前の甲板、ロゴの i の点、サイトのいま読んでいる項目、アプリの Log と Revision Graph の HEAD の印だけに使います。文字の色には使いません（明るい地の上では 1.31:1 しかありません）。
- **Finder から離れない**: 入口は六角形のバッジと、Finder のショートカットメニューの本物の文言です。アプリの画面は macOS の標準の色と部品に任せ、Terrapin が自分で決めているのは差分の色とバッジだけです（`Theme.swift` の注記）。
- **動きに意味を持たせる**: サイトでは、1 節読むごとに甲板が後ろから 1 枚ずつ灯り、最後にアプリのアイコンと同じ姿になります。変えるのは塗りの色だけです。動きを減らす設定では動かさず、完成したアイコンを出します。

## 色

ブランドの色は次の表のとおりです（`docs/design/logo/README.md`。アイコンの SVG にも同じ値があります）。

| 名前 | 値 | 使う所 |
|---|---|---|
| 墨 | `#25262B` | 明るい地のロゴの文字と角丸の地、アイコンの地の下側、サイトの明るい表示の文字 |
| 墨の地 | `#1C1D21` | サイトの暗い表示の地、OGP の画像。ロゴの色ではない |
| 生成り | `#F2ECDF` | 甲羅の甲板、暗い地のロゴの文字、サイトの明るい表示の地 |
| 黄 | `#F7CB46` | HEAD だけ |
| アイコンの地の上側 | `#393B42` | アイコンの地の縦のグラデーションの上端（下端は墨）。グラデーションはここだけ |

サイトの色は明と暗で値が変わります（bg、surface、ink、ink2、rule、plate-dim、plate-lit、head、on-head、chip-bg、chip-ink、shot-edge、focus）。値は `tokens.json` と `tokens.css` にあります。

アプリの色は状態の 6 色（下のバッジの表）、差分の色（`Theme.addedBackground` から `Theme.inlineChange` まで。明と暗）、固定の値がない macOS の系統の色です。系統の色は、面が `controlBackgroundColor`、罫線が `separatorColor`、選択が `selectedContentBackgroundColor`、参照のラベルが `systemGreen`・`systemPurple`・`systemOrange`、エラー・注意・成功の文字が `.red`・`.orange`・`.green` です。Log と Revision Graph の HEAD の印は、ブランドの黄の地に墨の文字です（`Theme.head`、`Theme.onHead`）。枝分かれ図の線は、系統の色 7 つと、黄の代わりの決まった茶 1 つです（`Theme.graphLaneBrown`）。対応は `theme-map.md` にあります。

## 書体

| 役割 | サイト | アプリ |
|---|---|---|
| 見出し | 端末のサンセリフ（Apple の端末では SF Pro）。h1 は 600、h2 は 700、字間は -0.04em と -0.03em。日本語の見出しは字間を詰めず、約物だけ `palt` | `Font.system` 14 の semibold（窓の見出し） |
| 本文 | 端末のサンセリフ 17px、行間 1.55（パソコン幅は 19px）。日本語は 16px、行間 1.85、`line-break: strict` | `Font.system` 12（行）、11（補助）、10 の semibold（ラベル）、13（メッセージの欄） |
| 等幅 | JetBrains Mono 2.304（太さ 400〜700 に絞ってサイトが配る）。メニューの項目、札、HEAD の行 | SF Mono 12（`Theme.monospaced`）。パス、差分、ハッシュ、git の出力 |
| ロゴ | JetBrains Mono Bold をパスにしたもの（文字として打たない） | — |

サイトは日本語の Web フォントを読み込みません。Apple の端末ではヒラギノ角ゴシックで出ます。アプリの文字の大きさはポイントで決め打ちで、Dynamic Type の書式は `.footnote`、`.callout`、`.caption`、`.headline` を数か所で使うだけです。

## 余白・大きさ・角丸

- アプリの余白（pt）は 2、3、4、6、8、10、12、14、16、20 です。窓の端は 14、上下の余白は 10 がいちばん多く使われています。名前の付いた段階はコードにありません。
- アプリの大きさ（pt）: バッジ 16、Log の行 24、一覧の行 22、差分の行 20、差分の行番号の列 46、参照のラベルの高さ 16、上の帯 46、差分の見出し 34、コミットメッセージの欄 104、Commit のボタンの幅 190。Commit の画面は左にファイルの一覧（幅 260〜560、標準 372）、右に差分（幅 320 以上）、下にメッセージです。
- サイトの CSS には余白の段階がなく、約 30 種類の値があります。組みの値は端の余白 20px（1024px 以上は 56px）、節の上下 56px（96px）、右の列 392px（1600px 以上は 420px）と本文とのあいだ 88px（120px）、最大幅 1360px（1520px）、文の幅 34em です。
- サイトの切り替わる幅は 1024px（パソコンの組み）、1600px（余白を広げる）、700px（これより狭いと Commit の画面の絵を切り出す）です。
- 角丸: アプリは 3（ラベル、印）、4、6（入力欄、ブランチの札、枠）。サイトは 3（HEAD の札）、4（札、タグ）、6（切り替え、メニューの項目）、8（ダウンロードのボタン）、10（メニューの面、画面の絵の枠）。アイコンの地は 824 の本体に 185.4（1024 の枠）。
- 線: 細い線は 1px（アプリは `separatorColor`、サイトは `--rule`）。サイトのボタンは 1.5px。バッジの白い縁は大きさの 9%。
- 影: アプリの画面にも `site.css` にもありません。影はアイコンの絵の中だけです（1024 の枠で、下へ 12、ぼかし 28、黒 50%）。

## アイコン

S2「甲板の履歴」。アプリに組み込み済みです。詳しい決まりと、大きさごとに描き分けた理由は `docs/design/icons/README.md`、見本は `docs/design/icon-final.png` にあります。

- 1024 の枠に 824×824 の角丸の地（余白 100）。地は `#393B42` から `#25262B` への縦のグラデーションで、甲羅は生成り、前の甲板は黄、継ぎ目の太さは 36 です。
- 128px 以上は 1024 の絵を縮めます。64px と 32px は専用の絵（継ぎ目 2px。32px は黄の甲板を大きくする）、16px は手で並べた画素の絵です。
- メニューバーと Finder のツールバーは黒と透明だけのテンプレート画像（16pt）です。HEAD は色ではなく形（前の 1 枚）で示します。
- .icon（Icon Composer）の形式は使っていません。macOS 26 が従来のアイコンを灰色の枠に入れるかどうかは未確認です。

## ロゴ

L2「git log」。JetBrains Mono Bold の小文字 `terrapin` で、i の点を HEAD の黄の六角形にしたものです。記号はアイコン S2 の甲羅です。決まりの全文は `docs/design/logo/README.md` にあり、要点は次のとおりです。

- 明るい地には `*-light`（墨の角丸の地に生成りの甲羅、墨の文字）、暗い地には `*-dark`（地の無い生成りの甲羅、生成りの文字）を使います。1 色は、色が使えないときだけです。色の付いた地には白 1 色を使います。
- 四方に、ロゴの高さの 1/4 を空けます。
- 横組みは高さ 20px 以上です。32px 以下では `horizontal-small-*` と `symbol-small-*` を使います。記号だけなら 16px まで、縦組みは記号の高さ 48px 以上です。
- 縦横比を変える、傾ける、字間や組みを変える、文字を書体で打ち直すことはしません（字間と i の点は調整してあります）。色を変える、グラデーション・影・縁取りを付ける、黄を文字に使う、明るい地用と暗い地用を取り違える、明るい地で角丸の地のない墨の甲羅を使う（サッカーボールに見える）こともしません。

## Finder のバッジ

六角形（甲羅）のバッジです。16pt の @1x と @2x の画像が `FinderSyncExtension/Resources/Assets.xcassets` にあり、アプリの画面では `BadgeIcon` が同じ色で描きます。フォルダには中でいちばん優先度の高い状態が出ます。

| 優先度 | 状態 | 色 | 記号 | 英語 | 日本語 |
|---|---|---|---|---|---|
| 1 | conflict | `#E5484D` | `!` | Conflicted | 競合 |
| 2 | modified | `#F08A24` | 鉛筆 | Modified | 変更 |
| 3 | added | `#2F81F7` | `+` | Added | 追加 |
| 4 | untracked | `#8B93A1` | `?` | Untracked | 未追跡 |
| 5 | clean | `#2FA84F` | チェック | Unchanged | 変更なし |
| 6 | ignored | `#6F6F76` | `−` | Ignored | 無視 |

- 色だけに頼りません。状態ごとに白い記号が違うので、色が見分けにくくても区別できます。灰色の 2 つ（未追跡と無視）は `?` と `−` で分かれます。
- 白い縁は大きさの 9% です（`lineWidth: size * 0.09`。16pt で 1.44pt。`docs/DESIGN.md` 7.4 は 1.5px と書いています）。
- Finder の画像（@2x、32×32）の六角形は幅 28・高さ 32 で、白い縁は 3px です。サイト（`Home.astro`）も同じ形（外側 28×32、縁 2.88 = 9%、記号は画像からなぞったパス）で、優先度の順に並べます。アプリの画面の `BadgeIcon` は幅と高さが同じ六角形です（食い違いの 9）。
- 競合・変更・追加は親フォルダに必ず伝わります。未追跡は設定で決めます（既定は伝える）。変更なしは上の状態が無いときだけで、無視は伝わりません。

## 部品

実在する部品だけを書きました。アプリの部品は SwiftUI と AppKit の標準の部品です。見本のページでは系統の色をおおよその色で描き、そのことをページに書いています。

| 部品 | 場所 | 事実 |
|---|---|---|
| ボタン | `CommitWindow.swift`（`CommitBottomBar`） | 主な操作は `.borderedProminent`、`.controlSize(.large)`、幅 190。題は semibold で、ショートカット（`⌘↩`、`⇧⌘↩`）は 11pt、不透明度 75% |
| 一覧の行 | `CommitFileRow` | 高さ 22、間隔 8。チェック、`BadgeIcon` 16、12pt の等幅のパス（フォルダの部分は補助の色）、11pt の等幅の `+n` と `−n`（差分の色） |
| 選択 | `LogRowView`、`Theme.rowText` | 一覧が前面なら `selectedContentBackgroundColor`、前面でなければ `unemphasizedSelectedContentBackgroundColor`。文字は `alternateSelectedControlTextColor` に変わる |
| 差分の行 | `DiffViews.swift` | 行の高さ 20、行番号の列 46、印の列 16（`+` と `−`）。追加と削除の地と文字は `Theme` の色、語の変更は `inlineChange` で強調、ハンクの見出しは `controlBackgroundColor` |
| 状態の印 | `BadgeIcon`、`RefLabel` | バッジは上のとおり。参照のラベルは 10pt の semibold、高さ 16、角丸 3。HEAD は黄の塗りに墨の文字と 60% の墨の枠、今のブランチは緑の塗りに白の文字、ほかは 16% の色の地に 60% の枠 |
| 入力欄 | `MessageEditor`、`TextField(.roundedBorder)` | メッセージの欄は高さ 104、角丸 6、`textBackgroundColor`、1px の罫線、案内の文字は 13pt |
| ブランチの札 | `BranchPill` | 高さ 24、角丸 6、強調色の文字、面の色、1px の枠 |
| 確認ダイアログ | `NSAlert`（`DailyAlert.confirm`） | 実行するボタンが先、「キャンセル」が後。取り消せない操作は `.warning`、ほかは `.informational` |
| 窓の見出し | `HistoryHeader` | 題 14 の semibold、説明 11 の補助の色、余白は左右 14・上下 10 |
| サイトのメニューと甲羅 | `site/src/components/Home.astro` | 項目 1 つが節 1 つで、甲板 1 枚に当たる。面の角丸 10、項目の角丸 6、JetBrains Mono、項目ごとに 11×12 の六角形。まだは `--dim`、読んだは `--lit`、いまは黄の面に `--on-head` の文字 |
| サイトの帯 | 同じ | スマートフォン幅だけ。上に固定、高さ 46px。小さな甲羅、黄の HEAD の札、いまの項目、「n/7」 |
| サイトの札・タグ・ボタン・切り替え | `site.css` | 札は chip-bg の地に角丸 4、等幅 13px。タグは 12px の枠線、角丸 4。ダウンロードは 1.5px の枠線、角丸 8。切り替えは 1px の罫線、角丸 6、選んだ側は札と同じ色 |

## 動き

| 場所 | 何が変わるか | 時間と緩急 | 動きを減らす設定 |
|---|---|---|---|
| サイトの甲羅とメニュー | 節の上端が画面の上から 45% の線を越えたとき、甲板といまの項目の塗りが変わる（IntersectionObserver） | 0.35 秒、ease（塗りだけ） | `prefers-reduced-motion: reduce`、JavaScript なし、IntersectionObserver なしのときは動かさず、完成したアイコンと全部の項目を出す |
| アプリの競合の解決の画面 | いまの競合までスクロールする | 0.15 秒、ease-in-out | 「視差効果を減らす」がオン（`accessibilityReduceMotion`）なら、動かさずに移る |

サイトは位置や大きさを動かさず、スクロールも乗っ取りません。

## 言葉の決まり

次の決まりは `README.md`、`README.ja.md`、`CONTRIBUTING.md`、`docs/site/DESIGN.md` 1.4、サイトの文言から抜き出しました。アプリの英語と日本語の用語集は `docs/LOCALIZATION.md` にあります。

英語の文の決まりは次のとおりです。
- メニューは "shortcut menu"、操作は "Control-click" と書きます（README は "or click with two fingers on a trackpad or with the secondary mouse button" を添えています）。
- 操作の名前はメニューのとおりにします（Commit、Pull、Push、Sync、Diff、Show Log、`Settings...`、Terrapin ▸）。
- 見出しは文の書き方にし、大文字だけの小見出しは使いません（"macOS" のような語が崩れるため）。
- 事実だけを書きます（"not released yet"、"not yet verified"）。無い機能を約束しません。

日本語の文の決まりは次のとおりです。
- 「ショートカットメニュー」「Control キーを押しながらクリック」と書きます。
- 「版」は使わず、「バージョン」と書きます（コードのコメントも同じ）。
- 操作の名前は英語のままにします（Commit、Pull など）。
- 日本語と英数字のあいだに半角の空白を入れます。見出しは文節で折り返します。
- 日本語の文は Yomiyasu（https://github.com/nanaism/yomiyasu ）の手順で整えます。
- 例に出す名前は架空のものにします（sample-shop、feature/payment、Test User、example.com）。

バッジの言葉は Conflicted／競合、Modified／変更、Added／追加、Untracked／未追跡、Unchanged／変更なし、Ignored／無視です。アプリ（`BadgeState.label` と訳の表）、サイト、README、`tokens.json` で同じ言葉を使います。Git の `git status` の言い方と比べると、modified、added（長い形式では new file）、untracked、ignored は同じで、競合は unmerged（both modified）、変更なしは unmodified と言います。

## アクセシビリティ

- 対比は `build.py` が WCAG 2.x の式で計算し、英語の節の表に書き出します（文字は 4.5:1、フォーカスの枠と文字でない印は 3:1 が目安）。
- バッジの記号は、どれもバッジの色の上の白です。変更（`#F08A24`）の上では 2.51:1 で、文字でない印の目安の 3:1 に届きません。変更なしと未追跡は 3:1 をわずかに超えるだけです。記号の形と白い縁で区別はできます。色を変えると Finder の画像も変わるので、持ち主の判断に残しました。
- 黄の対比は明るい地の上で 1.31:1、明るい表示のまだの甲板の上で 1.01:1 です。そのため黄を文字には使いません。甲板は継ぎ目で分かれ、いまの節は「HEAD → …」の行とメニューの黄の行でも示します。
- フォーカス: サイトは 2px の枠で、2px 離します。暗い表示は黄（10.89:1）、明るい表示は墨（12.83:1）です。アプリは macOS の標準のフォーカスの枠を使います。
- 動きを減らす設定: サイトは全部の動きを止めます。アプリの 1 つの動き（競合の解決の画面で、いまの競合へ移るスクロール）も、この設定がオンなら動かしません。
- 読み上げ: `BadgeIcon` には読み上げの名前（`BadgeState.label`）があります。サイトは飾りの SVG を `aria-hidden` にし、甲羅には `aria-label` を付けています。

## やってはいけないこと

- 紫のグラデーション、理由のないグラデーション（グラデーションはアイコンの地の 2 色だけ）。
- ガラス風のカードを格子に並べる。
- 片側にだけ色の帯を付けたカード。
- 大きすぎる角丸と影（角丸はアプリが 3〜6、サイトが 3〜10。影は使わない）。
- 黄を文字や地の色に使う。HEAD でない所を黄にする。
- カーソルに `mix-blend-mode: difference` を使う演出、スクロールを乗っ取る演出。
- バッジを色だけで区別する（記号を消す、変える）。

## アプリとサイトの食い違い

持ち主が直すことに同意した 1・2・3・5 は、次のように直しました。Mac（実行 46395316112 の画面一覧）では、Log と Revision Graph の HEAD が黄の地に墨の文字になっていることを、ライトとダークの両方で見ました。茶の線は、撮った画面に 3 本目の線が無いため見ていません。ほかは Mac ではまだ見ていません。残りは直さずに書き出し、どちらにそろえるのがよいかの提案を付けます。

### 直したもの

1. **HEAD の色**: アプリでは HEAD のラベルが `systemRed`（`LogColors.ref(.head)`）で、`systemYellow` が枝分かれ図の 8 色の 1 つでした。いまは Log と Revision Graph の HEAD のラベルを `#F7CB46` の塗りに `#25262B` の文字（9.77:1）にし、ロゴの i の点の墨の輪と同じく 60% の墨の縁を付けています（`Theme.head`、`Theme.onHead`）。図の黄の線は茶の `Theme.graphLaneBrown` に替えました。明るい表示は `#8B6A3E`（Log の白い地に 4.97:1）、暗い表示は `#C29A6B`（約 `#1E1E1E` の地に 6.45:1）です。ほかの 7 色（Apple が公開している系統の色の値）との差を CIEDE2000 で計算し、いちばん近い色（どちらも橙）との差が明るい表示で 26.6、暗い表示で 15.3 です。今の 7 色のうちいちばん近い組（ピンクと赤、10.4 と 11.0）より離れています。ほかの候補は系統の茶（明るい表示で 3.50:1）と藍（暗い表示で 3.29:1、青との差 15.3 と 16.8）でした。
2. **バッジの英語の名前**: アプリは "Conflict" と "Clean" でした。いまは 6 種すべてを Conflicted、Modified、Added、Untracked、Unchanged、Ignored にそろえています。そろえた先は `BadgeState.label`（Finder のバッジの名前と `BadgeIcon` の読み上げの名前）、訳の表（`変更なし` は "Unchanged"。`競合` は前から "Conflicted"。鍵は変えていない）、サイト、README、`tokens.json` です。Git の言い方との比較は「言葉の決まり」にあります。
3. **バッジの描き方**: サイトは 20×22 の細い六角形で、縁は約 6%、`!` と `?` は `sans-serif` の文字で、無視を変更なしより前に並べていました。いまは Finder の画像の形（32 の正方形の中に 28×32、縁 9%）で描き、記号は画像からなぞったパスにし、アプリの優先度の順に並べています。
5. **動きを減らす設定**: `MergeEditorView` が `accessibilityReduceMotion` を見て、オンのときは 0.15 秒の動きを付けずにいまの競合へ移ります。

### 直していないもの

4. **2 つの墨と、アプリの灰色**: ロゴとアイコンの墨は `#25262B` です。サイトの暗い表示の地と暗い表示の `on-head` は `#1C1D21`、明るい表示の `on-head` は `#25262B` です。アプリの窓は macOS の標準の地で、どちらの墨でもありません。提案: 2 つの値を別の名前で残します（墨は印と文字、墨の地はページの地。`tokens.json` のとおり）。サイトの `on-head` は明暗どちらも `#25262B` にしてもかまいません（9.77:1 と 10.89:1 で、どちらでも足ります）。アプリは標準の色のままにします（`docs/DESIGN.md` 8.1）。
6. **等幅の書体**: アプリは SF Mono、サイトとロゴは JetBrains Mono です。提案: そのままにします。
7. **選択の色**: アプリは強調色の青、サイトのいまの項目は黄です。提案: 黄は選択ではなく HEAD を表すので、そのままにします。
8. **余白の段階と角丸**: サイトは約 30 種類の余白、アプリは 10 段階です。提案: サイトを整えるときに、小さな余白をアプリの段階に寄せます。
9. **`BadgeIcon` と Finder の画像**: 3 を直すときに見つけました。アプリの窓の中に描く `BadgeIcon` の六角形は幅と高さが同じ（内側へ 6%）で、Finder の画像は幅 28・高さ 32 です。提案: `BadgeIcon` を画像の形で描きます。今回の直す範囲には入っていません。
10. **「情報」の画面の追加の状態**: 「情報」の画面は追加の状態を鍵 `追加` で出します。この鍵は「追加」のボタンと同じなので、英語では "Added" ではなく "Add" と出ます。1 つの鍵に英語の値は 1 つなので、直すには状態用の別の鍵が要ります。
11. **変更のバッジの白い記号**: 2.51:1 です（アクセシビリティの節）。直すと Finder に出る絵が変わるので、持ち主の判断を待ちます。

## サイトを tokens.css に付け替える手順（今回はしていない）

1. `site/src/layouts/BaseLayout.astro` から読み込みます（`import '../../../design-system/tokens.css';`）。または `site/src/styles/` に写し、写しが同じかを確かめる検査を足します。
2. `site/src/styles/site.css` の 3 つの塊（`:root`、`:root[data-theme="light"]`、`prefers-color-scheme: light` の塊。13〜41 行目）の色の行を、`--bg: var(--tp-site-bg);` から `--focus: var(--tp-site-focus);` までの置き換えと、`--sans: var(--tp-font-site-sans); --mono: var(--tp-font-site-mono);` にします。`--f1`〜`--f7` と `.live` は、ページの状態なので `site.css` に残します。
3. `Home.astro` の `badges` にある 6 つの色を `var(--tp-status-…)` にします。
4. 差分の見込み: `site.css` では、明るい表示の 2 つの塊（約 14 行）が無くなり（`tokens.css` が明暗を切り替えるため）、`:root` の色の 13 行と書体の 2 行が置き換えの行になります。`Home.astro` は 6 行です。`tokens.json` のサイトの色は今と同じ値で、`tokens.css` は同じセレクターを使うので、見た目は変わらない見込みです。付け替えるまでは、`site.css` のサイトの値が変わると `build.py --check` が失敗します。付け替えたあとは `tokens.json` がサイトの色の元になるので、同じ変更でサイトの色の `source` を `docs/site/DESIGN.md` 3.6.5 に向け直します。
5. 未確認: Pages のワークフローで、Astro（Vite）が `site/` の外のファイルを読み込めるか。読み込めなければ写しを使います。

## 見本のページを公開する手順（持ち主が決める。今回は公開していない）

1. `design-system/index.html` を `site/public/design-system/index.html` に写します（Astro は `public/` をそのまま出します）。サイトのビルドで写す形にしてもかまいません。
2. Pages のワークフロー（`pages.yml`。`site/` の変更で動く）が動くと、https://kajisho5.github.io/Terrapin/design-system/ で見られます。
3. このページは外へ何も送らず、何も保存しません。サイトの決まりと同じです。画像を埋め込んでいるので、大きさは約 380KB です。
4. サイトのフッターからリンクするか、検索エンジンに載せるかを決めます。
