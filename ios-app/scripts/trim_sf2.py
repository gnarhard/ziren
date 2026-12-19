#!/usr/bin/env python3
"""Trim a SoundFont 2 bank down to a few presets.

Usage:
    python3 -I ios-app/scripts/trim_sf2.py SRC.sf2 OUT.sf2 0:0 0:4 0:16 0:24 0:89

Each argument after the paths is bank:preset. The script keeps those presets,
the instruments they use, the samples those instruments use and the stereo
partners of those samples. Everything else is dropped. INFO is copied as is,
except ICMT, which says where the bank came from.

Stdlib only.
"""
import struct
import sys

ICMT = "Trimmed for Ziren from MuseScore_General.sf2 v0.2. MIT license."

GEN_INSTRUMENT = 41
GEN_SAMPLE_ID = 53
SAMPLE_PAD = 46  # zero points after each sample, as SF2 2.04 requires
ROM = 0x8000


def die(msg):
    sys.stderr.write(msg + "\n")
    sys.exit(1)


def chunks(data, off, end):
    while off + 8 <= end:
        cid = data[off:off + 4]
        size = struct.unpack_from("<I", data, off + 4)[0]
        body = off + 8
        if body + size > end:
            die(f"chunk {cid!r} runs past its parent")
        yield cid, body, size
        off = body + size + (size & 1)


def records(raw, size, name):
    if len(raw) % size:
        die(f"{name} is {len(raw)} bytes, not a multiple of {size}")
    n = len(raw) // size
    if n < 1:
        die(f"{name} has no records")
    return [raw[i * size:(i + 1) * size] for i in range(n)]


def parse(data):
    if data[:4] != b"RIFF" or data[8:12] != b"sfbk":
        die("not a SoundFont 2 file")
    end = min(len(data), 8 + struct.unpack_from("<I", data, 4)[0])
    info, sdta, pdta = None, {}, {}
    for cid, body, size in chunks(data, 12, end):
        if cid != b"LIST":
            continue
        kind = data[body:body + 4]
        subs = list(chunks(data, body + 4, body + size))
        if kind == b"INFO":
            info = [(sid, data[b:b + s]) for sid, b, s in subs]
        elif kind == b"sdta":
            sdta = {sid: data[b:b + s] for sid, b, s in subs}
        elif kind == b"pdta":
            pdta = {sid: data[b:b + s] for sid, b, s in subs}
    if info is None or b"smpl" not in sdta:
        die("missing INFO or smpl")
    sizes = {b"phdr": 38, b"pbag": 4, b"pmod": 10, b"pgen": 4,
             b"inst": 22, b"ibag": 4, b"imod": 10, b"igen": 4, b"shdr": 46}
    pd = {}
    for k, rs in sizes.items():
        if k not in pdta:
            die(f"missing {k.decode()}")
        pd[k] = records(pdta[k], rs, k.decode())
    return info, sdta, pd


def name_of(rec):
    return rec[:20].split(b"\0")[0].decode("latin-1")


def u16(rec, off):
    return struct.unpack_from("<H", rec, off)[0]


def zones(bags, gens, mods, first, last):
    """Yield (gen records, mod records) for bags first..last-1."""
    for b in range(first, last):
        g0, m0 = struct.unpack("<HH", bags[b])
        g1, m1 = struct.unpack("<HH", bags[b + 1])
        yield gens[g0:g1], mods[m0:m1]


def chunk(cid, body):
    out = cid + struct.pack("<I", len(body)) + body
    if len(body) & 1:
        out += b"\0"
    return out


def list_chunk(kind, body):
    return chunk(b"LIST", kind + body)


