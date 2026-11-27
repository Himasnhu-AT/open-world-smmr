#!/usr/bin/env python3
"""Kimodo (SOMA 30-joint) motion -> Ironvale Meshy-rig clip GLB.

Retargets in global space: each Meshy bone takes the world-space rotation delta of its SOMA joint (SOMA's rest pose
is identity rotations, a T-pose facing +Z), corrected by the arc between the two rigs' rest bone directions, then
re-expressed as local rotations in the Meshy hierarchy. Root motion is removed for in-place clips.
"""
import argparse, json, struct, sys
from pathlib import Path
import numpy as np
from scipy.spatial.transform import Rotation as Rot, Slerp

FPS = 30
SOMA_NAMES = ["Hips","Spine1","Spine2","Chest","Neck1","Neck2","Head","Jaw","LeftEye","RightEye","LeftShoulder","LeftArm","LeftForeArm","LeftHand","LeftHandThumbEnd","LeftHandMiddleEnd","RightShoulder","RightArm","RightForeArm","RightHand","RightHandThumbEnd","RightHandMiddleEnd","LeftLeg","LeftShin","LeftFoot","LeftToeBase","RightLeg","RightShin","RightFoot","RightToeBase"]
SOMA_PARENTS = [-1,0,1,2,3,4,5,6,6,6,3,10,11,12,13,13,3,16,17,18,19,19,0,22,23,24,0,26,27,28]
SOMA_OFFSETS = np.array([[0,0,0],[-.00013727,.0500376256,-.00053726669],[-1.86574103e-9,.0712530139,-.000298248546],[-5.75188398e-9,.0755006305,-.00815970992],[-.00181676517,.263112953,-.00553348292],[-2.85102231e-8,.0770939664,.0230258546],[-4.5975437e-8,.0612891595,.0195370861],[2.63687901e-5,.0047559225,.0309494062],[.0320638079,.0538020513,.0758688308],[-.0322244017,.05361869,.0755823359],[.0162165175,.232371641,.0511341324],[.149198457,2.19397873e-8,-.0550232576],[.287393078,2.50268389e-9,-2.58787737e-5],[.270939812,-7.06625108e-9,2.60897248e-5],[.122686267,-.0322017573,.0483306876],[.190119595,-.00312878387,-.000339570373],[-.0138011824,.231803086,.0521415786],[-.150371962,1.17387901e-7,-.0554560437],[-.287366393,1.87628082e-8,-2.59709359e-5],[-.271336198,-1.16767401e-9,2.61269368e-5],[-.122642483,-.0321145448,.0480403904],[-.190005945,-.00306615542,-.0003157343],[.10043214,-.0843452671,.0259565473],[-1e-8,-.432217537,-.00802912805],[1e-8,-.421550959,-.0348152298],[0,-.0505947206,.132315294],[-.10047278,-.0829525995,.0262031695],[1e-8,-.433622059,-.00805555828],[2e-8,-.421173943,-.0347839785],[-3.42907669e-9,-.0507960932,.132841956]])
SI = {n: i for i, n in enumerate(SOMA_NAMES)}

# Meshy bone <- SOMA joint whose world rotation delta it takes
MAP = {"Hips":"Hips","Spine02":"Spine1","Spine01":"Spine2","Spine":"Chest","neck":"Neck1","Head":"Head",
       "LeftShoulder":"LeftShoulder","LeftArm":"LeftArm","LeftForeArm":"LeftForeArm","LeftHand":"LeftHand",
       "RightShoulder":"RightShoulder","RightArm":"RightArm","RightForeArm":"RightForeArm","RightHand":"RightHand",
       "LeftUpLeg":"LeftLeg","LeftLeg":"LeftShin","LeftFoot":"LeftFoot","LeftToeBase":"LeftToeBase",
       "RightUpLeg":"RightLeg","RightLeg":"RightShin","RightFoot":"RightFoot","RightToeBase":"RightToeBase"}
