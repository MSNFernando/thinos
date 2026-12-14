/*
 * thinOS's volume (sound/README.md), for the agent: the playback volume and mute of the default sound card's main
 * control (Master, else PCM, Speaker or Headphone), through alsa-lib's mixer. Prints JSON.
 *   thinos-volume get                 {"control": "Master", "volume": 0-100, "muted": false}  ({} with no control)
 *   thinos-volume set PERCENT         then prints as get
 *   thinos-volume mute on|off|toggle  then prints as get
 *   thinos-volume cards               [{"index": 0, "id": "PCH", "name": "HDA Intel PCH"}, ...]
 */
#include <alsa/asoundlib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void json_str(const char *s)
{
    putchar('"');
    for (; *s; s++) {
        if (*s == '"' || *s == '\\') printf("\\%c", *s);
        else if ((unsigned char)*s >= 32) putchar(*s);
    }
    putchar('"');
}

static int cards(void)
{
    int i = -1, first = 1;
    printf("[");
    while (snd_card_next(&i) == 0 && i >= 0) {
        char *name = NULL, *id = NULL;
        snd_ctl_t *ctl;
        char hw[16];
        snprintf(hw, sizeof hw, "hw:%d", i);
        if (snd_ctl_open(&ctl, hw, 0) == 0) {
            snd_ctl_card_info_t *info;
            snd_ctl_card_info_alloca(&info);
            if (snd_ctl_card_info(ctl, info) == 0)
                id = strdup(snd_ctl_card_info_get_id(info));
            snd_ctl_close(ctl);
        }
        snd_card_get_name(i, &name);
        printf("%s{\"index\":%d,\"id\":", first ? "" : ",", i);
        json_str(id ? id : "");
        printf(",\"name\":");
        json_str(name ? name : "");
        printf("}");
        first = 0;
        free(name); free(id);
    }
    printf("]\n");
    return 0;
}

int main(int argc, char **argv)
{
    const char *cmd = argc > 1 ? argv[1] : "get";
    if (!strcmp(cmd, "cards"))
        return cards();

    snd_mixer_t *m;
    if (snd_mixer_open(&m, 0) < 0 || snd_mixer_attach(m, "default") < 0
        || snd_mixer_selem_register(m, NULL, NULL) < 0 || snd_mixer_load(m) < 0) {
        printf("{}\n");
        return 0;
    }
    const char *names[] = { "Master", "PCM", "Speaker", "Headphone" };
    snd_mixer_elem_t *e = NULL;
    for (unsigned i = 0; i < sizeof names / sizeof *names && !e; i++) {
        snd_mixer_selem_id_t *sid;
        snd_mixer_selem_id_alloca(&sid);
        snd_mixer_selem_id_set_name(sid, names[i]);
        e = snd_mixer_find_selem(m, sid);
        if (e && !snd_mixer_selem_has_playback_volume(e)) e = NULL;
    }
    if (!e) { printf("{}\n"); return 0; }

    long min, max;
    snd_mixer_selem_get_playback_volume_range(e, &min, &max);
    if (!strcmp(cmd, "set") && argc > 2) {
        long pct = strtol(argv[2], NULL, 10);
        if (pct < 0) pct = 0;
        if (pct > 100) pct = 100;
        snd_mixer_selem_set_playback_volume_all(e, min + (max - min) * pct / 100);
        /* Turning the volume up unmutes, as on other systems */
        if (pct > 0 && snd_mixer_selem_has_playback_switch(e))
            snd_mixer_selem_set_playback_switch_all(e, 1);
    } else if (!strcmp(cmd, "mute") && argc > 2 && snd_mixer_selem_has_playback_switch(e)) {
        int on;
        snd_mixer_selem_get_playback_switch(e, SND_MIXER_SCHN_FRONT_LEFT, &on);   /* 1: sound on */
        int want = !strcmp(argv[2], "on") ? 0 : !strcmp(argv[2], "off") ? 1 : !on;
        snd_mixer_selem_set_playback_switch_all(e, want);
    }
    long v = 0;
    int on = 1;
    snd_mixer_selem_get_playback_volume(e, SND_MIXER_SCHN_FRONT_LEFT, &v);
    if (snd_mixer_selem_has_playback_switch(e))
        snd_mixer_selem_get_playback_switch(e, SND_MIXER_SCHN_FRONT_LEFT, &on);
    int pct = max > min ? (int)((v - min) * 100 + (max - min) / 2) / (max - min) : 0;
    printf("{\"control\":");
    json_str(snd_mixer_selem_get_name(e));
    printf(",\"volume\":%d,\"muted\":%s}\n", pct, on ? "false" : "true");
    snd_mixer_close(m);
    return 0;
}
