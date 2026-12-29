#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <errno.h>

#define PAGE 4096UL
typedef long (*fn_t)(void);

static double now_ms(void) {
    struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1e6;
}
static void wr(const char *dir, const char *f, const char *v) {
    char p[512]; snprintf(p, sizeof(p), "%s/%s", dir, f);
    int fd = open(p, O_WRONLY); if (fd < 0) { perror(p); exit(2); }
    if (write(fd, v, strlen(v)) != (ssize_t)strlen(v)) { perror("write"); exit(2); }
    close(fd);
}
static size_t rpages(void *m, size_t sz) {
    size_t n = sz / PAGE; unsigned char *v = calloc(n, 1);
    if (mincore(m, sz, v) != 0) { perror("mincore"); exit(2); }
    size_t c = 0; for (size_t i = 0; i < n; i++) if (v[i] & 1) c++;
    free(v); return c;
}

int main(int argc, char **argv) {
    if (argc != 6) return 2;
    int lim = atoi(argv[1]), cmb = atoi(argv[2]), dmb = atoi(argv[3]), hmb = atoi(argv[4]), cyc = atoi(argv[5]);
    size_t csz = (size_t)cmb << 20, dsz = (size_t)dmb << 20, asz = (size_t)hmb << 20;
    char cg[128], buf[64], cp[256], dp[256];
    snprintf(cg, sizeof(cg), "/dev/memcg/s28_%d", getpid());
    snprintf(cp, sizeof(cp), "/data/local/tmp/s28_c_%d.bin", getpid());
    snprintf(dp, sizeof(dp), "/data/local/tmp/s28_d_%d.bin", getpid());

    int cf = open(cp, O_RDWR | O_CREAT | O_TRUNC, 0700);
    int df = open(dp, O_RDWR | O_CREAT | O_TRUNC, 0600);
    if (cf < 0 || df < 0) { perror("open"); return 2; }
    uint8_t *pg = malloc(PAGE);
    for (size_t o = 0; o < csz; o += PAGE) {
        uint32_t *q = (uint32_t *)pg;
        for (int j = 0; j < 1024; j++) q[j] = 0xD503201FU;
        q[0] = 0xD2800540U; q[1] = 0xD65F03C0U;
        if (write(cf, pg, PAGE) != PAGE) { perror("wc"); return 2; }
    }
    for (size_t o = 0; o < dsz; o += PAGE) { memset(pg, 0x33, PAGE); if (write(df, pg, PAGE) != PAGE) { perror("wd"); return 2; } }
    fsync(cf); fsync(df); free(pg); close(cf); close(df);
    cf = open(cp, O_RDONLY); df = open(dp, O_RDONLY);
    uint8_t *cm = mmap(NULL, csz, PROT_READ | PROT_EXEC, MAP_PRIVATE, cf, 0);
    uint8_t *dm = mmap(NULL, dsz, PROT_READ, MAP_PRIVATE, df, 0);
    if (cm == MAP_FAILED || dm == MAP_FAILED) { perror("mmap"); return 2; }
    posix_fadvise(cf, 0, csz, POSIX_FADV_DONTNEED);
    posix_fadvise(df, 0, dsz, POSIX_FADV_DONTNEED);

    if (mkdir(cg, 0755) != 0) { perror("mkdir"); return 2; }
    snprintf(buf, sizeof(buf), "%d", lim << 20); wr(cg, "memory.limit_in_bytes", buf);
    wr(cg, "memory.swappiness", "60");
    snprintf(buf, sizeof(buf), "%d", getpid()); wr(cg, "cgroup.procs", buf);

    volatile long sink = 0;
    double max_ms = 0, sum_ms = 0;
    for (int r = 0; r < cyc; r++) {
        double t0 = now_ms();
        uint8_t *am = mmap(NULL, asz, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (am == MAP_FAILED) { perror("am"); break; }
        for (size_t o = 0; o < asz; o += PAGE) am[o] = 1;
        for (size_t o = 0; o < csz; o += PAGE) sink += ((fn_t)(cm + o))();
        for (size_t o = 0; o < dsz; o += PAGE) sink += dm[o];
        double el = now_ms() - t0;
        size_t cr = rpages(cm, csz), dr = rpages(dm, dsz);
        printf("ROUND %d code_res=%.1f%% data_res=%.1f%% ms=%.1f\n", r, 100.0*cr/(csz/PAGE), 100.0*dr/(dsz/PAGE), el);
        fflush(stdout);
        if (el > max_ms) max_ms = el;
        sum_ms += el;
        munmap(am, asz);
    }
    printf("STRESS_SUMMARY max_round_ms=%.1f avg_round_ms=%.1f\n", max_ms, sum_ms / cyc);

    int rf = open("/dev/memcg/cgroup.procs", O_WRONLY);
    if (rf >= 0) { char pb[32]; int n = snprintf(pb, sizeof(pb), "%d", getpid()); write(rf, pb, n); close(rf); }
    munmap(cm, csz); munmap(dm, dsz); close(cf); close(df);
    unlink(cp); unlink(dp); rmdir(cg);
    (void)sink;
    return 0;
}