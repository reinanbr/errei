"""Pastas do usuário: configuração, cache e dados.

Linux e macOS seguem o XDG. No Windows, sem ``XDG_*`` definida, valem as pastas do próprio
sistema: ``%APPDATA%\\errei`` (config), ``%LOCALAPPDATA%\\errei`` (dados) e
``%LOCALAPPDATA%\\errei\\cache``.
"""

from __future__ import annotations

import os
from pathlib import Path

WINDOWS = os.name == "nt"


def _pasta(var: str, posix: tuple[str, ...], windows: tuple[str, ...]) -> Path:
    """``$var/errei``; sem a variável, o padrão do sistema."""
    base = os.environ.get(var)
    if base:
        return Path(base) / "errei"
    if WINDOWS:
        env, padrao, *sub = windows  # %APPDATA% ou %LOCALAPPDATA%
        raiz = os.environ.get(env) or Path.home() / "AppData" / padrao
        return Path(raiz, "errei", *sub)
    return Path.home().joinpath(*posix) / "errei"


def config_dir() -> Path:
    """``~/.config/errei`` (Windows: ``%APPDATA%\\errei``), onde fica o ``config.toml``."""
    return _pasta("XDG_CONFIG_HOME", (".config",), ("APPDATA", "Roaming"))


def cache_dir() -> Path:
    """``~/.cache/errei`` (Windows: ``%LOCALAPPDATA%\\errei\\cache``): consultas online."""
    return _pasta("XDG_CACHE_HOME", (".cache",), ("LOCALAPPDATA", "Local", "cache"))


def data_dir() -> Path:
    """``~/.local/share/errei`` (Windows: ``%LOCALAPPDATA%\\errei``): modelos e referências."""
    return _pasta("XDG_DATA_HOME", (".local", "share"), ("LOCALAPPDATA", "Local"))
