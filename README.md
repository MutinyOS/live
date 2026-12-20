# mutinyos-live

Turns the pieces into something bootable. This is the only repo that knows the
others exist: it takes busybox and dash out of `core/out/`, the file tree out
of `base/`, the package manager out of `pkg/` and the recipes out of `repo/`,
assembles them into a rootfs and packs that rootfs into an initramfs. The
kernel stays where `core` put it and the run scripts point qemu at it.

It compiles nothing. Everything in the image was built on the host by `core`.

## commands

```
./make            # assemble the rootfs, pack out/initramfs.cpio.gz
./run             # boot the kernel plus the initramfs under qemu on ttyS0
./run-disk        # the same, plus a blank 256M virtio disk for the installer
./run-installed   # boot the installed disk with root=/dev/vda rw and no initrd
./mkiso           # a real burnable iso, needs syslinux
```

### `./make`

Assembles the rootfs at `.build/rootfs`, one level above this repo, or at
`$MUTINY_ROOT` if that is set. It wipes that directory first, so a run always
starts from nothing, then calls `base/make` to copy the base tree in. After
that it copies the busybox and dash binaries, links the applets, copies `pkg`
and the recipes, creates the empty mount points, writes `/root/.profile`,
`/usr/share/udhcpc/default.script` and `/init`, and packs:

```sh
( cd "$MUTINY_ROOT" && find . | cpio -o -H newc | gzip -9 ) > "$here/out/initramfs.cpio.gz"
```

Packing happens from inside the rootfs, not from outside it. A leading `./` is
fine, an absolute path is not.

The result is `out/initramfs.cpio.gz`, 773922 bytes and 415 entries.

### `./run`

`qemu-system-x86_64 -kernel ../core/out/vmlinuz -initrd out/initramfs.cpio.gz
-append "console=ttyS0 quiet" -m 512M -nographic`, with `-enable-kvm` added
when `/dev/kvm` is readable. The whole terminal is the serial console, so
`ctrl-a x` quits qemu.

There is no switch_root and no pivot on a live boot. The initramfs is the
rootfs, unpacked into a tmpfs, and nothing is ever written back.

### `./run-disk`

The same command line plus `-drive file=out/disk.img,format=raw,if=virtio`.
It creates that disk with `qemu-img create -f raw out/disk.img 256M` the first
time, and reuses it afterwards. `if=virtio` means the guest sees `/dev/vda`,
which is what the installer and `root=/dev/vda` both expect.

### `./run-installed`

`qemu-system-x86_64 -kernel ../core/out/vmlinuz -append "root=/dev/vda rw
console=ttyS0 quiet" -drive file=out/disk.img,format=raw,if=virtio -m 512M
-nographic`. No `-initrd`, so the kernel mounts the real root and runs
`/sbin/init` off the disk. This is the persistence proof.

### `./mkiso`

Written but never run. It stages the kernel and the initramfs with an
`isolinux.cfg`, then calls `xorriso -as mkisofs` with `-b
isolinux/isolinux.bin -c isolinux/boot.cat -no-emul-boot -boot-load-size 4
-boot-info-table` to write `out/mutiny.iso`. It needs
`/usr/lib/syslinux/bios/isolinux.bin`, and syslinux is not on the host. It
will stay unrun until it is.

## what the image contains

- busybox, the static musl binary with 354 applets and no shell
- dash, the static musl binary, which is `/bin/sh` and the login shell
- the `base` tree: `inittab`, `rc.init`, `rc.shutdown`, `fstab`, `passwd`,
  `group`, `os-release`, `hostname`, `issue`, `motd` and `bin/mutiny-install`
- `pkg` at `/usr/bin/pkg` with its libs in `/usr/lib/pkg`
- the recipes at `/var/repo`, with the `repo` checkout's `.git` removed
- `/init`

`/init` is eight lines: a `#!/bin/sh` shebang, three mounts, `HOME=/root`
exported, and `exec /sbin/init`. It runs before anything is mounted, so it
calls the applets by absolute path. busybox has no shell compiled in, so the
interpreter has to be the dash binary that `make` copied to `/bin/dash` and
linked at `/bin/sh`.

The kernel is not inside the initramfs. It is a separate file,
`core/out/vmlinuz`, which `run`, `run-disk` and `run-installed` hand to qemu
with `-kernel`, and which `mkiso` copies into the iso staging directory
alongside the initramfs.

Not in the image: a compiler, a libc file, a dynamic loader, man page files.
The whole initramfs is 773922 bytes.

## verified boot

```
Run /init as init process

                              ██▄▄
                              ██████▄▄
                              ██▀▀▀▀
                              ██
          ████████████████████████████         .--.
          ████████████████████████████        |o_o |
          ██████    ████████    ██████        |:_/ |
          ██████    ████████    ██████       //   \ @
          ██████    ████████    ██████      (|     | )
          ██████    ████████    ██████     /'\_   _/`\
