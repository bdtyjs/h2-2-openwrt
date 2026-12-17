#!/bin/sh
# TCL T30 Pro. All frames routed from the H2 WAN bypass only OpenClash.
# Dynamic leases and the addresses of IPv6 clients can change.
set -eu
umask 077
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
mode=${1:-check}
case $mode in check|apply|remove) ;; *) exit 2;; esac
[ "$(cat /tmp/sysinfo/board_name)" = tcl,t30-pro ]
[ -d /sys/class/net/br-lan ]
# The private MAC stays on the router. Removal must also work after a MAC change.
if [ "$mode" != remove ]; then
   mac=$(cat /etc/openclash/custom/h2-wan.mac)
   [ "${#mac}" -eq 17 ] && [ "$mac" != 00:00:00:00:00:00 ] &&
       printf '%s\n' "$mac" | grep -Eq '^[0-9a-f][02468ace](:[0-9a-f]{2}){5}$' ||
       { echo 'Expected one lowercase, unicast WAN MAC' >&2; exit 2; }
fi
tag='tcl-h2-direct'
exec 9>/tmp/tcl-h2-direct.lock
flock -x 9
dir=$(mktemp -d /tmp/h2-direct.XXXXXX)
cleanup() {
   for f in "$dir/rules" "$dir/current"; do [ ! -f "$f" ] || rm "$f"; done
   rmdir "$dir"
}
trap cleanup EXIT
: > "$dir/rules"
count=0
for chain in openclash openclash_dns_redirect openclash_mangle openclash_v6 openclash_mangle_v6 openclash_dns_redirect_v6; do
   nft -a list chain inet fw4 "$chain" >"$dir/current" 2>/dev/null || continue
   case $chain in *_v6) ;; *) count=$((count + 1));; esac
   if [ "$mode" != remove ] && awk -v tag="comment \"$tag\"" -v m="$mac" '
     /# handle [0-9]+/ && $1!="chain" && $1!="table" && $1!="type" && !seen {
       seen=1
       if(index($0,tag) && index($0,"iifname \"br-lan\"") && index($0,"ether saddr " m) && index($0," return "))ok=1
     }
     index($0,tag){n++}
     END {exit !(ok && n==1)}
   ' "$dir/current"; then continue; fi
   awk -v tag="comment \"$tag\"" -v c="$chain" '
     index($0,tag) && $(NF-1)=="handle" && $NF~/^[0-9]+$/ {
        print "delete rule inet fw4 " c " handle " $NF
     }' "$dir/current" >>"$dir/rules"
   if [ "$mode" != remove ]; then
      printf 'insert rule inet fw4 %s iifname "br-lan" ether saddr %s counter return comment "%s"\n' "$chain" "$mac" "$tag" >>"$dir/rules"
   fi
done
if [ "$mode" != remove ] && [ "$count" -ne 3 ]; then
   echo 'Expected OpenClash IPv4 TCP, UDP and DNS chains' >&2
   exit 1
fi
if [ -s "$dir/rules" ]; then
   nft -c -f "$dir/rules"
   if [ "$mode" = check ]; then
       echo 'Validated proposed changes. No rules were applied.'
   else
       nft -f "$dir/rules"
   fi
elif [ "$mode" = check ]; then
   echo 'Rules already in place.'
fi
