#pragma once
#include "../../../../runtime/runtime_api.h"
#include "Media.h"
#ifdef __cplusplus
extern "C"
#endif
int mh_prepare_tables(const char *previous, const char *current, const char *engine, const char *mapping);
#include "Cloud.h"
