
import sys, json, numpy as np
sys.path.insert(0, sys.argv[1])
from kimodo_to_ironvale import *
import matplotlib; matplotlib.use("Agg"); import matplotlib.pyplot as plt
GEN, TPL, OUTDIR, QADIR = sys.argv[1:5]
jobs = json.loads(sys.argv[5])
M = meshy_rest(TPL)
SCALE, SOMA_FLOOR, MESHY_FLOOR = 91.928, 0.065, 11.92
LINES = [(b["parent"], b["name"]) for b in M["bones"] if b["parent"] and b["name"] not in ("head_end",)]

def smooth(x, w=5):
    pad = np.pad(x, (w, w), mode="edge")
    return np.convolve(pad, np.ones(2 * w + 1) / (2 * w + 1), mode="same")[w:-w]

def auto_range(root, rot, spec):
    """Frame range of the part of a take that matters, from speed, turn rate, hip height or foot contact."""
    T = len(root); kind = spec["auto"]
    G, P = soma_fk(root, rot)
    speed = smooth(np.linalg.norm(np.gradient(root[:, [0, 2]], axis=0), axis=1) * FPS)
    yaw = unwrap(yaw_of(Rot.from_quat(rot[:, 0])))
    yr = np.abs(smooth(np.gradient(yaw) * FPS))
    hv = np.abs(smooth(np.gradient(root[:, 1]) * FPS))
    if kind == "start":
        a = int(np.argmax(speed > 0.25)); a = max(0, a - 12)
        return a, min(T - 1, a + int(spec["dur"] * FPS))
    if kind == "stop":
        b = int(np.nonzero(speed > 0.25)[0][-1]); b = min(T - 1, b + 24)
        return max(0, b - int(spec["dur"] * FPS)), b
    if kind in ("turn", "height"):
        act = np.nonzero((yr > np.radians(15)) if kind == "turn" else (hv > 0.05))[0]
        return max(0, int(act[0]) - spec.get("pre", 8)), min(T - 1, int(act[-1]) + spec.get("post", 12))
    if kind == "leap":
        lowest = np.minimum.reduce([P[:, SI[n], 1] for n in ("LeftToeBase", "RightToeBase", "LeftFoot", "RightFoot")])
        air = lowest > 0.06
        best, cur, start = (0, 0, 0), 0, 0
        for t, v in enumerate(air):
            if v:
                if cur == 0: start = t
                cur += 1
                if cur > best[0]: best = (cur, start, t)
            else: cur = 0
        return best[1] + 2, best[2] - 2
    if kind == "jump":
        lowest = np.minimum.reduce([P[:, SI[n], 1] for n in ("LeftToeBase", "RightToeBase", "LeftFoot", "RightFoot")])
        air = np.nonzero(lowest > 0.06)[0]
        t0, t1 = int(air[0]), int(air[-1])
        crouch = np.nonzero(hv > 0.05)[0]
        s0, s1 = max(0, int(crouch[0]) - 6), min(T - 1, int(crouch[-1]) + 10)
        part = spec["part"]
        if part == "full": return s0, s1
        if part == "start": return s0, t0 + 1
        if part == "fall": apex = int(np.argmax(root[:, 1])); return apex, max(apex + 2, t1 - 1)
        if part == "land": return t1 - 1, s1
    raise SystemExit("unknown auto range " + kind)

def shape(root, rot, spec):
    info = {}
    if spec.get("trim"):
        a, b = spec["trim"]; root, rot = root[a:b], rot[a:b]
    if spec["mode"] == "raw":
        root, rot = face_forward(root, rot, "first")
        return root, rot, info
    if spec.get("seated"):
        # longest stretch with the hips low (seated), trimmed inward
        low = root[:, 1] < spec["seated"]
        best, cur, start = (0, 0, 0), 0, 0
        for t, v in enumerate(low):
            if v:
                if cur == 0: start = t
                cur += 1
                if cur > best[0]: best = (cur, start, t)
            else: cur = 0
        a, b = best[1] + 15, best[2] - 15
        info["seated_range"] = [int(a), int(b)]
        root, rot = root[a:b + 1], rot[a:b + 1]
    if spec["mode"] == "loop":
        lo, hi = spec["cycle"]
        cost, i, j = find_cycle(root, rot, lo, hi, spec.get("skip", 20), 5, spec.get("energy", 0.6))
        info.update(cycle=[int(i), int(j)], loop_cost=round(float(cost), 3))
        root, rot = make_loop(root, rot, i, j)
        travel = root[-1] - root[0]
        root, rot = face_forward(root, rot, spec.get("face", "face"))
        info["travel_m_per_cycle"] = round(float(np.linalg.norm(travel * [1, 0, 1])), 3)
        info["speed_mps_soma"] = round(info["travel_m_per_cycle"] / ((len(root) - 1) / FPS), 3)
        info["speed_mps_game"] = round(info["speed_mps_soma"] * SCALE / 100, 2)
        root = strip_translation(root, True, spec.get("sway", 1.0))
    elif spec["mode"] == "hold":
        # an eased back-and-forth over a few source frames, stretched to dur seconds (a held pose with some life)
        a, b = spec["range"]; N = int(round(spec["dur"] * FPS))
        u = np.arange(N + 1) / N
        t = a + (b - a) * (1 - np.cos(2 * np.pi * u)) / 2
        frames = np.arange(len(root))
        root = np.stack([np.interp(t, frames, root[:, ax]) for ax in range(3)], axis=1)
        rot = np.stack([Slerp(frames, Rot.from_quat(rot[:, j]))(t).as_quat() for j in range(30)], axis=1)
        root, rot = face_forward(root, rot, "first")
        root[:, [0, 2]] = 0
        return root, rot, info
    elif spec["mode"] == "pingpong":
        a, b = auto_range(root, rot, spec)
        idx = list(range(a, b + 1)) + list(range(b - 1, a, -1)) + [a]
        root, rot = root[idx], rot[idx]
        root, rot = face_forward(root, rot, "first")
        root = strip_translation(root, True, 1.0)
        return root, rot, info
    else:
        if spec.get("auto"):
            a, b = auto_range(root, rot, spec)
            info["src_range"] = [int(a), int(b)]
            root, rot = root[a:b + 1], rot[a:b + 1]
        root, rot = face_forward(root, rot, "first")
        R0 = Rot.from_quat(rot[:, 0]); yaw = unwrap(yaw_of(R0))
        info["turn_deg"] = round(float(np.degrees(yaw[-1] - yaw[0])), 1)   # + = toward the figure's left
        d = root[-1] - root[0]
        info["travel_m_game"] = round(float(np.hypot(d[0], d[2])) * SCALE / 100, 2)
        root = strip_translation(root, False, 1.0, spec.get("smooth", 0.6)) + np.array([0, 1, 0]) * 0 
    return root, rot, info

