#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -euo pipefail
export LC_ALL=C
base=$(cd "$(dirname "$0")/.." && pwd -P)
srcdir="$base/kernel"
output=${RAKIT5_OUT:-"$base/hasil"}
jobs=${JOBS:-4}
die() { echo "BERHENTI. $*" >&2; exit 1; }
[[ $(uname -s) == Linux && $(uname -m) == x86_64 ]] || die 'Gunakan Linux x86_64 untuk build kernel.'
[[ $jobs =~ ^[1-9][0-9]*$ ]] || die 'JOBS harus bilangan positif.'
[[ $output == /* && $output != *[[:space:]]* ]] || die 'Pilih RAKIT5_OUT berupa path absolut tanpa spasi.'
for c in curl git gzip tar python3 make gcc which bc flex bison openssl sha256sum patch; do
    command -v "$c" >/dev/null || die "Pasang $c terlebih dahulu."
done
mkdir -p "$output/cache"
build=$(mktemp -d "$output/kernel-XXXXXXXX")
cache="$output/cache"
# The downstream audio/pinctrl symlinks point to kernel/msm-5.4 from the Android tree root.
src="$build/kernel/msm-5.4"
export GIT_CEILING_DIRECTORIES="$build"
out="$build/obj"
clang="$build/clang"
dist="$build/dist"
mkdir -p "$src" "$out" "$clang" "$dist"
download() {
    local target="$1" url="$2"
    if [[ ! -f $target ]]; then
        curl -sS --connect-timeout 30 --max-time 600 --proto '=https' --proto-redir '=https' --fail --location --retry 3 -o "$target.part" "$url"
        mv "$target.part" "$target"
    fi
}
check() {
    printf '%s  %s\n' "$1" "$2" | sha256sum -c - || die "Periksa berkas cache $2."
}
krevision=6928989c2863725e55ef857d6a3f8343734eb1bc
crevision=425c8149f17c8d9914bf690b4d5abe45a13fb993
r64=5c970a204b44b1002fd9cbc954084c03e7bf9008
r32=326e6d4b31cc8c4e3adcf54672735d6f20a60503
ap=https://android.googlesource.com/platform/prebuilts
download "$cache/kirisakura.tar.gz" "https://codeload.github.com/freak07/Kirisakura_ANAKIN_ROG5/tar.gz/$krevision"
check 9f82b930ef1a12d767976bf0b219186757a0d16f08519fad747cd7c2e8627525 "$cache/kirisakura.tar.gz"
wgrev=18fbcd68a35a892527345dc5679d0b2d860ee004
download "$cache/wireguard.tar.gz" "https://codeload.github.com/WireGuard/wireguard-linux-compat/tar.gz/$wgrev"
check 4a0906d4348697d9642452e1813dc9295cba8fe7b7eb0dc6b03a5b2cbf699dc1 "$cache/wireguard.tar.gz"
download "$cache/clang14.tar.gz" "$ap/clang/host/linux-x86/+archive/$crevision/clang-r450784e.tar.gz"
download "$cache/gcc64.tar.gz" "$ap/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/+archive/$r64.tar.gz"
download "$cache/gcc32.tar.gz" "$ap/gcc/linux-x86/arm/arm-linux-androideabi-4.9/+archive/$r32.tar.gz"
python3 "$srcdir/periksa-arsip.py" "$cache"
mkdir -p "$build/gcc64" "$build/gcc32"
tar -xzf "$cache/kirisakura.tar.gz" --strip-components=1 -C "$src"
for header in core.h pinctrl-utils.h; do
    target="$src/techpack/audio/soc/$header"
    [[ -f "$target" && "$target" -ef "$src/drivers/pinctrl/$header" ]] || die "Tautan audio ke $header tidak sesuai."
done
# Use the upstream integration's config edits with a checked, pinned source.
mkdir -p "$src/net/wireguard"
tar -xzf "$cache/wireguard.tar.gz" -C "$src/net/wireguard" --strip-components=2 "wireguard-linux-compat-$wgrev/src"
grep -Fxq '#define WIREGUARD_VERSION "1.0.20220627"' "$src/net/wireguard/version.h"
sed -i 's/tristate/bool/;s/default m/default y/;' "$src/net/wireguard/Kconfig"
test -f "$src/scripts/fetch-latest-wireguard.sh"
printf '%s\n' '#!/bin/sh' 'exit 0' > "$src/scripts/fetch-latest-wireguard.sh"
tar -xzf "$cache/clang14.tar.gz" -C "$clang"
tar -xzf "$cache/gcc64.tar.gz" -C "$build/gcc64"
tar -xzf "$cache/gcc32.tar.gz" -C "$build/gcc32"
def="$src/arch/arm64/configs/kirisakura_defconfig"
check cc8cdd69de1a3a6431e2d3ae7f9f25114c496ce991931490c6bdf6d2bd3c548a "$def"
# Mirror the upstream compiler and cross-binutils selection. Build Image only, no DTB/DTBO.
export PATH="$clang/bin:$build/gcc64/bin:$build/gcc32/bin:$PATH"
export ARCH=arm64 SUBARCH=arm64 ASUS_BUILD_PROJECT=ZS673KS
export CLANG_TRIPLE=aarch64-linux-gnu-
export CROSS_COMPILE="$build/gcc64/bin/aarch64-linux-android-"
export CROSS_COMPILE_COMPAT="$build/gcc32/bin/arm-linux-androideabi-"
export CROSS_COMPILE_ARM32="$CROSS_COMPILE_COMPAT"
export KBUILD_BUILD_USER=rakit5 KBUILD_BUILD_HOST=anakin-guard4 KBUILD_BUILD_VERSION=6
export LOCALVERSION=
unset KBUILD_OUTPUT KCONFIG_CONFIG LLVM_IAS KCFLAGS LD CC DTC_EXT
test -x "${CROSS_COMPILE}as" && test -x "${CROSS_COMPILE_COMPAT}as" || die "Binutils tidak lengkap."
clang --version | grep -F 'clang version 14.0.7' || die 'Perlu Clang 14.0.7 r450784e.'
cd "$src"
patch --batch --forward --fuzz=0 -p1 -i "$srcdir/identitas.patch"
# R4. Two exact public source changes only. No device image.
check d7d7a64d1727a93df119a8c3b35355aeb0faacd39eabd7e8bffe3d46abd3100e drivers/bluetooth/btpower.c
cat > "$dist/btpower-lifecycle.patch" <<'R4_PATCH_0'
--- a/drivers/bluetooth/btpower.c
+++ b/drivers/bluetooth/btpower.c
@@ -22,6 +22,7 @@
 #include <linux/clk.h>
 #include <linux/uaccess.h>
 #include <linux/btpower.h>
+#include <linux/mutex.h>
 #include <linux/of_device.h>
 #include <soc/qcom/cmd-db.h>
 
@@ -955,7 +956,10 @@
 	return 0;
 }
 
-static int bt_power_probe(struct platform_device *pdev)
+/* The char device may exist without a bound platform device. */
+static DEFINE_MUTEX(bt_lifecycle_lock);
+
+static int bt_power_probe_locked(struct platform_device *pdev)
 {
 	int ret = 0;
 	int itr;
@@ -995,10 +999,12 @@
 		pwr_state = 0;
 	} else {
 		pr_err("%s: Failed to get platform data\n", __func__);
+		ret = -ENODEV;
 		goto free_pdata;
 	}
 
-	if (bluetooth_power_rfkill_probe(pdev) < 0)
+	ret = bluetooth_power_rfkill_probe(pdev);
+	if (ret < 0)
 		goto free_pdata;
 
 	btpdev = pdev;
@@ -1008,18 +1014,40 @@
 	return 0;
 
 free_pdata:
+	if (pdev->dev.platform_data == bt_power_pdata)
+		pdev->dev.platform_data = NULL;
 	kfree(bt_power_pdata);
+	bt_power_pdata = NULL;
 	return ret;
 }
 
+static int bt_power_probe(struct platform_device *pdev)
+{
+	int ret;
+
+	mutex_lock(&bt_lifecycle_lock);
+	ret = btpdev ? -EBUSY : bt_power_probe_locked(pdev);
+	mutex_unlock(&bt_lifecycle_lock);
+	return ret;
+}
+
 static int bt_power_remove(struct platform_device *pdev)
 {
 	dev_dbg(&pdev->dev, "%s\n", __func__);
 
+	mutex_lock(&bt_lifecycle_lock);
+	if (btpdev != pdev) {
+		mutex_unlock(&bt_lifecycle_lock);
+		return -ENODEV;
+	}
+	btpdev = NULL;
 	bluetooth_power_rfkill_remove(pdev);
 	bt_power_vreg_put();
-
+	if (pdev->dev.platform_data == bt_power_pdata)
+		pdev->dev.platform_data = NULL;
 	kfree(bt_power_pdata);
+	bt_power_pdata = NULL;
+	mutex_unlock(&bt_lifecycle_lock);
 
 	return 0;
 }
@@ -1081,7 +1109,7 @@
 	}
 }
 
