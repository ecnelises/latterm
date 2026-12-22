//
//  iTermResourceLimitsHelper.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 5/12/19.
//

#include <sys/resource.h>

// posix_spawn has no per-child setrlimit action on macOS. Pass only
// changed limits to the private helper so shells see the original limits.
int iTermResourceLimitsHelperChangedLimit(int resource, struct rlimit *original);
void iTermResourceLimitsHelperApplySpawnLimits(void);

void iTermResourceLimitsHelperSaveCurrentLimits(void);
void iTermResourceLimitsHelperRestoreSavedLimits(void);
