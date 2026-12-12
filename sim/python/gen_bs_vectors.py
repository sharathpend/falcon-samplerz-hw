"""BaseSampler test vectors -> OUTDIR/bs_vec.txt: 72-bit u and z0 = number of RCDT entries u is below
(FALCON reference). 20 random inputs, every RCDT entry and the value below it, 0 and 2^72 - 1.

Usage: python3 gen_bs_vectors.py OUTDIR
"""

import os
import random
import sys

from samplerz import RCDT


def main():
    out = os.path.join(sys.argv[1], "bs_vec.txt")
    rng = random.Random(7)
    us = [rng.getrandbits(72) for _ in range(20)] + [v for e in RCDT for v in (e, e - 1)] + [0, (1 << 72) - 1]
    with open(out, "w") as f:
        for u in us:
            f.write(f"{u:018x} {sum(1 for e in RCDT if u < e):016x}\n")
    print(f"wrote {out}: {len(us)} BaseSampler inputs")


if __name__ == "__main__":
    main()
