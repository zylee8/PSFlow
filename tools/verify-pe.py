#!/usr/bin/env python3
"""Inspect the cross-built PE artifacts without loading or running any of them."""
import os
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
out = Path(sys.argv[1]) if len(sys.argv)>1 else root / 'build' / 'win64'
tests = {'Adaptive', 'Targets', 'timeline', 'queue', 'ps5_packets', 'capture', 'decoder', 'core-smoke'}
if {p.stem for p in (out/'tests').glob('*.exe')} != tests:
    raise SystemExit('Unexpected test inventory')
for path in [out/'PSFlow.exe', *sorted((out/'tests').glob('*.exe'))]:
    text = subprocess.check_output(['llvm-readobj','--file-headers','--coff-imports',str(path)],text=True)
    if 'IMAGE_FILE_MACHINE_AMD64' not in text or 'Magic: 0x20B' not in text:
        raise SystemExit('Expected PE32+ x64: '+path.name)
    names = re.findall(r'^  Name: (.+?\.dll)\s*$',text,re.I|re.M)
    if not names or any(re.match(r'(lib|msys|cyg|avcodec|avutil|avformat)',n,re.I) for n in names):
        raise SystemExit('Check runtime dependencies: '+path.name)
    raw=path.read_bytes()
    # Precompiled llvm-mingw libc++abi contains its CI source locations.
    # Allow just that upstream prefix when scanning for local paths.
    local = raw.replace(b'/Users/runner/work/llvm-mingw/llvm-mingw/llvm-project/libcxxabi/',b'libcxxabi/')
    for value in [os.path.expanduser('~')+'/', '/Users/', '/var/folders/']:
        if any(value.encode(enc) in local for enc in ('utf-8','utf-16le')):
            raise SystemExit('Unexpected build path in '+path.name)
    if path.name=='PSFlow.exe':
        for symbol in ['D3DCompile','D3D11CreateDevice','MFStartup','MFEnumDeviceSources',
                       'MFCreateSourceReaderFromMediaSource','XInputGetState','CoCreateInstance']:
            if 'Symbol: '+symbol+' ' not in text: raise SystemExit('Missing import '+symbol)
        if 'IMAGE_SUBSYSTEM_WINDOWS_GUI' not in text: raise SystemExit('Expected GUI subsystem')
        if (root/'src'/'motion.hlsl').read_bytes() not in raw:
            raise SystemExit('Shader source and executable do not match')
        print('Player imports: '+', '.join(names))
    print('PASS PE32+ x64',path.name)
