#!/bin/bash
# usage: show-shot.sh <in.png>  prints a third-size copy of a screenshot into the log as base64 (for reading a run where artifacts cannot be downloaded)
python3 -I -c "import PIL" 2>/dev/null || python3 -m pip install -q --break-system-packages pillow >/dev/null 2>&1
python3 -I - "$1" <<'PY'
import base64,io,sys
from PIL import Image
i=Image.open(sys.argv[1]).convert("RGB"); i=i.resize((i.width//2,i.height//2)); b=io.BytesIO(); i.save(b,"JPEG",quality=60)
t=base64.b64encode(b.getvalue()).decode(); print("SHOT-BEGIN",sys.argv[1].split("/")[-1])
for k in range(0,len(t),4000): print("SHOT",t[k:k+4000])
print("SHOT-END")
PY