============================================\___)=(___/====
~                                                         ~
~                   Welcome to MutinyOS                   ~
~                                                         ~
============================================================

  TTY: console
  Time: Sun Dec 20 06:07:51 UTC 2026
  Kernel version: 7.3.9

mutinyos 0.1
#
```

The banner is `/etc/mutiny-banner`, called by `/etc/issue`, which `/etc/rc.init`
runs at boot. The colours are dropped when `NO_COLOR` is set. The prompt is
`# `, which `/root/.profile` sets with `PS1`. Zero panics and zero `not found`
on the boot above, and this is what `ls /` gave:

```
bin   dev   etc   init  proc  root  run   sbin  sys   tmp   usr   var
```

The `TTY: console` line comes from `rc.init` reading `/dev/console`, because
stdin is not a terminal at that point in the boot. The kernel version is
MutinyOS's own kernel, not the host's.

## three things in `./make` that are easy to get wrong

Each of these was a real bug that only showed up once the image booted.

**The applet symlinks come from the binary, not from a list.** `make` runs
`busybox --list` on the copy it just placed in the rootfs and links whatever
that prints:

```sh
"$MUTINY_ROOT/bin/busybox" --list | while read -r a; do
	ln -sf busybox "$MUTINY_ROOT/bin/$a"
done
```

A hand kept list was tried first and drifted twice. It left out `mkfs.ext2`,
then it left `pkg` without `grep`. The listing cannot drift, because it is
read out of the binary that is going into the image. That gives 358 entries in
`/bin`: 354 applets plus `busybox`, `dash`, `sh` and `mutiny-install`. It also
brings in a few applets the distro does not otherwise use, `man` among them.

**`/usr/share/udhcpc/default.script` is written.** busybox `udhcpc` takes a
lease and then runs that script to act on it. Without the script the guest got
an address and no route and no resolver, so every fetch failed with
`Network unreachable`. The script handles `deconfig`, `renew` and `bound`: it
adds the address, brings the link up, adds the default route through `$router`
and writes the `$dns` entries into `/etc/resolv.conf`.

**`/root/.profile` is written and `/init` exports `HOME=/root`.** The profile
sets `PATH`, `MUTINY_REPO`, `MUTINY_ROOT` and `MUTINY_BUILD`, exports them and
sets `PS1`. busybox init leaves `HOME` as `/`, so a login shell read
`/.profile` instead of `/root/.profile` and `pkg` saw no repo and died with
`pkg: MUTINY_REPO is not set`. Exporting `HOME=/root` in `/init` fixes it.
This is also why `inittab` respawns `-/bin/sh -l`: a non login shell reads no
profile at all.

## install to disk and persistence

Live boot is ram only, so nothing survives a reboot. Persistence is done by
installing, not by a union mount, and there is no overlayfs in the kernel
config to do it the other way.

```
./run-disk
```

Inside the live shell, with `/dev/vda` present:

```
# mutiny-install /dev/vda
this wipes /dev/vda
sure? [y/n] y
...
done, boot it with root=/dev/vda rw and no initrd
```

`mutiny-install` refuses anything that is not a block device, makes one ext2
filesystem on it, mounts it at `/tmp/mutiny-install` and copies `bin`, `sbin`,
`etc`, `root`, `usr`, `var`, `home` and `tmp` onto it. The copy list is
explicit because `cp -a /` would walk into `/proc` and `/dev`. It syncs,
unmounts and tells you how to boot the result.

Quit qemu with `ctrl-a x`, then:

```
./run-installed
```

That was run across three boots of the same disk image. The root is the real
disk, and files written before a reboot were still there after it:

```
# mount | head -1
/dev/root on / type ext2 (rw,relatime,errors=continue)
# cat /persist.txt
PERSIST-TEST
# cat /second.txt
NEW-FILE-AFTER-REBOOT
```

One thing to know on the installed system: `/etc/rc.init` mounts a tmpfs on
`/tmp` and `MUTINY_BUILD` defaults to `/tmp/mutiny-build`, so anything `pkg`
downloads there is gone after a reboot. Point `MUTINY_BUILD` at a directory on
the disk if the downloads have to survive.

## not done yet

- A bare disk needs a bootloader to boot on real hardware. Neither syslinux
  nor grub is on the host, so the demo boots the disk with `qemu -kernel` plus
  `root=/dev/vda`. That proves persistence without a bootloader. extlinux on
  the installed disk is a later step.
- `mkiso` needs syslinux, so there is no burnable iso yet.
- The network interface comes up `DOWN`, because nothing configures it at
  boot. Bring it up by hand with `ip link set eth0 up`, then
  `udhcpc -i eth0 -n -q`.
