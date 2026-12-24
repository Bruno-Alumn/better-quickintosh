"""layers.py LOG: which layer surfaces a shell holds, from its log written with WAYLAND_DEBUG=1.
What is there without a panel open belongs into BASELINE_LAYERS (hypr/macos-windows.lua)."""
import re, sys
live={};seen={}
for line in open(sys.argv[1],errors='replace'):
    if line.startswith('@@'):
        print(line.strip(), sorted(live.values())); continue
    m=re.search(r'get_layer_surface\(new id zwlr_layer_surface_v1[#@](\d+), wl_surface[#@](\d+), .*?, (\d+), "([^"]*)"\)',line)
    if m: live[m[1]]=(m[4],int(m[3])); seen[m[4]]=1; continue
    m=re.search(r'zwlr_layer_surface_v1[#@](\d+)\.destroy\(\)',line)
    if m: live.pop(m[1],None)
print('ever',sorted(seen))
print('at the end', sorted(live.values()))