# bone -> (meshy aim child, soma joint, soma aim child): rest directions that must line up
AIM = {"Spine02":("Spine01","Spine1","Spine2"),"Spine01":("Spine","Spine2","Chest"),"Spine":("neck","Chest","Neck1"),
       "neck":("Head","Neck1","Head"),
       "LeftShoulder":("LeftArm","LeftShoulder","LeftArm"),"LeftArm":("LeftForeArm","LeftArm","LeftForeArm"),"LeftForeArm":("LeftHand","LeftForeArm","LeftHand"),
       "RightShoulder":("RightArm","RightShoulder","RightArm"),"RightArm":("RightForeArm","RightArm","RightForeArm"),"RightForeArm":("RightHand","RightForeArm","RightHand"),
       "LeftUpLeg":("LeftLeg","LeftLeg","LeftShin"),"LeftLeg":("LeftFoot","LeftShin","LeftFoot"),
       "RightUpLeg":("RightLeg","RightLeg","RightShin"),"RightLeg":("RightFoot","RightShin","RightFoot")}
# Hands stay in line with the forearm. Feet, toes and the head get no correction: both rigs rest flat-footed and
# looking ahead, so each keeps its own rest orientation when the SOMA joint is at rest.
INHERIT_FIX = {"LeftHand":"LeftForeArm","RightHand":"RightForeArm"}

# ---------------------------------------------------------------- glb io
def read_glb(path):
    b = Path(path).read_bytes()
    n = struct.unpack("<I", b[12:16])[0]
    return json.loads(b[20:20+n])

def meshy_rest(template):
    g = read_glb(template)
    nodes = g["nodes"]
    skin = g["skins"][0]
    joints = skin["joints"]
    parent = {}
    for i, nd in enumerate(nodes):
        for c in nd.get("children", []): parent[c] = i
    names = [nodes[j]["name"] for j in joints]
    idx = {j: k for k, j in enumerate(joints)}
    # order bones parents-first
    order, seen = [], set()
    def visit(j):
        if j in seen: return
        p = parent.get(j)
        if p in idx: visit(p)
        seen.add(j); order.append(j)
    for j in joints: visit(j)
    bones = []
    for j in order:
        nd = nodes[j]
        p = parent.get(j)
        bones.append({"name": nd["name"], "parent": nodes[p]["name"] if p in idx else None,
                      "t": np.array(nd.get("translation", [0,0,0]), float),
                      "r": np.array(nd.get("rotation", [0,0,0,1]), float),
                      "s": nd.get("scale", [1,1,1])})
    arm = nodes[parent[order[0]]]
    G, P = {}, {}
    for b in bones:
        R = Rot.from_quat(b["r"])
        if b["parent"] is None:
            G[b["name"]], P[b["name"]] = R, b["t"]
        else:
            G[b["name"]] = G[b["parent"]] * R
            P[b["name"]] = P[b["parent"]] + G[b["parent"]].apply(b["t"])
    return {"bones": bones, "G": G, "P": P, "armature": arm}

# ---------------------------------------------------------------- soma
def load_kimodo(d):
    root = np.fromfile(Path(d)/"root_positions.f32", dtype="<f4").reshape(-1, 3).astype(float)
    T = root.shape[0]
    rot = np.fromfile(Path(d)/"local_rotations_xyzw.f32", dtype="<f4").reshape(T, 30, 4).astype(float)
    return root, rot

def soma_fk(root, rot):
    T = root.shape[0]
    G = [None]*30; P = np.zeros((T, 30, 3))
    for j in range(30):
        L = Rot.from_quat(rot[:, j])
        p = SOMA_PARENTS[j]
        if p < 0: G[j] = L; P[:, j] = root
        else:
            G[j] = G[p] * L
            P[:, j] = P[:, p] + G[p].apply(np.tile(SOMA_OFFSETS[j], (T, 1)))
    return G, P

def soma_rest_positions():
    P = np.zeros((30, 3))
    for j in range(30):
        p = SOMA_PARENTS[j]
        if p >= 0: P[j] = P[p] + SOMA_OFFSETS[j]
    return P

def yaw_of(R):
    f = R.apply(np.array([0, 0, 1.0]))
    return np.arctan2(f[..., 0], f[..., 2])

def unwrap(a): return np.unwrap(a)

def yrot(a): return Rot.from_rotvec(np.outer(np.atleast_1d(a), [0, 1, 0]))

