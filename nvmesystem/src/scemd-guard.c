/* Offline/pilot structural patcher. No hash or model allowlist. */
#define _GNU_SOURCE
#include <capstone/capstone.h>
#include <capstone/x86.h>
#include <elf.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct { uint64_t off, addr, span; unsigned refs; } Cave;
typedef struct { uint64_t off, addr, size; } Segment;
static Cave caves[4096];
static size_t ncaves;
static unsigned char *image;
static size_t image_size;
static Elf64_Phdr *headers;
static unsigned nheaders;

static int overlap(uint64_t a, uint64_t alen, uint64_t b, uint64_t blen) {
    return alen && blen && a < b + blen && b < a + alen;
}
static int protected_range(uint64_t off, uint64_t len, const Elf64_Ehdr *eh) {
    uint64_t hdrend = eh->e_phoff + (uint64_t)eh->e_phnum * eh->e_phentsize;
    if (hdrend < 4096) hdrend = 4096;
    if (overlap(off, len, 0, hdrend)) return 1;
    for (unsigned i = 0; i < nheaders; ++i) {
        Elf64_Phdr *p = &headers[i];
        if (p->p_type != PT_NULL && p->p_type != PT_LOAD && p->p_filesz &&
            overlap(off, len, p->p_offset, p->p_filesz)) return 1;
    }
    return 0;
}
static void mark_ref(uint64_t addr) {
    for (size_t i = 0; i < ncaves; ++i)
        if (addr >= caves[i].addr && addr - caves[i].addr < caves[i].span) caves[i].refs++;
}
static int scan(csh h, Segment seg, uint64_t site_addr, int pass) {
    const uint8_t *cursor = image + seg.off;
    size_t remain = seg.size;
    uint64_t address = seg.addr;
    cs_insn *insn = cs_malloc(h);
    int preceding_ret = 0, run = 0, found_site = 0;
    uint64_t run_addr = 0, run_len = 0, patch_span = 0;
    if (!insn) return -1;
    while (remain && cs_disasm_iter(h, &cursor, &remain, &address, insn)) {
        if (insn->address == site_addr && insn->id == X86_INS_TEST) found_site = 1;
        if (pass == 1) {
            if (insn->id == X86_INS_NOP) {
                if (!run && preceding_ret) { run = 1; run_addr = insn->address; run_len = 0; patch_span = 0; }
                if (run) { run_len += insn->size; if (!patch_span && run_len >= 24) patch_span = run_len; }
                preceding_ret = 0;
            } else {
                if (run && run_len >= 24) {
                    if (ncaves == sizeof(caves) / sizeof(caves[0])) { cs_free(insn, 1); return -1; }
                    caves[ncaves++] = (Cave){seg.off + run_addr - seg.addr, run_addr, patch_span, 0};
                }
                run = 0; run_len = 0;
                preceding_ret = insn->id == X86_INS_RET || insn->id == X86_INS_RETF;
            }
        } else if (insn->detail) {
            cs_x86 *x = &insn->detail->x86;
            int branch = cs_insn_group(h, insn, CS_GRP_JUMP) || cs_insn_group(h, insn, CS_GRP_CALL);
            for (unsigned j = 0; j < x->op_count; ++j) {
                cs_x86_op *op = &x->operands[j];
                if (branch && op->type == X86_OP_IMM) mark_ref((uint64_t)op->imm);
                if (op->type == X86_OP_MEM && op->mem.base == X86_REG_RIP)
                    mark_ref(insn->address + insn->size + op->mem.disp);
            }
        }
    }
    if (pass == 1 && run && run_len >= 24) {
        if (ncaves == sizeof(caves) / sizeof(caves[0])) { cs_free(insn, 1); return -1; }
        caves[ncaves++] = (Cave){seg.off + run_addr - seg.addr, run_addr, patch_span, 0};
    }
    cs_free(insn, 1);
    if (remain) return -1;
    return pass == 1 ? found_site : 0;
}
static int putrel(unsigned char *p, uint64_t source, uint64_t target) {
    int64_t d = (int64_t)target - (int64_t)(source + 5);
    if (d < INT32_MIN || d > INT32_MAX) return -1;
    uint32_t u = (uint32_t)(int32_t)d;
    for (int i = 0; i < 4; ++i) p[i] = (unsigned char)(u >> (i * 8));
    return 0;
}
int main(int argc, char **argv) {
    int fd = -1, out = -1, rc = 1;
    struct stat st;
    csh h = 0;
    Elf64_Ehdr eh;
    Segment seg = {0};
    static const unsigned char suffix[] = {0x75,0xb7,0x48,0x8b,0x4c,0x24,0x08,0x3b,0x01,0x75,0xbf,0xeb,0xb1};
    uint64_t site = 0, site_addr = 0;
    unsigned matches = 0, remaining_original = 0;
    if (argc != 3) { fprintf(stderr, "usage: scemd-guard INPUT OUTPUT\n"); return 2; }
    fd = open(argv[1], O_RDONLY | O_NOFOLLOW);
    if (fd < 0 || fstat(fd, &st) || !S_ISREG(st.st_mode) || st.st_nlink != 1 || st.st_size < (off_t)sizeof(eh) || st.st_size > 64*1024*1024) { fprintf(stderr, "unsafe input\n"); goto done; }
    image_size = (size_t)st.st_size;
    image = malloc(image_size);
    if (!image) goto done;
    for (size_t got = 0; got < image_size;) {
        ssize_t n = read(fd, image + got, image_size - got);
        if (n <= 0) { fprintf(stderr, "read failed\n"); goto done; }
        got += (size_t)n;
    }
    memcpy(&eh, image, sizeof(eh));
    if (memcmp(eh.e_ident, ELFMAG, SELFMAG) || eh.e_ident[EI_CLASS] != ELFCLASS64 || eh.e_ident[EI_DATA] != ELFDATA2LSB || eh.e_machine != EM_X86_64 || eh.e_phentsize != sizeof(Elf64_Phdr) || !eh.e_phnum || eh.e_phnum > 1024 || eh.e_phoff > image_size || (uint64_t)eh.e_phnum * eh.e_phentsize > image_size - eh.e_phoff) { fprintf(stderr, "unsupported ELF\n"); goto done; }
    nheaders = eh.e_phnum;
    headers = malloc(nheaders * sizeof(*headers));
    if (!headers) goto done;
    memcpy(headers, image + eh.e_phoff, nheaders * sizeof(*headers));
    for (unsigned i = 0; i < nheaders; ++i)
        if (headers[i].p_filesz && (headers[i].p_offset > image_size || headers[i].p_filesz > image_size - headers[i].p_offset)) {
            fprintf(stderr, "invalid program segment\n"); goto done;
        }
    for (size_t i = 0; i + 16 <= image_size; ++i) {
        if (image[i] != 0x45 || image[i+1] != 0x84 || (image[i+2] != 0xed && image[i+2] != 0xf6)) continue;
        if (!memcmp(image+i+3, suffix, sizeof(suffix))) { site = i; ++matches; }
        else if (image[i+3] == 0x74 && !memcmp(image+i+4, suffix+1, sizeof(suffix)-1)) ++remaining_original;
    }
    if (matches != 1 || remaining_original) { fprintf(stderr, "expected one production pattern and no original patterns, found %u and %u\n", matches, remaining_original); goto done; }
    int matching_segments = 0;
    for (unsigned i = 0; i < nheaders; ++i) {
        Elf64_Phdr *p = &headers[i];
        if (p->p_type != PT_LOAD || !(p->p_flags & PF_X) || p->p_offset > image_size || p->p_filesz > image_size - p->p_offset) continue;
        if (site >= p->p_offset && site + 16 <= p->p_offset + p->p_filesz) {
            seg = (Segment){p->p_offset,p->p_vaddr,p->p_filesz}; ++matching_segments;
        }
    }
    if (matching_segments != 1 || protected_range(site, 16, &eh)) { fprintf(stderr, "target outside safe executable segment\n"); goto done; }
    site_addr = seg.addr + site - seg.off;
    if (cs_open(CS_ARCH_X86, CS_MODE_64, &h) != CS_ERR_OK || cs_option(h, CS_OPT_DETAIL, CS_OPT_ON) != CS_ERR_OK || cs_option(h, CS_OPT_SKIPDATA, CS_OPT_ON) != CS_ERR_OK) { fprintf(stderr, "disassembler setup failed\n"); goto done; }
    if (scan(h, seg, site_addr, 1) != 1) { fprintf(stderr, "pattern is not a decoded instruction\n"); goto done; }
    /* Reject observed direct branches and RIP-relative references from every
       executable segment. This cannot prove absence of indirect references. */
    for (unsigned i = 0; i < nheaders; ++i) {
        Elf64_Phdr *p = &headers[i];
        if (p->p_type == PT_LOAD && (p->p_flags & PF_X) && p->p_offset <= image_size && p->p_filesz <= image_size - p->p_offset)
            if (scan(h, (Segment){p->p_offset,p->p_vaddr,p->p_filesz}, 0, 2) < 0) goto done;
    }
    Cave *chosen = NULL;
    for (size_t i = 0; i < ncaves; ++i) {
        Cave *c = &caves[i];
        if (c->refs || protected_range(c->off, c->span, &eh)) continue;
        for (size_t j = 0; j + 8 <= image_size; ++j) {
            uint64_t value; memcpy(&value, image+j, 8);
            if (value >= c->addr && value - c->addr < c->span) { c->refs++; break; }
        }
        if (!c->refs) { chosen = c; break; }
    }
    if (!chosen) { fprintf(stderr, "no eligible RET/NOP code cave found\n"); goto done; }
    unsigned char code[24] = {0x45,0x84,image[site+2],0x75,0x0e,0x48,0x8b,0x4c,0x24,0x08,0xe3,0x07,0x3b,0x01,0xe9,0,0,0,0,0xe9,0,0,0,0};
    unsigned char jump[5] = {0xe9,0,0,0,0};
    if (putrel(code+15, chosen->addr+14, site_addr+12) || putrel(code+20, chosen->addr+19, site_addr-0x44) || putrel(jump+1, site_addr, chosen->addr)) { fprintf(stderr, "relative jump out of range\n"); goto done; }
    memcpy(image+chosen->off, code, sizeof(code));
    memset(image+chosen->off+sizeof(code), 0x90, chosen->span-sizeof(code));
    memcpy(image+site, jump, sizeof(jump));
    out = open(argv[2], O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, st.st_mode & 07777);
    if (out < 0) { fprintf(stderr, "output create failed: %s\n", strerror(errno)); goto done; }
    if (fchown(out, st.st_uid, st.st_gid) || fchmod(out, st.st_mode & 07777)) { fprintf(stderr, "output ownership/mode failed\n"); goto done; }
    for (size_t written = 0; written < image_size;) {
        ssize_t n = write(out, image+written, image_size-written);
        if (n <= 0) { fprintf(stderr, "output write failed\n"); goto done; }
        written += (size_t)n;
    }
    if (fsync(out)) { fprintf(stderr, "output sync failed\n"); goto done; }
    printf("guard site=0x%" PRIx64 " cave=0x%" PRIx64 " flag=%s; indirect references not proven absent\n", site, chosen->off, code[2] == 0xed ? "r13b" : "r14b");
    rc = 0;
done:
    if (out >= 0) { if (close(out) && !rc) rc = 1; if (rc) unlink(argv[2]); }
    if (fd >= 0) close(fd);
    if (h) cs_close(&h);
    free(headers); free(image);
    return rc;
}
