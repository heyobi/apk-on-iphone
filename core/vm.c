#define _GNU_SOURCE                 /* pread, MAP_ANONYMOUS */
#define _DARWIN_C_SOURCE
#include "vm.h"
#include "jit.h"

#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach/mach.h>                 /* vm_copy: fork's copy-on-write */
#endif

#ifndef MAP_ANON
#define MAP_ANON MAP_ANONYMOUS
#endif

#define HOST_PAGE 0x4000u           /* covers both 4 KB (Linux) and 16 KB (iOS) hosts */
#define PG(a) ((a) / AOI_VM_PAGE)
#define CI(a) ((a) >> AOI_VM_CHUNK_SHIFT)
#define PAGES_PER_CHUNK (AOI_VM_CHUNK / AOI_VM_PAGE)

void (*aoi_vm_chunk_hook)(struct aoi_vm *vm, uint64_t guest, uint8_t *host, int added);

static uint64_t down(uint64_t v, uint64_t a) { return v & ~(a - 1); }
static uint64_t up(uint64_t v, uint64_t a) { return (v + a - 1) & ~(a - 1); }

const char *aoi_vm_init(struct aoi_vm *vm, uint64_t size)
{
    memset(vm, 0, sizeof *vm);
    size = up(size, AOI_VM_CHUNK);
    if (!(vm->prot = calloc(PG(size), 1))) return "no memory for the page table";
    if (!(vm->chunk = calloc(CI(size), sizeof *vm->chunk)) || !(vm->filemap = calloc(CI(size), 1))
        || !(vm->shared = calloc(size / HOST_PAGE / 8 + 1, 1))) {
        free(vm->chunk); free(vm->prot); free(vm->filemap); vm->chunk = NULL; vm->prot = NULL; vm->filemap = NULL;
        return "no memory for the chunk table";
    }
    vm->size = size;
    vm->hint = 0x10000000;          /* keep low addresses free (null page, fixed loads) */
    return NULL;
}


/* The accelerator keeps translations of guest code (core/jit.c): a change to pages that
 * hold code (executable) must drop them. Data mappings coming and going (malloc's mmap
 * and munmap) keep them. */
static void jit_check(struct aoi_vm *vm, uint64_t addr, uint64_t len)
{
#ifdef AOI_JIT
    uint64_t pg, end;
    if (len > (64u << 20)) { aoi_jit_flush(); return; }
    end = addr + len;
    if (end > vm->size || end < addr) end = vm->size;
    for (pg = addr / AOI_VM_PAGE; pg < (end + AOI_VM_PAGE - 1) / AOI_VM_PAGE; pg++)
        if (vm->prot[pg] & AOI_PROT_X) { aoi_jit_flush(); return; }
#else
    (void)vm; (void)addr; (void)len;
#endif
}

void aoi_vm_free(struct aoi_vm *vm)
{
    aoi_jit_flush();                                               /* (its address may be reused) */
    uint64_t i;
    if (vm->chunk)
        for (i = 0; i < CI(vm->size); i++)
            if (vm->chunk[i]) {
                if (aoi_vm_chunk_hook) aoi_vm_chunk_hook(vm, i << AOI_VM_CHUNK_SHIFT, vm->chunk[i], 0);
                munmap(vm->chunk[i], AOI_VM_CHUNK);
            }
    free(vm->chunk);
    free(vm->prot);
    free(vm->filemap);
    free(vm->shared);
    memset(vm, 0, sizeof *vm);
}

/* Host memory comes when a page is first used (pages_ok), not when it is mapped: a
 * program that reserves gigabytes it never touches (JavaScriptCore's 4 GB structure heap,
 * writable from the start) must not cost them; iOS refuses an app that much address
 * space. Threads of a process may get here at once: one mmap wins, the others drop theirs. */
