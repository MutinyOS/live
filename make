#!/bin/sh
# build the live image
set -e

here=$(cd "$(dirname "$0")" && pwd)
top=$(cd "$here/.." && pwd)

: "${MUTINY_ROOT:=$top/.build/rootfs}"
export MUTINY_ROOT

rm -rf "$MUTINY_ROOT"
mkdir -p "$MUTINY_ROOT"

"$top/base/make"

mkdir -p "$MUTINY_ROOT/bin" "$MUTINY_ROOT/sbin"
cp "$top/core/out/busybox" "$MUTINY_ROOT/bin/busybox"
cp "$top/core/out/dash" "$MUTINY_ROOT/bin/dash"
chmod 755 "$MUTINY_ROOT/bin/busybox" "$MUTINY_ROOT/bin/dash"
ln -sf dash "$MUTINY_ROOT/bin/sh"
ln -sf ../bin/busybox "$MUTINY_ROOT/sbin/init"

mkdir -p "$MUTINY_ROOT/usr/bin" "$MUTINY_ROOT/usr/sbin"
# link whatever the binary actually provides, a hand kept list always drifts
"$MUTINY_ROOT/bin/busybox" --list | while read -r a; do
	ln -sf busybox "$MUTINY_ROOT/bin/$a"
done

mkdir -p "$MUTINY_ROOT/usr/lib/pkg" "$MUTINY_ROOT/var/lib/pkg" "$MUTINY_ROOT/var/repo"
cp -R -p "$top/pkg/bin/pkg" "$MUTINY_ROOT/usr/bin/pkg"
cp -R -p "$top/pkg/lib/pkg/." "$MUTINY_ROOT/usr/lib/pkg/"
cp -R -p "$top/repo/." "$MUTINY_ROOT/var/repo/"
rm -rf "$MUTINY_ROOT/var/repo/.git"
chmod 755 "$MUTINY_ROOT/usr/bin/pkg"

mkdir -p "$MUTINY_ROOT/proc" "$MUTINY_ROOT/sys" "$MUTINY_ROOT/dev" \
         "$MUTINY_ROOT/tmp" "$MUTINY_ROOT/run" "$MUTINY_ROOT/root"

# inittab starts a login shell, which is the only way dash reads this
cat > "$MUTINY_ROOT/root/.profile" <<'PROF'
PATH=/bin:/sbin:/usr/bin:/usr/sbin
MUTINY_REPO=/var/repo
MUTINY_ROOT=/
MUTINY_BUILD=/tmp/mutiny-build
export PATH MUTINY_REPO MUTINY_ROOT MUTINY_BUILD
PS1='# '
PROF

mkdir -p "$MUTINY_ROOT/usr/share/udhcpc"
cat > "$MUTINY_ROOT/usr/share/udhcpc/default.script" <<'DHCP'
#!/bin/sh
# udhcpc calls this on every lease event
[ -n "$1" ] || exit 1
case "$1" in
deconfig)
	ip addr flush dev "$interface"
	ip link set "$interface" up
	;;
renew | bound)
	ip addr add "$ip/${mask:-24}" dev "$interface" 2>/dev/null
	ip link set "$interface" up
	[ -n "$router" ] && ip route add default via "${router%% *}" 2>/dev/null
	: > /etc/resolv.conf
	for n in $dns; do
		echo "nameserver $n" >> /etc/resolv.conf
	done
	;;
esac
exit 0
DHCP
chmod 755 "$MUTINY_ROOT/usr/share/udhcpc/default.script"

cat > "$MUTINY_ROOT/init" <<'INIT'
#!/bin/sh
/bin/mount -t proc proc /proc
/bin/mount -t sysfs sysfs /sys
/bin/mount -t devtmpfs devtmpfs /dev
# busybox init leaves HOME as /, so dash would read /.profile
HOME=/root
export HOME
exec /sbin/init
INIT
chmod 755 "$MUTINY_ROOT/init"

mkdir -p "$here/out"
( cd "$MUTINY_ROOT" && find . | cpio -o -H newc | gzip -9 ) > "$here/out/initramfs.cpio.gz"
echo "wrote $here/out/initramfs.cpio.gz"
