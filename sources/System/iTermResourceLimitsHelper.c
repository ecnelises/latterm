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

int iTermResourceLimitsHelperChangedLimit(int resource, struct rlimit *original) {
    struct rlimit current;
    if (!sHaveSavedLimits || resource < 0 || resource >= RLIM_NLIMITS ||
        sGetRLimitStatus[resource] || getrlimit(resource, &current) < 0) {
        return 0;
    }
    *original = sSavedLimits[resource];
    return current.rlim_cur != original->rlim_cur || current.rlim_max != original->rlim_max;
}

void iTermResourceLimitsHelperApplySpawnLimits(const char *limits) {
    while (limits && *limits) {
        int resource, length = 0;
        unsigned long long soft, hard;
        if (sscanf(limits, "%d=%llu:%llu/%n", &resource, &soft, &hard, &length) != 3 ||
            length <= 0 || resource < 0 || resource >= RLIM_NLIMITS || soft > hard) {
            return;
        }
        const struct rlimit value = { .rlim_cur = soft, .rlim_max = hard };
        setrlimit(resource, &value);
        limits += length;
    }
}