static int chunk_get(struct aoi_vm *vm, uint64_t ci)
{
    uint8_t *p, *none = NULL;
    if (__atomic_load_n(&vm->chunk[ci], __ATOMIC_ACQUIRE)) return 1;
    p = mmap(NULL, AOI_VM_CHUNK, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED) return 0;
    if (!__atomic_compare_exchange_n(&vm->chunk[ci], &none, p, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        munmap(p, AOI_VM_CHUNK);
        return 1;
    }
    __atomic_fetch_add(&vm->nchunks, 1, __ATOMIC_RELAXED);
    if (aoi_vm_chunk_hook) aoi_vm_chunk_hook(vm, ci << AOI_VM_CHUNK_SHIFT, p, 1);
    return 1;
}

int aoi_vm_chunk_alloc(struct aoi_vm *vm, uint64_t ci)
{
    return ci < CI(vm->size) && chunk_get(vm, ci);
}

static int host_shared(const struct aoi_vm *vm, uint64_t a)
{
    uint64_t i = a / HOST_PAGE;
    return vm->shared[i >> 3] >> (i & 7) & 1;
}

static void set_shared(struct aoi_vm *vm, uint64_t a, int on)
{
    uint64_t i = a / HOST_PAGE;
    if (on) vm->shared[i >> 3] |= (uint8_t)(1u << (i & 7));
    else vm->shared[i >> 3] &= (uint8_t)~(1u << (i & 7));
}

/* The host pages under [addr, addr+len) (one chunk) that are a shared file mapping
 * become private memory with the same bytes: what the caller then clears is no
 * longer the file (another mapping of it keeps its bytes). */
static void unshare(struct aoi_vm *vm, uint64_t addr, uint64_t len)
{
    static _Thread_local uint8_t keep[HOST_PAGE];
    uint64_t hp;
    for (hp = down(addr, HOST_PAGE); hp < addr + len; hp += HOST_PAGE) {
        uint8_t *h;
        if (!host_shared(vm, hp)) continue;
        h = vm->chunk[CI(hp)] + (hp & (AOI_VM_CHUNK - 1));
        memcpy(keep, h, HOST_PAGE);
        if (mmap(h, HOST_PAGE, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) != MAP_FAILED)
            memcpy(h, keep, HOST_PAGE);
        set_shared(vm, hp, 0);
    }
}

/* Fresh zero bytes for [addr, addr+len) inside one existing chunk: whole host
 * pages are replaced by new anonymous memory (which also returns them to the
 * system), the ragged edges are cleared. */
static void chunk_clear(struct aoi_vm *vm, uint64_t addr, uint64_t len)
{
    uint8_t *base = vm->chunk[CI(addr)];
    uint64_t off = addr & (AOI_VM_CHUNK - 1), end = off + len;
    uint64_t ia = up(off, HOST_PAGE), ie = down(end, HOST_PAGE);
    unshare(vm, addr, len);
    if (ie > ia) {
        if (mmap(base + ia, ie - ia, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) == MAP_FAILED)
            memset(base + ia, 0, ie - ia);
        memset(base + off, 0, ia - off);
        memset(base + ie, 0, end - ie);
    } else memset(base + off, 0, len);
}

/* After pages lose their mapping: release a chunk none of whose pages is mapped. */
static void chunk_release(struct aoi_vm *vm, uint64_t ci)
{
    uint64_t p0 = ci * PAGES_PER_CHUNK, i;
    if (!vm->chunk[ci]) return;
    for (i = 0; i < PAGES_PER_CHUNK; i++)
        if (vm->prot[p0 + i]) return;
    if (aoi_vm_chunk_hook) aoi_vm_chunk_hook(vm, ci << AOI_VM_CHUNK_SHIFT, vm->chunk[ci], 0);
    munmap(vm->chunk[ci], AOI_VM_CHUNK);
    vm->chunk[ci] = NULL;
    vm->filemap[ci] = 0;
    for (i = 0; i < AOI_VM_CHUNK; i += HOST_PAGE) set_shared(vm, (ci << AOI_VM_CHUNK_SHIFT) + i, 0);
    vm->nchunks--;
}

static int range_ok(struct aoi_vm *vm, uint64_t addr, uint64_t len)
{
    return len && addr + len >= addr && addr + len <= vm->size;
}

uint64_t aoi_vm_map(struct aoi_vm *vm, uint64_t addr, uint64_t len, int prot, int fixed)
{
    if (addr < vm->size) jit_check(vm, addr, len);
    uint64_t n, a, e;
    if (!len) return (uint64_t)-EINVAL;
    len = up(len, AOI_VM_PAGE);
    if (fixed) {
        if (addr % AOI_VM_PAGE || !range_ok(vm, addr, len)) return (uint64_t)-EINVAL;
    } else {
        /* first fit from the address asked for, else from the hint, wrapping once.
         * Only unhinted requests move the hint: like a kernel, we must not drift
         * into the region a hinted request chose (ART places its low-4 GiB maps by
         * hand and later maps over their neighbourhood with MAP_FIXED). */
        int hinted = addr && range_ok(vm, addr, len);
        uint64_t start = up(hinted ? addr : vm->hint, AOI_VM_PAGE);
        int wrapped = 0;
        a = start;
        for (;;) {
            if (a + len > vm->size) {
                if (wrapped) return (uint64_t)-ENOMEM;
                a = 0x10000000; wrapped = 1;
                continue;
            }
            for (n = 0; n < len && !vm->prot[PG(a + n)]; n += AOI_VM_PAGE) {}
            if (n == len) break;
            a += n + AOI_VM_PAGE;
        }
        addr = a;
        if (!hinted) vm->hint = addr + len;
    }
    /* zero whatever host memory already sits under the range */
    for (a = addr, e = addr + len; a < e; a = n) {
        n = down(a, AOI_VM_CHUNK) + AOI_VM_CHUNK;
        if (n > e) n = e;
        if (vm->chunk[CI(a)]) chunk_clear(vm, a, n - a);
    }
    memset(vm->prot + PG(addr), prot | 0x80, PG(len));
    return addr;
}

int aoi_vm_unmap(struct aoi_vm *vm, uint64_t addr, uint64_t len)
{
    if (addr < vm->size) jit_check(vm, addr, len);
    uint64_t c;
    if (addr % AOI_VM_PAGE || !len) return -EINVAL;
    len = up(len, AOI_VM_PAGE);
    if (!range_ok(vm, addr, len)) return -EINVAL;
    memset(vm->prot + PG(addr), 0, PG(len));
    for (c = CI(addr); c <= CI(addr + len - 1); c++) chunk_release(vm, c);
    return 0;
}

int aoi_vm_protect(struct aoi_vm *vm, uint64_t addr, uint64_t len, int prot)
{
    if (addr < vm->size) jit_check(vm, addr, len);
    uint64_t p;
    if (addr % AOI_VM_PAGE) return -EINVAL;
    len = up(len, AOI_VM_PAGE);
    if (!range_ok(vm, addr, len)) return -ENOMEM;
    for (p = addr; p < addr + len; p += AOI_VM_PAGE)
        if (!vm->prot[PG(p)]) return -ENOMEM;
    for (p = addr; p < addr + len; p += AOI_VM_PAGE)                /* a missing page stays missing, a file's */
        vm->prot[PG(p)] = (uint8_t)(prot | 0x80 | (vm->prot[PG(p)] & (AOI_PROT_MISSING | AOI_PROT_FILE)));   /* the file's */
    return 0;
}

static int pages_ok(struct aoi_vm *vm, uint64_t addr, uint64_t len, int need)
{
    uint64_t p, e;
    if (!len) len = 1;
    if (addr + len < addr || addr + len > vm->size) return 0;
    for (p = down(addr, AOI_VM_PAGE), e = addr + len; p < e; p += AOI_VM_PAGE) {
        uint8_t f = vm->prot[PG(p)];
        if (!f || (f & (need | AOI_PROT_MISSING)) != need) return 0;
        if (!vm->chunk[CI(p)] && (!(f & 7) || (f & AOI_PROT_MISSING) || !chunk_get(vm, CI(p)))) return 0;
    }
    return 1;
}

uint8_t *aoi_vm_ptr(struct aoi_vm *vm, uint64_t addr, uint64_t len, int need)
{
    if (!len) len = 1;
    if (CI(addr) != CI(addr + len - 1) || !pages_ok(vm, addr, len, need)) return NULL;
    return vm->chunk[CI(addr)] + (addr & (AOI_VM_CHUNK - 1));
}

uint8_t *aoi_vm_span(struct aoi_vm *vm, uint64_t addr, uint64_t len, int need, uint64_t *n)
{
    uint64_t room = AOI_VM_CHUNK - (addr & (AOI_VM_CHUNK - 1)), ok, pg;
    if (len > room) len = room;
    if (!len || !pages_ok(vm, addr, 1, need)) return NULL;
    for (pg = down(addr, AOI_VM_PAGE) + AOI_VM_PAGE, ok = pg - addr;   /* up to the first page it may not touch */
         ok < len && pages_ok(vm, pg, 1, need); pg += AOI_VM_PAGE, ok += AOI_VM_PAGE) {}
    *n = ok < len ? ok : len;
    return vm->chunk[CI(addr)] + (addr & (AOI_VM_CHUNK - 1));
}

int aoi_vm_read(struct aoi_vm *vm, uint64_t addr, void *dst, uint64_t len, int need)
{
    uint8_t *d = dst, *s;
    uint64_t n;
    if (!pages_ok(vm, addr, len, need)) return 0;
    while (len) {
        if (!(s = aoi_vm_span(vm, addr, len, need, &n))) return 0;
        memcpy(d, s, n);
        d += n; addr += n; len -= n;
    }
    return 1;
}

int aoi_vm_write(struct aoi_vm *vm, uint64_t addr, const void *src, uint64_t len, int need)
{
    const uint8_t *s = src;
    uint8_t *d;
    uint64_t n;
    if (!pages_ok(vm, addr, len, need)) return 0;
    while (len) {
        if (!(d = aoi_vm_span(vm, addr, len, need, &n))) return 0;
        memcpy(d, s, n);
        s += n; addr += n; len -= n;
    }
    return 1;
}

uint64_t aoi_vm_mapped_bytes, aoi_vm_copied_bytes;     /* statistics: file pages mapped / copied */

int aoi_vm_map_file(struct aoi_vm *vm, uint64_t addr, uint64_t len, int fd, uint64_t off, uint64_t fsize, int shared)
{
    if (addr < vm->size) jit_check(vm, addr, len);
    uint64_t o = 0;
    int direct = (addr - off) % HOST_PAGE == 0;
    if (!range_ok(vm, addr, len)) return -EINVAL;
    while (o < len) {
        uint64_t a = addr + o, fo = off + o, n = AOI_VM_CHUNK - (a & (AOI_VM_CHUNK - 1)), hp;
        uint8_t *h;
        if (n > len - o) n = len - o;
        if (!chunk_get(vm, CI(a))) return -ENOMEM;
        h = vm->chunk[CI(a)] + (a & (AOI_VM_CHUNK - 1));
        /* host pages wholly inside both this piece and the file: map them */
        if (direct && (hp = up(fo, HOST_PAGE)) < fsize) {
            uint64_t he = down(fo + n < fsize ? fo + n : fsize, HOST_PAGE);
            if (shared == 2) {                                      /* the end's host page too, and the */
                static uint64_t sys_page;                           /* file's last partial page (a whole */
                if (!sys_page) sys_page = (uint64_t)sysconf(_SC_PAGESIZE);   /* system page past EOF: SIGBUS) */
                he = up(fo + n, HOST_PAGE);
                if (he > up(fsize, sys_page)) he = up(fsize, sys_page);
                if (((a + (he - fo) - 1) ^ a) >> AOI_VM_CHUNK_SHIFT) he = fo + n;   /* not past the chunk */
            }
            int sh = shared && he > hp && mmap(h + (hp - fo), he - hp, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_FIXED,
                                               fd, (off_t)hp) != MAP_FAILED;   /* (not on a read-only fd) */
            if (!sh && shared == 2) he = down(fo + n < fsize ? fo + n : fsize, HOST_PAGE);
            if (sh || (he > hp && mmap(h + (hp - fo), he - hp, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_FIXED, fd,
                                       (off_t)hp) != MAP_FAILED)) {
                uint64_t head = hp - fo, tail = fo + n > he ? fo + n - he : 0, x;
                ssize_t g;
                if (sh) for (x = hp; x < he; x += HOST_PAGE) set_shared(vm, a + (x - fo), 1);
                aoi_vm_mapped_bytes += he - hp;
                vm->filemap[CI(a)] = 1;
                aoi_vm_copied_bytes += head + tail;
                if (head && (g = pread(fd, h, (size_t)head, (off_t)fo)) < 0) return -errno;
                if (tail && fo + n - tail < fsize && (g = pread(fd, h + (he - fo), (size_t)tail, (off_t)he)) < 0)
                    return -errno;
                o += n;
                continue;
            }
        }
        {                                                           /* copy */
            uint64_t k = 0;
            aoi_vm_copied_bytes += n;
            while (k < n && fo + k < fsize) {
                ssize_t g = pread(fd, h + k, (size_t)(n - k), (off_t)(fo + k));
                if (g < 0) { if (errno == EINTR) continue; return -errno; }
                if (g == 0) break;
                k += (uint64_t)g;
            }
        }
        o += n;
    }
    return 0;
}

void aoi_vm_set_missing(struct aoi_vm *vm, uint64_t addr, uint64_t len, int on)
{
    uint64_t p, e;
    if (!range_ok(vm, addr, len ? len : 1)) return;
    if (on) aoi_vm_zero(vm, addr, len);
    for (p = down(addr, AOI_VM_PAGE), e = up(addr + len, AOI_VM_PAGE); p < e; p += AOI_VM_PAGE)
        if (vm->prot[PG(p)]) {
            if (on) vm->prot[PG(p)] |= AOI_PROT_MISSING;
            else vm->prot[PG(p)] &= (uint8_t)~AOI_PROT_MISSING;
        }
}

void aoi_vm_move(struct aoi_vm *vm, uint64_t dst, uint64_t src, uint64_t len)
{
    jit_check(vm, src, len); jit_check(vm, dst, len);
    uint64_t o = 0, n;
    uint8_t buf[AOI_VM_PAGE];
    if (!range_ok(vm, dst, len) || !range_ok(vm, src, len)) return;
    while (o < len) {
        uint64_t s = src + o, d = dst + o;
        if (vm->chunk[CI(s)] && vm->prot[PG(d)] && !chunk_get(vm, CI(d))) return;   /* (bytes to move: dst needs memory) */
        if (!(s & (AOI_VM_CHUNK - 1)) && !(d & (AOI_VM_CHUNK - 1)) && len - o >= AOI_VM_CHUNK
            && vm->chunk[CI(s)] && vm->chunk[CI(d)]) {
            uint8_t *t = vm->chunk[CI(d)];                          /* swap owners, then clear the old dst memory */
            if (aoi_vm_chunk_hook) {
                aoi_vm_chunk_hook(vm, s, vm->chunk[CI(s)], 0);
                aoi_vm_chunk_hook(vm, d, t, 0);
            }
            vm->chunk[CI(d)] = vm->chunk[CI(s)];
            vm->chunk[CI(s)] = t;
            { uint8_t fm = vm->filemap[CI(d)]; vm->filemap[CI(d)] = vm->filemap[CI(s)]; vm->filemap[CI(s)] = fm; }
            {
                uint64_t x;
                for (x = 0; x < AOI_VM_CHUNK; x += HOST_PAGE) {
                    int sd = host_shared(vm, d + x), ss = host_shared(vm, s + x);
                    set_shared(vm, d + x, ss); set_shared(vm, s + x, sd);
                }
            }
            chunk_clear(vm, s, AOI_VM_CHUNK);
            if (aoi_vm_chunk_hook) {
                aoi_vm_chunk_hook(vm, d, vm->chunk[CI(d)], 1);
                aoi_vm_chunk_hook(vm, s, vm->chunk[CI(s)], 1);
            }
            o += AOI_VM_CHUNK;
            continue;
        }
        n = AOI_VM_PAGE - (s & (AOI_VM_PAGE - 1));
        if (n > len - o) n = len - o;
        if (vm->prot[PG(s)] && vm->chunk[CI(s)] && vm->prot[PG(d)] && vm->chunk[CI(d)]) {
            memcpy(buf, vm->chunk[CI(s)] + (s & (AOI_VM_CHUNK - 1)), (size_t)n);
            memcpy(vm->chunk[CI(d)] + (d & (AOI_VM_CHUNK - 1)), buf, (size_t)n);
            if (!host_shared(vm, s)) memset(vm->chunk[CI(s)] + (s & (AOI_VM_CHUNK - 1)), 0, (size_t)n);
        }
        o += n;
    }
}

void aoi_vm_zero(struct aoi_vm *vm, uint64_t addr, uint64_t len)
{
    uint64_t p, q, e;
    if (!range_ok(vm, addr, len ? len : 1)) return;
    /* runs of mapped pages inside one chunk: chunk_clear hands whole host pages back
     * to the system instead of writing (and so allocating) them */
    for (p = down(addr, AOI_VM_PAGE), e = up(addr + len, AOI_VM_PAGE); p < e; p = q) {
        uint64_t ce = down(p, AOI_VM_CHUNK) + AOI_VM_CHUNK;
        if (!vm->prot[PG(p)] || !vm->chunk[CI(p)] || host_shared(vm, p)) {   /* a shared file's page */
            q = p + AOI_VM_PAGE;                                           /* keeps its bytes, as Linux's */
            continue;                                                      /* MADV_DONTNEED there */
        }
        for (q = p; q < e && q < ce && vm->prot[PG(q)] && !host_shared(vm, q); q += AOI_VM_PAGE) {}
        chunk_clear(vm, p, q - p);
    }
}

/* fork(): dst becomes a private copy of src. Darwin copies chunks copy-on-write
 * (vm_copy); elsewhere the host pages that hold a mapped guest page are copied,
 * all-zero ones skipped (they stay untouched, so they cost no memory). */
const char *aoi_vm_clone(struct aoi_vm *dst, const struct aoi_vm *src)
{
    const char *e;
    uint64_t ci, nci = CI(src->size), pg, np = PG(src->size);
    if ((e = aoi_vm_init(dst, src->size))) return e;
    dst->hint = src->hint;
    for (pg = 0; pg < np; pg += 4096) {                            /* the page table, skipping empty runs */
        uint64_t n = np - pg < 4096 ? np - pg : 4096, k;
        for (k = 0; k < n && !src->prot[pg + k]; k++) {}
        if (k < n) memcpy(dst->prot + pg, src->prot + pg, n);
    }
    for (ci = 0; ci < nci; ci++) {
        uint8_t *s = src->chunk[ci], *d;
        uint64_t hp;
        if (!s) continue;
        if (!chunk_get(dst, ci)) { aoi_vm_free(dst); return "out of memory copying the address space"; }
        d = dst->chunk[ci];
#ifdef __APPLE__
        if (vm_copy(mach_task_self(), (vm_address_t)s, AOI_VM_CHUNK, (vm_address_t)d) == KERN_SUCCESS) continue;
#endif
        for (hp = 0; hp < AOI_VM_CHUNK; hp += HOST_PAGE) {
            uint64_t g = PG((ci << AOI_VM_CHUNK_SHIFT) + hp), k;
            const uint64_t *w = (const uint64_t *)(s + hp);
            for (k = 0; k < HOST_PAGE / AOI_VM_PAGE && !src->prot[g + k]; k++) {}
            if (k == HOST_PAGE / AOI_VM_PAGE) continue;             /* nothing mapped in this host page */
            for (k = 0; k < HOST_PAGE / 8 && !w[k]; k++) {}
            if (k < HOST_PAGE / 8) memcpy(d + hp, s + hp, HOST_PAGE);
        }
    }
    return NULL;
}
