#!/bin/sh
# Start (or restart) Samba from this package, installed on one of the
# AirPort's disks as <disk>/.samba4 (the dot keeps it out of the share).
#
# The Apple way: Apple's diskd decides the shares. With File Sharing on in
# AirPort Utility it lists one share per disk, named after the disk's volume
# name, in /etc/cifs/cs_cfg.txt (name;path;comment), and advertises them over
# Bonjour (_smb._tcp, and _adisk._tcp for Time Machine). The password is
# AirPort Utility's too: the disk password, or the device password when no
# disk password is set (user root; any name maps to it). Our smbd replaces
# Apple's SMB server (wcifsfs) on port 445 and serves exactly diskd's shares.
# A watcher keeps wcifsfs down and, when diskd rewrites its list (a disk
# renamed, added or removed), rewrites smb.conf and makes smbd reload it.
#
# Following TimeCapsuleSMB: smbd and Samba's state run from RAM, because Apple
# unmounts idle disks. The 10 MB smbd gets its own RAM filesystem, /mnt/Samba,
# leaving the 16 MB /mnt/Memory free; lock files get /mnt/Locks.
#
# Uses only what the AirPort has: sh, mkdir, chmod, cp, sed, cat, kill, ps,
# mount, mount_tmpfs, acp, openssl (no grep).

set -e

case "$0" in
    */*) SAMBA_BASE="${0%/*}" ;;
    *)   SAMBA_BASE=. ;;
esac
SAMBA_BASE="$(cd "$SAMBA_BASE" && pwd)"
SAMBA_RAM=/mnt/Memory/samba4
SHARES=/etc/cifs/cs_cfg.txt
CONF="$SAMBA_RAM/etc/smb.conf"


# A restart: stop the previous watcher and smbd first (a running smbd's
# binary can't be overwritten).
for f in watcher smbd; do
    if [ -f "$SAMBA_RAM/var/$f.pid" ]; then
        kill "$(cat "$SAMBA_RAM/var/$f.pid")" 2>/dev/null || true
    fi
done
sleep 1

mkdir -p "$SAMBA_RAM/etc" "$SAMBA_RAM/var" "$SAMBA_RAM/private" \
    "$SAMBA_BASE/private"
chmod 700 "$SAMBA_RAM/private" "$SAMBA_BASE/private"
cp "$SAMBA_BASE/private/username.map" "$SAMBA_RAM/private/"

# with_timeout SECONDS COMMAND...: run COMMAND, killing it after SECONDS
# (the AirPort has no timeout(1)); returns its status, or 124 if killed.
# The AirPort's sh makes "wait PID" return 0 whatever the job's status, so
# the status goes through a file. The watchdog kills COMMAND itself (an
# external program, a child of the subshell, which then records 143), and its
# output goes nowhere, or a $(...) around this would wait for its sleep.
with_timeout() {
    wt_s="$1"; shift
    wt_n=$((${wt_n:-0} + 1)); wt_f="/tmp/with_timeout.$$.$wt_n"
    rm -f "$wt_f"
    ( "$@"; echo $? > "$wt_f" ) &
    wt_cmd=$!
    ( sleep "$wt_s"
      for p in $(ps -ax -o pid= -o ppid= | sed -n "s/^ *\([0-9][0-9]*\)  *$wt_cmd\$/\1/p"); do
          kill "$p"
      done ) >/dev/null 2>&1 </dev/null &
    wt_dog=$!
    # Reap both quietly: the AirPort's sh reports killed jobs on stderr.
    { wait "$wt_cmd"; kill "$wt_dog"; wait "$wt_dog"; } 2>/dev/null
    wt_rc=124; [ -s "$wt_f" ] && wt_rc="$(cat "$wt_f")"
    rm -f "$wt_f"
    [ "$wt_rc" -eq 143 ] && wt_rc=124   # killed by the watchdog
    return "$wt_rc"
}

# airport_password: the share password AirPort Utility sets: the disk
# password (ACP fssp) when there is one, otherwise the device password (syPW).
airport_password() {
    v="$(with_timeout 20 /usr/bin/acp fssp 2>/dev/null)" || v=""
    case "$v" in fssp=?*) printf '%s' "${v#fssp=}"; return 0 ;; esac
    v="$(with_timeout 20 /usr/bin/acp syPW 2>/dev/null)" || v=""
    case "$v" in syPW=?*) printf '%s' "${v#syPW=}"; return 0 ;; esac
    return 1
}

# nt_hash PASSWORD: Samba's NT hash, MD4 of the UTF-16LE password, in upper-case
# hex. ASCII only: the AirPort has no iconv. printf is a shell builtin, so the
# password never appears in a process's arguments.
nt_hash() {
    r="$1"
    case "$r" in *[!\ -~]*) return 1 ;; esac
    h="$( { while [ -n "$r" ]; do c="${r%"${r#?}"}"; r="${r#?}"; printf '%s\000' "$c"; done; } | openssl dgst -md4 2>/dev/null )"
    # The newline matters: the AirPort's sed skips "y" on an unterminated line.
    printf '%s\n' "${h##*= }" | sed 'y/abcdef/ABCDEF/'
}

# write_passwd: Samba's password file (user root) from AirPort Utility's share
# password, rewritten only when the password changes. Samba reads the file at
# each login, so no reload is needed.
passwd_hash=""
write_passwd() {
    pw="$(airport_password)" || { echo "$(date): cannot read the share password (acp fssp/syPW)"; return 1; }
    hash="$(nt_hash "$pw")" || { echo "$(date): the share password has non-ASCII characters; not supported"; return 1; }
    pw=""
    [ "$hash" = "$passwd_hash" ] && return 0
    printf 'root:0:XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX:%s:[U          ]:LCT-%08X:\n' "$hash" "$(date +%s)" \
        > "$SAMBA_RAM/private/smbpasswd.new"
    chmod 600 "$SAMBA_RAM/private/smbpasswd.new"
    mv "$SAMBA_RAM/private/smbpasswd.new" "$SAMBA_RAM/private/smbpasswd"
    [ -n "$passwd_hash" ] && echo "$(date): share password changed; Samba's password file updated"
    passwd_hash="$hash"
}

# ram_fs DIR SIZE: a tmpfs at DIR, unless one is mounted there already.
ram_fs() {
    mkdir -p "$1"
    case "$(/sbin/mount)" in *" on $1 "*) return 0 ;; esac
    /sbin/mount_tmpfs -s "$2" tmpfs "$1"
}

# write_conf: [global] plus one share per line of diskd's list. smbd logs
# only if the logs/ folder exists (off by default: spare the disk).
write_conf() {
    log=/dev/null
    [ -d "$SAMBA_BASE/logs" ] && log="$SAMBA_BASE/logs/log.smbd"
    {
        sed -e "s|@SAMBA_BASE@|$SAMBA_BASE|g" -e "s|@SAMBA_RAM@|$SAMBA_RAM|g" \
            -e "s|@SMBD_LOG@|$log|g" \
            "$SAMBA_BASE/etc/smb.conf"
        while IFS=';' read -r name path rest; do
            [ -n "$name" ] && [ -n "$path" ] || continue
            echo
            # Volume names are the user's: escape what sed would interpret.
            name="$(printf '%s\n' "$name" | sed 's/[\\|&]/\\&/g')"
            sed -e "s|@SHARE_NAME@|$name|g" -e "s|@SHARE_PATH@|$path|g" \
                "$SAMBA_BASE/etc/smb-share.conf"
        done < "$SHARES"
    } > "$CONF.new"
    mv "$CONF.new" "$CONF"
}

# mount_shares: have diskd mount each listed disk (RPC diskd.useVolume, as
# Apple's own file servers do), unless it is mounted already. diskd stays the
# disk's owner: a disk we mount behind its back makes a restarted diskd list
# no shares. A restarted diskd (an AirPort Utility save) drops the mount, so
# the watcher calls this every 10 seconds.
mount_shares() {
    mounts="$(/sbin/mount)"
    while IFS=';' read -r name path rest; do
        [ -n "$path" ] || continue
        case "$mounts" in *" on $path "*) continue ;; esac
        echo "$(date): asking diskd to mount $path ($name)"
        with_timeout 20 /usr/bin/acp rpc diskd.useVolume "path:s:$path" >/dev/null 2>&1 ||
            echo "diskd.useVolume $path failed or timed out"
    done < "$SHARES"
}

# Apple's wcifsfs takes port 445 whenever File Sharing is on.
stop_apple_smb() {
    for pid in $(ps -ax | sed -n 's/^ *\([0-9][0-9]*\) .*[w]cifsfs.*/\1/p'); do
        kill "$pid" 2>/dev/null || true
    done
}

