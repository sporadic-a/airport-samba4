#!/bin/sh
# Run on the AirPort. Passes when smbd serves port 445 and its shares are
# exactly the ones Apple's diskd lists in /etc/cifs/cs_cfg.txt (the names it
# also advertises over Bonjour), each with diskd's path, and each mounted.
# No grep/head/tr.
fail=0
no() { echo "FAIL: $*"; fail=1; }
conf=/mnt/Memory/samba4/etc/smb.conf
smbd=no
for p in $(fstat | sed -n 's/^[^ ]* *\([^ ]*\) .*:445$/\1/p'); do [ "$p" = smbd ] && smbd=yes; done
[ "$smbd" = yes ] || no "smbd is not listening on 445"
[ -s /etc/cifs/cs_cfg.txt ] || no "diskd lists no shares (is File Sharing on?)"
[ -f "$conf" ] || no "$conf missing"
want=""; have=""
mounts="$(/sbin/mount)"
while IFS=';' read -r name path rest; do
    [ -n "$name" ] || continue
    want="$want[$name]=$path "
    case "$mounts" in *" on $path "*) ;; *) no "$path ($name) is not mounted" ;; esac
done < /etc/cifs/cs_cfg.txt
if [ -f "$conf" ]; then
    sec=""
    while IFS= read -r line; do
        case "$line" in
            "["global"]") sec="" ;;
            "["*"]") sec="$line" ;;
            *"path = "*) [ -n "$sec" ] && have="$have$sec=${line#*path = } " ;;
        esac
    done < "$conf"
fi
echo "diskd: $want"; echo "smbd:  $have"
[ "$want" = "$have" ] || no "smbd's shares differ from diskd's"
[ $fail = 0 ] && echo PASS
exit $fail
