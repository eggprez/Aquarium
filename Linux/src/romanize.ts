// Artist names in Latin letters, for naming stations (Settings → Music →
// Station names in Latin letters). The Apple app's `MusicNames.artistName`: the
// server's sort name when that is Latin ("Utada, Hikaru" → "Hikaru Utada"),
// else a transliteration for the scripts that have a reliable one.
//
// The Apple app leans on the system's transliterator; a webview has none, so
// the tables are here: kana, hangul, Cyrillic and Greek. Chinese is the one
// script it covers that this does not — pinyin needs a dictionary — so a name
// in Han characters alone keeps its spelling unless the server has a Latin
// sort name for it. Japanese written with kanji is left alone on both: read
// as Chinese it would be wrong, not helpful.

import * as api from "./api";

/** On unless turned off, as in the Apple app. */
export function romanizeOn(): boolean {
  return api.getConfig()?.music_romanize !== false;
}

/** Whether every letter of `s` is Latin (Basic through Extended-B, and
 *  Extended Additional). Digits, spaces and punctuation don't count. */
export function isLatin(s: string): boolean {
  for (const ch of s) {
    if (!/\p{L}/u.test(ch)) continue;
    const c = ch.codePointAt(0)!;
    if (!(c < 0x250 || (c >= 0x1e00 && c <= 0x1eff))) return false;
  }
  return true;
}

const KANA: Record<string, string> = {
  あ: "a", い: "i", う: "u", え: "e", お: "o",
  か: "ka", き: "ki", く: "ku", け: "ke", こ: "ko", が: "ga", ぎ: "gi", ぐ: "gu", げ: "ge", ご: "go",
  さ: "sa", し: "shi", す: "su", せ: "se", そ: "so", ざ: "za", じ: "ji", ず: "zu", ぜ: "ze", ぞ: "zo",
  た: "ta", ち: "chi", つ: "tsu", て: "te", と: "to", だ: "da", ぢ: "ji", づ: "zu", で: "de", ど: "do",
  な: "na", に: "ni", ぬ: "nu", ね: "ne", の: "no",
  は: "ha", ひ: "hi", ふ: "fu", へ: "he", ほ: "ho", ば: "ba", び: "bi", ぶ: "bu", べ: "be", ぼ: "bo",
  ぱ: "pa", ぴ: "pi", ぷ: "pu", ぺ: "pe", ぽ: "po",
  ま: "ma", み: "mi", む: "mu", め: "me", も: "mo", や: "ya", ゆ: "yu", よ: "yo",
  ら: "ra", り: "ri", る: "ru", れ: "re", ろ: "ro", わ: "wa", ゐ: "i", ゑ: "e", を: "o", ん: "n", ゔ: "vu",
  ぁ: "a", ぃ: "i", ぅ: "u", ぇ: "e", ぉ: "o",
};
/** Small ya/yu/yo after an i-row kana: "ki" + "ya" → "kya", "shi" + "ya" → "sha". */
const SMALL_Y: Record<string, string> = { ゃ: "a", ゅ: "u", ょ: "o" };

function kana(text: string): string {
  // Katakana onto hiragana, which the table is written in.
  const chars = [...text].map((ch) => {
    const c = ch.codePointAt(0)!;
    return c >= 0x30a1 && c <= 0x30f6 ? String.fromCodePoint(c - 0x60) : ch;
  });
  let out = "";
  let double = false;
  for (let i = 0; i < chars.length; i++) {
    const ch = chars[i]!;
    if (ch === "っ") {
      double = true;
      continue;
    }
    // The long-vowel mark adds nothing once the macron it stands for is gone.
    if (ch === "ー") continue;
    let roman = KANA[ch];
    if (roman === undefined) {
      out += ch;
      double = false;
      continue;
    }
    const small = SMALL_Y[chars[i + 1] ?? ""];
    if (small && roman.endsWith("i") && roman.length > 1) {
      roman = /^(sh|ch|j)i$/.test(roman) ? roman.slice(0, -1) + small : `${roman.slice(0, -1)}y${small}`;
      i++;
    }
    if (double && /^[^aeiou]/.test(roman)) roman = (roman.startsWith("ch") ? "t" : roman[0]) + roman;
    double = false;
    out += roman;
  }
  return out;
}

