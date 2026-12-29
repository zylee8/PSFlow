#!/usr/bin/env python3
"""Run a CPU numerical check of the pixel functions in the actual motion.hlsl.
Usage: python3 tests/motion.py [scratch-directory]. Requires clang++ 17 or newer.
"""
import os
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
out = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else root / 'build' / 'cpu-motion'
out.mkdir(parents=True, exist_ok=True)
# Supply CPU texture and parameter bindings separately. Keep all pixel bodies
# verbatim except for HLSL-only semantics, annotations and numeric literals.
source = (root / 'src' / 'motion.hlsl').read_text(encoding='utf-8')
source = source[source.index('float2 pairLuma('):]
source = re.sub(r'\s*:\s*SV_Target[01]?', '', source)
source = re.sub(r'\[(?:unroll|branch|loop)\]', '', source)
source = re.sub(r'(?<![\w.])(\d*\.\d+)(?!\w)', r'\1f', source)
(out / 'motion_cpu.inc').write_text(source, encoding='utf-8')
binary = out / 'motion_test'
extra = []
if sys.platform == 'darwin':
    sdk = subprocess.check_output(['xcrun', '--show-sdk-path'], text=True).strip()
    extra = ['-isysroot', sdk, '-isystem', str(Path(sdk)/'usr/include/c++/v1')]
if os.environ.get('UBSAN') == '1':
    extra += ['-fsanitize=undefined', '-fno-sanitize-recover=undefined']
subprocess.run([os.environ.get('HOST_CXX', '/usr/bin/clang++'), '-std=c++17',
                '-O2', '-Wall', *extra, '-I', str(out), str(root/'tests'/'motion.cpp'),
                '-o', str(binary)], check=True)
sys.exit(subprocess.run([str(binary)]).returncode)
