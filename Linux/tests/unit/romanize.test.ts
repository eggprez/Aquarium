// src/romanize.ts: artist names in Latin letters for naming stations
// (Settings → Music → Station names in Latin letters).
import { beforeEach, describe, expect, it } from "vitest";
import { fresh, signIn } from "../helpers/api";

beforeEach(fresh);

async function load(cfg: Record<string, any> = {}): Promise<typeof import("../../src/romanize")> {
  await signIn(cfg);
  return import("../../src/romanize");
}

describe("isLatin", () => {
  it("is about letters only: accents count as Latin, digits and punctuation don't count at all", async () => {
    const r = await load();
    for (const s of ["Björk", "Sigur Rós", "Trần Thu Hà", "AC/DC", "2Pac", "!!!", "", "Motörhead (live)"]) expect(r.isLatin(s), s).toBe(true);
    for (const s of ["宇多田ヒカル", "Кино", "Μίκης", "BoA 보아", "のん"]) expect(r.isLatin(s), s).toBe(false);
  });
});

describe("artistName", () => {
  it("leaves a Latin name exactly as it is, whatever the sort name says", async () => {
    const r = await load();
    expect(r.artistName("The Beatles", "Beatles, The")).toBe("The Beatles");
    expect(r.artistName("Björk")).toBe("Björk");
    expect(r.artistName("")).toBe("");
  });

  it("uses the server's Latin sort name, putting 'Family, Given' the right way round", async () => {
    const r = await load();
    expect(r.artistName("宇多田ヒカル", "Utada, Hikaru")).toBe("Hikaru Utada");
    expect(r.artistName("坂本龍一", "Sakamoto, Ryuichi")).toBe("Ryuichi Sakamoto");
    expect(r.artistName("Кино", "Kino")).toBe("Kino");
    // More than one comma isn't a name turned round; it is used as written.
    expect(r.artistName("嵐", "Arashi, the band, Japan")).toBe("Arashi, the band, Japan");
  });

  it("ignores a sort name that isn't Latin either", async () => {
    const r = await load();
    expect(r.artistName("Кино", "Кино")).toBe("Kino");
    expect(r.artistName("周杰倫", "周杰倫")).toBe("周杰倫");
  });

  it("spells out kana: digraphs, doubled consonants and the long-vowel mark", async () => {
    const r = await load();
    expect(r.artistName("きゃりーぱみゅぱみゅ")).toBe("Kyaripamyupamyu");
    expect(r.artistName("サカナクション")).toBe("Sakanakushon");
    expect(r.artistName("チャットモンチー")).toBe("Chattomonchi");
    expect(r.artistName("スピッツ")).toBe("Supittsu");
    expect(r.artistName("ゆず")).toBe("Yuzu");
    expect(r.artistName("じゅん")).toBe("Jun");
    expect(r.artistName("まっちゃ")).toBe("Matcha");
  });

  it("spells out hangul a syllable at a time", async () => {
    const r = await load();
    expect(r.artistName("보아")).toBe("Boa");
    expect(r.artistName("아이유")).toBe("Aiyu");
    expect(r.artistName("소녀시대")).toBe("Sonyeosidae");
    expect(r.artistName("방탄소년단")).toBe("Bangtansonyeondan");
  });

  it("spells out Cyrillic and Greek, a word at a time", async () => {
    const r = await load();
    expect(r.artistName("Кино")).toBe("Kino");
    expect(r.artistName("Земфира")).toBe("Zemfira");
    expect(r.artistName("Виктор Цой")).toBe("Viktor Tsoy");
    expect(r.artistName("Ёлка")).toBe("Yolka");
    // A name in capitals stays in capitals.
    expect(r.artistName("ЁЛКА")).toBe("YOLKA");
    expect(r.artistName("Μίκης Θεοδωράκης")).toBe("Mikis Theodorakis");
  });

  it("keeps the Latin part of a mixed name", async () => {
    const r = await load();
    expect(r.artistName("BoA 보아")).toBe("BoA Boa");
  });

  it("leaves Chinese characters alone without a sort name: read as pinyin, a Japanese name would be wrong", async () => {
    const r = await load();
    expect(r.artistName("周杰倫")).toBe("周杰倫");
    expect(r.artistName("宇多田ヒカル")).toBe("宇多田ヒカル");
    expect(r.artistName("椎名林檎", null)).toBe("椎名林檎");
  });

  it("leaves a script it has no table for alone", async () => {
    const r = await load();
    expect(r.artistName("فيروز")).toBe("فيروز");
    expect(r.artistName("ลิซ่า")).toBe("ลิซ่า");
  });

  it("does nothing with the setting off, and is on unless turned off", async () => {
    let r = await load();
    expect(r.romanizeOn()).toBe(true);
    r = await load({ music_romanize: false });
    expect(r.romanizeOn()).toBe(false);
    expect(r.artistName("Кино", "Kino")).toBe("Кино");
    expect(r.artistName("宇多田ヒカル", "Utada, Hikaru")).toBe("宇多田ヒカル");
  });
});
