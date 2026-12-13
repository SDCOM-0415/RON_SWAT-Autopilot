#!/usr/bin/env python3
"""Build a Vortex-compatible archive from the modular UE4SS source tree.

Only Scripts/main.lua, Scripts/modules/*.lua, and enabled.txt are packaged.
No game assets, SDK dump, or third-party Mod components are included.
"""
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
import argparse
import sys

ROOT = Path(__file__).resolve().parents[1] if Path(__file__).parent.name == 'tools' else Path(__file__).parent
PREFIX = 'ue4ss/Mods/CostMillion - SWAT Autopilot'


def build(output: Path):
    files=[ROOT/'Scripts'/'main.lua', *sorted((ROOT/'Scripts'/'modules').glob('*.lua'))]
    if len(files)!=15:  # 1 entry + 14 module files
        raise RuntimeError(f'Expected 15 Lua files, found {len(files)}')
    if not (ROOT/'enabled.txt').exists():
        raise RuntimeError('Missing enabled.txt')
    files.append(ROOT/'enabled.txt')
    output.parent.mkdir(parents=True, exist_ok=True)
    with ZipFile(output,'w',ZIP_DEFLATED,compresslevel=9) as archive:
        for src in files:
            arcname=f'{PREFIX}/{src.relative_to(ROOT).as_posix()}'
            archive.write(src,arcname)
    with ZipFile(output) as archive:
        if archive.testzip() is not None: raise RuntimeError('Archive CRC failed')
        names=archive.namelist()
        if len(names)!=len(files): raise RuntimeError('Unexpected archive entries')
        for path in files:
            arcname=f'{PREFIX}/{path.relative_to(ROOT).as_posix()}'
            if archive.read(arcname)!=path.read_bytes():
                raise RuntimeError(f'Content mismatch: {arcname}')
        if any(n.endswith(('.pak','.uasset','.uexp','.dll')) for n in names):
            raise RuntimeError('Unexpected asset in Vortex ZIP')
    return len(files)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output',type=Path,required=True)
    args=parser.parse_args()
    count=build(args.output)
    print(f'OK: {count} files; CRC and source byte parity verified: {args.output}')