-static long bt_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
+static long bt_ioctl_locked(struct file *file, unsigned int cmd, unsigned long arg)
 {
 	int ret = 0, pwr_cntrl = 0;
 	int chipset_version = 0;
@@ -1199,6 +1227,19 @@
 	return ret;
 }
 
+static long bt_ioctl(struct file *file, unsigned int cmd, unsigned long arg)
+{
+	long ret;
+
+	mutex_lock(&bt_lifecycle_lock);
+	if (!btpdev || !bt_power_pdata)
+		ret = -ENODEV;
+	else
+		ret = bt_ioctl_locked(file, cmd, arg);
+	mutex_unlock(&bt_lifecycle_lock);
+	return ret;
+}
+
 static struct platform_driver bt_power_driver = {
 	.probe = bt_power_probe,
 	.remove = bt_power_remove,
R4_PATCH_0
check 850f80e7180980dfb4b139f2edf044432dfd5fe25b0ff6b3794afe9e2138f863 "$dist/btpower-lifecycle.patch"
patch --batch --forward --fuzz=0 -p1 -i "$dist/btpower-lifecycle.patch"
check fa738261717752bc5e0b5699bdcb7234569b2951b9f1e78685f8ee4fa6df0735 drivers/bluetooth/btpower.c
check fe664e7425b0828ee53e1cdacf616898c09444fb4c10df951c5755f9ad5b59e6 security/selinux/selinuxfs.c
cat > "$dist/K251-Enforcing.patch" <<'R4_PATCH_1'
--- a/security/selinux/selinuxfs.c
+++ b/security/selinux/selinuxfs.c
@@ -231,4 +231,10 @@
 		goto out;
 
+	/* Rakit 5: allow only a return to enforcing for diagnostic domains. */
+	if (new_value != 0) {
+		length = -EPERM;
+		goto out;
+	}
+
 	if (new_value != security_get_aps(state)) {
 		security_set_aps(state,new_value);
@@ -289,4 +295,10 @@
 		goto out;
 
+	/* Rakit 5: allow only a return to enforcing for diagnostic domains. */
+	if (new_value != 0) {
+		length = -EPERM;
+		goto out;
+	}
+
 	if (new_value != security_get_asus(state)) {
 		security_set_asus(state,new_value);
@@ -346,4 +358,10 @@
 	if (sscanf(page, "%d", &new_value) != 1)
 		goto out;
+
+	/* Rakit 5: allow only a return to enforcing for diagnostic domains. */
+	if (new_value != 0) {
+		length = -EPERM;
+		goto out;
+	}
 
 	if (new_value != security_get_debug(state)) {
R4_PATCH_1
check 8e8984068d22311506799ff9c02b8dbb6bc40bc42a128ce12249bf078dd6b18d "$dist/K251-Enforcing.patch"
patch --batch --forward --fuzz=0 -p1 -i "$dist/K251-Enforcing.patch"
check 838825bb44f98f8b2fabc1a0921ff00c78b7451211104e217c4a10e79524f2d1 security/selinux/selinuxfs.c
echo "R4 driver and diagnostic checks passed"
sed -i 's/Rakit5 WW242 K251 v2/Rakit5 WW242 K251 v6 PIE R4 AUDIT EARLY/' init/main.c
grep -Fq 'Rakit5 WW242 K251 v6 PIE R4 AUDIT EARLY' init/main.c || die 'Penanda tidak masuk.'
# Opt-in K251 AUDIT guard. No user device inputs.
cat > kernel/r5_logic.h <<'R5_LOGIC'
/* SPDX-License-Identifier: GPL-2.0-only */
/* Shared with the host tests. No parsing by substring. */
static int r5_value(const char *line, const char *name, const char *val)
{
	const size_t n = strlen(name), v = strlen(val);
	int seen = 0;
	while (*line) {
		const char *end;
		while (*line == ' ' || *line == '\t')
			line++;
		end = line + strcspn(line, " \t");
		if ((size_t)(end - line) >= n && !memcmp(line, name, n)) {
			if (seen || (size_t)(end - line) != n + v || memcmp(line + n, val, v))
				return -1;
			seen = 1;
		}
		line = end;
	}
	return seen;
}

static unsigned int r5_seconds(const char *line, bool phone, bool virt)
{
	int regular;
	if (!line || phone == virt || strchr(line, '"'))
		return 0;
	if (virt)
		return r5_value(line, "rakit5.qemu=", "isolated") == 1 &&
		       r5_value(line, "r5guard=", "vm18") == 1 ? 18 : 0;
	if (r5_value(line, "r5guard=", "ram12") != 1 ||
	    r5_value(line, "androidboot.hardware=", "qcom") != 1 ||
	    r5_value(line, "androidboot.slot_suffix=", "_a") != 1 ||
	    r5_value(line, "androidboot.flash.locked=", "0") < 0 ||
	    r5_value(line, "androidboot.force_normal_boot=", "1") != 1 ||
	    r5_value(line, "androidboot.vbmeta.device_state=", "unlocked") != 1)
		return 0;
	regular = r5_value(line, "androidboot.mode=", "normal");
	if (regular < 0 || strstr(line, "androidboot.mode=charger") ||
	    strstr(line, "androidboot.mode=recovery") ||
	    strstr(line, "androidboot.mode=fastboot") ||
	    strstr(line, "androidboot.bootmode=charger") ||
	    strstr(line, "androidboot.bootmode=recovery") ||
	    strstr(line, "androidboot.bootmode=fastboot"))
		return 0;
	return 720;
}

struct r5_sequence {
	unsigned int n;
	unsigned int last;
	bool pressed;
};

/* Three short taps, then one distinct hold, released before the OEM 3 s timer. */
static bool r5_edge(struct r5_sequence *s, unsigned int ms, bool press)
{
	unsigned int gap = ms - s->last;
	bool ok = false;
	if (ms < 3000 || ms > 65000 || press == s->pressed) {
		s->n = 0;
		s->pressed = false;
		s->last = ms;
		return false;
	}
	if (press) {
		if (s->n && (gap < 80 || gap > 1250))
			s->n = 0;
	} else if (s->n == 3) {
		ok = gap >= 1400 && gap <= 2400;
		s->n = 0;
	} else if (gap >= 70 && gap <= 600) {
		s->n++;
	} else {
		s->n = 0;
	}
	s->pressed = press;
	s->last = ms;
	return ok;
}

/* Positive, bounded evidence of a userspace loop. No persisted state. */
struct r5_faults {
	unsigned int last_ms;
	unsigned int count;
};

static void r5_record_fault(struct r5_faults *f, unsigned int ms)
{
	unsigned int gap = ms - f->last_ms;

	if (f->count && gap < 4000)
		return;
	if (gap > 40000)
		f->count = 0;
	if (f->count < 4)
		f->count++;
	f->last_ms = ms;
}

static bool r5_recent_loop(const struct r5_faults *f, unsigned int ms)
{
	return f->count == 4 && ms - f->last_ms <= 40000;
}
R5_LOGIC
cat > kernel/r5_early.c <<'R5_KERNEL'
// SPDX-License-Identifier: GPL-2.0-only
/* Rakit 5. Experimental, opt-in, one request per marked RAM boot.
 * No persist, no raw block IO, no slot selection and no change to panic paths.
 */
#include <linux/init.h>
#include <linux/kernel.h>
#include <linux/atomic.h>
#include <linux/jiffies.h>
#include <linux/kobject.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/reboot.h>
#include <linux/sched/signal.h>
#include <linux/spinlock.h>
#include <linux/string.h>
#include <linux/suspend.h>
#include <linux/syscalls.h>
#include <linux/sysfs.h>
#include <linux/workqueue.h>
#include "r5_logic.h"

enum { R5_OFF, R5_WAIT, R5_FINISHED, R5_REQUEST };
static atomic_t r5_state = ATOMIC_INIT(R5_OFF);
static unsigned long r5_start;
static DEFINE_SPINLOCK(r5_lock);
static struct r5_sequence r5_seq;
static void r5_attempt(struct work_struct *work);
static DECLARE_DELAYED_WORK(r5_timer, r5_attempt);
static DECLARE_WORK(r5_rescue, r5_attempt);

/* Process names only veto a reboot, they cannot request one. */
enum r5_hold { R5_CLEAR, R5_SERVER, R5_BLOCK };
static struct r5_faults r5_faults;
static unsigned long r5_end;
static bool r5_deferred;

static enum r5_hold r5_busy(void)
{
	struct task_struct *p;
	char name[TASK_COMM_LEN];
	enum r5_hold hold = R5_CLEAR;

	if (READ_ONCE(system_state) != SYSTEM_RUNNING)
		return R5_BLOCK;
	rcu_read_lock();
	for_each_process(p) {
		get_task_comm(name, p);
		if (!strcmp(name, "charger") || !strcmp(name, "fastbootd") ||
		    !strcmp(name, "recovery") || !strncmp(name, "update_engine", 13) ||
		    !strcmp(name, "otad")) {
			hold = R5_BLOCK;
			break;
		}
		if (!strcmp(name, "system_server"))
			hold = R5_SERVER;
	}
	rcu_read_unlock();
	return hold;
}

static bool r5_evidence(void)
{
	unsigned long flags;
	bool fresh;

	spin_lock_irqsave(&r5_lock, flags);
	fresh = r5_recent_loop(&r5_faults, jiffies_to_msecs(jiffies - r5_start));
	spin_unlock_irqrestore(&r5_lock, flags);
	return fresh && time_before(jiffies, r5_end);
}

static ssize_t r5_done(struct kobject *k, struct kobj_attribute *a,
		       const char *buf, size_t n)
{
	unsigned long flags;

	if (sysfs_streq(buf, "retry")) {
		/* Only Android init can attest a zygote restart. */
		if (!is_global_init(current))
			return -EPERM;
		if (atomic_read(&r5_state) == R5_WAIT) {
			spin_lock_irqsave(&r5_lock, flags);
			r5_record_fault(&r5_faults, jiffies_to_msecs(jiffies - r5_start));
			spin_unlock_irqrestore(&r5_lock, flags);
		}
		return n;
	}
	if (!sysfs_streq(buf, "done"))
		return -EINVAL;
	if (atomic_cmpxchg(&r5_state, R5_WAIT, R5_FINISHED) == R5_WAIT) {
		cancel_delayed_work(&r5_timer);
		pr_info("R5EARLY stopped by boot completion\n");
	}
	return n;
}
static struct kobj_attribute r5_ack =
	__ATTR(r5_boot_done, 0200, NULL, r5_done);

static void r5_attempt(struct work_struct *work)
{
	bool timer = work == &r5_timer.work;
	enum r5_hold hold;

	if (atomic_read(&r5_state) != R5_WAIT)
		return;
	hold = r5_busy();
	if (hold == R5_BLOCK || (timer && r5_deferred && !r5_evidence()))
		goto suppress;
	if (hold == R5_SERVER)
		goto busy_server;
	ksys_sync();
	if (!mutex_trylock(&system_transition_mutex))
		goto suppress;
	hold = r5_busy();
	if (hold != R5_CLEAR || (timer && r5_deferred && !r5_evidence())) {
		mutex_unlock(&system_transition_mutex);
		if (hold == R5_SERVER)
			goto busy_server;
		goto suppress;
	}
	if (atomic_cmpxchg(&r5_state, R5_WAIT, R5_REQUEST) == R5_WAIT) {
		pr_emerg("R5EARLY request bootloader (%s)\n",
			 work == &r5_rescue ? "key" : "timer");
		kernel_restart("bootloader");
	}
	mutex_unlock(&system_transition_mutex);
	return;
busy_server:
	/* Only the timer may poll, only within the original boot window.
	 * Recheck every veto, even after sync. Never reboot over a live server.
	 */
	if (timer && r5_evidence() && atomic_read(&r5_state) == R5_WAIT) {
		if (!r5_deferred)
			pr_info("R5EARLY repeated faults: waiting for server exit\n");
		r5_deferred = true;
		if (schedule_delayed_work(&r5_timer, msecs_to_jiffies(250)))
			return;
	}
suppress:
	if (atomic_cmpxchg(&r5_state, R5_WAIT, R5_FINISHED) == R5_WAIT)
		pr_info("R5EARLY inhibited: userspace or transition\n");
}

/* Called only by the built-in PMIC volume-down driver, never by uinput. */
void r5_volume_down(bool pressed);
void r5_volume_down(bool pressed)
{
	unsigned long flags, start, elapsed;
	bool hit;

	if (atomic_read(&r5_state) != R5_WAIT)
		return;
	start = READ_ONCE(r5_start);
	elapsed = jiffies - start;
	if (elapsed > 65 * HZ)
		return;
	spin_lock_irqsave(&r5_lock, flags);
	hit = r5_edge(&r5_seq, jiffies_to_msecs(elapsed), pressed);
	spin_unlock_irqrestore(&r5_lock, flags);
	if (hit)
		schedule_work(&r5_rescue);
}

static int __init r5_start_guard(void)
{
	unsigned int sec = r5_seconds(saved_command_line,
				      of_machine_is_compatible("qcom,lahaina"),
				      of_machine_is_compatible("linux,dummy-virt"));
	if (!sec) {
		pr_info("R5EARLY disabled\n");
		return 0;
	}
	if (!kernel_kobj || sysfs_create_file(kernel_kobj, &r5_ack.attr)) {
		pr_warn("R5EARLY disabled: no cancellation channel\n");
		return 0;
	}
	WRITE_ONCE(r5_start, jiffies);
	r5_end = r5_start + (sec + 45) * HZ;
	atomic_set(&r5_state, R5_WAIT);
	if (!schedule_delayed_work(&r5_timer, sec * HZ)) {
		atomic_set(&r5_state, R5_FINISHED);
		return 0;
	}
	pr_info("R5EARLY armed %u seconds\n", sec);
	return 0;
}
late_initcall(r5_start_guard);
R5_KERNEL
cat > "$build/r5_policy.c" <<'R5_HOST'
// SPDX-License-Identifier: GPL-2.0-only
#include <stdbool.h>
#include <string.h>
#include <assert.h>
#include <stdio.h>
#include "r5_logic.h"
#define BOARD_A "androidboot.hardware=qcom androidboot.slot_suffix=_a androidboot.force_normal_boot=1"
#define NORMAL BOARD_A " androidboot.vbmeta.device_state=unlocked"
#define OPT NORMAL " r5guard=ram12"
#define VM "rakit5.qemu=isolated r5guard=vm18"
static bool gesture(unsigned n, unsigned hold, unsigned t)
{
	struct r5_sequence v = { 0 };
	unsigned i;
	for (i=0; i<n; ++i) {
		assert(!r5_edge(&v,t,true));
		assert(!r5_edge(&v,t+200,false));
		t+=500;
	}
	assert(!r5_edge(&v,t,true));
	return r5_edge(&v,t+hold,false);
}
int main(void)
{
	struct r5_faults faults = { 0 };
	assert(!r5_recent_loop(&faults,0));
	r5_record_fault(&faults,660000);
	r5_record_fault(&faults,660100);
	assert(faults.count == 1);
	r5_record_fault(&faults,675000);
	r5_record_fault(&faults,690000);
	assert(!r5_recent_loop(&faults,690000));
	r5_record_fault(&faults,705000);
	assert(r5_recent_loop(&faults,720000));
	assert(r5_recent_loop(&faults,745000));
	assert(!r5_recent_loop(&faults,745001));
	r5_record_fault(&faults,745001);
	assert(faults.count == 1);
	assert(r5_seconds(NORMAL,1,0)==0);
	assert(r5_seconds(OPT,1,0)==720);
	assert(r5_seconds(OPT " androidboot.flash.locked=0",1,0)==720);
	assert(!r5_seconds(BOARD_A " r5guard=ram12",1,0));
	assert(!r5_seconds(BOARD_A " r5guard=ram12 androidboot.flash.locked=0",1,0));
	assert(!r5_seconds(BOARD_A " r5guard=ram12 androidboot.vbmeta.device_state=locked",1,0));
	assert(!r5_seconds(OPT " androidboot.bootmode=charger",1,0));
	assert(!r5_seconds(OPT " androidboot.bootmode=recovery",1,0));
	assert(r5_seconds(OPT " androidboot.mode=normal",1,0)==720);
	assert(!r5_seconds(OPT " androidboot.mode=recovery",1,0));
	assert(!r5_seconds(OPT " androidboot.mode=charger",1,0));
	assert(!r5_seconds(OPT " androidboot.mode=fastboot",1,0));
	assert(!r5_seconds(OPT " androidboot.flash.locked=1",1,0));
	assert(!r5_seconds(OPT " androidboot.slot_suffix=_b",1,0));
	assert(!r5_seconds(OPT " androidboot.force_normal_boot=0",1,0));
	assert(!r5_seconds(OPT " androidboot.vbmeta.device_state=locked",1,0));
	assert(!r5_seconds(OPT "x",1,0));
	assert(!r5_seconds(OPT " r5guard=ram12",1,0));
	assert(!r5_seconds(OPT,0,0));
	assert(!r5_seconds(OPT,0,1));
	assert(!r5_seconds(OPT,1,1));
	assert(!r5_seconds(VM,1,0));
	assert(!r5_seconds("r5guard=vm18",0,1));
	assert(r5_seconds(VM,0,1)==18);
	assert(gesture(3,1800,4500));
	assert(!gesture(2,1800,4500));
	assert(!gesture(3,3000,4500));
	assert(!gesture(3,500,4500));
	assert(!gesture(0,8000,4500));
	assert(!gesture(3,1800,64000));
	assert(!gesture(3,1800,0));
	puts("R5EARLY host policy 38 cases OK");
	return 0;
}
R5_HOST
printf '\nobj-y += r5_early.o\n' >> kernel/Makefile
python3 - <<'R5_ATTACH'
from pathlib import Path
p=Path("drivers/input/misc/qpnp-power-on.c")
src=p.read_text(encoding='latin1')
line="#include <linux/input.h>"
event="\tinput_report_key(pon->pon_input, cfg->key_code, key_status);"
if src.count(line)!=1 or src.count(event)!=1:
    raise SystemExit("Unexpected PMIC input source")
src=src.replace(line, line+"\nextern void r5_volume_down(bool pressed);")
src=src.replace(event, event+"\n\tif (cfg->key_code == KEY_VOLUMEDOWN && !!key_status != !!cfg->old_state)\n\t\tr5_volume_down(!!key_status);")
p.write_text(src,encoding='latin1')
R5_ATTACH
cp kernel/r5_early.c kernel/r5_logic.h "$build/r5_policy.c" "$dist/"
gcc -std=c11 -O2 -Wall -Wextra -Werror -I"$dist" "$dist/r5_policy.c" -o "$build/r5_check"
"$build/r5_check" | tee "$dist/host-test.txt"
# Keep the existing UTS release for the vendor modules. Identify our build using /proc/version.
printf '%s\n' '-18629-g6928989c2863' > .scmversion
kmake() {
    make "O=$out" LLVM=1 CC="$clang/bin/clang" LD="$clang/bin/ld.lld" \
        AR="$clang/bin/llvm-ar" STRIP="$clang/bin/llvm-strip" OBJCOPY="$clang/bin/llvm-objcopy" \
        NM="$clang/bin/llvm-nm" OBJDUMP="$clang/bin/llvm-objdump" OBJSIZE="$clang/bin/llvm-size" \
        READELF="$clang/bin/llvm-readelf" HOSTCC="$clang/bin/clang" HOSTCXX="$clang/bin/clang++" \
        HOSTAR="$clang/bin/llvm-ar" HOSTLD="$clang/bin/ld.lld" "$@"
}
kmake kirisakura_defconfig
# Pie lab only. Re-audit module CRCs and rt scheduling before any device test.
cp "$out/.config" "$build/before-audit.config"
# Separate experimental Pie target. Verify the resolved Kconfig before compilation.
bash scripts/config --file "$out/.config" --enable AUDIT --enable RT_GROUP_SCHED
kmake olddefconfig
for required in 'CONFIG_CGROUP_SCHED=y' 'CONFIG_RT_GROUP_SCHED=y' 'CONFIG_SCHED_WALT=y' \
        'CONFIG_ANDROID_BINDER_IPC=y' 'CONFIG_ANDROID_BINDERFS=y' \
        'CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"' \
        'CONFIG_COMPAT=y' 'CONFIG_FS_ENCRYPTION=y' 'CONFIG_DM_DEFAULT_KEY=y'; do
    grep -Fxq "$required" "$out/.config" || die "K251 Pie config unavailable. $required"
done
diff -u "$build/before-audit.config" "$out/.config" > "$dist/audit.diff" || [[ $? == 1 ]]
for key in 'CONFIG_AUDIT=y' 'CONFIG_AUDITSYSCALL=y' 'CONFIG_MACH_ASUS_ZS673KS=y' 'CONFIG_ARCH_LAHAINA=y' 'CONFIG_WIREGUARD=y' 'CONFIG_CLANG_VERSION=140007' \
           'CONFIG_LOCALVERSION="-Kirisakura_ANAKIN_T_1.0.1"' 'CONFIG_LOCALVERSION_AUTO=y' \
           'CONFIG_LTO_CLANG=y' 'CONFIG_THINLTO=y' 'CONFIG_CFI_CLANG=y' 'CONFIG_IKCONFIG=y' \
           'CONFIG_IKCONFIG_PROC=y' 'CONFIG_MODVERSIONS=y' 'CONFIG_SECURITY_SELINUX=y'; do
    grep -Fxq "$key" "$out/.config" || die "Konfigurasi tidak cocok. $key"
done
diff -u "$def" "$out/.config" > "$dist/config.diff" || [[ $? == 1 ]]
kmake -s prepare
release='5.4.251-Kirisakura_ANAKIN_T_1.0.1-18629-g6928989c2863'
grep -Fxq "#define UTS_RELEASE \"$release\"" "$out/include/generated/utsrelease.h" || die 'UTS_RELEASE berubah.'
echo "Building ARM64 Image for $release"
kmake "-j$jobs" -s Image
cp "$out/arch/arm64/boot/Image" "$dist/Image"
grep -aFq 'R5EARLY request bootloader' "$dist/Image" || die 'Penjaga tidak masuk.'
echo "IMAGE_BYTES=$(stat -c %s "$dist/Image")"
grep -aFq 'Rakit5 WW242 K251 v6 PIE R4 AUDIT EARLY' "$dist/Image" || die 'Penanda kernel tidak ada.'
grep -aFq "Linux version $release (rakit5@anakin-guard4)" "$dist/Image" || die 'Identitas kernel hasil build tidak sesuai.'
cp "$out/.config" "$dist/kernel.config"
sh scripts/extract-ikconfig "$dist/Image" > "$build/embedded.config"
cmp "$build/embedded.config" "$dist/kernel.config" || die "IKCONFIG bukan konfigurasi aktual."
printf '%s\n' "kernel=$krevision" "clang=$crevision" "gcc64=$r64" "gcc32=$r32" "wireguard=$wgrev" > "$dist/sumber.txt"
cp "$srcdir/identitas.patch" "$srcdir/build.sh" "$dist/"
# Try to provide the two loadable modules for ABI analysis. No installer is included.
if kmake "-j$jobs" -s modules; then
    find "$out" -type f \( -name focaltech_fts_rog2.ko -o -name sx932x_2nd.ko \) -exec cp '{}' "$dist/" \;
else
    echo '::warning::Module build incomplete. Do not use for installation.'
fi
if [[ -s "$out/Module.symvers" ]]; then cp "$out/Module.symvers" "$dist/"; fi
if [[ -s "$out/vmlinux.symvers" ]]; then cp "$out/vmlinux.symvers" "$dist/"; fi
# Keep exported symbol versions for local comparison with vendor modules.
if [[ -f "$out/vmlinux" ]]; then
    llvm-nm "$out/vmlinux" | awk '$3 ~ /^__crc_/ {print $1,$2,$3}' > "$dist/crc.txt"
fi
( cd "$dist" && sha256sum ./* > "$build/SHA256SUMS" && cp "$build/SHA256SUMS" . && cat SHA256SUMS )
echo 'K251 AUDIT for offline comparison only. Check module CRC and layout before any device test.'
