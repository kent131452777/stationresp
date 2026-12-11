"""Use the same scientific checks for the CJS and a shipped executable."""
import os
from pathlib import Path
import shutil


def cli_command(cli):
    executable = os.environ.get("STATIONRESP_EXECUTABLE")
    if executable:
        path = Path(executable).resolve()
        if not path.is_file():
            raise ValueError(f"Missing StationResp executable: {path}")
        return [str(path)]
    node = shutil.which("node")
    path = Path(cli).resolve()
    if not node or not path.is_file():
        raise ValueError("Supply STATIONRESP_EXECUTABLE, or Node.js and a CJS entry point via --cli")
    return [node, str(path)]
