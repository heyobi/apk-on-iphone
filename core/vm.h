/* Sparse guest address space.
 *
 * Guest virtual addresses [0, size) are described by a per-page table of the
 * guest's own R/W/X, so a stray access becomes a guest fault, never a host crash.
 * Host memory backs the space in 2 MiB chunks that exist only while some page in
 * them is accessible: reserving gigabytes PROT_NONE (scudo does 8+ GiB at start)
 * costs a page-table entry, not address space. iOS grants a process at most a
 * few GiB of contiguous reservation (6 GiB measured on an iPhone 16 Pro, iOS 27),
 * which is why the space is not one host mapping.
 *
 * Invariant: every page with any of R/W/X has its chunk allocated, so an access
 * is one prot lookup plus one chunk lookup. Host pointers are only contiguous
 * within a chunk: aoi_vm_ptr() refuses ranges that cross one; use
 * aoi_vm_read/aoi_vm_write/aoi_vm_span for anything larger. */
#ifndef AOI_VM_H
#define AOI_VM_H

#include <stddef.h>
#include <stdint.h>

#define AOI_VM_PAGE 4096u           /* the guest's page size (AT_PAGESZ) */
#define AOI_VM_CHUNK_SHIFT 21       /* 2 MiB host chunks */
#define AOI_VM_CHUNK (1ULL << AOI_VM_CHUNK_SHIFT)
#define AOI_PROT_R 1
#define AOI_PROT_W 2
#define AOI_PROT_X 4
/* userfaultfd: the page is mapped but "missing" (moved away by MREMAP_DONTUNMAP or
 * zapped): every access faults until core/proc.c fills it (UFFDIO_COPY/ZEROPAGE,
 * or zero-fill when no userfaultfd watches it). Its R/W/X bits stay as they were. */
#define AOI_PROT_MISSING 0x40
/* A reserved page that only pads a shared file mapping to its 16 KiB host page
 * (core/proc.c sys_mmap): unmapped with it. */
#define AOI_PROT_SLACK 0x20
/* A page of a private file mapping (mmap, or a program's segment): MADV_DONTNEED reads
 * it again from the file, as Linux does, instead of zeroing it (core/proc.c). */
#define AOI_PROT_FILE 0x10

/* mincore() bits that mean a host page exists: resident, or compressed/paged out
 * (Darwin's MINCORE_PAGED_OUT 0x20), or touched/copied. Not 0x80: Darwin's
 * MINCORE_ANONYMOUS is set for every page of anonymous memory, untouched too. */
#define AOI_MINCORE_EXISTS 0x7f

struct aoi_vm {
    uint8_t **chunk;                /* host memory per 2 MiB of guest space, or NULL */
    uint64_t size;                  /* bytes of guest address space */
    uint8_t *prot;                  /* one byte per guest page; 0 = unmapped */
    uint64_t hint;                  /* where the next non-fixed mapping is searched from */
    uint64_t nchunks;               /* chunks currently allocated (diagnostics) */
    uint8_t *filemap;               /* per chunk: a file was mapped into its host memory */
    uint8_t *shared;                /* per 16 KiB host page, one bit: a shared mapping of a file
                                     * (MAP_SHARED: every guest mapping of it sees the same bytes) */
};

/* Debug hook (the Unicorn oracle): called when a chunk gets host memory
 * (added = 1) and just before it loses it (added = 0). */
extern void (*aoi_vm_chunk_hook)(struct aoi_vm *vm, uint64_t guest, uint8_t *host, int added);

const char *aoi_vm_init(struct aoi_vm *vm, uint64_t size);
void aoi_vm_free(struct aoi_vm *vm);

/* fork(): dst (uninitialised) becomes a private copy of src's mappings and bytes;
 * shared file mappings become private copies. NULL, or what went wrong. */
const char *aoi_vm_clone(struct aoi_vm *dst, const struct aoi_vm *src);

/* Host memory for chunk ci (guest addresses ci << AOI_VM_CHUNK_SHIFT ...), zeroed if
 * new; a snapshot being restored (core/snap.c). 1, or 0 if the host is out of memory. */
int aoi_vm_chunk_alloc(struct aoi_vm *vm, uint64_t ci);

/* mmap: with fixed, exactly at addr (replacing what is there); otherwise the
 * first free range at or after addr (or the hint). Memory comes back zeroed.
 * Returns the guest address, or (uint64_t)-errno. */
uint64_t aoi_vm_map(struct aoi_vm *vm, uint64_t addr, uint64_t len, int prot, int fixed);
int aoi_vm_unmap(struct aoi_vm *vm, uint64_t addr, uint64_t len);       /* 0 or -errno */
int aoi_vm_protect(struct aoi_vm *vm, uint64_t addr, uint64_t len, int prot);

/* Host pointer for [addr, addr+len) if every page has `need` access (0: mapped at
 * all, with host memory) and the range lies in one chunk; else NULL. */
uint8_t *aoi_vm_ptr(struct aoi_vm *vm, uint64_t addr, uint64_t len, int need);

/* Host pointer for the longest prefix of [addr, addr+len) inside one chunk, its
 * length in *n; NULL if the first byte is not accessible with `need`. */
uint8_t *aoi_vm_span(struct aoi_vm *vm, uint64_t addr, uint64_t len, int need, uint64_t *n);

/* Copies across chunks. 1 on success, 0 if any page lacks `need` access. */
int aoi_vm_read(struct aoi_vm *vm, uint64_t addr, void *dst, uint64_t len, int need);
int aoi_vm_write(struct aoi_vm *vm, uint64_t addr, const void *src, uint64_t len, int need);

/* Zeroes the mapped pages of a range (madvise DONTNEED). */
void aoi_vm_zero(struct aoi_vm *vm, uint64_t addr, uint64_t len);

/* Fills the mapped range [addr, addr+len) with the bytes of host file `fd` from
 * `off` (zeros past `fsize`). Where guest address and file offset agree modulo the
 * host page, whole host pages inside the file are the file itself, mapped
 * privately (demand-paged, copy-on-write), not a copy. 0, or -errno of pread.
 * shared: those host pages are mapped shared instead, so two guest mappings of one
 * file (Chromium's command buffers: one side writes, the GPU thread reads) see each
 * other's writes; 2: also the host page that holds the range's end, whose guest pages
 * past `len` the caller reserved for it, and the file's last partial page. Unmapping,
 * or mapping over, such a page gives it fresh memory, never zeros in the file. */
int aoi_vm_map_file(struct aoi_vm *vm, uint64_t addr, uint64_t len, int fd, uint64_t off, uint64_t fsize, int shared);

/* Marks the mapped pages of a range missing (on: their bytes become zero) or present. */
void aoi_vm_set_missing(struct aoi_vm *vm, uint64_t addr, uint64_t len, int on);

/* Moves the bytes of [src, src+len) to dst (both mapped, not overlapping): whole
 * aligned 2 MiB chunks change owner instead of being copied. src is left zeroed. */
void aoi_vm_move(struct aoi_vm *vm, uint64_t dst, uint64_t src, uint64_t len);

#endif
