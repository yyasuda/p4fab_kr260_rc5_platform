#!/usr/bin/env bash
# Run a command inside a throw-away imitation of a KR260 root file system, as fake root in
# a user namespace.  The target scripts run unmodified with their real absolute paths; the
# host's own files are visible read-only or not at all.
#   sandbox.sh ROOT COMMAND...      ROOT: directory made by tests/test-target.sh
set -euo pipefail
root=$(realpath "$1"); shift
# unshare --fork makes its child ignore INT and TERM; env sets them back to normal.
exec unshare --user --map-root-user --mount --uts --pid --fork bash -c '
set -e; R=$1; shift
b() { mount --rbind "$1" "$2"; mount -o remount,bind,ro "$2" 2>/dev/null || true; }
mkdir -p "$R"/{proc,dev,tmp,rel,src,usr/lib,usr/share,etc}
python3 -I "$SANDBOX_SRC/tests/bind-usr.py" "$R"
for l in bin sbin lib lib64; do ln -sfn usr/$l "$R/$l"; done
mkdir -p "$R/etc/alternatives"; b /etc/alternatives "$R/etc/alternatives"
[[ -e $R/etc/ld.so.cache ]] || cp /etc/ld.so.cache "$R/etc/"
mount -t proc proc "$R/proc"; mount --rbind /dev "$R/dev"
mount --bind "$SANDBOX_REL" "$R/rel"; mount --bind "$SANDBOX_SRC" "$R/src"
exec chroot "$R" /usr/bin/env --default-signal=INT,TERM -i PATH=/stub:/usr/sbin:/usr/bin:/sbin:/bin HOME=/root FK_FORCE=yes FK_PROC_DTMODEL=/sys/firmware/devicetree/base/model "$@"
' sandbox "$root" "$@"
