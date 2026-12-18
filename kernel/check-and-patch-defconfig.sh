#!/usr/bin/env bash
# Patches garrett20090/Cometkernel-7420 (Linux 3.10.108) for Ubuntu Touch 20.04 Focal + Halium 12:
#   1) Applies CometKernel compiler compatibility fixes (proc.S, drivers/gud local includes,
#      and Samsung Knox/DLP KGIDT_INIT fixes for CONFIG_USER_NS=y strict uid/gid checks)
#   2) Installs UBports AppArmor 3.x backport (ubports/apparmor-backports-ut apparmor-3.10.tar.bz2)
#      and replaces VLAIS in security/apparmor/crypto.c for Clang 12 compatibility
#   3) Merges kernel/noblelte_halium_focal.fragment (both =val and "# CONFIG_X is not set") into
#      arch/arm64/configs/exynos7420-noblelte_defconfig
#   4) Runs Halium check-kernel-config audit (non-destructive)
#
# Usage:
#   ./kernel/check-and-patch-defconfig.sh /path/to/Cometkernel-7420

set -euo pipefail

KERNEL_DIR="${1:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FRAGMENT="${SCRIPT_DIR}/noblelte_halium_focal.fragment"

if [ -z "$KERNEL_DIR" ] || [ ! -d "$KERNEL_DIR" ]; then
    echo "Usage: $0 <path-to-Cometkernel-7420>" >&2
    exit 1
fi

DEFCONFIG="${KERNEL_DIR}/arch/arm64/configs/exynos7420-noblelte_defconfig"
if [ ! -f "$DEFCONFIG" ]; then
    echo "Error: Defconfig not found at $DEFCONFIG" >&2
    exit 1
fi

echo "==> [1/4] Applying CometKernel compiler & CONFIG_USER_NS strict kgid_t fixes"
PROC_S="${KERNEL_DIR}/arch/arm64/mm/proc.S"
if [ -f "$PROC_S" ] && grep -q '#alloc, #execinstr' "$PROC_S"; then
    sed -i 's/\.section \("[^"]*"\), #alloc, #execinstr/.section \1, "ax"/' "$PROC_S"
fi

if [ -d "${KERNEL_DIR}/drivers/gud" ]; then
    while IFS= read -r cfile; do
        dir="$(dirname "$cfile")"
        for hdr in $(grep -oP '#\s*include\s*<\K[^>/]+(?=>)' "$cfile" || true); do
            if [ -f "${dir}/${hdr}" ]; then
                sed -i "s|#\(\s*\)include\s*<${hdr}>|#\1include \"${hdr}\"|" "$cfile"
            fi
        done
    done < <(grep -rlE '#\s*include\s*<[^/>]+>' "${KERNEL_DIR}/drivers/gud" --include='*.c' 2>/dev/null || true)
fi

# CONFIG_USER_NS=y enables CONFIG_UIDGID_STRICT_TYPE_CHECKS=y; wrap Samsung raw AID_* ints in KGIDT_INIT() across .c and .h
while IFS= read -r cfile; do
    echo "    Fixing raw AID_* kgid_t in ${cfile#${KERNEL_DIR}/}"
    sed -i -E 's/in_egroup_p\((AID_[A-Z0-9_]+)\)/in_egroup_p(KGIDT_INIT(\1))/g' "$cfile"
    sed -i -E 's/in_group_p\((AID_[A-Z0-9_]+)\)/in_group_p(KGIDT_INIT(\1))/g' "$cfile"
done < <(grep -rlE 'in_e?group_p\(AID_[A-Z0-9_]+\)' "${KERNEL_DIR}/fs" "${KERNEL_DIR}/drivers" "${KERNEL_DIR}/security" "${KERNEL_DIR}/net" --include='*.c' --include='*.h' 2>/dev/null || true)

# Fix out-of-tree (O=...) builds for shipped source firmware (e.g. firmware/apm_0116_fw_v0.h)
FW_MK="${KERNEL_DIR}/firmware/Makefile"
if [ -f "$FW_MK" ] && grep -Fq '$(call cmd,fwbin,$(patsubst %.gen.S,%,$@))' "$FW_MK"; then
    echo "    Fixing out-of-tree shipped firmware path in firmware/Makefile"
    python3 - "$FW_MK" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p, 'r').read()