def render(path, title, P, n=10):
    T = len(P["Hips"]); idx = np.linspace(0, T - 1, n).astype(int)
    fig, axes = plt.subplots(2, n, figsize=(n * 1.6, 6.2))
    for c, t in enumerate(idx):
        for r, (ax0, lab) in enumerate([(2, "side"), (0, "front")]):
            ax = axes[r, c]
            for p, ch in LINES:
                a, b = P[p][t], P[ch][t]
                col = "tab:red" if "Left" in ch else ("tab:blue" if "Right" in ch else "k")
                ax.plot([a[ax0], b[ax0]], [a[1], b[1]], color=col, lw=1.6)
            hx = P["Hips"][t][ax0]
            ax.plot([hx - 60, hx + 60], [0, 0], color="0.6", lw=0.8)
            ax.set_xlim(hx - 80, hx + 80); ax.set_ylim(-5, 190); ax.set_aspect("equal"); ax.axis("off")
            if r == 0: ax.set_title(f"{t/FPS:.2f}s", fontsize=8)
    fig.suptitle(title, fontsize=10); fig.tight_layout(); fig.savefig(path, dpi=70); plt.close(fig)

results = {}
for job in jobs:
    name, src, spec = job["name"], job["src"], job["spec"]
    root, rot = load_kimodo(f"{GEN}/{src}")
    root, rot, info = shape(root, rot, spec)
    local, hips, TG = retarget(root, rot, M, SCALE, SOMA_FLOOR, MESHY_FLOOR, spec.get("head_pitch"), spec.get("torso_pitch"))
    if spec.get("stride"):
        local, hips, sinfo = stride_stretch(M, local, hips, spec["stride"])
        info.update(sinfo)
    if spec.get("retime"):
        local, hips, rinfo = retime(M, local, hips, spec["retime"])
        info.update(rinfo)
    if spec.get("mode") == "loop":
        info["stance_speed"] = stance_speed(M, local, hips)
    if spec["mode"] in ("pingpong", "hold"):
        hips[:, 1] = M["P"]["Hips"][1]   # airborne loop: physics moves the body; keep the hips at rest height
    G, P = meshy_fk(M, local, hips)
    T = len(hips)
    info["frames"] = int(T); info["length_s"] = round((T - 1) / FPS, 3)
    toe = np.minimum(P["LeftToeBase"][:, 1], P["RightToeBase"][:, 1])
    info["toe_min_cm"] = round(float(toe.min()), 1)
    info["ankle_min_cm"] = round(float(np.minimum(P["LeftFoot"][:, 1], P["RightFoot"][:, 1]).min()), 1)
    up = P["neck"] - P["Hips"]; info["torso_lean_med"] = round(float(np.degrees(np.median(np.arctan2(up[:, 2], up[:, 1])))), 1)
    hg = P["headfront"] - P["Head"]; hg /= np.linalg.norm(hg, axis=1)[:, None]
    info["gaze_pitch_med"] = round(float(np.degrees(np.median(np.arcsin(hg[:, 1])))), 1)
    info["head_y_cm"] = [round(float(P["Head"][:, 1].min()), 1), round(float(P["Head"][:, 1].max()), 1)]
    info["hips_y_range_cm"] = [round(float(hips[:, 1].min()), 1), round(float(hips[:, 1].max()), 1)]
    if job.get("out"):
        write_glb(f"{OUTDIR}/{job['out']}.glb", M, local, hips, job["out"])
    render(f"{QADIR}/{name}.png", f"{name}  {json.dumps(info)}", P, job.get("n", 10))
    results[name] = info
print(json.dumps(results))
