#define _GNU_SOURCE                 /* pread */
#define _DARWIN_C_SOURCE
/* Ahead-of-time translated guest libraries: matching a mapped file to a carried
 * translation (core/aot.h). The tables come from tools/aotgen.c's output, compiled in with
 * AOI_AOT; without it the list is empty and nothing changes. */
#include "aot.h"
#include "cpu.h"
#include "proc.h"

#include <stdlib.h>
#include <string.h>
#include <unistd.h>

uint64_t aoi_aot_runs, aoi_aot_insns;

#ifndef AOI_AOT
const struct aoi_aot_lib *const aoi_aot_libs[] = { NULL };
#endif

static int rd_at(int fd, uint64_t off, void *b, size_t n) { return pread(fd, b, n, (off_t)off) == (ssize_t)n; }

/* The file's NT_GNU_BUILD_ID (from its PT_NOTE segments) and its executable PT_LOAD
 * (offset, vaddr, filesz); 0 if it is not an aarch64 ELF64 with both. */
/* The build-id and the executable PT_LOAD segments (x[i]: offset, vaddr, filesz; a Bun
 * executable such as Claude Code has several, each translated as a table of its own). */
static int identify(int fd, uint8_t id[20], int *idlen, uint64_t x[][3], int *nx)
{
    uint8_t eh[64], ph[56], note[512];
    uint64_t phoff;
    uint16_t phentsize, phnum;
    int i, found = 0;
    *idlen = 0;
    if (!rd_at(fd, 0, eh, 64) || memcmp(eh, "\177ELF\2\1", 6) || eh[18] != 183 || eh[19]) return 0;
    memcpy(&phoff, eh + 32, 8); memcpy(&phentsize, eh + 54, 2); memcpy(&phnum, eh + 56, 2);
    if (phentsize != sizeof ph || phoff > UINT64_MAX - (uint64_t)phnum * phentsize) return 0;
    for (i = 0; i < phnum; i++) {
        uint32_t type, flags;
        uint64_t off, vaddr, filesz;
        if (!rd_at(fd, phoff + (uint64_t)i * phentsize, ph, 56)) return 0;
        memcpy(&type, ph, 4); memcpy(&flags, ph + 4, 4);
        memcpy(&off, ph + 8, 8); memcpy(&vaddr, ph + 16, 8); memcpy(&filesz, ph + 32, 8);
        if (type == 1 && (flags & 1) && *nx < 8) { x[*nx][0] = off; x[*nx][1] = vaddr; x[*nx][2] = filesz; (*nx)++; found = 1; }
        if (type == 4 && filesz <= sizeof note && rd_at(fd, off, note, (size_t)filesz)) {
            uint64_t p = 0;
            while (p + 12 <= filesz) {
                uint32_t namesz, descsz, ntype;
                memcpy(&namesz, note + p, 4); memcpy(&descsz, note + p + 4, 4); memcpy(&ntype, note + p + 8, 4);
                {
                    uint64_t name = p + 12, desc = name + (((uint64_t)namesz + 3) & ~3ULL);
                    if (desc + descsz > filesz) break;
                    if (ntype == 3 && namesz == 4 && !memcmp(note + name, "GNU", 4) && descsz <= 20) {
                        memcpy(id, note + desc, descsz); *idlen = (int)descsz;
                    }
                    p = desc + ((descsz + 3) & ~3u);
                }
            }
        }
    }
    return found && *idlen;
}