const HANGUL_INITIAL = ["g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"];
const HANGUL_VOWEL = ["a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i"];
const HANGUL_FINAL = ["", "k", "k", "k", "n", "n", "n", "t", "l", "k", "m", "l", "l", "l", "p", "l", "m", "p", "p", "t", "t", "ng", "t", "t", "k", "t", "p", "t"];

/** Revised Romanization, a syllable at a time (no assimilation across them). */
function hangul(text: string): string {
  let out = "";
  for (const ch of text) {
    const c = ch.codePointAt(0)! - 0xac00;
    if (c < 0 || c > 11171) {
      out += ch;
      continue;
    }
    out += HANGUL_INITIAL[Math.floor(c / 588)]! + HANGUL_VOWEL[Math.floor((c % 588) / 28)]! + HANGUL_FINAL[c % 28]!;
  }
  return out;
}

const LETTERS: Record<string, string> = {
  // Cyrillic
  а: "a", б: "b", в: "v", г: "g", д: "d", е: "e", ё: "yo", ж: "zh", з: "z", и: "i", й: "y", к: "k", л: "l", м: "m",
  н: "n", о: "o", п: "p", р: "r", с: "s", т: "t", у: "u", ф: "f", х: "kh", ц: "ts", ч: "ch", ш: "sh", щ: "shch",
  ъ: "", ы: "y", ь: "", э: "e", ю: "yu", я: "ya", і: "i", ї: "yi", є: "ye", ґ: "g", ў: "u", ј: "j", љ: "lj", њ: "nj",
  ћ: "c", ђ: "dj", џ: "dz",
  // Greek
  α: "a", β: "v", γ: "g", δ: "d", ε: "e", ζ: "z", η: "i", θ: "th", ι: "i", κ: "k", λ: "l", μ: "m", ν: "n", ξ: "x",
  ο: "o", π: "p", ρ: "r", σ: "s", ς: "s", τ: "t", υ: "y", φ: "f", χ: "ch", ψ: "ps", ω: "o",
};

function letters(text: string): string {
  let out = "";
  // Accents come off first (ά → α), so the table needs only the bare letters;
  // й and ё are letters of their own and are put back together.
  const chars = [...text.normalize("NFD").replace(/и\u0306/gi, (m) => (m[0] === "и" ? "й" : "Й")).replace(/е\u0308/gi, (m) => (m[0] === "е" ? "ё" : "Ё")).replace(/[\u0300-\u036f]/g, "")];
  const upper = (c: string | undefined): boolean => !!c && c !== c.toLowerCase();
  chars.forEach((ch, i) => {
    const lower = ch.toLowerCase();
    const roman = LETTERS[lower];
    if (roman === undefined) out += ch;
    else if (lower === ch) out += roman;
    // A capital in a word of capitals stays all capitals (ЁЛКА → YOLKA);
    // one that starts a word gives a capital and the rest small (Ёлка → Yolka).
    else out += upper(chars[i + 1]) || (upper(chars[i - 1]) && !/\p{L}/u.test(chars[i + 1] ?? "")) ? roman.toUpperCase() : roman.charAt(0).toUpperCase() + roman.slice(1);
  });
  return out;
}

const titled = (s: string): string =>
  s.split(" ").map((w) => w.charAt(0).toUpperCase() + w.slice(1)).join(" ");

/**
 * An artist's name in Latin letters when a fair one can be had, else the name
 * as it is. `sortName` is the server's, which for a MusicBrainz-tagged
 * library is usually the romanised one.
 */
export function artistName(name: string, sortName?: string | null): string {
  if (!romanizeOn() || !name || isLatin(name)) return name;
  if (sortName && isLatin(sortName)) {
    const parts = sortName.split(", ");
    return parts.length === 2 ? `${parts[1]} ${parts[0]}` : sortName;
  }
  const hasHan = /[㐀-䶿一-鿿]/.test(name);
  if (hasHan) return name;
  const latin = letters(hangul(kana(name)));
  return isLatin(latin) && latin.trim() ? titled(latin) : name;
}
