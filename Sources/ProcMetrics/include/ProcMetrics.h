#pragma once

#include <stdbool.h>
#include <stdint.h>

typedef struct {
    int32_t parentPID;
    uint64_t startTime;
} PMIdentity;

typedef struct {
    uint64_t cpuTicks;
    uint64_t footprintBytes;
} PMCounters;

PMIdentity pm_identity(int32_t pid);
bool pm_inside_bundle(int32_t pid, const char *bundle);
bool pm_counters(int32_t pid, uint64_t startTime, PMCounters *out);
