/* Native emote music player for unlimited custom emote songs (.mp3 / .wav).
 * Uses Windows MCI (winmm.dll!mciSendStringA, loaded dynamically so no extra import lib is needed).
 * "type mpegvideo" plays both .mp3 and .wav with seamless looping ("repeat") and volume control. */
#include "audio.h"
#include "rt.h"

typedef u32 (WINAPI *mciSendStringA_t)(const char *, char *, u32, void *);
static mciSendStringA_t p_mci;
static int g_mci_tried;
static int g_playing;
static char g_game_dir[300];

static int ensure_mci(void)
{
	if (p_mci) return 1;
	if (g_mci_tried) return 0;
	g_mci_tried = 1;
	void *mod = LoadLibraryA("winmm.dll");
	if (!mod) { logf("audio: LoadLibrary(winmm.dll) failed"); return 0; }
	p_mci = (mciSendStringA_t)GetProcAddress(mod, "mciSendStringA");
	if (!p_mci) { logf("audio: mciSendStringA not found"); return 0; }
	u32 n = GetModuleFileNameA(NULL, g_game_dir, sizeof g_game_dir - 64);
	while (n && g_game_dir[n - 1] != '\\' && g_game_dir[n - 1] != '/') n--;
	g_game_dir[n] = 0;
	return 1;
}

static int valid_relpath(const char *s)
{
	if (!s || !s[0]) return 0;
	for (const char *p = s; *p; p++) {
		char c = *p;
		if (c == '.' && p[1] == '.') return 0;
		if (!((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
		      || c == '_' || c == '-' || c == '.' || c == '/' || c == '\\'))
			return 0;
	}
	return 1;
}

void audio_stop(void)
{
	if (!p_mci || !g_playing) return;
	p_mci("stop coop_em", NULL, 0, NULL);
	p_mci("close coop_em", NULL, 0, NULL);
	g_playing = 0;
}

int audio_play(const char *relpath)
{
	if (!ensure_mci()) return 0;
	audio_stop();
	if (!valid_relpath(relpath)) { logf("audio: rejected path '%s'", relpath ? relpath : ""); return 0; }

	char full[512], cmd[600];
	fmt(full, sizeof full, "%s%s", g_game_dir, relpath);
	for (char *p = full; *p; p++) if (*p == '/') *p = '\\';

	fmt(cmd, sizeof cmd, "open \"%s\" type mpegvideo alias coop_em", full);
	u32 rc = p_mci(cmd, NULL, 0, NULL);
	if (rc != 0) {
		/* fallback without explicit type (some .wav codecs prefer waveaudio) */
		fmt(cmd, sizeof cmd, "open \"%s\" alias coop_em", full);
		rc = p_mci(cmd, NULL, 0, NULL);
		if (rc != 0) { logf("audio: mci open failed (%u) for %s", rc, relpath); return 0; }
	}
	p_mci("setaudio coop_em volume to 750", NULL, 0, NULL);
	rc = p_mci("play coop_em repeat", NULL, 0, NULL);
	if (rc != 0) {
		/* waveaudio does not support "repeat" on all drivers; play once if repeat fails */
		rc = p_mci("play coop_em", NULL, 0, NULL);
		if (rc != 0) {
			p_mci("close coop_em", NULL, 0, NULL);
			logf("audio: mci play failed (%u) for %s", rc, relpath);
			return 0;
		}
	}
	g_playing = 1;
	return 1;
}
