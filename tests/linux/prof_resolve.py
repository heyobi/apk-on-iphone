#!/usr/bin/env python3
"""Turns an LXRUN_PROF file (count, guest path, file offset per sample site) into the
files and functions the guest spent its time in. Symbols come from the separate debug
files in ROOT/usr/lib/debug (dnf debuginfo-install) when present, else from the
library's own .symtab/.dynsym (then a static function shows as the exported one before
it, marked ~).
usage: prof_resolve.py PROFILE ROOT [TOP]"""
import bisect, collections, glob, os, struct, sys


def elf(path):
    with open(path, "rb") as f:
        d = f.read()
    if d[:4] != b"\x7fELF" or d[4] != 2:
        raise ValueError("not ELF64")
    phoff, shoff = struct.unpack_from("<QQ", d, 0x20)
    phentsize, phnum, shentsize, shnum, shstrndx = struct.unpack_from("<HHHHH", d, 0x36)
    loads = []
    for i in range(phnum):
        p_type, _, p_offset, p_vaddr, _, p_filesz = struct.unpack_from("<IIQQQQ", d, phoff + i * phentsize)
        if p_type == 1:
            loads.append((p_offset, p_vaddr, p_filesz))
    secs = []
    for i in range(shnum):
        secs.append(struct.unpack_from("<IIQQQQIIQQ", d, shoff + i * shentsize))
    return d, loads, secs


def build_id(d, secs):
    for s in secs:
        if s[1] == 7:                                        # SHT_NOTE
            off, size = s[4], s[5]
            p = off
            while p + 12 <= off + size:
                namesz, descsz, typ = struct.unpack_from("<III", d, p)
                name_end = p + 12 + ((namesz + 3) & ~3)
                if typ == 3:                                 # NT_GNU_BUILD_ID
                    return d[name_end:name_end + descsz].hex()
                p = name_end + ((descsz + 3) & ~3)
    return None