# ---------------------------------------------------------------- clip shaping on SOMA data
def apply_yaw(root, rot, yaw):
    """Rotates the whole figure about the world Y axis by yaw[t] (radians)."""
    Y = yrot(yaw)
    root = Y.apply(root)
    rot = rot.copy()
    rot[:, 0] = (Y * Rot.from_quat(rot[:, 0])).as_quat()
    return root, rot

def find_cycle(root, rot, lo, hi, skip_start, skip_end, min_energy=0.0):
    T = root.shape[0]
    q = rot[:, 1:].copy()
    # root without yaw
    R0 = Rot.from_quat(rot[:, 0])
    yaw = unwrap(yaw_of(R0))
    R0n = yrot(-yaw) * R0
    vel = np.gradient(root, axis=0) * FPS
    vloc = yrot(-yaw).apply(vel)
    # motion energy per frame (sum of joint angle changes); a loop must move at least min_energy x the clip's
    # busier frames, or the search settles on the stillest stretch
    e = np.zeros(T)
    d = np.abs(np.sum(q[1:] * q[:-1], axis=-1)).clip(0, 1)
    e[1:] = np.sum(2 * np.arccos(d), axis=-1)
    ce = np.concatenate([[0], np.cumsum(e)])
    ref = np.percentile(e[skip_start:T - skip_end], 70) + 1e-6
    best = (1e9, None, None)
    for i in range(skip_start, T - lo - skip_end):
        for j in range(i + lo, min(i + hi, T - skip_end) + 1):
            if j >= T - 1: break
            c = 0.0
            for di in (-2, 0, 2):
                a, b = i + di, j + di
                if a < 0 or b >= T: continue
                d = np.abs(np.sum(q[a] * q[b], axis=-1))
                c += np.sum(1 - np.clip(d, 0, 1)) * 4
                dr = np.abs(np.sum(R0n[a].as_quat() * R0n[b].as_quat()))
                c += (1 - min(dr, 1)) * 20
                c += np.sum((vloc[a] - vloc[b])**2) * 0.05 + (root[a, 1] - root[b, 1])**2 * 50
            ew = (ce[j] - ce[i]) / (j - i)
            c += max(0.0, min_energy - ew / ref) * 3.0
            if c < best[0]: best = (c, i, j)
    return best

def make_loop(root, rot, i, j):
    """Frames i..j inclusive, with the mismatch between frame j and frame i spread linearly over the cycle, so frame
    j becomes identical to frame i. Net yaw over the cycle is removed the same way."""
    L = j - i
    seg_root = root[i:j+1].copy(); seg = rot[i:j+1].copy()
    k = np.arange(L + 1) / L
    # yaw drift
    R0 = Rot.from_quat(seg[:, 0])
    yaw = unwrap(yaw_of(R0))
    dyaw = yaw[-1] - yaw[0]
    seg_root, seg = apply_yaw(seg_root - seg_root[0] * [1, 0, 1], seg, -dyaw * k)
    # joint (and root tilt) residuals
    for jj in range(30):
        Rs = Rot.from_quat(seg[:, jj])
        res = Rs[-1] * Rs[0].inv()
        corr = Rot.from_rotvec(-np.outer(k, res.as_rotvec()))
        seg[:, jj] = (corr * Rs).as_quat()
    # height residual
    seg_root[:, 1] -= (seg_root[-1, 1] - seg_root[0, 1]) * k
    return seg_root, seg

def face_forward(root, rot, mode):
    """Rotates the clip about Y so the figure travels (mode=travel) or faces (mode=face) +Z on average."""
    if mode == "travel":
        d = root[-1] - root[0]
        a = np.arctan2(d[0], d[2])
    else:
        R0 = Rot.from_quat(rot[:, 0])
        f = R0.apply([0, 0, 1.0]).mean(axis=0) if mode == "face" else R0[0].apply([0, 0, 1.0])
        a = np.arctan2(f[0], f[2])
    return apply_yaw(root, rot, np.full(root.shape[0], -a))

