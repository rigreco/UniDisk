#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2015,2026 Riccardo Greco — UniDisk 3.5 co-processor demos (UNIDEMO2)
# See the LICENSE file in the repository for the full GPL v3 text.
#
# gen_model.py — 3D models + LUTs for the generic rotate+project engine.
#
# Emits `dfb` lines and checks the tables used by the generators:
#   COS64[128], SIN64[128]   cos/sin * 64, signed byte  (scale 64)
#   CUBEPTS                  point-cloud cube: 12 subdivided edges, (x,y,z) signed
#   KNOTPTS                  Lissajous-knot 3D: sin/sin/sin, (x,y,z) signed
#
# The 6502 payload rotates and projects a LIST of points (x,y,z) downloaded
# into its RAM: the MODEL is given (this file generates it), the ENGINE is the
# same for all (point cloud, knot, faces, torus). Full multiply -> compute-bound.
#
# Math (fixed point, faithful to the 6502 — see project()):
#   Y rotation:   x' = trunc((x*COS - z*SIN) / 64)
#                 z' = trunc((x*SIN + z*COS) / 64)     (truncation toward zero)
#                 y' = y
#   perspective:  d = DIST + z'      (DIST=128 -> d always > 0)
#                 sx = CX + trunc(x'*PROJ / d)
#                 sy = CY - trunc(y'*PROJ / d)
import math

N    = 128      # angular steps (mask & 127)
SCALE= 64       # cos/sin LUT scale
R    = 40       # cube half side / knot amplitude (point coords = +/-R)
DIST = 128      # camera distance (== PROJ -> no zoom at z'=0)
PROJ = 128
CX   = 140
CY   = 96

COS = [round(SCALE * math.cos(2*math.pi*t/N)) for t in range(N)]
SIN = [round(SCALE * math.sin(2*math.pi*t/N)) for t in range(N)]

# quarter-wave table (33 bytes) + symmetry: EXACTLY the 6502 routine
# GetSin/GetCos of the payload. theta 0-127, quarter = 32 steps.
SINQ = [round(SCALE * math.sin(2*math.pi*k/N)) for k in range(33)]   # k=0..32

def _quad(a):                 # a in 0..63 -> positive sine (0..64)
    return SINQ[a] if a <= 32 else SINQ[64-a]

def getsin(t):
    t &= 127
    return -_quad(t-64) if t >= 64 else _quad(t)

def getcos(t):
    return getsin((t+32) & 127)

