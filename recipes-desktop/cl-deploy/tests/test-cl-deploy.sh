#!/bin/bash
# Usage: bash tests/test-cl-deploy.sh [source files directory]
set -euo pipefail
FILES=${1:-$(cd "$(dirname "$0")/../files" && pwd)}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Override only the distro marker path and hook loading; exercise dispatch logic.
TEST_DEBIAN_MARKER=$WORK/debian_version
source() { SELECTED_HOOK=$1; }
for mode in yocto debian; do
    [[ $mode != debian ]] || touch "$TEST_DEBIAN_MARKER"
    builtin source <(sed 's@/etc/debian_version@${TEST_DEBIAN_MARKER}@' "$FILES/cl-deploy.mod")
    [[ $SELECTED_HOOK == /usr/local/bin/cl-deploy.${mode}.mod ]]
done
unset -f source
echo 'PASS: distro selects its own deployment hook'

# Load hook definitions without executing the bottom-level deployment calls.
source <(sed '/^ROOTMODE=/,$d' "$FILES/cl-deploy.yocto.mod")
DST=/dev/loop99
ROOTMODE=ro
part=2
stat() { printf '%s\n' '/dev/loop99p2'; }
blkid() { printf '%s\n' '/dev/loop99p2: UUID="new-root-uuid" PARTUUID="new-root-partuuid" TYPE="ext4"'; }
ischroot() { return 1; }
ROOT=$WORK/root
mkdir -p "$ROOT/etc" "$ROOT/boot/grub" "$ROOT/boot/EFI/BOOT" "$WORK/efi"
printf '/dev/root / auto defaults 1 1\n' > "$ROOT/etc/fstab"
printf 'UUID=old-root-uuid\nPARTUUID=old-root-partuuid\nconsole=custom-console\n' > "$ROOT/boot/grub/grub.cfg"
printf 'search.fs_uuid old-root-uuid root\nset prefix=($root)/boot/grub\n' > "$ROOT/boot/EFI/BOOT/grub.cfg"
cp "$ROOT/boot/EFI/BOOT/grub.cfg" "$WORK/efi/grub.cfg"
part23_mod_ext "$ROOT"
part1_mod "$WORK/efi/grub.cfg"
grep -qx 'UUID=new-root-uuid' "$ROOT/boot/grub/grub.cfg"
grep -qx 'PARTUUID=new-root-partuuid' "$ROOT/boot/grub/grub.cfg"
grep -qx 'console=custom-console' "$ROOT/boot/grub/grub.cfg"
for config in "$ROOT/boot/EFI/BOOT/grub.cfg" "$WORK/efi/grub.cfg"; do
    grep -qx 'search.fs_uuid new-root-uuid root' "$config"
    grep -Fqx 'set prefix=($root)/boot/grub' "$config"
done
echo 'PASS: root GRUB and EFI bootstrap select the destination rootfs'
unset -f stat blkid ischroot

# Run the source-block copy invocation with harmless directory fixtures.
msrc="$WORK/source with spaces"
mdst="$WORK/destination with spaces"
mkdir "$msrc" "$mdst"
printf 'visible\n' > "$msrc/regular"
printf 'customer provisioning\n' > "$msrc/.golden-config"
RSYNC_COMMAND='rsync -aHAX'
rsync_opt=''
rsync_error() { echo 'Unexpected rsync error' >&2; exit 1; }
COPY=$(awk '/RSYNC_COMMAND/ && /msrc/ && /mdst/ {print; exit}' "$FILES/cl-deploy.work")
[[ -n $COPY ]]
eval "$COPY"
cmp "$msrc/regular" "$mdst/regular"
cmp "$msrc/.golden-config" "$mdst/.golden-config"
echo 'PASS: block copy preserves top-level customer dotfiles'
