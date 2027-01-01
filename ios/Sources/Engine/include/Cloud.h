#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

// Conversion functions operate on staged files only. No callbacks into the live VM.
const char *mh_slot_info(const char *source);
int mh_slot_export(const char *source, const char *destination, const char *module,
                   int pc, int text, int section, int page, int64_t millis, const uint8_t *bgr);
int mh_slot_matches(const char *source, const char *pcFile, int64_t millis);
int mh_cloud_login(uint64_t owner,void (*notify)(int,const char *,uint64_t,uint64_t),
                   int (*store)(uint64_t,const uint8_t *,size_t));
int mh_cloud_exchange(const char *stage,uint64_t owner,uint64_t clientID,const uint8_t *credential,
                      size_t length,void *context,int (*prepare)(void *));
int mh_cloud_progress(const char *database, const char *saves, const char *output);
#ifdef __cplusplus
}
#endif
