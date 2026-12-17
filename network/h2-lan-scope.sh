#!/bin/sh
# Only modify our own tagged returns inside the OpenClash IPv4 chains.
set -eu
umask 077
mode=${1:-check}
case "$mode" in apply|check|remove) ;; *) exit 2 ;; esac
if [ "$mode" != remove ]; then
    for pair in network.lan.device=br-lan network.lan.ipaddr=192.168.50.1 \
        wireless.h2_2g.network=lan wireless.h2_5g.network=lan \
        openclash.config.proxy_mode=rule openclash.config.router_self_proxy=0 \
        openclash.config.lan_ac_mode=1 openclash.config.lan_ac_white_ips=192.168.50.0/24
    do
        key=${pair%%=*}
        [ "$(uci -q get "$key")" = "${pair#*=}" ] ||
            { echo "Unexpected UCI value for $key" >&2; exit 1; }
    done
fi
exec 9>/tmp/h2-lan-scope.lock
flock -x 9
dir=$(mktemp -d /tmp/h2-lan-scope.XXXXXX)
trap 'rm -f "$dir/current" "$dir/rules"; rmdir "$dir"' EXIT
: > "$dir/rules"
for chain in openclash openclash_mangle openclash_dns_redirect; do
    if ! nft -a list chain inet fw4 "$chain" > "$dir/current"; then
        [ "$mode" = remove ] && continue
        exit 1
    fi
    if [ "$mode" != remove ] && grep -Eq 'br-h2test|192\.168\.77\.0/24|H2 wired bypass|H2 LAN scope' "$dir/current"; then
        echo 'Remove the old custom hook and rebuild the OpenClash chains first' >&2
        exit 1
    fi
    awk -v c="$chain" '/comment "h2-lan-scope"/ && $(NF-1)=="handle" && $NF~/^[0-9]+$/ {
        print "delete rule inet fw4 " c " handle " $NF
    }' "$dir/current" >> "$dir/rules"
    [ "$mode" != remove ] || continue
    # insert puts each rule at the head. Check the interface first.
    {
        if [ "$chain" = openclash_mangle ]; then
            printf 'insert rule inet fw4 %s udp dport 53 counter return comment "h2-lan-scope"\n' "$chain"
        fi
        printf 'insert rule inet fw4 %s ip saddr != 192.168.50.0/24 counter return comment "h2-lan-scope"\n' "$chain"
        printf 'insert rule inet fw4 %s iifname != "br-lan" counter return comment "h2-lan-scope"\n' "$chain"
    } >> "$dir/rules"
done
if [ -s "$dir/rules" ]; then
    nft -c -f "$dir/rules"
    if [ "$mode" = check ]; then cat "$dir/rules"; else nft -f "$dir/rules"; fi
fi
