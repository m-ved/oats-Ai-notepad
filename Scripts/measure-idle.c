#include <errno.h>
#include <libproc.h>
#include <limits.h>
#include <mach/mach_time.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <unistd.h>

struct Sample {
    uint64_t time;
    struct rusage_info_v2 usage;
};

static int sample(pid_t pid, const char *expected, struct Sample *s) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, path, sizeof(path)) <= 0) {
        perror("proc_pidpath");
        return -1;
    }
    if (strcmp(path, expected) != 0) {
        fprintf(stderr, "PID executable differs from supplied path\n");
        return -1;
    }
    if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&s->usage) < 0) {
        perror("proc_pid_rusage");
        return -1;
    }
    s->time = mach_absolute_time();
    return 0;
}

static double cpu_percent(const struct Sample *from, const struct Sample *to) {
    uint64_t ticks = (to->usage.ri_user_time - from->usage.ri_user_time)
                   + (to->usage.ri_system_time - from->usage.ri_system_time);
    return 100.0 * ticks / (to->time - from->time);
}

int main(int argc, char **argv) {
    if (argc != 3) {
        fprintf(stderr, "Usage: %s PID path/to/Oats AI-Notepad.app/Contents/MacOS/Oats AI-Notepad\n", argv[0]);
        return 2;
    }
    char *end, expected[PATH_MAX];
    long number = strtol(argv[1], &end, 10);
    if (!*argv[1] || *end || number <= 0 || number > INT_MAX) return 2;
    if (!realpath(argv[2], expected)) {
        perror("executable path");
        return 1;
    }
    mach_timebase_info_data_t base;
    if (mach_timebase_info(&base) != KERN_SUCCESS) return 1;
    struct Sample first, previous, current;
    if (sample((pid_t)number, expected, &first)) return 1;
    previous = first;
    printf("pid=%ld executable=%s\nsecond,cpu_percent,footprint_MB\n", number, expected);
    double peak_cpu = 0, peak_mb = 0, sum_mb = 0;
    const int intervals = 30;
    for (int i = 1; i <= intervals; ++i) {
        uint64_t deadline = first.time + (uint64_t)i * 1000000000 * base.denom / base.numer;
        while (mach_absolute_time() < deadline) mach_wait_until(deadline);
        if (sample((pid_t)number, expected, &current)) return 1;
        if (current.usage.ri_proc_start_abstime != first.usage.ri_proc_start_abstime) {
            fprintf(stderr, "Process identity changed during sampling\n");
            return 1;
        }
        double cpu = cpu_percent(&previous, &current);
        double mb = (double)current.usage.ri_phys_footprint / 1000000;
        if (cpu > peak_cpu) peak_cpu = cpu;
        if (mb > peak_mb) peak_mb = mb;
        sum_mb += mb;
        printf("%d,%.3f,%.3f\n", i, cpu, mb);
        previous = current;
    }
    double seconds = (double)(current.time - first.time) * base.numer / base.denom / 1e9;
    printf("elapsed_s=%.3f cpu_avg_pct=%.3f cpu_peak_pct=%.3f "
           "footprint_avg_MB=%.3f footprint_peak_MB=%.3f disk_write_delta_bytes=%llu\n",
           seconds, cpu_percent(&first, &current), peak_cpu, sum_mb / intervals, peak_mb,
           (unsigned long long)(current.usage.ri_diskio_byteswritten - first.usage.ri_diskio_byteswritten));
    return 0;
}
