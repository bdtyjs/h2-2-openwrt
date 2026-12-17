"""Offline tests of the public hook templates, using shell stubs only."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess

root = Path(__file__).resolve().parents[1]
chains = ["openclash", "openclash_mangle", "openclash_dns_redirect"]
mac = "02:" + ":".join(["00"] * 4 + ["01"])

# No actual nftables, sysfs, UCI or /etc access.
stubs = r'''
flock() { :; }
uci() {
    case "$3" in
        network.lan.device) echo br-lan ;;
        network.lan.ipaddr) echo 192.168.50.1 ;;
        wireless.*) echo lan ;;
        *.proxy_mode) echo rule ;;
        *.router_self_proxy) echo 0 ;;
        *.lan_ac_mode) echo 1 ;;
        *.lan_ac_white_ips) cat pool ;;
        *) return 1 ;;
    esac
}
nft() {
    case "$1" in
        -a) cat "$6" ;;
        -c) [ ! -e reject ] || return 1; cp "$3" checked ;;
        -f) cmp checked "$2" && cp "$2" applied ;;
        *) exit 99 ;;
    esac
}
'''

def run(path, work, mode, success=True):
    for item in ("applied", "checked"):
        (work / item).unlink(missing_ok=True)
    script = (root / path).read_text()
    script = (script.replace("/tmp/sysinfo/board_name", "board")
              .replace("/sys/class/net/br-lan", ".")
              .replace("/etc/openclash/custom/h2-wan.mac", "mac")
              .replace("/tmp/", "./"))
    assert "/sys/" not in script and "/etc/" not in script
    res = subprocess.run(["sh", "-c", stubs + script, "test", mode], cwd=work,
                         text=True, capture_output=True)
    assert (res.returncode == 0) == success, (mode, res.stderr)
    if not success or mode == "check":
        assert not (work / "applied").exists()
    batch = work / ("checked" if mode == "check" else "applied")
    return batch.read_text().splitlines() if batch.exists() else []

def simulate(path, tcl):
    with TemporaryDirectory() as name:
        d = Path(name)
        (d / "board").write_text("tcl,t30-pro\n")
        (d / "mac").write_text(mac + "\n")
        (d / "pool").write_text("192.168.50.0/24\n")
        for c in chains:
            (d / c).write_text('counter return comment "unrelated" # handle 90\n')
        plan = run(path, d, "check")
        assert len(plan) == (3 if tcl else 7)
        assert all(line.startswith("insert rule inet fw4 ") for line in plan)
        if tcl:
            assert all('iifname "br-lan" ether saddr ' + mac in line for line in plan)
        else:
            assert sum("ip saddr != 192.168.50.0/24" in s for s in plan) == 3
            assert sum("udp dport 53" in s for s in plan) == 1
        (d / "reject").touch()
        run(path, d, "apply", False)
        (d / "reject").unlink()
        assert run(path, d, "apply") == plan
        for i, rule in enumerate(plan, 1):
            _, _, _, _, chain, body = rule.split(" ", 5)
            f = d / chain
            f.write_text(body.replace("counter ", "counter packets 1 bytes 64 ")
                         + f" # handle {i}\n" + f.read_text())
        rerun = run(path, d, "apply")
        delete = run(path, d, "remove")
        assert len(delete) == len(plan)
        assert all(s.startswith("delete rule ") and not s.endswith(" 90") for s in delete)
        expected = [s for chain in chains for s in delete + plan if s.split()[4] == chain]
        assert rerun == ([] if tcl else expected)
        if tcl:
            for invalid in ["", "0" * 17, mac.replace("02:", "01:"), mac + "; edit"]:
                (d / "mac").write_text(invalid)
                run(path, d, "apply", False)
            (d / "mac").write_text(mac)
        else:
            (d / "pool").write_text("192.168.77.0/24\n")
            run(path, d, "apply", False)
            (d / "pool").write_text("192.168.50.0/24\n")
        (d / chains[0]).unlink()
        run(path, d, "apply", False)
        print("PASS", path, "check / apply / rerun / remove / invalid / missing chain")

simulate("network/h2-lan-scope.sh", False)
simulate("tcl/tcl-h2-direct.sh", True)