def strip_translation(root, loop, keep_sway=1.0, smooth_s=0.6):
    out = root.copy()
    T = root.shape[0]
    if loop:
        k = np.arange(T) / (T - 1)
        for ax in (0, 2):
            out[:, ax] = root[:, ax] - root[0, ax] - (root[-1, ax] - root[0, ax]) * k
            out[:, ax] = (out[:, ax] - out[:-1, ax].mean()) * keep_sway
    else:
        w = max(1, int(smooth_s * FPS))
        for ax in (0, 2):
            x = root[:, ax]
            pad = np.pad(x, (w, w), mode="edge")
            sm = np.convolve(pad, np.ones(2*w+1)/(2*w+1), mode="same")[w:-w]
            out[:, ax] = (x - sm) * keep_sway
    return out

# ---------------------------------------------------------------- retarget
def _upper_body(M):
    up, kids = set(["Spine02"]), True
    while kids:
        kids = False
        for b in M["bones"]:
            if b["parent"] in up and b["name"] not in up: up.add(b["name"]); kids = True
    return up

def retarget(root, rot, M, scale, soma_floor, meshy_floor, head_pitch=None, torso_pitch=None):
    """head_pitch: if given (degrees, + = up), the head is turned up or down so its median pitch is this value: the
    full change on the head, half of it on the neck, about the figure's own left-right axis."""
    G, P = soma_fk(root, rot)
    T = root.shape[0]
    head_fix = {}
    right = G[0].apply(np.tile([1.0, 0, 0], (T, 1))); right[:, 1] = 0
    right /= np.linalg.norm(right, axis=1)[:, None]
    fwd = np.cross(right, [0, 1.0, 0])
    lean_back = 0.0
    torso_fix = None
    if torso_pitch is not None:
        # torso_pitch: forward lean (degrees) of the hips->neck line wanted on average; the whole upper body is
        # turned back about the figure's left-right axis by the difference
        upv = P[:, SI["Neck1"]] - P[:, 0]
        lean = np.degrees(np.arctan2(np.sum(upv * fwd, axis=1), upv[:, 1]))
        lean_back = np.radians(np.median(lean) - torso_pitch)
        torso_fix = Rot.from_rotvec(-lean_back * right)
    if head_pitch is not None:
        g = G[SI["Head"]].apply(np.tile([0, 0, 1.0], (T, 1)))
        d = np.radians(head_pitch - np.degrees(np.median(np.arcsin(np.clip(g[:, 1], -1, 1))))) - lean_back
        head_fix = {"neck": Rot.from_rotvec(-0.5 * d * right), "Head": Rot.from_rotvec(-d * right)}
    upper = _upper_body(M) if torso_fix is not None else set()
    SP = soma_rest_positions()
    fix = {}
    for b, (mc, sj, sc) in AIM.items():
        dm = M["P"][mc] - M["P"][b]; dm /= np.linalg.norm(dm)
        ds = SP[SI[sc]] - SP[SI[sj]]; ds /= np.linalg.norm(ds)
        ax = np.cross(dm, ds); s = np.linalg.norm(ax); c = np.dot(dm, ds)
        fix[b] = Rot.identity() if s < 1e-9 else Rot.from_rotvec(ax / s * np.arctan2(s, c))
    for b, src in INHERIT_FIX.items(): fix[b] = fix[src]
    TG = {}
    for bone in M["bones"]:
        n = bone["name"]
        if n in MAP:
            g = G[SI[MAP[n]]]
            if n == "neck":   # halfway between the two SOMA neck joints
                g = Rot.from_quat(np.array([Slerp([0, 1], Rot.concatenate([G[SI["Neck1"]][t], G[SI["Neck2"]][t]]))(0.5).as_quat() for t in range(T)]))
            TG[n] = g * fix.get(n, Rot.identity()) * M["G"][n]
            if n in upper: TG[n] = torso_fix * TG[n]
            if n in head_fix: TG[n] = head_fix[n] * TG[n]
        else:
            TG[n] = TG[bone["parent"]] * Rot.from_quat(bone["r"]) if bone["parent"] else Rot.from_quat(np.tile(bone["r"], (T, 1)))
    local = {}
    for bone in M["bones"]:
        n = bone["name"]
        if bone["parent"] is None: local[n] = TG[n].as_quat()
        else: local[n] = (TG[bone["parent"]].inv() * TG[n]).as_quat()
        q = local[n]
        for t in range(1, T):
            if np.dot(q[t], q[t-1]) < 0: q[t] = -q[t]
    # hips position: the midpoint between the hip joints follows SOMA's, scaled and put on the Meshy ground
    c_s = (P[:, SI["LeftLeg"]] + P[:, SI["RightLeg"]]) / 2
    c_m_rest = (M["P"]["LeftUpLeg"] + M["P"]["RightUpLeg"]) / 2
    v = c_m_rest - M["P"]["Hips"]
    a = (c_s - [0, soma_floor, 0]) * scale + [0, meshy_floor, 0]
    hips = a - G[0].apply(np.tile(v, (T, 1)))
    return local, hips, TG

