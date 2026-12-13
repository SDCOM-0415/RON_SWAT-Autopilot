"""v1.5.16 behavior and source-level regressions.

The scenario fixture contains Unreal mocks and assertions; production functions
are extracted from Scripts/main.lua at test time, avoiding a second stale
source-code copy in the repository.

Run: python -m unittest discover -s tests -p 'test_*.py'
The 162 dynamic Lua checks use liblua5.4 when installed, and otherwise skip.
"""
from modular_source import source_text

import ctypes
import ctypes.util
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
MAIN = ROOT / 'Scripts' / 'main.lua'
FIXTURE = ROOT / 'tests' / 'ai_1516_scenarios.lua.tpl'


def extract(src, a, b):
    assert src.count(a) == 1, a
    assert src.count(b) == 1, b
    start = src.index(a)
    end = src.index(b, start)
    assert start < end
    return src[start:end]


def assemble_lua():
    source = source_text()
    blocks = [
        extract(source, 'SWAT_AUTOPILOT_SWEEP_CFG={', '\nSWAT_AUTOPILOT_SAFE_HOOK_PROFILE=true'),
        extract(source, 'SWAT_AUTOPILOT_1516_FAILURE={}', 'SWAT_AUTOPILOT_1510_RECOVERY={}'),
        extract(source, 'SWAT_AUTOPILOT_1510_RECOVERY={}', '\nfunction closest_target('),
        extract(source, 'SWAT_AUTOPILOT_1514_ROUTING={}', '\nfunction closest_room('),
        extract(source, 'SWAT_AUTOPILOT_1512_NAV={}', '\nfunction issue_task('),
        extract(source, 'function task_handle_approach(', '\n-- ---------------------------------------------------------------- independent BLUE autonomous tasking'),
    ]
    fixture = FIXTURE.read_text(encoding='utf-8')
    assert fixture.count('-- REPLACE_WITH_PRODUCTION_LUA --') == 1
    return fixture.replace('-- REPLACE_WITH_PRODUCTION_LUA --', '\n\n'.join(blocks))


def lua54_run(payload, *, execute):
    soname = ctypes.util.find_library('lua5.4')
    if not soname:
        raise unittest.SkipTest('liblua5.4 unavailable: run with a Lua 5.4 runtime')
    lib = ctypes.CDLL(soname)
    ptr = ctypes.c_void_p
    lib.luaL_newstate.restype = ptr
    lib.luaL_openlibs.argtypes = [ptr]
    lib.luaL_loadbufferx.argtypes = [ptr, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_char_p]
    lib.luaL_loadbufferx.restype = ctypes.c_int
    lib.lua_pcallk.argtypes = [ptr, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_longlong, ptr]
    lib.lua_pcallk.restype = ctypes.c_int
    lib.lua_tolstring.argtypes = [ptr, ctypes.c_int, ctypes.POINTER(ctypes.c_size_t)]
    lib.lua_tolstring.restype = ctypes.c_char_p
    lib.lua_close.argtypes = [ptr]
    lua = lib.luaL_newstate()
    if not lua:
        raise RuntimeError('luaL_newstate failed')
    try:
        lib.luaL_openlibs(lua)
        if isinstance(payload, str):
            payload = payload.encode('utf-8')
        error = lib.luaL_loadbufferx(lua, payload, len(payload), b'swat_autopilot_1516', None)
        if not error and execute:
            error = lib.lua_pcallk(lua, 0, 0, 0, 0, None)
        if error:
            detail = lib.lua_tolstring(lua, -1, None)
            raise AssertionError(detail.decode('utf-8', errors='replace') if detail else f'Lua error {error}')
    finally:
        lib.lua_close(lua)


class Behaviour1516Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.src = source_text()

    def test_main_lua54_syntax(self):
        lua54_run(MAIN.read_text(encoding="utf-8"), execute=False)
        from modular_source import module_paths
        for path in module_paths():
            lua54_run(path.read_text(encoding="utf-8"), execute=False)

    def test_162_runtime_scenarios(self):
        lua54_run(assemble_lua(), execute=True)

    def test_no_new_native_hook_for_observer(self):
        observer = extract(self.src, 'SWAT_AUTOPILOT_1516_COMMAND={}', '\nfunction issue_task(')
        self.assertNotIn('RegisterHook(', observer)
        self.assertNotIn(':SetTeam(', observer)

    def test_only_actual_crossing_records_graph(self):
        code = extract(self.src, 'function task_handle_approach(', '\n-- ---------------------------------------------------------------- independent BLUE autonomous tasking')
        self.assertRegex(code, r'if p and crossed then\s+ctx\.smart_visited\[task\.id\]=true\s+SWAT_AUTOPILOT_1510_RECOVERY\.door_succeeded\(ctx,task\)\s+SWAT_AUTOPILOT_1516_GRAPH\.record_crossing')
        self.assertNotIn('SWAT_AUTOPILOT_1516_GRAPH.record_crossing(ctx,task,owner_role,t)',
                         code[:code.index('if p and crossed then')])

    def test_bounded_inflight_and_real_traverse_failure_only(self):
        self.assertIn("and task.step=='traverse' and category=='TRAVERSE_STALLED'", self.src)
        self.assertIn('and not task.move_retried', self.src)
        self.assertIn('native_inflight_grace_s=18', self.src)
        self.assertIn("not retry_grace and not native_inflight", self.src)

    def test_frontier_is_non_authoritative(self):
        self.assertIn('graph.edges[task.id]=entry', self.src)
        self.assertIn('if #graph.recent>24 then table.remove(graph.recent,1) end', self.src)
        self.assertIn('frontier_anchor_candidate_radius=1100', self.src)
        self.assertIn('SWAT_AUTOPILOT_1516_GRAPH.frontier_bonus', self.src)
        self.assertNotRegex(self.src, r'graph\.edges\[task\.id\]=.*cleared')

    def test_mod_version_and_no_change_to_hurryup(self):
        self.assertIn('MOD_VERSION = "1.5.21-modular-responsibilities"', self.src)
        self.assertRegex(self.src, r'HURRY_UP\s*=\s*false')
        self.assertIn('within>=math.min(2,total)', self.src)


if __name__ == '__main__':
    unittest.main()
