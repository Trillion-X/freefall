"""Safety: allow/deny rules, decider risk scores, confirmations, kill switch.

The kill switch is the registry tool tools/stop-everything-an-ai-is-doing
(do-work/kill_switch.py); this file only loads it from the copy in tools/.
"""

from importlib.util import module_from_spec, spec_from_file_location

from ..tools_root import root
from .gate import SafetyGate, Verdict, terminal_confirm, terminal_input as terminal

_KILL_SWITCH = root() / "stop-everything-an-ai-is-doing" / "do-work" / "kill_switch.py"
_spec = spec_from_file_location("freefall_tool_stop_everything", _KILL_SWITCH)
_tool = module_from_spec(_spec)
_spec.loader.exec_module(_tool)
KillSwitch = _tool.KillSwitch

__all__ = ["SafetyGate", "Verdict", "KillSwitch", "terminal_confirm"]