old = '$(call cmd,fwbin,$(patsubst %.gen.S,%,$@))'
new = '$(call cmd,fwbin,$(if $(wildcard $(srctree)/$(patsubst %.gen.S,%,$@)),$(srctree)/$(patsubst %.gen.S,%,$@),$(patsubst %.gen.S,%,$@)))'
assert old in s, 'expected fwbin rule not found'
open(p, 'w').write(s.replace(old, new, 1))
PYEOF
fi

# Fix Samsung custom ext4 unlink UID logger in fs/ext4/namei.c for CONFIG_USER_NS strict kuid_t
EXT4_NAMEI="${KERNEL_DIR}/fs/ext4/namei.c"
if [ -f "$EXT4_NAMEI" ] && grep -q 'if(current_uid())' "$EXT4_NAMEI"; then
    echo "    Fixing Samsung ext4 unlink uid logger in fs/ext4/namei.c"
    sed -i 's/if(current_uid())/if(__kuid_val(current_uid()))/g' "$EXT4_NAMEI"
    sed -i 's/(u64)current_uid()/(u64)__kuid_val(current_uid())/g' "$EXT4_NAMEI"
fi

# Fix Samsung sdcardfs derived_perm.c raw kuid_t/kgid_t comparison for CONFIG_USER_NS
SDCARDFS_DP="${KERNEL_DIR}/fs/sdcardfs/derived_perm.c"
if [ -f "$SDCARDFS_DP" ] && grep -Fq 'path.dentry->d_inode->i_gid != gid' "$SDCARDFS_DP"; then
    echo "    Fixing sdcardfs kuid_t/kgid_t comparison in fs/sdcardfs/derived_perm.c"
    sed -i 's/path\.dentry->d_inode->i_gid != gid || path\.dentry->d_inode->i_uid != uid/__kgid_val(path.dentry->d_inode->i_gid) != gid || __kuid_val(path.dentry->d_inode->i_uid) != uid/g' "$SDCARDFS_DP"
fi

# Fix Samsung KNOX_VPN sk->knox_uid = current->cred->uid in net/core/sock.c for CONFIG_USER_NS
NET_SOCK="${KERNEL_DIR}/net/core/sock.c"
if [ -f "$NET_SOCK" ] && grep -Fq 'sk->knox_uid = current->cred->uid;' "$NET_SOCK"; then
    echo "    Fixing KNOX_VPN sk->knox_uid assignment in net/core/sock.c"
    sed -i 's/sk->knox_uid = current->cred->uid;/sk->knox_uid = __kuid_val(current->cred->uid);/g' "$NET_SOCK"
fi

# Fix sysfs_chown_file raw uid_t/gid_t -> kuid_t/kgid_t in fs/sysfs/file.c for CONFIG_USER_NS
SYSFS_FILE="${KERNEL_DIR}/fs/sysfs/file.c"
if [ -f "$SYSFS_FILE" ] && grep -Fq 'newattrs.ia_uid = uid;' "$SYSFS_FILE"; then
    echo "    Fixing sysfs_chown_file kuid_t/kgid_t in fs/sysfs/file.c"
    sed -i 's/newattrs\.ia_uid = uid;/newattrs.ia_uid = KUIDT_INIT(uid);/g' "$SYSFS_FILE"
    sed -i 's/newattrs\.ia_gid = gid;/newattrs.ia_gid = KGIDT_INIT(gid);/g' "$SYSFS_FILE"
fi

# Fix ip_vti.c passing literal 0 instead of GLOBAL_ROOT_UID (kuid_t) to flowi4_init_output
IP_VTI="${KERNEL_DIR}/net/ipv4/ip_vti.c"
if [ -f "$IP_VTI" ] && grep -Fq 'iph->daddr, iph->saddr, 0, 0, 0);' "$IP_VTI"; then
    echo "    Fixing flowi4_init_output kuid_t arg in net/ipv4/ip_vti.c"
    sed -i 's/iph->daddr, iph->saddr, 0, 0, 0);/iph->daddr, iph->saddr, 0, 0, GLOBAL_ROOT_UID);/g' "$IP_VTI"