struct aoi_aot_image aoi_aot_lookup(uint64_t a, uint64_t len, uint64_t off, int fd)
{
    const struct aoi_aot_image none = { NULL, 0 };
    const char *env;
    uint8_t id[20];
    uint64_t xs[8][3], *x, end;
    int idlen, i, nx = 0, s;
    if (!aoi_aot_libs[0] || !len || a + len < a) return none;
    env = getenv("AOI_AOT");
    if (env && env[0] == '0') return none;
    if (!identify(fd, id, &idlen, xs, &nx)) return none;
    for (s = 0; s < nx; s++)
    for (i = 0; aoi_aot_libs[i]; i++) {
        const struct aoi_aot_lib *L = aoi_aot_libs[i];
        uint64_t lo, hi, file_lo, bias;
        x = xs[s];
        if (!x[2] || x[0] + x[2] < x[0] || x[1] + x[2] < x[1]) continue;
        end = x[1] + x[2];
        if (L->build_id_len != idlen || memcmp(L->build_id, id, (size_t)idlen)) continue;
        /* Page tables include padding at the edges. Only the bytes in the executable
         * PT_LOAD can have been translated. The mapping must cover all of them. */
        if (L->text_lo / AOI_VM_PAGE < x[1] / AOI_VM_PAGE ||
            (L->text_hi - 1) / AOI_VM_PAGE > (end - 1) / AOI_VM_PAGE) continue;   /* (another segment's) */
        lo = L->text_lo < x[1] ? x[1] : L->text_lo;
        hi = L->text_hi > end ? end : L->text_hi;
        file_lo = x[0] + (lo - x[1]);
        if (hi <= lo || file_lo < off || file_lo - off >= len || hi - lo > len - (file_lo - off)) continue;
        bias = a + (file_lo - off) - lo;
        if (bias % AOI_VM_PAGE) continue;
        return (struct aoi_aot_image){ L, bias };
    }
    return none;
}

static void attach(struct aoi_proc *p, struct aoi_aot_image image)
{
    const struct aoi_aot_lib *L = image.lib;
    uint64_t lo, hi, a;
    int i, k;
    if (!L || p->cpu.naot >= AOI_AOT_MAX) return;
    lo = image.bias + L->text_lo;
    hi = image.bias + L->text_hi;
    if (lo >= hi || hi > p->vm.size) return;
    for (i = 0; i < p->cpu.naot; i++)
        if (lo < p->cpu.aot_hi[i] && hi > p->cpu.aot_lo[i]) return;
    for (a = lo; a < hi; a += AOI_VM_PAGE)
        if ((p->vm.prot[a / AOI_VM_PAGE] & (AOI_PROT_X | AOI_PROT_W | AOI_PROT_MISSING)) != AOI_PROT_X) return;
    for (k = -1; k < AOI_PROC_THREADS; k++) {
        struct aoi_cpu *c = k < 0 ? &p->cpu : &p->th[k].cpu;
        int n = c->naot;
        if (n >= AOI_AOT_MAX || (k >= 0 && p->th[k].state == AOI_T_FREE)) continue;
        c->aot_lo[n] = lo;
        c->aot_hi[n] = hi;
        c->aot_biases[n] = image.bias;
        c->aot_lib[n] = L;
        c->naot = n + 1;
    }
}

void aoi_aot_activate(struct aoi_proc *p)
{
    int i;
    for (i = 0; i < (int)(sizeof p->exec_aot / sizeof p->exec_aot[0]); i++) attach(p, p->exec_aot[i]);
    memset(p->exec_aot, 0, sizeof p->exec_aot);
}

void aoi_aot_mapped(struct aoi_proc *p, uint64_t a, uint64_t len, uint64_t off, int fd)
{
    if (p->linux_mode && p->cpu.naot < AOI_AOT_MAX) attach(p, aoi_aot_lookup(a, len, off, fd));
}

/* A table is valid only for the original read-only executable mapping. Drop
 * the whole table even if just one of its pages changes. */
void aoi_aot_unmapped(struct aoi_proc *p, uint64_t a, uint64_t len)
{
    int k, i;
    if (!p->cpu.naot || !len) return;
    for (i = 0; i < p->cpu.naot; i++)
        if (a < p->cpu.aot_hi[i] && a + len > p->cpu.aot_lo[i]) break;
    if (i == p->cpu.naot) return;
    for (k = -1; k < AOI_PROC_THREADS; k++) {
        struct aoi_cpu *c = k < 0 ? &p->cpu : &p->th[k].cpu;
        for (i = c->naot - 1; i >= 0; i--) {
            int n;
            if (a >= c->aot_hi[i] || a + len <= c->aot_lo[i]) continue;
            n = --c->naot;
            c->aot_lo[i] = c->aot_lo[n];
            c->aot_hi[i] = c->aot_hi[n];
            c->aot_biases[i] = c->aot_biases[n];
            c->aot_lib[i] = c->aot_lib[n];
            c->aot_last = 0;
        }
    }
}
