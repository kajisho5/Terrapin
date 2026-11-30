// 実際の画面の絵を、ページの言語に合わせて選ぶ。
// 置き場所: 日本語の画面は src/assets/screens/、英語の画面は src/assets/screens/en/（同じファイル名）。
// 写すのは Scripts/update-screenshots.py（--language ja / en）。
//
// 英語のページは、英語の絵が 1 組ぜんぶそろっているときだけ英語の絵を使い、1 枚でも欠けていれば
// 日本語の絵の 1 組を使う（英語と日本語の絵を混ぜない。絵の無い参照も作らない）。
// 日本語の絵が欠けているときは、ビルドを止める。
import type { ImageMetadata } from 'astro';
import type { Lang } from './copy';

/** サイトが使う絵の名前（拡張子なし）。Scripts/update-screenshots.py の SITE_FILES と合わせる。 */
const names = ['commit-light', 'commit-light-crop', 'commit-dark', 'commit-dark-crop', 'log-graph-dark'] as const;
type ScreenName = (typeof names)[number];
export type ScreenSet = Record<ScreenName, ImageMetadata>;

const files = import.meta.glob<{ default: ImageMetadata }>('../assets/screens/**/*.png', { eager: true });

function load(folder: string): { set: Partial<ScreenSet>; missing: string[] } {
  const set: Partial<ScreenSet> = {};
  const missing: string[] = [];
  for (const name of names) {
    const found = files[`../assets/screens/${folder}${name}.png`];
    if (found) set[name] = found.default;
    else missing.push(`src/assets/screens/${folder}${name}.png`);
  }
  return { set, missing };
}

const japanese = load('');
if (japanese.missing.length) {
  throw new Error(`screens: missing ${japanese.missing.join(', ')}`);
}
const english = load('en/');
const englishFiles = names.length - english.missing.length;
if (englishFiles > 0 && english.missing.length) {
  // 途中まで写した状態。日本語の絵で出し、何が足りないかをビルドの記録に残す。
  console.warn(`screens: the English set is incomplete, using the Japanese set. missing: ${english.missing.join(', ')}`);
}

/** そのページに出す絵の 1 組と、その絵の画面の言語。 */
export function screensFor(lang: Lang): { images: ScreenSet; language: Lang } {
  if (lang === 'en' && english.missing.length === 0) {
    return { images: english.set as ScreenSet, language: 'en' };
  }
  return { images: japanese.set as ScreenSet, language: 'ja' };
}