fi

# Fix xt_IDLETIMER.c raw uid_t = const kuid_t for CONFIG_USER_NS
XT_IDLE="${KERNEL_DIR}/net/netfilter/xt_IDLETIMER.c"
if [ -f "$XT_IDLE" ] && grep -Fq 'timer->uid = sk->sk_socket->file->f_cred->uid;' "$XT_IDLE"; then
    echo "    Fixing xt_IDLETIMER.c kuid_t assignment in net/netfilter/xt_IDLETIMER.c"
    sed -i 's/timer->uid = sk->sk_socket->file->f_cred->uid;/timer->uid = __kuid_val(sk->sk_socket->file->f_cred->uid);/g' "$XT_IDLE"
fi

# Fix xt_quota2.c proc_set_user raw unsigned int -> kuid_t/kgid_t for CONFIG_USER_NS
XT_QUOTA2="${KERNEL_DIR}/net/netfilter/xt_quota2.c"
if [ -f "$XT_QUOTA2" ] && grep -Fq 'proc_set_user(p, quota_list_uid, quota_list_gid);' "$XT_QUOTA2"; then
    echo "    Fixing xt_quota2.c proc_set_user kuid_t/kgid_t in net/netfilter/xt_quota2.c"
    sed -i 's/proc_set_user(p, quota_list_uid, quota_list_gid);/proc_set_user(p, KUIDT_INIT(quota_list_uid), KGIDT_INIT(quota_list_gid));/g' "$XT_QUOTA2"
fi

# Fix netns teardown kernel panic (cleanup_net -> nf_conntrack_cleanup_net_list -> sysfs_slab_remove BUG_ON)
SLUB_C="${KERNEL_DIR}/mm/slub.c"
if [ -f "$SLUB_C" ] && ! grep -q 'state_in_sysfs' "$SLUB_C"; then
    echo "    Guarding sysfs_slab_remove against unlinked kobjects in mm/slub.c"
    python3 - "$SLUB_C" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p, 'r').read()
old = """static void sysfs_slab_remove(struct kmem_cache *s)
{
\tif (slab_state < FULL)"""
new = """static void sysfs_slab_remove(struct kmem_cache *s)
{
\tif (slab_state < FULL || !s->kobj.state_in_sysfs)"""
assert old in s, 'expected sysfs_slab_remove not found'
open(p, 'w').write(s.replace(old, new, 1))
PYEOF
fi

NF_CT="${KERNEL_DIR}/net/netfilter/nf_conntrack_core.c"
if [ -f "$NF_CT" ] && ! grep -q 'nf_ct_global_cachep' "$NF_CT"; then
    echo "    Using shared global nf_conntrack kmem_cache across netns in net/netfilter/nf_conntrack_core.c"
    python3 - "$NF_CT" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p, 'r').read()

decl_old = "int nf_conntrack_init_start(void)"
decl_new = "static struct kmem_cache *nf_ct_global_cachep;\n\nint nf_conntrack_init_start(void)"
assert decl_old in s, 'nf_conntrack_init_start not found'
s = s.replace(decl_old, decl_new, 1)

start_old = "\tnf_ct_untracked_status_or(IPS_CONFIRMED | IPS_UNTRACKED);\n\treturn 0;"
start_new = """\tif (!nf_ct_global_cachep) {
\t\tnf_ct_global_cachep = kmem_cache_create("nf_conntrack",
\t\t\t\t\t\tsizeof(struct nf_conn), 0,
\t\t\t\t\t\tSLAB_DESTROY_BY_RCU, NULL);
\t\tif (!nf_ct_global_cachep) {
\t\t\tret = -ENOMEM;
\t\t\tgoto err_proto;
\t\t}
\t}
\tnf_ct_untracked_status_or(IPS_CONFIRMED | IPS_UNTRACKED);
\treturn 0;"""
assert start_old in s, 'nf_conntrack_init_start return not found'
s = s.replace(start_old, start_new, 1)

