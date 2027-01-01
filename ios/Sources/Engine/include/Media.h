#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif

// Release font, catalog and audio buffers with free().
// Font sheets return 1024 x 512 premultiplied RGBA pixels.
uint8_t *mh_decode_font(const uint8_t *data, size_t length);
// Image pixels borrow the decoded vector. Release owner once the upload or display ends.
void mh_release_image(void *owner);
// Optional region is left, top, right, bottom in original pixels (exclusive end).
uint8_t *mh_decode_image(const uint8_t *base, size_t length, const uint8_t *patch,
                         size_t patchLength, int sample, int *width, int *height, void **owner,
                         const uint32_t *region);
uint8_t *mh_decode_catalog(const uint8_t *base, size_t length, const uint8_t *patch,
                           size_t patchLength, int language, int *width, int *height);
short *mh_decode_audio(const uint8_t *src, size_t length, int *rate, int *channels, int *frames);
int mh_validate_save(const char *file);
int mh_merge_progress(const char *target, const char *staged, int kind);
void mh_tint(uint8_t *rgba, size_t count, int mode, int rgb, int brightness,
             int contrast, const uint8_t *palette);
void mh_transition_mask(const uint8_t *rgba, uint8_t *gray, size_t count, int progress, int strength);
// Pass a null store for session-only login. Stage 7 reports owner and a Keychain failure flag.
int mh_steam_download(const char *destination, const char *files,
                      void (*notify)(int, const char *, uint64_t, uint64_t),
                      int (*store)(uint64_t, const uint8_t *, size_t));
void mh_cancel_steam(void);
void mh_confirm_steam(void);
int mh_prepare_archive(const char *archive, const char *engine);
void mh_steam_login(const char *user, const char *password);
void mh_steam_guard(const char *code);

#ifdef __cplusplus
}
#endif
