#include "smb_ios_bridge.h"

#include "smbcore/api.h"
#include "render_raster.h"
#include "palette_builtin.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct SMBiOSContext {
  struct SMB_romdata *romdata;
  struct SMB_state *state;
  struct SMBraster *raster;

  smb_ios_apu_write_fn apu_write_cb;
  smb_ios_apu_end_frame_fn apu_end_frame_cb;
  void *audio_ctx;

  char save_path[1024];
  uint8_t smb2j_games_beaten;

  // Aligned: rgba_buffer is written as uint32_t and handed to glTexSubImage2D.
  // Without this, rgb_buffer landed at offset 1049 and rgba_buffer at an odd address.
  uint8_t rgb_buffer[256 * 240 * 3] __attribute__((aligned(16)));
  uint8_t rgba_buffer[256 * 240 * 4] __attribute__((aligned(16)));
};

static void bridge_update_palette(void *userdata, const u8 *palette_indices) {
  SMBiOSContext *ctx = (SMBiOSContext *)userdata;
  if (ctx->raster) {
    SMBraster_update_palette(ctx->raster, palette_indices);
  }
}

static void bridge_draw_tile(void *userdata, const struct SMB_tile *tile) {
  SMBiOSContext *ctx = (SMBiOSContext *)userdata;
  if (ctx->raster) {
    SMBraster_draw_tile(ctx->raster, tile);
  }
}

static void bridge_apu_write_register(void *userdata, u16 addr, u8 data) {
  SMBiOSContext *ctx = (SMBiOSContext *)userdata;
  if (ctx->apu_write_cb) {
    ctx->apu_write_cb(ctx->audio_ctx, addr, data);
  }
}

static void bridge_apu_end_frame(void *userdata) {
  SMBiOSContext *ctx = (SMBiOSContext *)userdata;
  if (ctx->apu_end_frame_cb) {
    ctx->apu_end_frame_cb(ctx->audio_ctx);
  }
}

static u8 bridge_smb2j_load_games_beaten(void *userdata) {
  SMBiOSContext *ctx = (SMBiOSContext *)userdata;
  FILE *f = fopen(ctx->save_path, "rb");
  if (f) {
    uint8_t val = 0;
    if (fread(&val, 1, 1, f) == 1) {
      ctx->smb2j_games_beaten = val;
    }
    fclose(f);
  }
  return ctx->smb2j_games_beaten;
}

static bool bridge_smb2j_save_games_beaten(void *userdata, u8 games_beaten) {
  SMBiOSContext *ctx = (SMBiOSContext *)userdata;
  ctx->smb2j_games_beaten = games_beaten;
  FILE *f = fopen(ctx->save_path, "wb");
  if (!f) {
    return false;
  }
  bool ok = fwrite(&games_beaten, 1, 1, f) == 1;
  fclose(f);
  return ok;
}

static bool bridge_load_rom_into_context(SMBiOSContext *ctx, const char *rom_path, const char *save_dir, const char **error_out) {
  if (!rom_path || rom_path[0] == '\0') {
    if (error_out) *error_out = "Empty ROM path";
    return false;
  }

  if (save_dir && save_dir[0] != '\0') {
    snprintf(ctx->save_path, sizeof(ctx->save_path), "%s/smb2j_beaten.bin", save_dir);
  } else {
    snprintf(ctx->save_path, sizeof(ctx->save_path), "smb2j_beaten.bin");
  }

  ctx->romdata = SMB_romdata_create_from_file(rom_path);
  if (!ctx->romdata) {
    if (error_out) *error_out = "Failed to load or recognize SMB1/SMB2J ROM";
    return false;
  }

  ctx->state = SMB_state_create();
  if (!ctx->state) {
    if (error_out) *error_out = "Failed to allocate SMB_state";
    return false;
  }

  struct SMB_state_options *opts = SMB_state_get_opts(ctx->state);
  opts->consts = SMB_romdata_get_consts(ctx->romdata);
  opts->which_game = SMB_romdata_which_game(ctx->romdata);
  opts->userdata = ctx;
  opts->smb2j_load_games_beaten = bridge_smb2j_load_games_beaten;
  opts->smb2j_save_games_beaten = bridge_smb2j_save_games_beaten;
  opts->update_palette = bridge_update_palette;
  opts->draw_tile = bridge_draw_tile;
  opts->apu_write_register = bridge_apu_write_register;
  opts->apu_end_frame = bridge_apu_end_frame;

  SMBraster_provide_palette_lookup(ctx->raster, &PALETTE_BUILTIN[0][0]);
  SMBraster_update_pattern_tables(ctx->raster, SMB_romdata_get_patternlist(ctx->romdata));
  SMBraster_set_buffer(ctx->raster, ctx->rgb_buffer, 256);

  return true;
}

