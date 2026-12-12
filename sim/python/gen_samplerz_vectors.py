"""
SamplerZ test vectors from the FALCON specification's SamplerZ KATs (via falcon.py).

Each KAT gives mu, sigma, sigmin, the random bytes the reference consumes and the expected z.
This script replays the reference with those bytes and records, per candidate (loop iteration),
the randomness in the hardware's format:
    u72  : 72-bit base-sampler input (the reference's 9 bytes, little-endian)
    b    : 1 bit (the reference's byte & 1)
    r64  : 64 bits for BerExp; byte k (p1 in [63:56]) is the k-th byte the reference compared,
           remaining bytes are 0 (bytes after the deciding byte cannot change the decision)
plus the reference's accept/reject decision.

Output file (one block per KAT):
    V <mu> <1/sigma> <1/(2 sigma^2)> <falcon_type> <expected z (64-bit two's complement)> <candidates>
    I <u72> <b> <r64> <accept>          (one line per candidate)
Doubles are IEEE-754 bit patterns in hex.

With --edge S, the file also gets edge cases that are not in the KATs: centers 0, -0, +-1, +-0.5, +-1e-9,
+-(1 - 2^-53), +-12288.x, +-1e6.x and +-2^40.5, each for FALCON-512 (sigma 1.3) and FALCON-1024 (sigma 1.82)
with S seeded random byte streams; their expected z comes from the same reference.

Usage: python3 gen_samplerz_vectors.py [-n N] [--set 512|1024|both] [--edge S] [-o samplerz_vec.txt]
       -n 0 writes every KAT (3072 for both sets)
"""

import argparse
import random
import struct
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import samplerz as SZ
from falcon_kats.samplerz_KAT512 import sampler_KAT512
from falcon_kats.samplerz_KAT1024 import sampler_KAT1024

M64 = (1 << 64) - 1


def d2b(f):
    return struct.unpack(">Q", struct.pack(">d", f))[0]


def replay(kat):
    """Run the reference SamplerZ on the KAT's bytes; return (z, candidates, bytes_left)."""
    stream = bytes.fromhex(kat["octets"])
    pos = [0]
    cands = []
    cur = {}

    def rb(k):
        oc = stream[pos[0] : pos[0] + k]
        if len(oc) != k:
            raise IndexError("KAT ran out of random bytes")
        pos[0] += k
        return oc[::-1]  # falcon.py's KAT test reverses each request

    def basesampler(randombytes):
        b9 = randombytes(9)
        cur.clear()
        cur["u72"] = int.from_bytes(b9, "little")
        cur["berexp_bytes"] = []
        return orig_basesampler(lambda k, b9=b9: b9)

    def berexp(x, ccs, randombytes):
        def rb_logged(k):
            v = randombytes(k)
            cur["berexp_bytes"].append(v[0])
            return v

        w = orig_berexp(x, ccs, randombytes=rb_logged)
        cands.append(dict(cur, accept=int(w)))
        return w

    # capture b: the byte read right after the base sampler
    def rb_wrapped(k):
        v = rb(k)
        if k == 1 and "u72" in cur and "b" not in cur:
            cur["b"] = v[0] & 1
        return v

    orig_basesampler, orig_berexp = SZ.basesampler, SZ.berexp
    SZ.basesampler, SZ.berexp = basesampler, berexp
    try:
        z = SZ.samplerz(kat["mu"], kat["sigma"], kat["sigmin"], randombytes=rb_wrapped)
    finally:
        SZ.basesampler, SZ.berexp = orig_basesampler, orig_berexp
    return z, cands, len(stream) - pos[0]


SIGMIN = {0: 1.2778336969128337, 1: 1.298280334344292}  # FALCON-512, FALCON-1024
EDGE_MU = [
    0.0,
    -0.0,
    1.0,
    -1.0,
    0.5,
    -0.5,
    1e-9,
    -1e-9,
    1 - 2.0**-53,
    -(1 - 2.0**-53),
    12288.75,
    -12288.25,
    1e6 + 0.25,
    -1e6 - 0.75,
    2.0**40 + 0.5,
    -(2.0**40) - 0.5,
]


def edge_vectors(seeds):
    """Edge-case centers (zero, integers, halves, values next to integers, large) with seeded random bytes,
    replayed through the reference like the KATs: for each center, FALCON-512 with sigma = 1.3 and
    FALCON-1024 with sigma = 1.82, `seeds` byte streams each."""
    out = []
    for mu in EDGE_MU:
        for ftype, sigma in ((0, 1.3), (1, 1.82)):
            for seed in range(seeds):
                rng = random.Random(f"{mu!r}/{ftype}/{seed}")
                kat = dict(
                    mu=mu,
                    sigma=sigma,
                    sigmin=SIGMIN[ftype],
                    octets=bytes(rng.getrandbits(8) for _ in range(4096)).hex(),
                )
                z, _, left = replay(kat)
                kat["octets"] = kat["octets"][: 2 * (4096 - left)]
                kat["z"] = z
                out.append((ftype, kat))
    return out


def write_vector(f, ftype, kat):
    z, cands, left = replay(kat)
    assert z == kat["z"], "replay does not reproduce the expected z"
    assert left == 0, "random bytes not fully consumed"
    sigma = kat["sigma"]
    f.write(
        f"V {d2b(kat['mu']):016x} {d2b(1 / sigma):016x} {d2b(1 / (2 * sigma * sigma)):016x} "
        f"{ftype} {z & M64:016x} {len(cands)}\n"
    )
    for c in cands:
        bb = c["berexp_bytes"] + [0] * (8 - len(c["berexp_bytes"]))
        r64 = int.from_bytes(bytes(bb), "big")
        f.write(f"I {c['u72']:018x} {c['b']} {r64:016x} {c['accept']}\n")
    return len(cands)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("-n", type=int, default=20, help="KATs per set (0 = all)")
    ap.add_argument("--set", choices=("512", "1024", "both"), default="both")
    ap.add_argument("--edge", type=int, default=0, help="seeds per edge-case center (0 = no edge cases)")
    ap.add_argument("-o", default="samplerz_vec.txt")
    a = ap.parse_args()
    sets = []
    if a.set in ("512", "both"):
        sets.append((0, sampler_KAT512))
    if a.set in ("1024", "both"):
        sets.append((1, sampler_KAT1024))
    n_vec = n_cand = 0
    with open(a.o, "w") as f:
        for ftype, kats in sets:
            chosen = kats if a.n == 0 else kats[: a.n]
            for kat in chosen:
                n_cand += write_vector(f, ftype, kat)
                n_vec += 1
        n_kat = n_vec
        for ftype, kat in edge_vectors(a.edge):
            n_cand += write_vector(f, ftype, kat)
            n_vec += 1
    print(
        f"wrote {a.o}: {n_kat} KATs and {n_vec - n_kat} edge cases, {n_cand} candidates "
        f"(the reference reproduces every KAT)"
    )


if __name__ == "__main__":
    main()