net_old = """\tnet->ct.slabname = kasprintf(GFP_KERNEL, "nf_conntrack_%pK", net);
\tif (!net->ct.slabname) {
\t\tret = -ENOMEM;
\t\tgoto err_slabname;
\t}

\tnet->ct.nf_conntrack_cachep = kmem_cache_create(net->ct.slabname,
\t\t\t\t\t\t\tsizeof(struct nf_conn), 0,
\t\t\t\t\t\t\tSLAB_DESTROY_BY_RCU, NULL);
\tif (!net->ct.nf_conntrack_cachep) {
\t\tprintk(KERN_ERR "Unable to create nf_conn slab cache\\n");
\t\tret = -ENOMEM;
\t\tgoto err_cache;
\t}"""
net_new = """\tnet->ct.slabname = NULL;
\tnet->ct.nf_conntrack_cachep = nf_ct_global_cachep;
\tif (!net->ct.nf_conntrack_cachep) {
\t\tprintk(KERN_ERR "Unable to get nf_conn slab cache\\n");
\t\tret = -ENOMEM;
\t\tgoto err_cache;
\t}"""
assert net_old in s, 'nf_conntrack_init_net kmem_cache_create not found'
s = s.replace(net_old, net_new, 1)

clean_old = """\t\tkmem_cache_destroy(net->ct.nf_conntrack_cachep);
\t\tkfree(net->ct.slabname);"""
clean_new = """\t\tkfree(net->ct.slabname);"""
assert clean_old in s, 'nf_conntrack_cleanup_net_list kmem_cache_destroy not found'
s = s.replace(clean_old, clean_new, 1)

err_old = """err_hash:
\tkmem_cache_destroy(net->ct.nf_conntrack_cachep);
err_cache:"""
err_new = """err_hash:
err_cache:"""
assert err_old in s, 'nf_conntrack_init_net err_hash kmem_cache_destroy not found'
s = s.replace(err_old, err_new, 1)

open(p, 'w').write(s)
PYEOF
fi

# Prevent Exynos FIMC-IS2 camera driver intentional panic()/BUG() reboots
FIMC_CFG="${KERNEL_DIR}/drivers/media/platform/exynos/fimc-is2/include/fimc-is-config.h"
if [ -f "$FIMC_CFG" ] && grep -q '^#define FW_PANIC_ENABLE' "$FIMC_CFG"; then
    echo "    Disabling FW_PANIC_ENABLE in fimc-is-config.h"
    sed -i 's|^#define FW_PANIC_ENABLE|/* #define FW_PANIC_ENABLE */|' "$FIMC_CFG"
fi

FIMC_IF="${KERNEL_DIR}/drivers/media/platform/exynos/fimc-is2/fimc-is-interface.c"
if [ -f "$FIMC_IF" ] && grep -q 'panic("\[@\] camera' "$FIMC_IF"; then
    echo "    Replacing panic() with pr_err() in fimc-is-interface.c"
    sed -i 's/panic("\[@\] camera panic!!!");/pr_err("[@] camera FW timeout recovered (no panic)\\n");/g' "$FIMC_IF"
    sed -i 's/panic("\[@\] camera sensor panic!!!");/pr_err("[@] camera sensor timeout recovered (no panic)\\n");/g' "$FIMC_IF"
fi

FIMC_VID="${KERNEL_DIR}/drivers/media/platform/exynos/fimc-is2/fimc-is-video.c"
if [ -f "$FIMC_VID" ] && grep -q 'intentional panic from camera HAL' "$FIMC_VID"; then
    echo "    Replacing intentional HAL panic() with pr_err() in fimc-is-video.c"
    sed -i 's/panic("intentional panic from camera HAL");/pr_err("[@] camera HAL debug dump requested (panic suppressed)\\n");/g' "$FIMC_VID"
fi

FIMC_CORE="${KERNEL_DIR}/drivers/media/platform/exynos/fimc-is2/fimc-is-core.c"
if [ -f "$FIMC_CORE" ] && grep -q 'Generating Kernel OOPS' "$FIMC_CORE"; then
    echo "    Removing fault handler BUG() in fimc-is-core.c"
    python3 - "$FIMC_CORE" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p, 'r').read()