SMBiOSContext *smb_ios_create(
    const char *rom_path,
    const char *save_dir,
    smb_ios_apu_write_fn apu_write_cb,
    smb_ios_apu_end_frame_fn apu_end_frame_cb,
    void *audio_ctx,
    const char **error_out
) {
  SMBiOSContext *ctx = (SMBiOSContext *)calloc(1, sizeof(SMBiOSContext));
  if (!ctx) {
    if (error_out) *error_out = "Out of memory";
    return NULL;
  }

  ctx->apu_write_cb = apu_write_cb;
  ctx->apu_end_frame_cb = apu_end_frame_cb;
  ctx->audio_ctx = audio_ctx;

  ctx->raster = SMBraster_create();
  if (!ctx->raster) {
    if (error_out) *error_out = "Failed to initialize software rasterizer";
    smb_ios_destroy(ctx);
    return NULL;
  }

  if (!bridge_load_rom_into_context(ctx, rom_path, save_dir, error_out)) {
    smb_ios_destroy(ctx);
    return NULL;
  }

  return ctx;
}

void smb_ios_destroy(SMBiOSContext *ctx) {
  if (!ctx) return;
  if (ctx->state) {
    SMB_state_destroy(ctx->state);
    ctx->state = NULL;
  }
  if (ctx->romdata) {
    SMB_romdata_destroy(ctx->romdata);
    ctx->romdata = NULL;
  }
  if (ctx->raster) {
    SMBraster_destroy(ctx->raster);
    ctx->raster = NULL;
  }
  free(ctx);
}

bool smb_ios_reset(SMBiOSContext *ctx, const char *rom_path, const char *save_dir) {
  if (!ctx) return false;
  if (ctx->state) {
    SMB_state_destroy(ctx->state);
    ctx->state = NULL;
  }
  if (ctx->romdata) {
    SMB_romdata_destroy(ctx->romdata);
    ctx->romdata = NULL;
  }
  return bridge_load_rom_into_context(ctx, rom_path, save_dir, NULL);
}

bool smb_ios_tick(SMBiOSContext *ctx, uint8_t button_mask) {
  if (!ctx || !ctx->state || !ctx->raster) return false;

  struct SMB_buttons buttons;
  buttons.u      = (button_mask & SMB_BTN_UP) != 0;
  buttons.d      = (button_mask & SMB_BTN_DOWN) != 0;
  buttons.l      = (button_mask & SMB_BTN_LEFT) != 0;
  buttons.r      = (button_mask & SMB_BTN_RIGHT) != 0;
  buttons.a      = (button_mask & SMB_BTN_A) != 0;
  buttons.b      = (button_mask & SMB_BTN_B) != 0;
  buttons.select = (button_mask & SMB_BTN_SELECT) != 0;
  buttons.start  = (button_mask & SMB_BTN_START) != 0;

  SMB_state_set_buttons(ctx->state, &buttons);
  SMBraster_clear(ctx->raster);

  if (!SMB_tick(ctx->state)) {
    return false;
  }

  // Convert 256x240 RGB888 -> RGBA8888 (32-bit aligned for PowerVR SGX glTexSubImage2D)
  const uint8_t *src = ctx->rgb_buffer;
  uint32_t *dst = (uint32_t *)ctx->rgba_buffer;
  const int count = 256 * 240;
  for (int i = 0; i < count; i++) {
    uint32_t r = src[0];
    uint32_t g = src[1];
    uint32_t b = src[2];
    dst[i] = 0xFF000000u | (b << 16) | (g << 8) | r;
    src += 3;
  }

  return true;
}

const uint8_t *smb_ios_get_rgba_frame(const SMBiOSContext *ctx) {
  return ctx ? ctx->rgba_buffer : NULL;
}

int smb_ios_get_game_kind(const SMBiOSContext *ctx) {
  if (!ctx || !ctx->state) return 0;
  return (int)SMB_which_game(ctx->state);
}

bool smb_ios_supports_level_select(const SMBiOSContext *ctx) {
  return ctx && ctx->state && SMB_which_game(ctx->state) == GAME_SMB1;
}

bool smb_ios_set_start_level(SMBiOSContext *ctx, int world, int level) {
  if (!smb_ios_supports_level_select(ctx)) return false;
  if (world < 1 || world > 8 || level < 1 || level > 4) return false;
  // Same call upstream makes for "--level W-L"; consumed on the first SMB_tick().
  SMB_start_on_level(ctx->state, (u8)world, (u8)level);
  return true;
}
