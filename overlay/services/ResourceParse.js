.pragma library

// Interfaces whose traffic also passes through a physical one: tunnels, bridges, containers.
var VIRTUAL = /^(lo|veth|docker|podman|cni|flannel|cali|br-|br\d|bridge|virbr|vnet|vmnet|vboxnet|tun|tap|wg|tailscale|zt|proton|nordlynx|mullvad|cscotun|ip6?tnl|sit|gre|dummy|ifb|bond|team|macvlan|macvtap|lxc|lxd|incus)/;

// {rx, tx} in bytes from /proc/net/dev. With a VPN up, every byte is in the tunnel's line and
// again in the Wi-Fi's line; count the physical ones only.
function traffic(raw) {
    var lines = String(raw || "").trim().split("\n");
    var physical = { rx: 0, tx: 0, count: 0 }, all = { rx: 0, tx: 0, count: 0 };
    for (var i = 2; i < lines.length; i++) {
        var colon = lines[i].indexOf(":");
        if (colon < 0) continue;
        var name = lines[i].slice(0, colon).trim();
        if (name === "lo") continue;
        var cols = lines[i].slice(colon + 1).trim().split(/\s+/);
        if (cols.length < 9) continue;
        var sums = VIRTUAL.test(name) ? [all] : [all, physical];
        for (var s = 0; s < sums.length; s++) {
            sums[s].rx += Number(cols[0]) || 0;
            sums[s].tx += Number(cols[8]) || 0;
            sums[s].count++;
        }
    }
    return physical.count ? physical : all;
}
