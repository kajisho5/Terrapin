import en from '../content/copy/en.json';
import ja from '../content/copy/ja.json';
import release from '../content/release.json';

export type Lang = 'en' | 'ja';
export type Copy = typeof en;

// ja.json のキーが en.json と食い違ったら、ビルドを止める（設計書 5.6）。
function shape(v: unknown, path: string, out: string[]): void {
  if (Array.isArray(v) && v.every((x) => typeof x === 'string')) {
    // 句や文の並び。言語で数が違ってよい（空は不可）
    out.push(`${path}:string[]${v.length ? '' : ' (empty)'}`);
  } else if (Array.isArray(v)) {
    out.push(`${path}[${v.length}]`);
    v.forEach((x, i) => shape(x, `${path}[${i}]`, out));
  } else if (v && typeof v === 'object') {
    for (const k of Object.keys(v).sort()) shape((v as Record<string, unknown>)[k], `${path}.${k}`, out);
  } else {
    out.push(`${path}:${typeof v}`);
  }
}
const a: string[] = [];
const b: string[] = [];
shape(en, '', a);
shape(ja, '', b);
const missing = a.filter((k) => !b.includes(k));
const extra = b.filter((k) => !a.includes(k));
if (missing.length || extra.length) {
  throw new Error(`copy/ja.json does not match copy/en.json.\nmissing in ja: ${missing.join(', ')}\nextra in ja: ${extra.join(', ')}`);
}

export const copies: Record<Lang, Copy> = { en, ja: ja as Copy };
export { release };

// 公開の状態（release.json の status）。公開の準備（Scripts/bump-version.py）が "released" にする。
if (release.status !== 'unreleased' && release.status !== 'released') {
  throw new Error(`release.json: status must be "unreleased" or "released" (got "${release.status}")`);
}
/** 公開済みか。公開済みなら、Download が GitHub の最新のリリースへのリンクになり、「未公開」の文が消える。 */
export const released = release.status === 'released';
/** GitHub の最新の公開リリースのページ（バージョンの番号を含まないので、バージョンが上がっても変わらない）。 */
export const downloadUrl = `${release.repoUrl}/releases/latest`;

/** ページの説明（meta description）。未公開のあいだは、その旨を足す。 */
export function metaDescription(c: Copy, lang: Lang): string {
  if (released) return c.meta.description;
  return c.meta.description + (lang === 'en' ? ' ' : '') + c.meta.unreleasedNote;
}

/** アプリの画面の言葉。release.json の uiLanguages に "en" を足すと、英語化の後の文に切り替わる（1 か所）。 */
export function uiLanguageFact(c: Copy): string {
  return release.uiLanguages.includes('en') ? c.hero.facts.uiBoth : c.hero.facts.uiJaOnly;
}

const esc = (s: string) =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

/** 文言の `…` だけを <code> にする。ほかは文字のまま出す。 */
export function rich(s: string): string {
  return esc(s).replace(/`([^`]+)`/g, '<code>$1</code>');
}

/** 句の配列を、句の中で折り返さない単位にして並べる。英語は句の間に空白を置く。 */
export function phrases(list: string[], lang: Lang): string {
  return list.map((p) => `<span class="nb">${rich(p)}</span>`).join(lang === 'en' ? ' ' : '');
}
