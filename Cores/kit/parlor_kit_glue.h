/* SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * libretro glue for the Parlor Arcade games. Include at the END of a game file that defines:
 *   typedef struct { Kit k; ... } Game;   (32-bit fields only)   static Game G;
 *   GAME_NAME (string), GAME_MAGIC, void game_init(Game*), void game_sim(Game*, const int32_t in[4]),
 *   void game_render(const Game*), void game_audio(Game*, int16_t *out)
 */
#ifndef PARLOR_KIT_GLUE_H
#define PARLOR_KIT_GLUE_H

static retro_environment_t env_cb;
static retro_video_refresh_t video_cb;
static retro_audio_sample_batch_t audio_batch_cb;
static retro_input_poll_t poll_cb;
static retro_input_state_t input_cb;
static int16_t audio_buf[AUDIO_SPF * 2];

RETRO_API unsigned retro_api_version(void) { return RETRO_API_VERSION; }
RETRO_API void retro_set_environment(retro_environment_t cb) {
    env_cb = cb;
    bool yes = true;
    if (cb) cb(RETRO_ENVIRONMENT_SET_SUPPORT_NO_GAME, &yes);
}
RETRO_API void retro_set_video_refresh(retro_video_refresh_t cb) { video_cb = cb; }
RETRO_API void retro_set_audio_sample(retro_audio_sample_t cb) { (void)cb; }
RETRO_API void retro_set_audio_sample_batch(retro_audio_sample_batch_t cb) { audio_batch_cb = cb; }
RETRO_API void retro_set_input_poll(retro_input_poll_t cb) { poll_cb = cb; }
RETRO_API void retro_set_input_state(retro_input_state_t cb) { input_cb = cb; }
RETRO_API void retro_init(void) { game_init(&G); }
RETRO_API void retro_deinit(void) {}
RETRO_API void retro_get_system_info(struct retro_system_info *info) {
    memset(info, 0, sizeof(*info));
    info->library_name = GAME_NAME;
    info->library_version = "1.0.0";
    info->valid_extensions = "";
    info->need_fullpath = false;
    info->block_extract = false;
}
RETRO_API void retro_get_system_av_info(struct retro_system_av_info *info) {
    memset(info, 0, sizeof(*info));
    info->geometry.base_width = SCR_W;
    info->geometry.base_height = SCR_H;
    info->geometry.max_width = SCR_W;
    info->geometry.max_height = SCR_H;
    info->geometry.aspect_ratio = 4.0f / 3.0f;
    info->timing.fps = 60.0;
    info->timing.sample_rate = 44100.0;
}
RETRO_API void retro_set_controller_port_device(unsigned port, unsigned device) { (void)port; (void)device; }
RETRO_API void retro_reset(void) { game_init(&G); }
RETRO_API bool retro_load_game(const struct retro_game_info *game) {
    (void)game; /* content-less: any content is ignored */
    int fmt = RETRO_PIXEL_FORMAT_RGB565;
    if (env_cb && !env_cb(RETRO_ENVIRONMENT_SET_PIXEL_FORMAT, &fmt)) return false;
    if (env_cb) {
        static const struct retro_input_descriptor desc[] = {
#define PORTDESC(p)                                                                \
    {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_UP, "Up"},                  \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_DOWN, "Down"},          \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_LEFT, "Left"},          \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_RIGHT, "Right"},        \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_B, "Action"},           \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_A, "Action"},           \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_START, "Join / Start"}, \
        {p, RETRO_DEVICE_JOYPAD, 0, RETRO_DEVICE_ID_JOYPAD_SELECT, "Leave"},
            PORTDESC(0) PORTDESC(1) PORTDESC(2) PORTDESC(3){0, 0, 0, 0, NULL}};
        env_cb(RETRO_ENVIRONMENT_SET_INPUT_DESCRIPTORS, (void *)desc);
    }
    game_init(&G);
    return true;
}
RETRO_API bool retro_load_game_special(unsigned type, const struct retro_game_info *info, size_t num) {
    (void)type; (void)info; (void)num;
    return false;
}
RETRO_API void retro_unload_game(void) {}
RETRO_API unsigned retro_get_region(void) { return RETRO_REGION_NTSC; }
RETRO_API void retro_run(void) {
    int32_t in[4];
    if (poll_cb) poll_cb();
    for (int p = 0; p < 4; p++) {
        int32_t m = 0;
        if (input_cb)
            for (int id = 0; id < 12; id++)
                if (input_cb((unsigned)p, RETRO_DEVICE_JOYPAD, 0, (unsigned)id)) m |= (1 << id);
        in[p] = m;
    }
    game_sim(&G, in);
    game_render(&G);
    game_audio(&G, audio_buf);
    if (video_cb) video_cb(fb, SCR_W, SCR_H, SCR_W * 2);
    if (audio_batch_cb) audio_batch_cb(audio_buf, AUDIO_SPF);
}
RETRO_API size_t retro_serialize_size(void) { return sizeof(Game); }
RETRO_API bool retro_serialize(void *data, size_t size) {
    if (size < sizeof(Game)) return false;
    memcpy(data, &G, sizeof(Game));
    return true;
}
RETRO_API bool retro_unserialize(const void *data, size_t size) {
    if (size < sizeof(Game)) return false;
    Game tmp;
    memcpy(&tmp, data, sizeof(Game));
    if (tmp.k.magic != GAME_MAGIC) return false;
    G = tmp;
    return true;
}
RETRO_API void retro_cheat_reset(void) {}
RETRO_API void retro_cheat_set(unsigned index, bool enabled, const char *code) { (void)index; (void)enabled; (void)code; }
RETRO_API void *retro_get_memory_data(unsigned id) { (void)id; return NULL; }
RETRO_API size_t retro_get_memory_size(unsigned id) { (void)id; return 0; }
#endif
