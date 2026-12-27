#ifndef SMB_IOS_BRIDGE_H
#define SMB_IOS_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SMB_BTN_UP     (1u << 0)
#define SMB_BTN_DOWN   (1u << 1)
#define SMB_BTN_LEFT   (1u << 2)
#define SMB_BTN_RIGHT  (1u << 3)
#define SMB_BTN_A      (1u << 4)
#define SMB_BTN_B      (1u << 5)
#define SMB_BTN_SELECT (1u << 6)
#define SMB_BTN_START  (1u << 7)

typedef void (*smb_ios_apu_write_fn)(void *ctx, uint16_t addr, uint8_t data);
typedef void (*smb_ios_apu_end_frame_fn)(void *ctx);

typedef struct SMBiOSContext SMBiOSContext;

SMBiOSContext *smb_ios_create(
    const char *rom_path,
    const char *save_dir,
    smb_ios_apu_write_fn apu_write_cb,
    smb_ios_apu_end_frame_fn apu_end_frame_cb,
    void *audio_ctx,
    const char **error_out
);

void smb_ios_destroy(SMBiOSContext *ctx);
bool smb_ios_tick(SMBiOSContext *ctx, uint8_t button_mask);
bool smb_ios_reset(SMBiOSContext *ctx, const char *rom_path, const char *save_dir);
const uint8_t *smb_ios_get_rgba_frame(const SMBiOSContext *ctx);
int smb_ios_get_game_kind(const SMBiOSContext *ctx);

// Level select (SMB1 only, like upstream's --level). world is 1-8, level is 1-4.
// Must be called after smb_ios_create/smb_ios_reset and before the first tick.
bool smb_ios_supports_level_select(const SMBiOSContext *ctx);
bool smb_ios_set_start_level(SMBiOSContext *ctx, int world, int level);

#ifdef __cplusplus
}
#endif

#endif
