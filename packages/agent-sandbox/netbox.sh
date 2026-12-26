# netbox [--internet | --target CIDR] [--host-port PORT]... [--publish PORT]... -- COMMAND...
# Runs COMMAND in a network of its own, which never reaches the LAN, Tailscale or
# this machine, apart from the --host-port ports on localhost. Without a mode
# there is no other network. --publish makes a port of COMMAND reachable on
# localhost here. COMMAND gets root in this network, so it must drop its
# capabilities before running anything untrusted, or that could undo the rules.
mode=offline target='' from=() to=()
while [[ $# -gt 0 ]]; do
  case $1 in
    --internet) mode=internet; shift ;;
    --target) mode=target target=$2; shift 2 ;;
    --host-port) from+=("$2"); shift 2 ;;
    --publish) to+=("127.0.0.1/$2"); shift 2 ;;
    --) shift; break ;;
    *) echo "netbox: unknown option $1" >&2; exit 2 ;;
  esac
done

case $mode in
  offline) allow='' ;;
  # Everything that is not public, including Tailscale's 100.64.0.0/10.
  internet) allow='ip daddr != { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8,
    169.254.0.0/16, 172.16.0.0/12, 192.0.0.0/24, 192.168.0.0/16, 198.18.0.0/15,
    224.0.0.0/3 } accept' ;;
  target)
    [[ $target =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}(/[0-9]{1,2})?$ ]] ||
      { echo "netbox: the target must look like 10.10.14.0/24" >&2; exit 2; }
    allow="ip daddr $target accept" ;;
esac
# IPv6 stays off: devices at home have public IPv6 addresses.
rules="table inet netbox {
  chain out {
    type filter hook output priority 0; policy drop;
    oifname lo accept
    $allow
  }
}"

join() { local IFS=,; if [[ $# -gt 0 ]]; then echo "$*"; else echo none; fi; }
# Without explicit values, pasta would forward every port of this machine.
# shellcheck disable=SC2016 # expanded by the inner bash
exec pasta --quiet --config-net --ipv4-only --no-map-gw --host-lo-to-ns-lo \
  --tcp-ns "$(join "${from[@]}")" --udp-ns none \
  --tcp-ports "$(join "${to[@]}")" --udp-ports none \
  -- bash -euc 'nft -f - <<<"$1"; shift
    # pasta leaves its own sockets open, and they belong to the network outside.
    for fd in /proc/self/fd/*; do
      fd=${fd##*/}; if ((fd > 2 && fd != 255)); then exec {fd}>&-; fi
    done
    exec "$@"' netbox "$rules" "$@"
