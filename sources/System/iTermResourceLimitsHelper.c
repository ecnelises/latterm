//
//  iTermResourceLimitsHelper.m
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/12/19.
//

#import "iTermResourceLimitsHelper.h"

#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>

static int sHaveSavedLimits;
static struct rlimit sSavedLimits[RLIM_NLIMITS];
static int sGetRLimitStatus[RLIM_NLIMITS];

void iTermResourceLimitsHelperSaveCurrentLimits(void) {
    sHaveSavedLimits = 1;
    for (int i = 0; i < RLIM_NLIMITS; i++) {
        sGetRLimitStatus[i] = getrlimit(i, &sSavedLimits[i]);
    }
}

void iTermResourceLimitsHelperRestoreSavedLimits(void) {
    if (!sHaveSavedLimits) { return; }
    for (int i = 0; i < RLIM_NLIMITS; i++) {
        if (!sGetRLimitStatus[i]) {
            setrlimit(i, &sSavedLimits[i]);
        }
    }
}


int iTermResourceLimitsHelperChangedLimit(int resource, struct rlimit *original) {
    struct rlimit current;
    if (!sHaveSavedLimits || resource < 0 || resource >= RLIM_NLIMITS ||
        sGetRLimitStatus[resource] || getrlimit(resource, &current) < 0) {
        return 0;
    }
    *original = sSavedLimits[resource];
    return current.rlim_cur != original->rlim_cur || current.rlim_max != original->rlim_max;
}

void iTermResourceLimitsHelperApplySpawnLimits(void) {
    for (int resource = 0; resource < RLIM_NLIMITS; ++resource) {
        char key[48];
        snprintf(key, sizeof(key), "ITERM_FDMS_LIMIT_%d", resource);
        const char *value = getenv(key);
        if (!value) { continue; }
        unsigned long long soft, hard;
        char tail;
        if (sscanf(value, "%llu,%llu%c", &soft, &hard, &tail) == 2 && soft <= hard) {
            const struct rlimit limits = { .rlim_cur = soft, .rlim_max = hard };
            setrlimit(resource, &limits);
        }
        unsetenv(key);
    }
}
