#!/bin/sh
# Galaxy Note 5 (Exynos 7420) Universal Stability Guardrail for Ubuntu Touch / CometKernel-7420
# Prevents SError 0xbf004001 kernel panics on ALL Note 5 silicon bins (ASV 0-15):
#   1) Dynamically restores this chip's exact Samsung factory ASV voltages from debugfs asv_group
#   2) Hard-caps BIG Cortex-A57 cluster to stock 2.0 GHz & Mali-T760 GPU to stock 772 MHz
#   3) Sets safe IPA thermal target to 48 C
#   4) Auto-clears Mali GPU boost_egl_min_lock bug (172386052 stuck in PM_QOS_CLUSTER1_FREQ_MIN)

restore_factory_voltages() {
    C1V=/sys/devices/system/cpu/cpufreq/mp-cpufreq/cluster1_volt_table
    C0V=/sys/devices/system/cpu/cpufreq/mp-cpufreq/cluster0_volt_table
    ASV=""
    for p in /sys/kernel/debug/asv_group /d/asv_group; do
        [ -r "$p" ] && ASV="$p" && break
    done

    if [ -n "$ASV" ] && [ -w "$C1V" ]; then
        awk '$1=="VDD_CL1" && $3=="freq" && $6=="volt" {
            f=$5+0; v=$8; gsub(/[^0-9]/,"",v); v=v+0;
            if (f>=800000 && f<=2100000 && v>=650000 && v<=1250000) print f, v;
        }' "$ASV" | while read -r f v; do
            echo "$f $v" > "$C1V" 2>/dev/null || true
        done
        echo "2200000 1100000" > "$C1V" 2>/dev/null || true
        echo "2304000 1125000" > "$C1V" 2>/dev/null || true
        echo "2400000 1150000" > "$C1V" 2>/dev/null || true
    elif [ -w "$C1V" ] && [ ! -f /run/.n5_volt_restored ]; then
        awk '{ f=$1+0; v=$2+25000; if (v>1200000) v=1200000; if (f>=800000) print f, v }' "$C1V" | while read -r f v; do
            echo "$f $v" > "$C1V" 2>/dev/null || true
        done
    fi

    if [ -n "$ASV" ] && [ -w "$C0V" ]; then
        awk '$1=="VDD_CL0" && $3=="freq" && $6=="volt" {
            f=$5+0; v=$8; gsub(/[^0-9]/,"",v); v=v+0;
            if (f>=400000 && f<=1500000 && v>=600000 && v<=1250000) print f, v;
        }' "$ASV" | while read -r f v; do
            echo "$f $v" > "$C0V" 2>/dev/null || true
        done
    elif [ -w "$C0V" ] && [ ! -f /run/.n5_volt_restored ]; then
        awk '{ f=$1+0; v=$2+25000; if (v>1200000) v=1200000; if (f>=400000) print f, v }' "$C0V" | while read -r f v; do
            echo "$f $v" > "$C0V" 2>/dev/null || true
        done
    fi
    touch /run/.n5_volt_restored 2>/dev/null || true
}

apply_limits() {
    restore_factory_voltages
    echo 2000000 > /sys/devices/system/cpu/cpufreq/mp-cpufreq/cluster1_max_freq 2>/dev/null || true
    echo 2000000 > /sys/power/cpufreq_max_limit 2>/dev/null || true
    echo 2000000 > /sys/devices/system/cpu/cpu4/cpufreq/scaling_max_freq 2>/dev/null || true
    echo 772 > /sys/kernel/gpu/gpu_max_clock 2>/dev/null || true
    echo 772 > /sys/devices/14ac0000.mali/dvfs_max_lock 2>/dev/null || true
    echo 48 > /sys/power/ipa/control_temp 2>/dev/null || true

    MIN_CUR=$(cat /sys/devices/system/cpu/cpufreq/mp-cpufreq/cluster1_min_freq 2>/dev/null)
    if [ -n "$MIN_CUR" ] && [ "$MIN_CUR" -gt 2100000 ] 2>/dev/null; then
        echo 0 > /sys/devices/14ac0000.mali/dvfs 2>/dev/null || true
        echo 1 > /sys/devices/14ac0000.mali/dvfs 2>/dev/null || true
    fi
}

apply_limits
while true; do
    sleep 5
    MIN_CUR=$(cat /sys/devices/system/cpu/cpufreq/mp-cpufreq/cluster1_min_freq 2>/dev/null)
    if [ -n "$MIN_CUR" ] && [ "$MIN_CUR" -gt 2100000 ] 2>/dev/null; then
        echo 0 > /sys/devices/14ac0000.mali/dvfs 2>/dev/null || true
        echo 1 > /sys/devices/14ac0000.mali/dvfs 2>/dev/null || true
    fi
    C1MAX=$(cat /sys/devices/system/cpu/cpufreq/mp-cpufreq/cluster1_max_freq 2>/dev/null)
    if [ -n "$C1MAX" ] && [ "$C1MAX" -gt 2000000 ] 2>/dev/null; then
        echo 2000000 > /sys/devices/system/cpu/cpufreq/mp-cpufreq/cluster1_max_freq 2>/dev/null || true
        echo 2000000 > /sys/devices/system/cpu/cpu4/cpufreq/scaling_max_freq 2>/dev/null || true
    fi
    GMAX=$(cat /sys/kernel/gpu/gpu_max_clock 2>/dev/null)
    if [ -n "$GMAX" ] && [ "$GMAX" -gt 772 ] 2>/dev/null; then
        echo 772 > /sys/kernel/gpu/gpu_max_clock 2>/dev/null || true
        echo 772 > /sys/devices/14ac0000.mali/dvfs_max_lock 2>/dev/null || true
    fi
done