def main(argv):
    if len(argv) < 4:
        die(__doc__.strip())
    src, out = argv[1], argv[2]
    try:
        want = [tuple(int(x) for x in a.split(":")) for a in argv[3:]]
    except ValueError:
        die("presets are bank:preset, for example 0:0")
    with open(src, "rb") as f:
        data = f.read()
    info, sdta, pd = parse(data)
    phdr, pbag, pmod, pgen = pd[b"phdr"], pd[b"pbag"], pd[b"pmod"], pd[b"pgen"]
    inst, ibag, imod, igen = pd[b"inst"], pd[b"ibag"], pd[b"imod"], pd[b"igen"]
    shdr = pd[b"shdr"]
    smpl = sdta[b"smpl"]
    sm24 = sdta.get(b"sm24")
    points = len(smpl) // 2
    if sm24 is not None and len(sm24) < points:
        print("sm24 is shorter than smpl; dropping it")
        sm24 = None

    # 1. Presets, in source order.
    by_key = {}
    for i, rec in enumerate(phdr[:-1]):
        by_key.setdefault((u16(rec, 22), u16(rec, 20)), i)
    kept_presets = []
    for key in want:
        if key not in by_key:
            die(f"preset {key[0]}:{key[1]} is not in {src}")
        if by_key[key] not in kept_presets:
            kept_presets.append(by_key[key])
    kept_presets.sort()

    # 2. Instruments used by those presets.
    kept_inst = set()
    for i in kept_presets:
        for gens, _ in zones(pbag, pgen, pmod, u16(phdr[i], 24), u16(phdr[i + 1], 24)):
            for g in gens:
                oper, amt = struct.unpack("<HH", g)
                if oper == GEN_INSTRUMENT:
                    if amt >= len(inst) - 1:
                        die(f"preset {name_of(phdr[i])} points at instrument {amt}, out of range")
                    kept_inst.add(amt)
    kept_inst = sorted(kept_inst)

    # 3. Samples used by those instruments, plus stereo partners.
    kept_samp = set()
    for j in kept_inst:
        for gens, _ in zones(ibag, igen, imod, u16(inst[j], 20), u16(inst[j + 1], 20)):
            for g in gens:
                oper, amt = struct.unpack("<HH", g)
                if oper == GEN_SAMPLE_ID:
                    if amt >= len(shdr) - 1:
                        die(f"instrument {name_of(inst[j])} points at sample {amt}, out of range")
                    kept_samp.add(amt)
    todo = list(kept_samp)
    while todo:
        k = todo.pop()
        stype = u16(shdr[k], 44)
        link = u16(shdr[k], 42)
        if stype & 0x0E and link < len(shdr) - 1 and link not in kept_samp:
            kept_samp.add(link)
            todo.append(link)
    kept_samp = sorted(kept_samp)
    inst_map = {old: new for new, old in enumerate(kept_inst)}
    samp_map = {old: new for new, old in enumerate(kept_samp)}

    # 4. Sample data and headers.
    new_smpl = bytearray()
    new_sm24 = bytearray() if sm24 is not None else None
    new_shdr = []
    for k in kept_samp:
        rec = shdr[k]
        start, end, ls, le, rate = struct.unpack_from("<IIIII", rec, 20)
        pitch, corr = struct.unpack_from("<Bb", rec, 40)
        link, stype = u16(rec, 42), u16(rec, 44)
        if stype & ROM:
            die(f"sample {name_of(rec)} is in ROM; can't copy it")
        if not (start <= end <= points):
            die(f"sample {name_of(rec)} runs outside smpl")
        base = len(new_smpl) // 2
        new_smpl += smpl[2 * start:2 * end] + bytes(2 * SAMPLE_PAD)
        if new_sm24 is not None:
            new_sm24 += sm24[start:end] + bytes(SAMPLE_PAD)
        n = end - start
        nls = min(max(ls - start, 0), n) + base
        nle = min(max(le - start, 0), n) + base
        if (nls - base, nle - base) != (ls - start, le - start):
            print(f"note: loop of {name_of(rec)} clamped to the sample")
        new_link = samp_map.get(link, 0) if stype & 0x0E else link
        if stype & 0x0E and link not in samp_map:
            new_link = 0
            stype = 1  # partner missing: play it as mono
        new_shdr.append(rec[:20] + struct.pack("<IIIIIBbHH", base, base + n, nls, nle,
                                               rate, pitch, corr, new_link, stype))
    new_shdr.append(b"EOS".ljust(20, b"\0") + bytes(26))

    # 5. Instruments, bags, generators, modulators.
    new_inst, new_ibag, new_igen, new_imod = [], [], [], []
    for j in kept_inst:
        new_inst.append(inst[j][:20] + struct.pack("<H", len(new_ibag)))
        for gens, mods in zones(ibag, igen, imod, u16(inst[j], 20), u16(inst[j + 1], 20)):
            new_ibag.append(struct.pack("<HH", len(new_igen), len(new_imod)))
            for g in gens:
                oper, amt = struct.unpack("<HH", g)
                if oper == GEN_SAMPLE_ID:
                    g = struct.pack("<HH", oper, samp_map[amt])
                new_igen.append(g)
            new_imod.extend(mods)
    new_inst.append(b"EOI".ljust(20, b"\0") + struct.pack("<H", len(new_ibag)))
    new_ibag.append(struct.pack("<HH", len(new_igen), len(new_imod)))
    new_igen.append(bytes(4))
    new_imod.append(bytes(10))

    new_phdr, new_pbag, new_pgen, new_pmod = [], [], [], []
    for i in kept_presets:
        rec = phdr[i]
        new_phdr.append(rec[:24] + struct.pack("<H", len(new_pbag)) + rec[26:])
        for gens, mods in zones(pbag, pgen, pmod, u16(rec, 24), u16(phdr[i + 1], 24)):
            new_pbag.append(struct.pack("<HH", len(new_pgen), len(new_pmod)))
            for g in gens:
                oper, amt = struct.unpack("<HH", g)
                if oper == GEN_INSTRUMENT:
                    g = struct.pack("<HH", oper, inst_map[amt])
                new_pgen.append(g)
            new_pmod.extend(mods)
    new_phdr.append(b"EOP".ljust(20, b"\0") + bytes(4) + struct.pack("<H", len(new_pbag)) + bytes(12))
    new_pbag.append(struct.pack("<HH", len(new_pgen), len(new_pmod)))
    new_pgen.append(bytes(4))
    new_pmod.append(bytes(10))

    for name, lst in (("pbag", new_pbag), ("pgen", new_pgen), ("pmod", new_pmod),
                      ("ibag", new_ibag), ("igen", new_igen), ("imod", new_imod),
                      ("shdr", new_shdr)):
        if len(lst) > 0xFFFF:
            die(f"{name} has too many records")

    # 6. INFO: unchanged except ICMT.
    comment = ICMT.encode("latin-1") + b"\0"
    if len(comment) & 1:
        comment += b"\0"
    new_info = b""
    wrote = False
    for sid, body in info:
        if sid == b"ICMT":
            body, wrote = comment, True
        new_info += chunk(sid, body)
    if not wrote:
        new_info += chunk(b"ICMT", comment)

    sdta_body = chunk(b"smpl", bytes(new_smpl))
    if new_sm24 is not None:
        sdta_body += chunk(b"sm24", bytes(new_sm24))
    pdta_body = b"".join(chunk(cid, b"".join(lst)) for cid, lst in (
        (b"phdr", new_phdr), (b"pbag", new_pbag), (b"pmod", new_pmod), (b"pgen", new_pgen),
        (b"inst", new_inst), (b"ibag", new_ibag), (b"imod", new_imod), (b"igen", new_igen),
        (b"shdr", new_shdr)))
    body = (b"sfbk" + list_chunk(b"INFO", new_info) + list_chunk(b"sdta", sdta_body)
            + list_chunk(b"pdta", pdta_body))
    blob = b"RIFF" + struct.pack("<I", len(body)) + body
    with open(out, "wb") as f:
        f.write(blob)

    for i in kept_presets:
        print(f"{u16(phdr[i], 22)}:{u16(phdr[i], 20)} {name_of(phdr[i])}")
    print(f"{len(kept_inst)} instruments, {len(kept_samp)} samples"
          + (", with sm24" if new_sm24 is not None else ""))
    print(f"{out}: {len(blob)} bytes")


if __name__ == "__main__":
    main(sys.argv)