def meshy_fk(M, local, hips):
    T = hips.shape[0]
    G, P = {}, {}
    for b in M["bones"]:
        n = b["name"]; L = Rot.from_quat(local[n])
        if b["parent"] is None: G[n], P[n] = L, hips
        else:
            G[n] = G[b["parent"]] * L
            P[n] = P[b["parent"]] + G[b["parent"]].apply(np.tile(b["t"], (T, 1)))
    return G, P

# ---------------------------------------------------------------- glb writer
def write_glb(path, M, local, hips, anim_name):
    bones = M["bones"]; T = hips.shape[0]
    bin_ = bytearray(); views = []; accs = []
    def add(arr, typ, comp=5126, target=None, minmax=False):
        arr = np.ascontiguousarray(arr)
        while len(bin_) % 4: bin_.append(0)
        off = len(bin_); bin_.extend(arr.tobytes())
        v = {"buffer": 0, "byteOffset": off, "byteLength": arr.nbytes}
        if target: v["target"] = target
        views.append(v)
        count = arr.shape[0]
        a = {"bufferView": len(views)-1, "componentType": comp, "count": count, "type": typ}
        if minmax:
            flat = arr.reshape(count, -1)
            a["min"] = flat.min(axis=0).tolist(); a["max"] = flat.max(axis=0).tolist()
        accs.append(a); return len(accs)-1
    nodes = [{"name": "Armature", "scale": [0.01, 0.01, 0.01], "children": [1]}, {"name": "Body", "mesh": 0, "skin": 0}]
    bi = {}
    for b in bones:
        bi[b["name"]] = len(nodes)
        nd = {"name": b["name"], "translation": b["t"].tolist(), "rotation": b["r"].tolist()}
        nodes.append(nd)
    for b in bones:
        if b["parent"] is None: nodes[0]["children"].append(bi[b["name"]])
        else: nodes[bi[b["parent"]]].setdefault("children", []).append(bi[b["name"]])
    # tiny skinned triangle so importers build a Skeleton3D, all weight on Hips
    h = M["P"]["Hips"]
    pos = np.array([h + [0, 0, 0], h + [1, 0, 0], h + [0, 1, 0]], dtype="<f4")
    ibm = []
    for b in bones:
        m = np.eye(4); m[:3, :3] = M["G"][b["name"]].as_matrix(); m[:3, 3] = M["P"][b["name"]]
        ibm.append(np.linalg.inv(m).T.reshape(-1))   # column-major
    a_pos = add(pos, "VEC3", target=34962, minmax=True)
    a_j = add(np.zeros((3, 4), dtype="<u2"), "VEC4", comp=5123, target=34962)
    a_w = add(np.tile(np.array([1, 0, 0, 0], dtype="<f4"), (3, 1)), "VEC4", target=34962)
    a_ibm = add(np.array(ibm, dtype="<f4"), "MAT4")
    hips_joint = [b["name"] for b in bones].index("Hips")
    if hips_joint != 0: raise SystemExit("expected Hips as first joint")
    times = (np.arange(T) / FPS).astype("<f4")
    a_t = add(times, "SCALAR", minmax=True)
    samplers, channels = [], []
    a_h = add(hips.astype("<f4"), "VEC3")
    samplers.append({"input": a_t, "output": a_h, "interpolation": "LINEAR"})
    channels.append({"sampler": 0, "target": {"node": bi["Hips"], "path": "translation"}})
    for b in bones:
        a_r = add(local[b["name"]].astype("<f4"), "VEC4")
        samplers.append({"input": a_t, "output": a_r, "interpolation": "LINEAR"})
        channels.append({"sampler": len(samplers)-1, "target": {"node": bi[b["name"]], "path": "rotation"}})
    doc = {"asset": {"version": "2.0", "generator": "kimodo_to_ironvale.py (Kimodo SOMA-RP v1.1 via kimodo.cpp)"},
           "scene": 0, "scenes": [{"name": "Scene", "nodes": [0]}], "nodes": nodes,
           "meshes": [{"name": "Body", "primitives": [{"attributes": {"POSITION": a_pos, "JOINTS_0": a_j, "WEIGHTS_0": a_w}, "indices": None}]}],
           "skins": [{"name": "Armature", "joints": [bi[b["name"]] for b in bones], "inverseBindMatrices": a_ibm}],
           "animations": [{"name": anim_name, "samplers": samplers, "channels": channels}],
           "buffers": [{"byteLength": 0}], "bufferViews": views, "accessors": accs}
    del doc["meshes"][0]["primitives"][0]["indices"]
    while len(bin_) % 4: bin_.append(0)
    doc["buffers"][0]["byteLength"] = len(bin_)
    js = json.dumps(doc, separators=(",", ":")).encode()
    while len(js) % 4: js += b" "
    out = struct.pack("<III", 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(bin_))
    out += struct.pack("<II", len(js), 0x4E4F534A) + js + struct.pack("<II", len(bin_), 0x004E4942) + bytes(bin_)
    Path(path).write_bytes(out)

