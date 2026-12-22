// Makes a small WOFF2 of one of the app's fonts for the website: Latin
// letters, digits, and punctuation, with kerning and without ligatures.
//   node web/scripts/webfont.mjs ios/Ziren/Resources/Fonts/Manrope-Bold.ttf web/internal/server/assets/manrope-bold.woff2
import { readFileSync, writeFileSync } from "node:fs";
import { brotliCompressSync, constants } from "node:zlib";

const [src, out] = process.argv.slice(2);
const font = readFileSync(src);
const tables = {};
for (let i = 0; i < font.readUInt16BE(4); i++) {
  const o = 12 + 16 * i;
  const at = font.readUInt32BE(o + 8);
  tables[font.toString("latin1", o, o + 4)] = font.subarray(at, at + font.readUInt32BE(o + 12));
}

const wanted = [..."–—‘’“”•…"].map((c) => c.codePointAt(0));
for (let c = 0x20; c < 0x100; c++) if (c < 0x7f || c > 0x9f) wanted.push(c);

// Glyphs of the wanted characters, from the font's format 4 character map.
const cmap = tables.cmap;
let sub;
for (let i = 0; i < cmap.readUInt16BE(2); i++) {
  const t = cmap.subarray(cmap.readUInt32BE(8 + 8 * i));
  if (t.readUInt16BE(0) === 4) sub = t;
}
const segs = sub.readUInt16BE(6) / 2;
const glyphOf = (c) => {
  for (let s = 0; s < segs; s++) {
    if (c > sub.readUInt16BE(14 + 2 * s)) continue;
    const start = sub.readUInt16BE(16 + 2 * segs + 2 * s);
    if (c < start) return 0;
    const delta = sub.readUInt16BE(16 + 4 * segs + 2 * s);
    const at = 16 + 6 * segs + 2 * s;
    const range = sub.readUInt16BE(at);
    if (!range) return (c + delta) & 0xffff;
    const g = sub.readUInt16BE(at + range + 2 * (c - start));
    return g && (g + delta) & 0xffff;
  }
  return 0;
};

const long = tables.head.readInt16BE(50) === 1;
const count = tables.maxp.readUInt16BE(4);
const loca = (g) => (long ? tables.loca.readUInt32BE(4 * g) : 2 * tables.loca.readUInt16BE(2 * g));
const glyph = (g) => tables.glyf.subarray(loca(g), loca(g + 1));

// Keep the parts of composite glyphs too.
const keep = new Set([0]);
const queue = wanted.map(glyphOf);
while (queue.length) {
  const g = queue.pop();
  if (keep.has(g)) continue;
  keep.add(g);
  const d = glyph(g);
  if (!d.length || d.readInt16BE(0) >= 0) continue;
  for (let p = 10, flags = 0x20; flags & 0x20; ) {
    flags = d.readUInt16BE(p);
    queue.push(d.readUInt16BE(p + 2));
    p += 4 + (flags & 1 ? 4 : 2) + (flags & 8 ? 2 : flags & 0x40 ? 4 : flags & 0x80 ? 8 : 0);
  }
}

// Glyph numbers stay as they were, so the metrics and kerning still fit;
// the glyphs nobody asked for become empty.
const newLoca = Buffer.alloc(tables.loca.length);
const outlines = [];
let at = 0;
for (let g = 0; g <= count; g++) {
  if (long) newLoca.writeUInt32BE(at, 4 * g);
  else newLoca.writeUInt16BE(at / 2, 2 * g);
  if (g === count || !keep.has(g)) continue;
  const d = glyph(g);
  const padded = Buffer.alloc((d.length + 3) & ~3);
  d.copy(padded);
  outlines.push(padded);
  at += padded.length;
}
const post = Buffer.from(tables.post.subarray(0, 32));
post.writeUInt32BE(0x00030000, 0); // no glyph names

const known = { cmap: 0, head: 1, hhea: 2, hmtx: 3, maxp: 4, name: 5, "OS/2": 6, post: 7, glyf: 10, loca: 11, prep: 12, gasp: 17, GDEF: 26, GPOS: 27 };
const kept = { ...tables, glyf: Buffer.concat(outlines), loca: newLoca, post };
const names = Object.keys(known).filter((t) => kept[t]);
const base128 = (n) => {
  const b = [n & 0x7f];
  while ((n >>>= 7)) b.unshift((n & 0x7f) | 0x80);
  return b;
};
const directory = Buffer.from(names.flatMap((t) => [known[t] | (t === "glyf" || t === "loca" ? 0xc0 : 0), ...base128(kept[t].length)]));
const data = brotliCompressSync(Buffer.concat(names.map((t) => kept[t])), {
  params: { [constants.BROTLI_PARAM_MODE]: constants.BROTLI_MODE_FONT, [constants.BROTLI_PARAM_QUALITY]: 11 },
});
const length = (48 + directory.length + data.length + 3) & ~3;
const file = Buffer.alloc(length);
file.write("wOF2", 0, "latin1");
file.writeUInt32BE(font.readUInt32BE(0), 4);
file.writeUInt32BE(length, 8);
file.writeUInt16BE(names.length, 12);
file.writeUInt32BE(names.reduce((n, t) => n + 16 + ((kept[t].length + 3) & ~3), 12), 16);
file.writeUInt32BE(data.length, 20);
file.writeUInt16BE(1, 24);
directory.copy(file, 48);
data.copy(file, 48 + directory.length);
writeFileSync(out, file);
console.log(out, length, "bytes,", keep.size, "glyphs");