def sdiv_trunc(num, den):
    """integer division TRUNCATED toward zero (as the 6502 routine: |num|/den with the sign)."""
    s = -1 if num < 0 else 1
    return s * (abs(num) // den)

def project(p, t):
    """Reference projection of the point p=(x,y,z) at angle t (0-127).
       Identical to the payload: returns (sx, sy) as bytes 0-255."""
    x, y, z = p
    t &= 127
    ct = getcos(t); st = getsin(t)          # as the payload: once per frame
    xr = sdiv_trunc(x*ct - z*st, SCALE)
    zr = sdiv_trunc(x*st + z*ct, SCALE)
    d  = DIST + zr
    sx = CX + sdiv_trunc(xr*PROJ, d)
    sy = CY - sdiv_trunc(y *PROJ, d)
    return sx & 0xFF, sy & 0xFF

# ---- model 1: point cloud on the cube's wireframe -------------------
# k=16 -> step 2R/k = 80/16 = 5 EXACTLY (integer): the 6502 payload makes the
# points with a +/-5 accumulator, bit-identical to this reference table.
def gen_cube_cloud(k=16):
    c = [(-R,-R,-R),(R,-R,-R),(R,R,-R),(-R,R,-R),
         (-R,-R, R),(R,-R, R),(R,R, R),(-R,R, R)]
    edges = [(0,1),(1,2),(2,3),(3,0),(4,5),(5,6),(6,7),(7,4),
             (0,4),(1,5),(2,6),(3,7)]
    pts = []
    for a,b in edges:
        ax,ay,az = c[a]; bx,by,bz = c[b]
        for j in range(k+1):                     # j=0..k included
            pts.append((round(ax+(bx-ax)*j/k),
                        round(ay+(by-ay)*j/k),
                        round(az+(bz-az)*j/k)))
    return pts

# ---- edge descriptors for procedural generation in the drive -------
# Each edge: start corner (sx,sy,sz) + delta (dx,dy,dz) with only one axis
# non-zero (+/-5). Point j = (sx+dx*j, sy+dy*j, sz+dz*j), j=0..16.
def gen_edges(k=16):
    c = [(-R,-R,-R),(R,-R,-R),(R,R,-R),(-R,R,-R),
         (-R,-R, R),(R,-R, R),(R,R, R),(-R,R, R)]
    edges = [(0,1),(1,2),(2,3),(3,0),(4,5),(5,6),(6,7),(7,4),
             (0,4),(1,5),(2,6),(3,7)]
    desc = []
    for a,b in edges:
        ax,ay,az = c[a]; bx,by,bz = c[b]
        desc.append((ax,ay,az,(bx-ax)//k,(by-ay)//k,(bz-az)//k))
    return desc

# ---- model 3: FILLED cube made of faces (6 faces x k*k grid) -------
# Per face: point = base + du*u + dv*v, u,v in 0..k-1, step s=2R/(k-1).
# Index i (6502 GenPoint): v=i%6, u=(i//6)%6, f=i//36 (for k=6).
def gen_faces(k=6):
    s = (2 * R) // (k - 1)              # k=6 -> 80/5 = 16 (integer)
    faces = [
        (( R, -R, -R), (0, s, 0), (0, 0, s)),   # x=+R
        ((-R, -R, -R), (0, s, 0), (0, 0, s)),   # x=-R
        ((-R,  R, -R), (s, 0, 0), (0, 0, s)),   # y=+R
        ((-R, -R, -R), (s, 0, 0), (0, 0, s)),   # y=-R
        ((-R, -R,  R), (s, 0, 0), (0, s, 0)),   # z=+R
        ((-R, -R, -R), (s, 0, 0), (0, s, 0)),   # z=-R
    ]
    return faces, s

def gen_cube_faces(k=6):
    faces, s = gen_faces(k)
    pts = []
    for base, du, dv in faces:
        for u in range(k):
            for v in range(k):
                pts.append((base[0] + du[0]*u + dv[0]*v,
                            base[1] + du[1]*u + dv[1]*v,
                            base[2] + du[2]*u + dv[2]*v))
    return pts

# ---- model 2: 3D Lissajous knot ------------------------------------
# 128-point 3D Lissajous knot, PROCEDURAL from the sine LUT (no table in
# the drive). coord = scaleR(getsin((freq*u + phase) & 127)); faithful to
# the 6502 (GetSin + SMUL*R + Scale64). Phases in steps (128 steps = 360 deg).
KNOT_A, KNOT_B, KNOT_C = 3, 2, 1
KNOT_PY, KNOT_PZ = 32, 16            # 32=90 degrees, 16=45 degrees

def scaleR(v):                      # v = getsin (scale 64) -> truncated R*sin
    return sdiv_trunc(v * R, SCALE)

def gen_knot(m=128):
    pts = []
    for u in range(m):
        x = scaleR(getsin((KNOT_A * u) & 127))
        y = scaleR(getsin((KNOT_B * u + KNOT_PY) & 127))
        z = scaleR(getsin((KNOT_C * u + KNOT_PZ) & 127))
        pts.append((x, y, z))
    return pts

# ---- model 4: TORUS of points --------------------------------------
# 16x16 grid = 256 points, integer angular steps (128/16 = 8).
# Symmetry axis along Z (a donut in the x-y plane): the engine's Y
# rotation makes it "tumble" (with the axis along Y it would look still).
#   rho = R1 + trunc(r*cos(av)/64) ; z = trunc(r*sin(av)/64)   (per row v)
#   x = trunc(rho*cos(au)/64) ; y = trunc(rho*sin(au)/64)      (per point u)
# Faithful to the 6502: SMUL+Scale64 = sdiv_trunc(prod, 64).
TOR_R1, TOR_R = 25, 12

def gen_torus():
    pts = []
    for v in range(16):
        av = (8 * v) & 127
        rho = TOR_R1 + sdiv_trunc(TOR_R * getcos(av), 64)
        z = sdiv_trunc(TOR_R * getsin(av), 64)
        for u in range(16):
            au = (8 * u) & 127
            x = sdiv_trunc(rho * getcos(au), 64)
            y = sdiv_trunc(rho * getsin(au), 64)
            pts.append((x, y, z))
    return pts

def emit(name, vals):
    print(name)
    for i in range(0, len(vals), 8):
        print('        dfb ' + ','.join('$%02X' % (v & 0xFF) for v in vals[i:i+8]))

def check(name, pts):
    bad = 0
    for t in range(N):
        for p in pts:
            sx, sy = project(p, t)
            if not (0 <= sx <= 255 and 0 <= sy <= 191):
                bad += 1
    print(f"  {name}: {len(pts)} points, off screen at any angle = {bad}")
    return bad

if __name__ == '__main__':
    cube = gen_cube_cloud(16)     # 12*17 = 204 points, step 5 exactly
    knot = gen_knot(120)
    # the quarter-wave symmetry gives back the full tables (tolerance 1 LSB)
    dmax = max(max(abs(getsin(t)-SIN[t]), abs(getcos(t)-COS[t])) for t in range(N))
    print("Max getsin/getcos error vs full table (LSB):", dmax)
    assert dmax <= 1
    print("Screen limits check (sx 0-255, sy 0-191):")
    assert check("CUBE", cube) == 0
    assert check("KNOT", knot) == 0
    print("\nPoint-cloud cube at t=0, first 4 points:", [project(p,0) for p in cube[:4]])
    print("Knot at t=0, first 4 points:", [project(p,0) for p in knot[:4]])

    # check: procedural generation start+delta*j == reference table
    desc = gen_edges()
    idx = 0
    for (sx, sy, sz, dx, dy, dz) in desc:
        for j in range(17):
            assert cube[idx] == (sx+dx*j, sy+dy*j, sz+dz*j), (idx, cube[idx])
            idx += 1
    print("Procedural generation start+delta*j == reference:", idx == len(cube))

    # flatten (x,y,z) for the dfb lines
    cube_f = [v for p in cube for v in p]
    knot_f = [v for p in knot for v in p]
    print(f"\n; COS64/SIN64 = {len(COS)+len(SIN)} byte ; CUBEPTS = {len(cube_f)} byte"
          f" ({len(cube)} pt) ; KNOTPTS = {len(knot_f)} byte ({len(knot)} pt)\n")
    emit('SINQ', SINQ); print()        # 33 bytes: quarter wave, scale 64
    # EDGES: 12 edges x 6 bytes (sx,sy,sz,dx,dy,dz)
    edesc = [v for e in gen_edges() for v in e]
    emit('EDGES', edesc)