# ---------------------------------------------------------------- stride stretch
def _minrot(a, b):
    ax = np.cross(a, b); s = np.linalg.norm(ax, axis=1); c = np.sum(a * b, axis=1)
    ang = np.arctan2(s, c); ax = ax / np.maximum(s, 1e-9)[:, None]
    return Rot.from_rotvec(ax * ang[:, None])

def _cyc_smooth(x, w, op):
    n = len(x) - 1   # last frame repeats the first
    core = x[:n]
    stack = np.stack([np.roll(core, s) for s in range(-w, w + 1)])
    y = stack.max(axis=0) if op == "max" else stack.mean(axis=0)
    return np.append(y, y[0])

def stride_stretch(M, local, hips, k, reach=0.99):
    """Longer strides at the same cadence for an in-place loop: each ankle's fore-aft distance from its hip joint is
    scaled by k about its mean, the ankle keeps its height and the foot its world orientation, the hips drop only
    as far as the longer reach needs, and thigh and shin are re-solved in the original knee plane."""
    G, P = meshy_fk(M, local, hips)
    T = len(hips)
    need = np.zeros(T); legs = {}
    for s in ("Left", "Right"):
        U, K, A = P[s + "UpLeg"], P[s + "Leg"], P[s + "Foot"]
        L1 = np.linalg.norm(K[0] - U[0]); L2 = np.linalg.norm(A[0] - K[0])
        rel = A[:, 2] - U[:, 2]; m = rel[:-1].mean()
        A2 = A.copy(); A2[:, 2] = U[:, 2] + m + k * (rel - m)
        Lmax = reach * (L1 + L2)
        h2 = (A2[:, 0] - U[:, 0])**2 + (A2[:, 2] - U[:, 2])**2
        dy = (U[:, 1] - A2[:, 1]) - np.sqrt(np.maximum(Lmax**2 - h2, 0))
        need = np.maximum(need, np.maximum(dy, 0))
        legs[s] = (U, K, A, A2, L1, L2, Lmax)
    drop = _cyc_smooth(_cyc_smooth(need, 2, "max"), 2, "mean")
    hips2 = hips.copy(); hips2[:, 1] -= drop
    out = {n: q.copy() for n, q in local.items()}
    clamped = 0
    for s, (U, K, A, A2, L1, L2, Lmax) in legs.items():
        U2 = U.copy(); U2[:, 1] -= drop
        d = A2 - U2; dist = np.linalg.norm(d, axis=1)
        over = dist > Lmax; clamped += int(over.sum())
        d = d * (np.minimum(dist, Lmax) / dist)[:, None]; dist = np.minimum(dist, Lmax)
        dh = d / dist[:, None]
        ca = np.clip((L1**2 + dist**2 - L2**2) / (2 * L1 * dist), -1, 1); sa = np.sqrt(1 - ca**2)
        p = (K - U) - np.sum((K - U) * dh, axis=1)[:, None] * dh
        p /= np.maximum(np.linalg.norm(p, axis=1), 1e-9)[:, None]
        K2 = U2 + L1 * (ca[:, None] * dh + sa[:, None] * p)
        Gup = _minrot((K - U) / L1, (K2 - U2) / L1) * G[s + "UpLeg"]
        Gleg = _minrot((A - K) / L2, (U2 + d - K2) / L2) * G[s + "Leg"]
        out[s + "UpLeg"] = (G["Hips"].inv() * Gup).as_quat()
        out[s + "Leg"] = (Gup.inv() * Gleg).as_quat()
        out[s + "Foot"] = (Gleg.inv() * G[s + "Foot"]).as_quat()
    for n in (s + b for s in ("Left", "Right") for b in ("UpLeg", "Leg", "Foot")):
        q = out[n]
        for t in range(1, T):
            if np.dot(q[t], q[t-1]) < 0: q[t] = -q[t]
    return out, hips2, {"hips_drop_cm": [round(float(drop.min()), 1), round(float(drop.max()), 1)], "clamped_frames": clamped}