old = """\tpr_err("Generating Kernel OOPS... because it is unrecoverable.\\n");

\tBUG();"""
new = """\tpr_err("FIMC-IS fault recovered without kernel BUG().\\n");
\treturn -EINVAL;"""
if old in s:
    open(p, 'w').write(s.replace(old, new, 1))
PYEOF
fi

FIMC_RM="${KERNEL_DIR}/drivers/media/platform/exynos/fimc-is2/fimc-is-resourcemgr.c"
if [ -f "$FIMC_RM" ] && grep -q 'BUG();' "$FIMC_RM"; then
    echo "    Replacing default BUG() with WARN_ON_ONCE(1) in fimc-is-resourcemgr.c"
    sed -i 's/^\([[:space:]]*\)BUG();$/\1WARN_ON_ONCE(1);/g' "$FIMC_RM"
fi

echo "==> [2/4] Installing UBports AppArmor 3.x backport for Linux 3.10 + Clang VLAIS fix"
AA_MARKER="${KERNEL_DIR}/security/apparmor/.ubports_apparmor_310_applied"
if [ ! -f "$AA_MARKER" ]; then
    AA_TAR="/tmp/apparmor-3.10.tar.bz2"
    if [ ! -s "$AA_TAR" ]; then
        curl -fsSL "https://raw.githubusercontent.com/ubports/apparmor-backports-ut/master/apparmor-3.10.tar.bz2" -o "$AA_TAR"
    fi
    rm -rf "${KERNEL_DIR}/security/apparmor"
    tar -xjf "$AA_TAR" -C "${KERNEL_DIR}/security/"
    if [ -f "${KERNEL_DIR}/security/apparmor/Makefile" ]; then
        if ! grep -q -- '-Wno-error' "${KERNEL_DIR}/security/apparmor/Makefile"; then
            printf '\nccflags-y += -Wno-error -Wno-unused-function -Wno-unused-variable\n' >> "${KERNEL_DIR}/security/apparmor/Makefile"
        fi
    fi

    # Replace Clang-unsupported VLAIS struct in security/apparmor/crypto.c with kzalloc
    cat > "${KERNEL_DIR}/security/apparmor/crypto.c" <<'AAEOF'
/*
 * AppArmor security module - policy hash calculation (Clang VLAIS-free)
 * Copyright 2013 Canonical Ltd. (GPLv2)
 */

#include <crypto/hash.h>
#include <linux/slab.h>

#include "include/apparmor.h"
#include "include/crypto.h"

static unsigned int apparmor_hash_size;
static struct crypto_shash *apparmor_tfm;

unsigned int aa_hash_size(void)
{
	return apparmor_hash_size;
}

int aa_calc_profile_hash(struct aa_profile *profile, u32 version, void *start,
			 size_t len)
{
	struct shash_desc *shash = NULL;
	int error = -ENOMEM;
	u32 le32_version = cpu_to_le32(version);

	if (!apparmor_tfm)
		return 0;

	profile->hash = kzalloc(apparmor_hash_size, GFP_KERNEL);
	if (!profile->hash)
		goto fail;

	shash = kzalloc(sizeof(*shash) + crypto_shash_descsize(apparmor_tfm),
			GFP_KERNEL);
	if (!shash)
		goto fail;

	shash->tfm = apparmor_tfm;
	shash->flags = 0;

	error = crypto_shash_init(shash);
	if (error)
		goto fail;
	error = crypto_shash_update(shash, (u8 *) &le32_version, 4);
	if (error)
		goto fail;
	error = crypto_shash_update(shash, (u8 *) start, len);
	if (error)
		goto fail;
	error = crypto_shash_final(shash, profile->hash);
	if (error)
		goto fail;

	kfree(shash);
	return 0;

fail:
	kfree(shash);
	kfree(profile->hash);
	profile->hash = NULL;

	return error;
}

static int __init init_profile_hash(void)
{
	struct crypto_shash *tfm;

	if (!apparmor_initialized)
		return 0;

	tfm = crypto_alloc_shash("sha1", 0, CRYPTO_ALG_ASYNC);
	if (IS_ERR(tfm)) {
		int error = PTR_ERR(tfm);
		AA_ERROR("failed to setup profile sha1 hashing: %d\n", error);
		return error;
	}
	apparmor_tfm = tfm;
	apparmor_hash_size = crypto_shash_digestsize(apparmor_tfm);

	aa_info_message("AppArmor sha1 policy hashing enabled");

	return 0;
}

