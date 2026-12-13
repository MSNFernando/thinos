# Boot splash

`splash.ppm` is what the initramfs shows (BusyBox `fbsplash` reads only binary PPM), centred on a black screen
from the moment the screen comes up until the shell draws. `splash.png` is the same image. Made with:

```sh
convert -size 480x140 xc:'#000000' -gravity center -font DejaVuSans-Bold.ttf -pointsize 72 \
    -fill '#f4f4f6' -annotate +0-4 'thinOS' -depth 8 splash.png
convert splash.png -depth 8 ppm:splash.ppm
```

A placeholder wordmark until thinOS has a logo: keep the background black (fbsplash draws only the image).
