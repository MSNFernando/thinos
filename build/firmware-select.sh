#!/bin/sh
# firmware-select.sh DIR: prints the Wi-Fi and Bluetooth firmware files to keep (relative to lib/firmware), resolving symlinks to their targets too.
# Intel: per chip, only the newest firmware API version (the kernel loads the highest it supports); laptop and USB
# chips only for MediaTek and Qualcomm Atheros (the rest are router and access-point chips).
cd "$1" || exit 1
{
    # Intel: names like iwlwifi-7265D-29.ucode(.zst); keep the highest number per prefix, and every .pnvm
    find . -name 'iwlwifi-*.ucode*' | sed 's|^\./||' | awk '{
        f = $0; base = f; sub(/\.ucode.*/, "", base); n = base; sub(/.*-/, "", n); prefix = base; sub(/-[0-9]+$/, "", prefix)
        if (n ~ /^[0-9]+$/) { if (!(prefix in best) || n + 0 > best[prefix] + 0) { best[prefix] = n; file[prefix] = f } }
        else file[f] = f } END { for (p in file) print file[p] }'
    find . -name 'iwlwifi-*.pnvm*' | sed 's|^\./||'
    find . \( -path './rtlwifi/*' -o -path './rtw88/*' -o -path './rtw89/*' -o -name 'mt7601u*' -o -name 'mt7662*' \
        -o -name 'mt7668*' -o -path './mediatek/WIFI_*MT79[06]*' -o -path './mediatek/WIFI_*MT7922*' \
        -o -path './mediatek/mt7610*' -o -path './mediatek/mt7650*' -o -path './ath10k/QCA6174/*' \
        -o -path './ath10k/QCA9377/*' -o -path './brcm/brcmfmac*-pcie*' \) \( -type f -o -type l \) | sed 's|^\./||'
    # Bluetooth (the same laptop and USB chips): Intel (ibt-*), Realtek (rtl_bt), Qualcomm (rampatch and nvm),
    # MediaTek (BT_RAM_CODE), Broadcom (.hcd)
    find . \( -path './intel/ibt-*' -o -path './rtl_bt/*' -o -path './qca/rampatch_*' -o -path './qca/nvm_*' \
        -o -path './mediatek/BT_RAM_CODE*' -o -path './brcm/*.hcd*' \) \( -type f -o -type l \) | sed 's|^\./||'
} | sort -u | while read -r f; do
    echo "$f"
    # a link: its target too (relative to the link's folder), so the file is really there
    if [ -L "$f" ]; then t=$(readlink "$f"); case "$t" in /*) ;; *) t=$(dirname "$f")/$t ;; esac; echo "$t" | sed 's|/\./|/|g'; fi
done | sed "s|^\./||" | sort -u