late_initcall(init_profile_hash);
AAEOF

    touch "$AA_MARKER"
    echo "    Applied apparmor-3.10.tar.bz2 + Clang crypto.c fix into security/apparmor/"
else
    echo "    AppArmor 3.10 backport already applied, skipping."
fi

# Fix AppArmor "BUG: scheduling while atomic" in security/apparmor/mount.c:
# get_buffers() disables preemption, so kern_path()/get_fs_type() must run before
# get_buffers(), and early error returns must never bypass put_buffers().
AA_MOUNT="${KERNEL_DIR}/security/apparmor/mount.c"
if [ -f "$AA_MOUNT" ] && ! grep -q 'AA_MOUNT_ATOMIC_FIXED' "$AA_MOUNT"; then
    echo "    Fixing scheduling-while-atomic and preempt_disable leaks in security/apparmor/mount.c"
    python3 - "$AA_MOUNT" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p, 'r').read()

# 1. aa_bind_mount
b_sig_old = """\tconst char *name, *old_name = NULL, *info = NULL;
\tstruct path old_path;
\tint error;

\tif (!dev_name || !*dev_name)
\t\treturn -EINVAL;

\tflags &= MS_REC | MS_BIND;

\tget_buffers(buffer, old_buffer);
\terror = aa_path_name(path, path_flags(labels_profile(label), path), buffer, &name,
\t\t\t     &info, labels_profile(label)->disconnected);
\tif (error)
\t\tgoto error;

\terror = kern_path(dev_name, LOOKUP_FOLLOW|LOOKUP_AUTOMOUNT, &old_path);
\tif (error)
\t\tgoto error;

\terror = aa_path_name(&old_path, path_flags(labels_profile(label),
\t\t\t\t\t\t   &old_path),
\t\t\t     old_buffer, &old_name, &info,
\t\t\t     labels_profile(label)->disconnected);
\tpath_put(&old_path);
\tif (error)
\t\tgoto error;

\terror = fn_for_each_confined(label, profile,
\t\t\tmatch_mnt(profile, name, old_name, NULL, flags, NULL,
\t\t\t\t  false));

out:
\tput_buffers(buffer, old_buffer);"""

b_sig_new = """\t/* AA_MOUNT_ATOMIC_FIXED */
\tconst char *name = NULL, *old_name = NULL, *info = NULL;
\tstruct path old_path;
\tbool have_old_path = false;
\tint kerr, error;

\tif (!dev_name || !*dev_name)
\t\treturn -EINVAL;

\tflags &= MS_REC | MS_BIND;

\tkerr = kern_path(dev_name, LOOKUP_FOLLOW|LOOKUP_AUTOMOUNT, &old_path);
\tif (!kerr)
\t\thave_old_path = true;

\tget_buffers(buffer, old_buffer);
\terror = aa_path_name(path, path_flags(labels_profile(label), path), buffer, &name,
\t\t\t     &info, labels_profile(label)->disconnected);
\tif (error)
\t\tgoto error;

\tif (kerr) {
\t\terror = kerr;
\t\tgoto error;
\t}

\terror = aa_path_name(&old_path, path_flags(labels_profile(label),
\t\t\t\t\t\t   &old_path),
\t\t\t     old_buffer, &old_name, &info,
\t\t\t     labels_profile(label)->disconnected);
\tif (error)
\t\tgoto error;

\terror = fn_for_each_confined(label, profile,
\t\t\tmatch_mnt(profile, name, old_name, NULL, flags, NULL,
\t\t\t\t  false));

out:
\tput_buffers(buffer, old_buffer);
\tif (have_old_path)
\t\tpath_put(&old_path);"""

assert b_sig_old in s, 'aa_bind_mount block not found'
s = s.replace(b_sig_old, b_sig_new, 1)

