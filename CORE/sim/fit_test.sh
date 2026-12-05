#!/bin/bash
# fit_test.sh [fit.vhd]: the HDMI fit (lynx_hdmi_fit.vhd, or the given copy) for every HDMI mode
# and orientation, against an independent computation in exact fractions: the largest
# rectangle of the Lynx shape (160 x 102, or 102 x 160 upright) on the screen's physical shape
# (the InfoFrame aspect, the "5:4" 576p mode as 5:4), an integer scale on square-pixel screens
# when it reaches 98 % of that, centred. Prints PASS or FAIL. Run under nice and ulimit -v.
set -e
SIM=$(cd "$(dirname "$0")" && pwd)
CORE=$(dirname "$SIM")
FIT=${1:-$CORE/vhdl/lynx_hdmi_fit.vhd}
D=${FIT_WORK:-$SIM/work/fit}
source ${VIVADO_SETTINGS:-/opt/amd/2025.2/Vivado/settings64.sh} > /dev/null
mkdir -p "$D"; cd "$D"
xvhdl --2008 "$CORE/../M2M/vhdl/av_pipeline/video_modes_pkg.vhd" "$FIT" "$SIM/tb_fit.vhd" > xvhdl.log 2>&1 ||
    { grep ERROR xvhdl.log | head -5; echo "fit_test: FAIL (compile)"; exit 1; }
xelab -debug off tb_fit -s tb_fit > xelab.log 2>&1 || { grep ERROR xelab.log | head -5; echo "fit_test: FAIL (elaborate)"; exit 1; }
xsim tb_fit -R 2>&1 | grep "^FIT" > fit.txt || true
python3 -I - fit.txt <<'PY'
import sys
from fractions import Fraction as F
modes = {  # name: H, V, physical aspect
    'c_video_hdmi_16_9_50': (1280, 720, F(16, 9)), 'c_video_hdmi_16_9_60': (1280, 720, F(16, 9)),
    'c_video_hdmi_4_3_50': (720, 576, F(4, 3)), 'c_video_hdmi_5_4_50': (720, 576, F(5, 4)),
    'c_video_hdmi_640_60': (640, 480, F(4, 3)), 'c_video_hdmi_720_5994': (720, 480, F(4, 3)),
    'c_video_svga_800_60': (800, 600, F(4, 3))}
def rnd(x):                      # round half up
    return int(x + F(1, 2))
def expect(H, V, A, sw, sh):
    par = A * V / H              # width of a screen pixel / its height
    w, h = rnd(F(sw, sh) * V / par), V
    if w > H:
        w, h = H, rnd(H * par / F(sw, sh))
    if par == 1:
        n = min(H // sw, V // sh)
        if n >= 1 and n * sh * 50 >= h * 49:
            w, h = n * sw, n * sh
    l, t = (H - w) // 2, (V - h) // 2
    return [l, l + w - 1, t, t + h - 1]
got = [l.split() for l in open(sys.argv[1])]
bad = 0
for g in got:
    name, p = g[1].lower(), int(g[2])
    H, V, A = modes[name]
    e = expect(H, V, A, 102, 160) if p else expect(H, V, A, 160, 102)
    r = [int(x) for x in g[3:7]]
    ok = (r == e)
    bad += not ok
    print('%-22s %-9s %4d x %3d at (%3d, %3d)%s' % (name, 'portrait' if p else 'landscape', r[1] - r[0] + 1,
          r[3] - r[2] + 1, r[0], r[2], '' if ok else '   EXPECTED %d x %d at (%d, %d)' % (e[1] - e[0] + 1, e[3] - e[2] + 1, e[0], e[2])))
if len(got) != 14:
    bad += 1
    print('expected 14 lines, got %d' % len(got))
print('fit_test: %s' % ('PASS' if bad == 0 else 'FAIL (%d)' % bad))
sys.exit(1 if bad else 0)
PY
