# Shared setup for build-samba.sh; source it after setting PROJECT, BUILD and
# SRC (where to unpack Samba).

# The Samba version: from the Samba archive SOURCES names, the one place it is set.
SAMBA_VERSION="$(sed -n 's|^[0-9a-f]*  samba/samba-\(.*\)\.tar\.gz$|\1|p' "$PROJECT/SOURCES")"
SAMBA_ARCHIVE="$PROJECT/downloads/samba/samba-$SAMBA_VERSION.tar.gz"
TCSMB_PATCHES="$PROJECT/patches/timecapsulesmb/samba4x"

# samba_prepare: unpack a fresh Samba tree and apply TimeCapsuleSMB's overlay
# and patch series. Parse::Yapp (for Samba's IDL compiler) comes from the
# Dockerfile's packages.
samba_prepare() {
    echo "* Unpacking Samba $SAMBA_VERSION into $SRC"
    rm -rf "${SRC:?}"
    mkdir -p "$SRC"
    tar -xzf "$SAMBA_ARCHIVE" -C "$SRC" --strip-components=1
    samba_apply_timecapsulesmb
}

# As TimeCapsuleSMB's patch_apply_series: copy overlay/ in (new files only),
# then apply each patch named in series, in order, refusing any that does not
# apply exactly.
samba_apply_timecapsulesmb() {
    local file line name count=0
    (cd "$TCSMB_PATCHES/overlay" && find . -type f ! -name '.*' | sort) | while IFS= read -r file; do
        if [ -e "$SRC/$file" ]; then
            echo "error: overlay file ${file#./} already exists in Samba" >&2
            exit 1
        fi
        mkdir -p "$SRC/$(dirname "$file")"
        cp "$TCSMB_PATCHES/overlay/$file" "$SRC/$file"
    done
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in ''|\#*) continue ;; esac
        name="${line%%|*}"
        git -C "$SRC" apply --check "$TCSMB_PATCHES/$name" ||
            { echo "error: $name does not apply" >&2; return 1; }
        git -C "$SRC" apply "$TCSMB_PATCHES/$name"
        count=$((count + 1))
    done < "$TCSMB_PATCHES/series"
    echo "* Applied TimeCapsuleSMB's overlay and $count patches"
}

# waf needs the same environment as Samba's Makefile gives it.
samba_waf() {
    PYTHONHASHSEED=1 WAF_MAKE=1 ./buildtools/bin/waf "$@"
}
