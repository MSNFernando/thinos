# Sound

Remote desktops (FreeRDP, remote-viewer) and the browser play through ALSA (dmix shares the card). The agent's
`sound` handler sets the volume; the shell shows it in Settings › Sound, and a laptop's volume and mute keys work
anywhere (a moment's level on screen).

- **The output** (`sound-setup`, run by the agent at each start and when it's changed): ALSA's default card in
  `/etc/asound.conf`, by number. The card chosen in Settings (`/data/thinos/sound.conf`, `card=ID`), else the first
  that isn't only HDMI or DisplayPort: on laptops the HDMI card often comes first, and sound went to a screen without
  speakers.
- **The volume:** `thinos-volume` (alsa-lib's mixer; the card's Master, else PCM, Speaker or Headphone control) gets
  and sets it, and mutes. Saved with the output and set again at each start; 20% until it's been set (ALSA starts
  every card muted at 0).
