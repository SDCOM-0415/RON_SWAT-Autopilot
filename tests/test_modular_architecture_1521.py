"""v1.5.21 modularization regression and real Lua require-path smoke."""
from pathlib import Path
import subprocess
import tempfile
import sys
from zipfile import ZipFile
import re
import unittest
from modular_source import ROOT, MAIN, module_paths, source_text
from test_ai_behaviour_1516 import lua54_run


class ModularArchitecture1521Tests(unittest.TestCase):
    def test_only_thin_entry_point(self):
        main=MAIN.read_text(encoding='utf-8')
        self.assertLess(len(main.splitlines()),65)
        self.assertEqual(main.count('require(name)'),1)
        self.assertIn('setmetatable({}, {__index=_G})',main)
        self.assertNotIn('GiveBreachAndClearCommand',main)

    def test_every_module_is_installed_once_in_private_state(self):
        paths=module_paths()
        self.assertEqual(len(set(paths)),len(paths))
        for path in paths:
            self.assertTrue(path.is_file(),str(path))
            raw=path.read_text(encoding='utf-8')
            self.assertIn('return function(state)',raw)
            self.assertIn('local _ENV = state',raw)
            lua54_run(raw,execute=False)
        lua54_run(MAIN.read_text(encoding='utf-8'),execute=False)

    def test_chunk_local_pressure_is_gone(self):
        self.assertLessEqual(len(re.findall(r'^local\s+',MAIN.read_text(),re.M)),8)
        for p in module_paths():
            # Each chunk's only shared lexical scope is `_ENV`; other locals
            # are inside small functions and do not accumulate in the chunk.
            src=p.read_text()
            self.assertEqual(len(re.findall(r'^    local _ENV = state$',src,re.M)),1)
            self.assertFalse(re.search(r'^local function ',src,re.M))

    def test_task_handler_responsibilities_are_separated(self):
        source=source_text()
        for label in ('task_handle_approach','task_handle_actor_progress',
                      'task_handle_door_crossing','task_handle_breach_traverse',
                      'task_handle_timeout','current_task_result'):
            self.assertEqual(source.count('function '+label+'('),1)
        self.assertIn("and task.step=='traverse' and category=='TRAVERSE_STALLED'",source)
        self.assertIn('SWAT_AUTOPILOT_1516_GRAPH.record_crossing',source)
        self.assertIn('SWAT_AUTOPILOT_1516_COMMAND.poll',source)

    def test_dead_paths_removed(self):
        s=source_text()
        self.assertNotIn('watch_auto(',s)
        self.assertNotIn('function SWAT_AUTOPILOT_158_GUARD.blue_find_attacker_tracking_captain',s)
        self.assertNotIn('function SWAT_AUTOPILOT_158_GUARD.blue_suspect_still_threatening',s)
        self.assertIn('function SWAT_AUTOPILOT_158_GUARD.blue_protect_captain',s)
        self.assertIn('function watch_stall(',s)

    def test_reproducible_vortex_package_has_every_module(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)/'mod.zip'
            subprocess.run([sys.executable,str(ROOT/'tools/package_vortex.py'),
                            '--output',str(out)],check=True,capture_output=True,text=True)
            with ZipFile(out) as z:
                self.assertIsNone(z.testzip())
                prefix='ue4ss/Mods/CostMillion - SWAT Autopilot/'
                files=[MAIN,*module_paths(),ROOT/'enabled.txt']
                self.assertEqual(len(z.namelist()),len(files))
                for path in files:
                    arc=prefix+path.relative_to(ROOT).as_posix()
                    self.assertIn(arc,z.namelist())
                    self.assertEqual(z.read(arc),path.read_bytes())

    def test_actual_module_require_and_f8(self):
        smoke=(ROOT/'tests/ue4ss_offline_smoke.lua').read_text(encoding='utf-8')
        dirname=str((ROOT/'Scripts').resolve()).replace('\\','/')
        # Only the test harness supplies `arg`, as if run by Lua directly.
        loader='arg={[1]='+repr(dirname)+'}\n'+smoke
        lua54_run(loader,execute=True)

if __name__=='__main__':
    unittest.main()