# 2. aa_move_mount
m_sig_old = """\tconst char *name, *old_name = NULL, *info = NULL;
\tstruct path old_path;
\tint error;

\tif (!orig_name || !*orig_name)
\t\treturn -EINVAL;

\tget_buffers(buffer, old_buffer);
\terror = aa_path_name(path, path_flags(labels_profile(label), path),
\t\t\t     buffer, &name, &info,
\t\t\t     labels_profile(label)->disconnected);
\tif (error)
\t\tgoto error;

\terror = kern_path(orig_name, LOOKUP_FOLLOW, &old_path);
\tif (error)
\t\tgoto error;

\terror = aa_path_name(&old_path, path_flags(labels_profile(label),
\t\t\t\t\t\t   &old_path),
\t\t\t     old_buffer, &old_name, &info,
\t\t\t     labels_profile(label)->disconnected);
\tpath_put(&old_path);
\tif (error)
\t\tgoto error;

\terror = fn_for_each_confined(label, profile,
\t\t\tmatch_mnt(profile, name, old_name, NULL, MS_MOVE, NULL,
\t\t\t\t  false));

out:
\tput_buffers(buffer, old_buffer);"""

m_sig_new = """\tconst char *name = NULL, *old_name = NULL, *info = NULL;
\tstruct path old_path;
\tbool have_old_path = false;
\tint kerr, error;

\tif (!orig_name || !*orig_name)
\t\treturn -EINVAL;

\tkerr = kern_path(orig_name, LOOKUP_FOLLOW, &old_path);
\tif (!kerr)
\t\thave_old_path = true;

\tget_buffers(buffer, old_buffer);
\terror = aa_path_name(path, path_flags(labels_profile(label), path),
\t\t\t     buffer, &name, &info,
\t\t\t     labels_profile(label)->disconnected);
\tif (error)
\t\tgoto error;

\tif (kerr) {
\t\terror = kerr;
\t\tgoto error;
\t}

\terror = aa_path_name(&old_path, path_flags(labels_profile(label),
\t\t\t\t\t\t   &old_path),
\t\t\t     old_buffer, &old_name, &info,
\t\t\t     labels_profile(label)->disconnected);
\tif (error)
\t\tgoto error;

\terror = fn_for_each_confined(label, profile,
\t\t\tmatch_mnt(profile, name, old_name, NULL, MS_MOVE, NULL,
\t\t\t\t  false));

out:
\tput_buffers(buffer, old_buffer);
\tif (have_old_path)
\t\tpath_put(&old_path);"""

assert m_sig_old in s, 'aa_move_mount block not found'
s = s.replace(m_sig_old, m_sig_new, 1)

# 3. aa_new_mount
n_old = """\tbool binary = true;
\tint error;

\tdev_name = orig_dev_name;
\tget_buffers(buffer, dev_buffer);
\tif (type) {
\t\tint requires_dev;
\t\tstruct file_system_type *fstype = get_fs_type(type);
\t\tif (!fstype)
\t\t\treturn -ENODEV;

\t\tbinary = fstype->fs_flags & FS_BINARY_MOUNTDATA;
\t\trequires_dev = fstype->fs_flags & FS_REQUIRES_DEV;
\t\tput_filesystem(fstype);

\t\tif (requires_dev) {
\t\t\tstruct path dev_path;

\t\t\tif (!dev_name || !*dev_name) {
\t\t\t\terror = -ENOENT;
\t\t\t\tgoto out;
\t\t\t}

\t\t\terror = kern_path(dev_name, LOOKUP_FOLLOW, &dev_path);
\t\t\tif (error)
\t\t\t\tgoto error;

\t\t\terror = aa_path_name(&dev_path,
\t\t\t\t\t     path_flags(labels_profile(label),
\t\t\t\t\t\t\t&dev_path),
\t\t\t\t\t     dev_buffer, &dev_name, &info,
\t\t\t\t\t     labels_profile(label)->disconnected);
\t\t\tpath_put(&dev_path);
\t\t\tif (error)
\t\t\t\tgoto error;
\t\t}
\t}

\terror = aa_path_name(path, path_flags(labels_profile(label), path),
\t\t\t     buffer, &name, &info,
\t\t\t     labels_profile(label)->disconnected);
\tif (error)
\t\tgoto error;

\terror = fn_for_each_confined(label, profile,
\t\t\tmatch_mnt(profile, name, dev_name, type, flags, data,
\t\t\t\t  binary));

cleanup:
\tput_buffers(buffer, dev_buffer);"""

