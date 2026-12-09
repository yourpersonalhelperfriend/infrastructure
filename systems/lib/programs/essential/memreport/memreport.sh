# how much RAM is really taken, counting ZFS's ARC as free (it shrinks when apps need memory).
# the kernel's "available" leaves the ARC out, so on ZFS hosts `free` makes memory look fuller than it is
kb() { awk -v k="$1" '$1==k":" {print $2}' /proc/meminfo; }
total=$(kb MemTotal); avail=$(kb MemAvailable)
arc=0; arcmin=0
if [ -r /proc/spl/kstat/zfs/arcstats ]; then
  arc=$(awk '$1=="size" {print int($3/1024)}' /proc/spl/kstat/zfs/arcstats)
  arcmin=$(awk '$1=="c_min" {print int($3/1024)}' /proc/spl/kstat/zfs/arcstats)
fi
reclaim=$(( arc > arcmin ? arc - arcmin : 0 ))
used=$(( total - avail - reclaim ))
g() { awk -v k="$1" 'BEGIN {printf "%5.1f GiB", k/1048576}'; }
echo "total            $(g "$total")"
echo "really used      $(g "$used")   (won't be freed automatically)"
echo "free for apps    $(g $(( avail + reclaim )))   (kernel 'available' + ARC that can shrink)"
echo "  ZFS ARC        $(g "$arc")   (min $(g "$arcmin") stays)"
echo
echo "biggest processes (resident):"
ps -eo rss,comm --sort=-rss | awk 'NR>1 && NR<=8 {printf "  %5.1f GiB  %s\n", $1/1048576, $2}'
