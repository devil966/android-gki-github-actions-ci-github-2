#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define PAGE 4096UL
typedef long (*fn_t)(void);

static void wr_str(const char *dir, const char *name, const char *val) {
    char p[512]; snprintf(p, sizeof(p), "%s/%s", dir, name);
    int fd = open(p, O_WRONLY);
    if (fd < 0) { perror(p); exit(2); }
    if (write(fd, val, strlen(val)) != (ssize_t)strlen(val)) { perror("write"); exit(2); }
    close(fd);
}
static long rd_key(const char *path, const char *key) {
    FILE *f = fopen(path, "r"); if (!f) return -1;
    char line[256]; size_t kl = strlen(key); long v = -1;
    while (fgets(line, sizeof(line), f)) {
        if (!strncmp(line, key, kl) && line[kl] == ' ') { v = atol(line + kl + 1); break; }
    }
    fclose(f); return v;
}
static size_t res_pages(void *m, size_t sz) {
    size_t n = sz / PAGE; unsigned char *v = calloc(n, 1);
    if (mincore(m, sz, v) != 0) { perror("mincore"); exit(2); }
    size_t c = 0; for (size_t i = 0; i < n; i++) if (v[i] & 1) c++;
    free(v); return c;
}

int main(int argc, char **argv) {
    if (argc != 8) { fprintf(stderr, "args: limit_mb code_mb data_mb hold_mb cycles touches swappiness\n"); return 2; }
    int lim = atoi(argv[1]), cmb = atoi(argv[2]), dmb = atoi(argv[3]);
    int hmb = atoi(argv[4]), cyc = atoi(argv[5]), tch = atoi(argv[6]), sw = atoi(argv[7]);
    size_t csz = (size_t)cmb << 20, dsz = (size_t)dmb << 20, asz = (size_t)hmb << 20;

    char cg[128], stp[256], b[64];
    snprintf(cg, sizeof(cg), "/dev/memcg/mab_%d", getpid());
    char cp[256], dp[256];
    snprintf(cp, sizeof(cp), "/data/local/tmp/mab_c_%d.bin", getpid());
    snprintf(dp, sizeof(dp), "/data/local/tmp/mab_d_%d.bin", getpid());

    // STEP 1: Create files in parent cgroup (plenty of RAM) and fsync to disk
    int cf = open(cp, O_RDWR | O_CREAT | O_TRUNC, 0700);
    int df = open(dp, O_RDWR | O_CREAT | O_TRUNC, 0600);
    if (cf < 0 || df < 0) { perror("open"); return 2; }
    uint8_t *pg = malloc(PAGE);
    for (size_t o = 0; o < csz; o += PAGE) {
        uint32_t *q = (uint32_t *)pg;
        for (size_t j = 0; j < PAGE / 4; j++) q[j] = 0xD503201FU; // NOP
        q[0] = 0xD2800540U; // mov x0, #42
        q[1] = 0xD65F03C0U; // ret
        if (write(cf, pg, PAGE) != PAGE) { perror("wc"); return 2; }
    }
    for (size_t o = 0; o < dsz; o += PAGE) {
        memset(pg, (int)((o >> 12) % 251) + 1, PAGE);
        if (write(df, pg, PAGE) != PAGE) { perror("wd"); return 2; }
    }
    fsync(cf); fsync(df); free(pg);
    close(cf); close(df);
    cf = open(cp, O_RDONLY); df = open(dp, O_RDONLY);
    if (cf < 0 || df < 0) { perror("open ro"); return 2; }

    uint8_t *cm = mmap(NULL, csz, PROT_READ | PROT_EXEC, MAP_PRIVATE, cf, 0);
    uint8_t *dm = mmap(NULL, dsz, PROT_READ, MAP_PRIVATE, df, 0);
    if (cm == MAP_FAILED || dm == MAP_FAILED) { perror("mmap"); return 2; }

    // Drop clean pages from global page cache while still in parent cgroup so they fault in
    // and get CHARGED to the child cgroup on first touch inside the cgroup.
    posix_fadvise(cf, 0, csz, POSIX_FADV_DONTNEED);
    posix_fadvise(df, 0, dsz, POSIX_FADV_DONTNEED);
    size_t pre_c = res_pages(cm, csz), pre_d = res_pages(dm, dsz);
    printf("PRE_CGROUP_RESIDENT code=%zu data=%zu (expect 0 after fadvise DONTNEED)\n", pre_c, pre_d);
    volatile long sink = 0;

    // STEP 2: Move to cgroup v1 memory limit
    if (mkdir(cg, 0755) != 0) { perror("mkdir cg"); return 2; }
    snprintf(b, sizeof(b), "%d", lim << 20); wr_str(cg, "memory.limit_in_bytes", b);
    snprintf(b, sizeof(b), "%d", sw); wr_str(cg, "memory.swappiness", b);
    snprintf(b, sizeof(b), "%d", getpid()); wr_str(cg, "cgroup.procs", b);
    snprintf(stp, sizeof(stp), "%s/memory.stat", cg);
    // Initial fault-in inside cgroup so pages are accounted to this cgroup from the start
    for (size_t o = 0; o < csz; o += PAGE) sink += ((fn_t)(cm + o))();
    for (size_t o = 0; o < dsz; o += PAGE) sink += dm[o];
    usleep(100000);

    long r0_ws = rd_key(stp, "workingset_refault_file");
    long r0_steal = rd_key("/proc/vmstat", "pgsteal_file");
    size_t cpages = csz / PAGE, dpages = dsz / PAGE;
    double sc = 0, sd = 0; int nr = 0;

    for (int r = 0; r < cyc; r++) {
        // Allocate and touch anonymous pressure inside cgroup
        uint8_t *am = mmap(NULL, asz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (am == MAP_FAILED) { perror("mmap anon"); break; }
        for (size_t o = 0; o < asz; o += PAGE) am[o] = (uint8_t)(o >> 12);

        // Fair interleaved touches: alternate touching one code page and one data page
        for (int t = 0; t < tch; t++) {
            size_t mx = cpages > dpages ? cpages : dpages;
            for (size_t i = 0; i < mx; i++) {
                size_t ci = (i * cpages) / mx, di = (i * dpages) / mx;
                sink += ((fn_t)(cm + ci * PAGE))();
                sink += dm[di * PAGE];
            }
        }
        usleep(150000);

        size_t cr = res_pages(cm, csz), dr = res_pages(dm, dsz);
        double cpct = 100.0 * cr / cpages, dpct = 100.0 * dr / dpages;
        printf("ROUND %d code_res=%.2f%% data_res=%.2f%% (code=%zu data=%zu)\n", r, cpct, dpct, cr, dr);
        fflush(stdout);
        sc += cpct; sd += dpct; nr++;
        munmap(am, asz);
        usleep(50000);
    }

    long r1_ws = rd_key(stp, "workingset_refault_file");
    long r1_steal = rd_key("/proc/vmstat", "pgsteal_file");
    printf("MAB_SUMMARY limit=%d hold=%d touch=%d avg_code=%.2f%% avg_data=%.2f%% ws_refault_delta=%ld sys_pgsteal_file_delta=%ld\n",
           lim, hmb, tch, nr ? sc/nr : 0, nr ? sd/nr : 0, (r0_ws>=0&&r1_ws>=0)?(r1_ws-r0_ws):-1, r1_steal-r0_steal);

    // Move self back to root memcg before unmapping so cleanup is clean
    int rootfd = open("/dev/memcg/cgroup.procs", O_WRONLY);
    if (rootfd >= 0) { char pb[32]; int n = snprintf(pb, sizeof(pb), "%d", getpid()); write(rootfd, pb, n); close(rootfd); }
    munmap(cm, csz); munmap(dm, dsz);
    close(cf); close(df); unlink(cp); unlink(dp);
    rmdir(cg);
    (void)sink;
    return 0;
}