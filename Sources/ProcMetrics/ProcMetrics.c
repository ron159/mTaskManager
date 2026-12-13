#include "ProcMetrics.h"

#include <libproc.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/proc.h>
#include <unistd.h>

PMIdentity pm_identity(int32_t pid) {
    struct proc_bsdinfo info;
    if (pid <= 1 ||
        proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof(info)) != sizeof(info) ||
        info.pbi_pid != (uint32_t)pid || info.pbi_uid != getuid() || info.pbi_ruid != getuid() ||
        info.pbi_status == SZOMB || (info.pbi_flags & (PROC_FLAG_INEXIT | PROC_FLAG_SYSTEM))) {
        return (PMIdentity){0};
    }
    return (PMIdentity){
        .parentPID = (int32_t)info.pbi_ppid,
        .startTime = info.pbi_start_tvsec * 1000000 + info.pbi_start_tvusec,
    };
}

static bool is_descendant(const char *path, const char *bundle) {
    size_t length = strlen(bundle);
    while (length && bundle[length - 1] == '/') length--;
    return length && strncmp(path, bundle, length) == 0 && path[length] == '/';
}

bool pm_inside_bundle(int32_t pid, const char *bundle) {
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, path, sizeof(path)) <= 0 || bundle[0] != '/') return false;
    if (is_descendant(path, bundle)) return true;

    // LaunchServices can return /var/... while proc_pidpath reports /private/var/...
    char resolved[PATH_MAX];
    return realpath(bundle, resolved) && is_descendant(path, resolved);
}

bool pm_counters(int32_t pid, uint64_t startTime, PMCounters *out) {
    struct rusage_info_v2 usage;
    // A process can exit or its PID can be reused between discovery and measurement.
    if (proc_pid_rusage(pid, RUSAGE_INFO_V2, (rusage_info_t *)&usage) != 0 ||
        usage.ri_proc_exit_abstime || pm_identity(pid).startTime != startTime) {
        return false;
    }
    out->cpuTicks = usage.ri_user_time + usage.ri_system_time;
    out->footprintBytes = usage.ri_phys_footprint;
    return true;
}
