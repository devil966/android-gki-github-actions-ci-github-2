#!/system/bin/sh

LOG=/data/local/tmp/memcomp_tune.log
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 120 ]; do
    sleep 1
    i=$((i + 1))
done
sleep 10

{
    echo "time=$(date '+%Y-%m-%dT%H:%M:%S%z') uid=$(id -u)"
    if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control; then
        echo bbr > /proc/sys/net/ipv4/tcp_congestion_control
    fi
    # Set default qdisc for newly created network queues to fq (do not override vendor mq hardware queues)
    if [ -w /proc/sys/net/core/default_qdisc ]; then
        echo fq > /proc/sys/net/core/default_qdisc 2>/dev/null || true
    fi
    if [ -w /sys/kernel/mm/lru_gen/enabled ]; then
        echo 0x3 > /sys/kernel/mm/lru_gen/enabled
    fi
    printf 'congestion='
    cat /proc/sys/net/ipv4/tcp_congestion_control
    printf 'default_qdisc='
    cat /proc/sys/net/core/default_qdisc
    printf 'lru_gen='
    cat /sys/kernel/mm/lru_gen/enabled
    printf 'compressor='
    cat /sys/kernel/mm/memcomp/compressor
} >> "$LOG" 2>&1