ram_fs /mnt/Locks 6m
ram_fs /mnt/Samba 12m
cp "$SAMBA_BASE/bin/smbd" /mnt/Samba/smbd
chmod 755 /mnt/Samba/smbd

write_passwd || exit 1
mount_shares
write_conf
stop_apple_smb
sleep 1
# smbd -D keeps its stdio; detach it so a caller (SSH, rc.local) is not held.
/mnt/Samba/smbd -D -s "$CONF" </dev/null >/dev/null 2>&1

# Watcher: every 10 seconds keep wcifsfs down, keep the disks mounted, and
# follow diskd's list. Each start writes a new generation token; a watcher
# whose token is no longer current exits, so a restart never leaves two.
gen="$(date +%s).$$"
echo "$gen" > "$SAMBA_RAM/var/watcher.gen"
(
    last="$(cat "$SHARES")"
    while sleep 10; do
        [ "$(cat "$SAMBA_RAM/var/watcher.gen" 2>/dev/null)" = "$gen" ] || exit 0
        set -- $(ls -l /tmp/samba-watcher.log)    # keep the log under 64 KB
        [ "${5:-0}" -lt 65536 ] || : > /tmp/samba-watcher.log
        stop_apple_smb
        mount_shares
        write_passwd
        now="$(cat "$SHARES")"
        if [ "$now" != "$last" ]; then
            echo "$(date): diskd's shares changed: $now"
            write_conf
            kill -HUP "$(cat "$SAMBA_RAM/var/smbd.pid")" 2>/dev/null || true
            last="$now"
        fi
    done
) < /dev/null >> /tmp/samba-watcher.log 2>&1 &   # append: emptying works
echo $! > "$SAMBA_RAM/var/watcher.pid"
echo "smbd started; shares: $(cat "$SHARES")"