def functions(d, secs):
    out = []
    for want in (2, 11):                                     # .symtab, else .dynsym
        for s in secs:
            if s[1] != want:
                continue
            strtab = secs[s[6]]
            for k in range(s[5] // 24):
                st_name, st_info, _, st_shndx, st_value, st_size = struct.unpack_from("<IBBHQQ", d, s[4] + k * 24)
                if st_info & 0xf != 2 or not st_value:       # STT_FUNC
                    continue
                e = d.index(b"\0", strtab[4] + st_name)
                out.append((st_value, st_size, d[strtab[4] + st_name:e].decode(errors="replace")))
        if out:
            return sorted(out), want == 2
    return [], False


def _uleb(d, p):
    r = sh = 0
    while True:
        b = d[p]; p += 1
        r |= (b & 0x7f) << sh; sh += 7
        if b < 0x80:
            return r, p


def _ptr(d, p, enc, sec_va, sec_off):
    """A DWARF-encoded pointer at file offset p: (value, next p); None for an unknown encoding."""
    fmt = enc & 0x0f
    if fmt in (0x0, 0x4, 0xc):
        v, n = struct.unpack_from("<q" if fmt == 0xc else "<Q", d, p)[0], 8
    elif fmt in (0x3, 0xb):
        v, n = struct.unpack_from("<i" if fmt == 0xb else "<I", d, p)[0], 4
    elif fmt in (0x2, 0xa):
        v, n = struct.unpack_from("<h" if fmt == 0xa else "<H", d, p)[0], 2
    else:
        return None, p
    if enc & 0x70 == 0x10:                                   # pc-relative
        v += sec_va + (p - sec_off)
    return v & 0xffffffffffffffff, p + n


def eh_functions(d, secs):
    """Function bounds from .eh_frame (every function has an FDE): for stripped libraries,
    whose static functions .dynsym does not show (Arch Linux ARM has no debug packages)."""
    shstrndx = struct.unpack_from("<H", d, 0x3e)[0]
    names = secs[shstrndx][4] if shstrndx < len(secs) else None
    eh = None
    for s in secs:
        if names is not None and d[names + s[0]:d.index(b"\0", names + s[0])] == b".eh_frame":
            eh = s
    if not eh:
        return []
    va, off, size = eh[3], eh[4], eh[5]
    p, end, cies, out = off, off + size, {}, []
    try:
        while p + 8 <= end:
            length = struct.unpack_from("<I", d, p)[0]
            if length == 0 or length == 0xffffffff:
                break
            nxt, cid = p + 4 + length, struct.unpack_from("<I", d, p + 4)[0]
            if cid == 0:                                     # a CIE: its FDE pointer encoding
                q = p + 9
                e = d.index(b"\0", q); aug = d[q:e].decode(); q = e + 1
                _, q = _uleb(d, q); _, q = _uleb(d, q)       # code and data alignment
                q = q + 1 if d[p + 8] == 1 else _uleb(d, q)[1]
                enc = 0
                if aug.startswith("z"):
                    _, q = _uleb(d, q)
                    for ch in aug[1:]:
                        if ch == "R": enc = d[q]; q += 1
                        elif ch == "L": q += 1
                        elif ch == "P":
                            pe = d[q]; q += 1
                            _, q = _ptr(d, q, pe & 0x0f, va, off)
                cies[p] = enc
            else:                                            # an FDE: its function
                enc = cies.get(p + 4 - cid)
                if enc is not None:
                    start, q = _ptr(d, p + 8, enc, va, off)
                    rng, _ = _ptr(d, q, enc & 0x0f, va, off)
                    if start and rng:
                        out.append((start, rng))
            p = nxt
    except (IndexError, struct.error, ValueError):
        pass
    return sorted(out)


def merge_eh(syms, eh):
    """.dynsym's names on .eh_frame's bounds; a function it does not name shows as ~ the one before."""
    named = {s[0]: s for s in syms}
    out, last = [], "?"
    for start, size in eh:
        if start in named:
            last = named[start][2]
            out.append((start, size, last))
        else:
            out.append((start, size, "~" + last))
    return out


class Lib:
    def __init__(self, root, path):
        self.name = os.path.basename(path)
        host = root + path
        self.loads, self.syms, self.full, self.starts = [], [], False, []   # (not an ELF file, e.g. [lxfast]: no names)
        try:
            d, self.loads, secs = elf(host)
        except Exception:
            return
        dbg = None
        bid = build_id(d, secs)
        if bid:
            link = os.path.join(root, "usr/lib/debug/.build-id", bid[:2], bid[2:] + ".debug")
            if os.path.islink(link):
                t = os.readlink(link)
                dbg = os.path.normpath(os.path.join(os.path.dirname(link), t)) if not t.startswith("/") else root + t
        if not dbg:
            real = os.path.realpath(host)[len(os.path.realpath(root)):]
            g = glob.glob(os.path.join(root, "usr/lib/debug" + real + "*.debug"))
            dbg = g[0] if g else None
        if dbg and os.path.exists(dbg):
            try:
                dd, _, dsecs = elf(dbg)
                self.syms, self.full = functions(dd, dsecs)
            except Exception:
                pass
        if not self.syms:
            self.syms, self.full = functions(d, secs)
        if not self.full:
            eh = eh_functions(d, secs)
            if eh:
                self.syms = merge_eh(self.syms, eh)
        self.starts = [s[0] for s in self.syms]

    def virtual_address(self, off):
        """LXRUN_PROF records file offsets. ELF symbols and aotgen use virtual addresses."""
        for p_offset, p_vaddr, p_filesz in self.loads:
            if p_offset <= off < p_offset + p_filesz:
                return off - p_offset + p_vaddr
        return off

    def name_of(self, off):
        va = self.virtual_address(off)
        i = bisect.bisect_right(self.starts, va) - 1
        if i < 0:
            return "?"
        start, size, name = self.syms[i]
        if size and va >= start + size:
            return "~" + name if not self.full else "?"
        return name if (self.full or size) else "~" + name


def main():
    prof, root = sys.argv[1], sys.argv[2].rstrip("/")
    top = int(sys.argv[3]) if len(sys.argv) > 3 else 40
    files, funcs, total, head = collections.Counter(), collections.Counter(), 0, ""
    libs = {}
    for line in open(prof):
        if line.startswith("#"):
            head = line.strip()
            continue
        c, path, off = line.split()
        c, off = int(c), int(off, 16)
        total += c
        files[path] += c
        if path == "?":
            funcs["?"] += c
            continue
        if path not in libs:
            libs[path] = Lib(root, path)
        funcs[f"{libs[path].name}:{libs[path].name_of(off)}"] += c
    print(head)
    print(f"-- files ({total} samples)")
    for p, c in files.most_common(15):
        print(f"{100 * c / total:6.1f}%  {p}")
    print("-- functions")
    for p, c in funcs.most_common(top):
        print(f"{100 * c / total:6.1f}%  {p}")
    full = sorted(os.path.basename(p) for p, l in libs.items() if l.full)
    print("-- full symbols (debug files) for: " + (", ".join(full) or "none"))


if __name__ == "__main__":
    main()
