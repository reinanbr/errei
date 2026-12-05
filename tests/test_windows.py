"""Comportamento específico do Windows, testável em qualquer sistema."""

from __future__ import annotations

import io
import shutil
import sys
from pathlib import Path

import pytest

from conftest import ARTIGO
from errei import paths
from errei.cli import _saida_utf8
from helpers import audit


def _achados(root: Path) -> list[tuple[object, ...]]:
    return [(f.code, f.location, f.message, f.excerpt, f.suggestion) for f in audit(root).findings]


def test_fontes_em_crlf_dao_o_mesmo_resultado(tmp_path: Path) -> None:
    """Arquivos salvos no Windows (CRLF) são auditados como os em LF, nas mesmas linhas."""
    crlf = tmp_path / "crlf"
    shutil.copytree(ARTIGO, crlf)
    for p in [*crlf.rglob("*.tex"), *crlf.rglob("*.bib")]:
        lf = p.read_bytes().replace(b"\r\n", b"\n")
        p.write_bytes(lf.replace(b"\n", b"\r\n"))
    lf = tmp_path / "lf"
    shutil.copytree(ARTIGO, lf)
    for p in [*lf.rglob("*.tex"), *lf.rglob("*.bib")]:
        p.write_bytes(p.read_bytes().replace(b"\r\n", b"\n"))
    assert _achados(crlf) == _achados(lf)


@pytest.fixture
def windows(monkeypatch: pytest.MonkeyPatch, tmp_path: Path) -> Path:
    monkeypatch.setattr(paths, "WINDOWS", True)
    for var in ("XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME"):
        monkeypatch.delenv(var, raising=False)
    monkeypatch.setenv("APPDATA", str(tmp_path / "Roaming"))
    monkeypatch.setenv("LOCALAPPDATA", str(tmp_path / "Local"))
    return tmp_path


def test_pastas_do_windows(windows: Path) -> None:
    assert paths.config_dir() == windows / "Roaming" / "errei"
    assert paths.data_dir() == windows / "Local" / "errei"
    assert paths.cache_dir() == windows / "Local" / "errei" / "cache"


def test_cache_do_windows_nao_segue_o_xdg_de_dados(
    windows: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("XDG_DATA_HOME", str(windows / "dados"))
    assert paths.data_dir() == windows / "dados" / "errei"
    assert paths.cache_dir() == windows / "Local" / "errei" / "cache"


def test_xdg_vale_tambem_no_windows(windows: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("XDG_CONFIG_HOME", str(windows / "cfg"))
    monkeypatch.setenv("XDG_CACHE_HOME", str(windows / "cache"))
    monkeypatch.setenv("XDG_DATA_HOME", str(windows / "dados"))
    assert paths.config_dir() == windows / "cfg" / "errei"
    assert paths.cache_dir() == windows / "cache" / "errei"
    assert paths.data_dir() == windows / "dados" / "errei"


def test_saida_redirecionada_no_windows_vira_utf8(
    windows: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.delenv("PYTHONIOENCODING", raising=False)
    bruto = io.BytesIO()
    saida = io.TextIOWrapper(bruto, encoding="cp1252")  # pipe/arquivo no Windows
    monkeypatch.setattr(sys, "stdout", saida)
    monkeypatch.setattr(sys, "stderr", io.TextIOWrapper(io.BytesIO(), encoding="cp1252"))
    _saida_utf8()
    print("✔ nível ≥ 80 █")
    saida.flush()
    assert bruto.getvalue().decode("utf-8").strip() == "✔ nível ≥ 80 █"


def test_pythonioencoding_e_respeitado(windows: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setenv("PYTHONIOENCODING", "cp1252")
    saida = io.TextIOWrapper(io.BytesIO(), encoding="cp1252")
    monkeypatch.setattr(sys, "stdout", saida)
    monkeypatch.setattr(sys, "stderr", io.TextIOWrapper(io.BytesIO(), encoding="cp1252"))
    _saida_utf8()
    assert saida.encoding == "cp1252"


def test_install_ps1_le_igual_no_powershell_51() -> None:
    """O Windows PowerShell 5.1 lê .ps1 sem BOM como ANSI (cp1252), e o ``irm | iex`` se dá
    mal com BOM: o instalador é UTF-8 sem BOM e, lido como cp1252, não ganha aspas."""
    bruto = (ARTIGO.parents[2] / "install.ps1").read_bytes()
    assert not bruto.startswith(b"\xef\xbb\xbf")
    bruto.decode("utf-8")
    ansi = bruto.decode("cp1252", errors="replace")
    assert not set("‘’‚‛“”„") & set(ansi)
