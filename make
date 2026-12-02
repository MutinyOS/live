#!/bin/sh
# build the live image
set -e

here=$(cd "$(dirname "$0")" && pwd)
top=$(cd "$here/.." && pwd)

: "${MUTINY_ROOT:=$top/.build/rootfs}"
export MUTINY_ROOT

rm -rf "$MUTINY_ROOT"
mkdir -p "$MUTINY_ROOT"

# the distro identity
MUTINY_ROOT="$MUTINY_ROOT" "$top/base/make"

# the two binaries from stage 1, cp plus chmod, install is not posix
mkdir -p "$MUTINY_ROOT/bin" "$MUTINY_ROOT/sbin"
cp "$top/core/out/busybox" "$MUTINY_ROOT/bin/busybox"
cp "$top/core/out/dash" "$MUTINY_ROOT/bin/dash"
chmod 755 "$MUTINY_ROOT/bin/busybox" "$MUTINY_ROOT/bin/dash"
ln -sf dash "$MUTINY_ROOT/bin/sh"
ln -sf ../bin/busybox "$MUTINY_ROOT/sbin/init"

# the applet symlinks, busybox has no shell so we make them ourselves
mkdir -p "$MUTINY_ROOT/sbin" "$MUTINY_ROOT/usr/bin" "$MUTINY_ROOT/usr/sbin"
for a in mount umount mkdir mknod ln cp mv rm cat ls dd sync sleep \
         mke2fs tar gzip gunzip cpio wget ip udhcpc ifconfig route \
         halt poweroff reboot; do
	ln -sf busybox "$MUTINY_ROOT/bin/$a"
done

# pkg and the recipes
mkdir -p "$MUTINY_ROOT/usr/bin" "$MUTINY_ROOT/usr/lib/pkg" \
         "$MUTINY_ROOT/var/lib/pkg" "$MUTINY_ROOT/var/repo"
cp -R -p "$top/pkg/bin/pkg" "$MUTINY_ROOT/usr/bin/pkg"
cp -R -p "$top/pkg/lib/pkg/." "$MUTINY_ROOT/usr/lib/pkg/"
cp -R -p "$top/repo/." "$MUTINY_ROOT/var/repo/"
rm -rf "$MUTINY_ROOT/var/repo/.git"
chmod 755 "$MUTINY_ROOT/usr/bin/pkg"

# the dirs a running system expects
mkdir -p "$MUTINY_ROOT/proc" "$MUTINY_ROOT/sys" "$MUTINY_ROOT/dev" \
         "$MUTINY_ROOT/tmp" "$MUTINY_ROOT/run" "$MUTINY_ROOT/root"

# /init, dash is the interpreter because busybox has no shell
cat > "$MUTINY_ROOT/init" <<'EOF'
#!/bin/sh
/bin/mount -t proc proc /proc
/bin/mount -t sysfs sysfs /sys
/bin/mount -t devtmpfs devtmpfs /dev
exec /sbin/init
EOF
chmod 755 "$MUTINY_ROOT/init"

# pack from inside, absolute paths in the cpio would be a bug
mkdir -p "$here/out"
( cd "$MUTINY_ROOT" && find . | cpio -o -H newc | gzip -9 ) > "$here/out/initramfs.cpio.gz"
echo "wrote $here/out/initramfs.cpio.gz"
