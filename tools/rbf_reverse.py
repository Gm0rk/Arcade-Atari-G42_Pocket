#!/usr/bin/env python3
"""
rbf_reverse.py - make the Pocket's bitstream.rbf_r from a Quartus .rbf (RoadRiot4WD.rbf, ...)

The Pocket loads the bitstream with each byte's bits reversed.

    rbf_reverse.py src/fpga/output_files/RoadRiot4WD.rbf bitstream.rbf_r

Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
"""
import sys

if len(sys.argv) != 3:
    sys.exit(__doc__)
table = bytes(int('{:08b}'.format(i)[::-1], 2) for i in range(256))
with open(sys.argv[1], 'rb') as f:
    data = f.read()
with open(sys.argv[2], 'wb') as f:
    f.write(data.translate(table))
print('%s: %d bytes' % (sys.argv[2], len(data)))
