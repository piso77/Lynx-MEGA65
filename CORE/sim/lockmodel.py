#!/usr/bin/env python3
# lockmodel.py: a line-level model of the P2 timing of CORE/rtl/lynx_core.sv (no HDL): the canvas
# genlock to the HDMI vsync and "Sync core to 60 Hz" with its lock window. It gives the numbers
# behind the limits of the xsim bench (tb_lynx.sv: +expect_smooth, +expect_locked, +expect_free)
# for random phases of the HDMI vsync against the core:
#   - where the canvas frame starts before the HDMI vsync, locked (the window of the whole-line
#     genlock), and how many frames the genlock needs to get there;
#   - the spread of the Lynx frame end to the next HDMI vsync over 11 locked frames, and how
#     many frames the sync needs to lock (buffered: release at canvas line 241, unbuffered: 121);
#   - the same spread for a Lynx running free (sync off);
#   - P3: the lock-in fix (fix=True): a Lynx frame that ends more than JITTER lines past the release
#     line is held until the release line of the next canvas frame (one repeated frame), so the sync
#     locks at once; the model also counts such holds once locked (there must be none).
# Times in core clocks (64.1667 MHz, the bench's 15.584 ns). Run: python3 -I lockmodel.py
import bisect
import random

CLK = 15.584                      # ns, the bench's core clock period
LINE = 4064                       # clocks per canvas line (508 pixels x 8)
V_NAT, GL_LEAD = 260, 100         # lynx_core.sv: natural canvas frame, genlock lead
H720 = 1237500 * 13.468 / CLK     # HDMI frame in core clocks: 720p 60 Hz (74.25 MHz)
H576 = 540000 * 37.037 / CLK      # 576p 50 Hz (27 MHz)
P60 = 16.6512e6 / CLK             # a 59.90 Hz Lynx game at 64.1667 MHz (bench: 16.6512 ms free)
P50 = 19.896e6 / CLK              # a 50.13 Hz game (50.26 Hz at 64.1667 MHz)
JITTER = 2                        # lynx_core.sv SYNC_JITTER: lines past the release line that a lock allows


def canvas(hdmi, v0, nframes):
    """Lines of the canvas readout: [(start, end, y)], frame starts, HDMI vsyncs."""
    lines, starts, vsyncs = [], [0.0], []
    t, y, since, hperiod, nextv = 0.0, 0, 1023, 0, v0
    while len(starts) < nframes:
        s, e = t, t + LINE
        while nextv <= e:                       # an HDMI vsync in this line: restart the count
            vsyncs.append(nextv)
            hperiod, since, nextv = since, 0, nextv + hdmi
        lines.append((s, e, y))
        genlock = 250 <= hperiod <= 400 and since <= 400
        if y == V_NAT - 1:                      # the last line: repeat it until GL_LEAD before
            ny = 0 if (not genlock or since + GL_LEAD >= hperiod) else y
        else:
            ny = y + 1
        if since != 1023:
            since += 1
        if ny == 0 and y != 0:
            starts.append(e)
        t, y = e, ny
    return lines, starts, vsyncs


def lynx(lines, starts, period, release, sync, fix=False, t0=None):
    """Frame ends of the Lynx and whether each one paused it (lynx_core.sv: syncpaused); with fix,
    also the indices of the frame ends that the lock-in fix held over a canvas frame start."""
    lstart = [l[0] for l in lines]
    ends, paused, wraps = [], [], []
    f, lynx_period = (3.0 * LINE if t0 is None else t0), 0x3FFFFF
    while f < lines[-1][1] - 3 * max(period, LINE * 270):
        i = bisect.bisect_right(lstart, f) - 1
        y = lines[i][2]
        k = bisect.bisect_right(starts, f) - 1
        cv_period = starts[k] - starts[k - 1] if k >= 1 else 0
        lock = sync and lynx_period <= cv_period and lynx_period >= cv_period - cv_period // 64
        lynx_period = period
        ends.append(f)
        if fix and lock and y > release + JITTER:   # P3: hold until the next canvas frame
            paused.append(True)
            wraps.append(len(ends) - 1)
            while lines[i][2] != 0:
                i += 1
            while lines[i][2] <= release:
                i += 1
            f = lines[i][0] + period
        elif y > release or not lock:           # past the release line: no pause
            paused.append(False)
            f += period
        else:                                   # paused until the readout passes the release line
            paused.append(True)
            while lines[i][2] <= release:
                i += 1
            f = lines[i][0] + period
    return (ends, paused, wraps) if fix else (ends, paused)


