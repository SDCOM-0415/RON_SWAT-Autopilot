"""Read the source of the *actual* module files, without a generated copy.

The returned view is used only by historical source-extracted scenario tests;
production always uses `require('modules/...')` installers from Scripts/main.lua.
"""
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
SCRIPT_DIR = ROOT / 'Scripts'
MAIN = SCRIPT_DIR / 'main.lua'


def module_paths():
    bootstrap = MAIN.read_text(encoding='utf-8')
    names = re.findall(r'^\s*"modules/([a-z_]+)",$', bootstrap, re.M)
    if len(names) != 14 or len(names) != len(set(names)):
        raise AssertionError('Unexpected module manifest: ' + repr(names))
    return [SCRIPT_DIR / 'modules' / (name + '.lua') for name in names]


def source_text():
    blocks=[]
    for path in module_paths():
        raw=path.read_text(encoding='utf-8')
        if raw.count('    local _ENV = state\n') != 1:
            raise AssertionError('Missing isolated module environment: '+str(path))
        chunk=raw.split('    local _ENV = state\n',1)[1]
        if not chunk.endswith('\nend\n'):
            raise AssertionError('Invalid module footer: '+str(path))
        blocks.append(chunk[:-len('\nend\n')])
    return '\n'.join(blocks)