def stance_speed(M, local, hips, game_hip=0.92, band=0.03):
    """Median speed (m/s at a game_hip-high figure) at which a planted foot moves back under the hips: the foot is
    planted while its height is within band x hip height of its lowest."""
    G, P = meshy_fk(M, local, hips)
    hh = M["P"]["Hips"][1] - M["P"]["LeftToeBase"][1]
    dt = 1.0 / FPS; v = []
    for s in ("Left", "Right"):
        F = P[s + "Foot"]; y = F[:, 1]; z = F[:, 2] - hips[:, 2]
        n = len(z) - 1
        for t in range(n):
            if y[t] <= y[:n].min() + band * hh:
                vel = -(z[(t + 1) % n] - z[(t - 1) % n]) / (2 * dt)
                if vel > 0: v.append(vel)
    return round(float(np.median(v)) / hh * game_hip, 2) if v else 0.0

def retime(M, local, hips, r, band=0.03):
    """Same loop length, but every stretch with a foot planted plays r times faster and the flight between them
    slower to make up, so a planted foot sweeps back r times as fast (how runners speed up: shorter contact, longer
    flight). Poses are unchanged; only their timing. Returns (local, hips, info)."""
    G, P = meshy_fk(M, local, hips)
    hh = M["P"]["Hips"][1] - M["P"]["LeftToeBase"][1]
    n = len(hips) - 1
    w = np.zeros(n + 1)
    for s in ("Left", "Right"):
        y = P[s + "Foot"][:, 1]
        w = np.maximum(w, (y <= y[:n].min() + band * hh).astype(float))
    wi = (w[:-1] + w[1:]) / 2                     # per interval
    ns = wi.sum(); nf = n - ns
    mf = (n - ns / r) / max(nf, 1e-9)
    mult = wi / r + (1 - wi) * mf
    C = np.concatenate([[0], np.cumsum(mult)])     # new time (frames) at each original frame
    C *= n / C[-1]
    t_src = np.interp(np.arange(n + 1), C, np.arange(n + 1))
    out = {}
    for name, q in local.items():
        out[name] = Slerp(np.arange(n + 1), Rot.from_quat(q))(t_src).as_quat()
        for t in range(1, n + 1):
            if np.dot(out[name][t], out[name][t-1]) < 0: out[name][t] = -out[name][t]
    h2 = np.stack([np.interp(t_src, np.arange(n + 1), hips[:, a]) for a in range(3)], axis=1)
    return out, h2, {"stance_share": round(float(ns / n), 2), "flight_slowdown": round(float(mf), 2)}
