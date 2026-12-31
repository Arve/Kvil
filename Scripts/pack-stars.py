#!/usr/bin/env python3
# Packs the northern half of the HYG database 4.4 down to magnitude 6.5, for Sources/KvilVinyl/StarData.swift.
# Usage: Scripts/pack-stars.py hyg_v44.csv > stars.txt
import base64, csv, math, struct, sys

S = []
for x in csv.DictReader(open(sys.argv[1])):
    if x['proper']=='Sol' or not x['mag'] or float(x['mag'])>6.5 or float(x['dec'])<0: continue
    S.append((float(x['mag']),float(x['ra'])*15,float(x['dec']),float(x['ci']) if x['ci'] else .5))
S.sort()
K = []
for s in S:  # Close doubles are one star to the eye.
    if any(abs(k[2]-s[2])<.02 and abs(k[1]-s[1])*math.cos(math.radians(s[2]))<.02 for k in K): continue
    K.append(s)
b=b''.join(struct.pack('<HHBB',round(r/360*65536)%65536,round(d/90*65535),round((m+2)*28),max(0,min(255,round((c+.5)*90)))) for m,r,d,c in K)
text = base64.b64encode(b).decode()
print('\n'.join(text[i:i + 120] + '\\' for i in range(0, len(text), 120))[:-1])