def to_next(times, vsyncs):
    out = []
    for x in times:
        j = bisect.bisect_right(vsyncs, x)
        if j < len(vsyncs):
            out.append(vsyncs[j] - x)
    return out


def spread(seq, n):
    return max(max(seq[i:i + n]) - min(seq[i:i + n]) for i in range(len(seq) - n + 1))


def main():
    rnd = random.Random(1)
    ln_us = LINE * CLK / 1000
    print(f"one canvas line = {ln_us:.2f} us")
    for name, hdmi in (("720p 60 Hz", H720), ("576p 50 Hz", H576)):
        lo, hi, settle = 1e9, -1e9, 0
        for _ in range(80):
            lines, starts, vs = canvas(hdmi, 1000 + rnd.random() * hdmi, 120)
            ph = [p / LINE for p in to_next(starts, vs)]
            first = next(i for i in range(len(ph)) if spread(ph[i:i + 10], 10) < 2.0)
            settle = max(settle, first)
            lo, hi = min(lo, min(ph[first:])), max(hi, max(ph[first:]))
        print(f"{name}: genlocked canvas frame start {lo:.2f} .. {hi:.2f} lines before the HDMI vsync "
              f"(window {hi - lo:.3f} lines); settled after at most {settle} frames")
    for name, hdmi, period in (("720p 60 Hz, 59.90 Hz game", H720, P60), ("576p 50 Hz, 50.13 Hz game", H576, P50)):
        for release in (240, 120):
            worst, lockin = 0.0, []
            for _ in range(80):
                lines, starts, vs = canvas(hdmi, 1000 + rnd.random() * hdmi, 900 if release == 120 else 300)
                ends, paused = lynx(lines, starts, period, release, True)
                if True not in paused:
                    lockin.append(len(paused))
                    continue
                k = paused.index(True)
                lockin.append(k)
                worst = max(worst, spread(to_next(ends[k + 1:], vs), 11))
            lockin.sort()
            print(f"{name}, release line {release + 1}: locked spread over 11 frames at most "
                  f"{worst * CLK / 1000:.1f} us ({worst / LINE:.2f} lines); frames to lock: median "
                  f"{lockin[len(lockin) // 2]}, max {lockin[-1]}")
            # P3: the lock-in fix, from the same kind of random phases; the Lynx starts (a load, the
            # menu) at a random time after the genlock settled (canvas frame 40)
            worst, lockin, later, held = 0.0, [], 0, 0
            for _ in range(200):
                lines, starts, vs = canvas(hdmi, 1000 + rnd.random() * hdmi, 300)
                t0 = starts[40] + rnd.random() * (starts[41] - starts[40])
                ends, paused, wraps = lynx(lines, starts, period, release, True, fix=True, t0=t0)
                k = paused.index(True)
                lockin.append(k)
                held += len(wraps)
                later += len([w for w in wraps if w > k])
                worst = max(worst, spread(to_next(ends[k + 1:], vs), 11))
            lockin.sort()
            print(f"  with the lock-in fix (JITTER {JITTER} lines, 200 phases, start after the genlock "
                  f"settled; the first frame has no period yet): frames to lock: median "
                  f"{lockin[len(lockin) // 2]}, max {lockin[-1]}; held over a frame start {held} times, "
                  f"{later} of them after the lock; locked spread at most {worst * CLK / 1000:.1f} us "
                  f"({worst / LINE:.2f} lines)")
        lines, starts, vs = canvas(hdmi, 1000 + rnd.random() * hdmi, 200)
        ends, _ = lynx(lines, starts, period, 240, False)
        ph = to_next(ends, vs)
        steps = [(ph[i + 1] - ph[i] + hdmi / 2) % hdmi - hdmi / 2 for i in range(len(ph) - 1)]
        print(f"{name}, sync off: spread over 11 frames {spread(ph[:40], 11) * CLK / 1000:.1f} us, "
              f"step {min(steps) * CLK / 1000:.2f} .. {max(steps) * CLK / 1000:.2f} us every frame")


if __name__ == "__main__":
    main()
