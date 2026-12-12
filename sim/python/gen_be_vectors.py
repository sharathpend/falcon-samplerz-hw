"""BerExp test vectors for one version -> OUTDIR/be_vec_<V>.txt, one call per line:
    x  ccs  r64  z  w  w_falcon
x >= 0, ccs in [0.70, 1) (FALCON: ccs = sigma_min / sigma' < 1): doubles (hex bit patterns); r64: the 8 random bytes, the first compared in [63:56];
z: the hardware's z (model); w: the hardware's decision (model); w_falcon: FALCON's decision with the
same random bytes. 300 random calls, plus 12 where the first 1-4 random bytes equal z's top bytes
(multi-byte comparisons), plus x = 0 and large x (s saturates at 63).

Usage: python3 gen_be_vectors.py A|B|C OUTDIR
"""

import math
import os
import random
import sys

from hw_models import d2b, decide, falcon_z, z_hw


def main():
    ver, outdir = sys.argv[1], sys.argv[2]
    rng = random.Random(11)

    def rbytes(k):
        return [rng.getrandbits(8) for _ in range(k)]

    cases = [
        (
            rng.choice([rng.uniform(0, math.log(2)), rng.uniform(0, 12), rng.uniform(0, 60)]),
            rng.uniform(0.70, 1.0),
            rbytes(8),
        )
        for _ in range(300)
    ]
    for k in range(1, 5):
        for _ in range(3):
            x, c = rng.uniform(0, 3), rng.uniform(0.70, 1.0)
            z = z_hw(ver, x, c)
            cases.append((x, c, [(z >> (56 - 8 * j)) & 0xFF for j in range(k)] + rbytes(8 - k)))
    cases += [
        (0.0, 0.8, rbytes(8)),
        (0.0, 0.9999999999, [0xFF] * 8),
        (50.0, 0.9, [0] * 8),
        (100.0, 0.75, [0] * 8),
    ]
    out = os.path.join(outdir, f"be_vec_{ver}.txt")
    with open(out, "w") as f:
        for x, c, ps in cases:
            z = z_hw(ver, x, c)
            f.write(
                f"{d2b(x):016x} {d2b(c):016x} {int.from_bytes(bytes(ps), 'big'):016x} {z:016x} "
                f"{decide(z, ps)} {decide(falcon_z(x, c), ps)}\n"
            )
    print(f"wrote {out}: {len(cases)} BerExp calls")


if __name__ == "__main__":
    main()