n_new = """\tstruct path dev_path;
\tbool have_dev_path = false;
\tbool binary = true;
\tint kerr = 0, error;

\tdev_name = orig_dev_name;
\tif (type) {
\t\tint requires_dev;
\t\tstruct file_system_type *fstype = get_fs_type(type);
\t\tif (!fstype)
\t\t\treturn -ENODEV;

\t\tbinary = fstype->fs_flags & FS_BINARY_MOUNTDATA;
\t\trequires_dev = fstype->fs_flags & FS_REQUIRES_DEV;
\t\tput_filesystem(fstype);

\t\tif (requires_dev) {
\t\t\tif (!dev_name || !*dev_name)
\t\t\t\treturn -ENOENT;

\t\t\tkerr = kern_path(dev_name, LOOKUP_FOLLOW, &dev_path);
\t\t\tif (!kerr)
\t\t\t\thave_dev_path = true;
\t\t}
\t}

\tget_buffers(buffer, dev_buffer);
\tif (kerr) {
\t\terror = kerr;
\t\tgoto error;
\t}
\tif (have_dev_path) {
\t\terror = aa_path_name(&dev_path,
\t\t\t\t     path_flags(labels_profile(label),
\t\t\t\t\t\t&dev_path),
\t\t\t\t     dev_buffer, &dev_name, &info,
\t\t\t\t     labels_profile(label)->disconnected);
\t\tif (error)
\t\t\tgoto error;
\t}

\terror = aa_path_name(path, path_flags(labels_profile(label), path),
\t\t\t     buffer, &name, &info,
\t\t\t     labels_profile(label)->disconnected);
\tif (error)
\t\tgoto error;

\terror = fn_for_each_confined(label, profile,
\t\t\tmatch_mnt(profile, name, dev_name, type, flags, data,
\t\t\t\t  binary));

cleanup:
\tput_buffers(buffer, dev_buffer);
\tif (have_dev_path)
\t\tpath_put(&dev_path);"""

assert n_old in s, 'aa_new_mount block not found'
s = s.replace(n_old, n_new, 1)

open(p, 'w').write(s)
PYEOF
fi

echo "==> [3/4] Merging ${FRAGMENT} into ${DEFCONFIG}"
if [ ! -f "${DEFCONFIG}.orig" ]; then
    cp "$DEFCONFIG" "${DEFCONFIG}.orig"
else
    cp "${DEFCONFIG}.orig" "$DEFCONFIG"
fi

while IFS= read -r raw_line || [ -n "$raw_line" ]; do
    line="${raw_line%$'\r'}"
    [ -z "$line" ] && continue

    if [[ "$line" =~ ^#\ (CONFIG_[A-Za-z0-9_]+)\ is\ not\ set$ ]]; then
        key="${BASH_REMATCH[1]}"
        sed -i "/^${key}=/d; /^# ${key} is not set$/d" "$DEFCONFIG"
        echo "# ${key} is not set" >> "$DEFCONFIG"
    elif [[ "$line" =~ ^(CONFIG_[A-Za-z0-9_]+)= ]]; then
        key="${BASH_REMATCH[1]}"
        sed -i "/^${key}=/d; /^# ${key} is not set$/d" "$DEFCONFIG"
        echo "$line" >> "$DEFCONFIG"
    else
        continue
    fi
done < "$FRAGMENT"

echo "==> [4/4] Auditing defconfig with Halium check-kernel-config (report only)"
CHECK_SCRIPT="/tmp/check-kernel-config"
if [ ! -x "$CHECK_SCRIPT" ]; then
    curl -fsSL "https://raw.githubusercontent.com/Halium/halium-boot/halium-9.0/check-kernel-config" -o "$CHECK_SCRIPT" || true
    [ -s "$CHECK_SCRIPT" ] && chmod +x "$CHECK_SCRIPT"
fi
if [ -x "$CHECK_SCRIPT" ]; then
    "$CHECK_SCRIPT" "$DEFCONFIG" || true
fi

echo "==> Kernel patching & defconfig merge complete."
