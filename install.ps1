# errei installer para PowerShell (Windows; roda também no pwsh do Linux e do macOS)
# Uso:
#   Instalar:     irm https://raw.githubusercontent.com/reinanbr/errei/main/install.ps1 | iex
#   Com o modelo: & ([scriptblock]::Create((irm https://raw.githubusercontent.com/reinanbr/errei/main/install.ps1))) -Modelo
#   Versão fixa:  ... -Versao v0.7.0
#   Desinstalar:  & ([scriptblock]::Create((irm https://raw.githubusercontent.com/reinanbr/errei/main/install.ps1))) -Desinstalar
#   Do cmd.exe:   powershell -ExecutionPolicy ByPass -c "irm https://raw.githubusercontent.com/reinanbr/errei/main/install.ps1 | iex"
#
# Instala num ambiente Python isolado (%LOCALAPPDATA%\errei\venv) e cria o comando errei em
# ~\.local\bin, que entra no PATH do usuário. Não pede administrador.
#
# Este arquivo é UTF-8 sem BOM e só tem acentos minúsculos: o Windows PowerShell 5.1 lê um
# .ps1 sem BOM como ANSI, e nessa leitura maiúsculas acentuadas e aspas tipográficas viram
# aspas do PowerShell. O teste tests/test_windows.py confere isso.

param(
    [Alias('Model')][switch]$Modelo,
    [Alias('Version')][string]$Versao = '',
    [Alias('Uninstall')][switch]$Desinstalar,
    [Alias('h', 'Help')][switch]$Ajuda
)

try {
    & {
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'  # o Invoke-WebRequest do 5.1 fica lento com a barra

        $REPO = if ($env:ERREI_REPO) { $env:ERREI_REPO } else { 'reinanbr/errei' }
        $TORCH_INDEX = 'https://download.pytorch.org/whl/cpu'
        $WIN = ($PSVersionTable.PSVersion.Major -lt 6) -or $IsWindows

        # mesmas pastas de errei.paths: XDG se definido; senão as do sistema
        if ($env:XDG_DATA_HOME) { $DATA_DIR = Join-Path $env:XDG_DATA_HOME 'errei' }
        elseif ($WIN) { $DATA_DIR = Join-Path $env:LOCALAPPDATA 'errei' }
        else { $DATA_DIR = [IO.Path]::Combine($HOME, '.local', 'share', 'errei') }
        if ($env:XDG_CACHE_HOME) { $CACHE_DIR = Join-Path $env:XDG_CACHE_HOME 'errei' }
        elseif ($WIN) { $CACHE_DIR = [IO.Path]::Combine($env:LOCALAPPDATA, 'errei', 'cache') }
        else { $CACHE_DIR = [IO.Path]::Combine($HOME, '.cache', 'errei') }
        $LT_DIR = if ($env:LTP_PATH) { $env:LTP_PATH } else { [IO.Path]::Combine($HOME, '.cache', 'language_tool_python') }
        $VENV = Join-Path $DATA_DIR 'venv'
        $BIN_DIR = if ($env:ERREI_BIN_DIR) { $env:ERREI_BIN_DIR } else { [IO.Path]::Combine($HOME, '.local', 'bin') }
        if ($WIN) {
            $VENV_PY = [IO.Path]::Combine($VENV, 'Scripts', 'python.exe')
            $VENV_ERREI = [IO.Path]::Combine($VENV, 'Scripts', 'errei.exe')
            $BIN_ERREI = Join-Path $BIN_DIR 'errei.exe'
        } else {
            $VENV_PY = [IO.Path]::Combine($VENV, 'bin', 'python')
            $VENV_ERREI = [IO.Path]::Combine($VENV, 'bin', 'errei')
            $BIN_ERREI = Join-Path $BIN_DIR 'errei'
        }
        $URL = "https://raw.githubusercontent.com/$REPO/main/install.ps1"

        # --- helpers ---

        function info([string]$m) { Write-Host ':: ' -ForegroundColor Cyan -NoNewline; Write-Host $m }
        function ok([string]$m) { Write-Host '[OK] ' -ForegroundColor Green -NoNewline; Write-Host $m }
        function warn([string]$m) { Write-Host '[AVISO] ' -ForegroundColor Yellow -NoNewline; Write-Host $m }
        function die([string]$m) { throw $m }

        function run {
            # roda um programa e para se ele falhar ($ErrorActionPreference não vale para
            # programas; com 'Stop', o 5.1 abortaria só porque o pip escreveu no stderr)
            $ErrorActionPreference = 'Continue'
            $exe, $argv = $args
            if (-not (Get-Command $exe -ErrorAction SilentlyContinue)) { die "'$exe' não encontrado" }
            & $exe @argv
            if ($LASTEXITCODE -ne 0) { die "falhou (código $LASTEXITCODE): $exe $argv" }
        }

        function python_ok([string[]]$cmd) {
            # caminho do Python >= 3.10 que $cmd (ex.: py -3.12) executa, ou $null
            $ErrorActionPreference = 'SilentlyContinue'
            if (-not (Get-Command $cmd[0] -ErrorAction SilentlyContinue)) { return $null }
            $prog = $cmd[0]
            $resto = @($cmd | Select-Object -Skip 1)
            try {
                $exe = & $prog @resto -c 'import sys; print(sys.executable) if sys.version_info >= (3, 10) else sys.exit(1)' 2>$null
            } catch { return $null }
            if ($LASTEXITCODE -eq 0 -and $exe) { return ([string]$exe).Trim() }
            return $null
        }

        function add_path([string]$dir) {
            # PATH do usuário pelo registro, sem expandir o que já está lá (%USERPROFILE%...)
            $reg = 'registry::HKEY_CURRENT_USER\Environment'
            $atual = (Get-Item -LiteralPath $reg).GetValue('Path', '', 'DoNotExpandEnvironmentNames') -split ';' -ne ''
            if ($atual -contains $dir) { return $false }
            Set-ItemProperty -LiteralPath $reg -Name Path -Type ExpandString -Value ((@($atual) + $dir) -join ';')
            # avisa o Windows da mudança (terminais novos já veem o PATH novo)
            $tmp = 'errei-' + [guid]::NewGuid().ToString('N')
            [Environment]::SetEnvironmentVariable($tmp, '1', 'User')
            [Environment]::SetEnvironmentVariable($tmp, [NullString]::Value, 'User')
            return $true
        }

        if ($Ajuda) {
            Write-Host @"
errei installer (PowerShell)

Instalar:
  irm $URL | iex
Instalar também os modelos locais errei-cita e errei-resumo (torch CPU, ~1,5 GB):
  & ([scriptblock]::Create((irm $URL))) -Modelo
Versão específica:
  & ([scriptblock]::Create((irm $URL))) -Versao v0.7.0
Desinstalar:
  & ([scriptblock]::Create((irm $URL))) -Desinstalar

Variáveis: ERREI_BIN_DIR (pasta do comando), ERREI_NO_MODIFY_PATH=1 (não mexe no PATH),
ERREI_REPO, ERREI_RELEASE_URL.
"@
            return
        }

        # --- desinstalar ---

        if ($Desinstalar) {
            info "Removendo $BIN_ERREI e $VENV..."
            Remove-Item -LiteralPath $BIN_ERREI -Force -ErrorAction SilentlyContinue
            if (Test-Path -LiteralPath $VENV) { Remove-Item -LiteralPath $VENV -Recurse -Force }
            ok 'errei removido'
            Write-Host ''
            info 'Mantidos (apague se quiser):'
            Write-Host ("    {0}   (modelos locais)" -f (Join-Path $DATA_DIR 'modelos'))
            Write-Host ("    {0}   (cache HTTP)" -f $CACHE_DIR)
            Write-Host ("    {0}   (LanguageTool)" -f $LT_DIR)
            if ($WIN) { Write-Host ("    {0}   (no PATH do usuário)" -f $BIN_DIR) }
            return
        }

        # --- verificações ---

        if ($PSVersionTable.PSVersion.Major -lt 6) {
            # o Windows PowerShell 5.1 pode não ter o TLS 1.2 ligado, e o GitHub exige
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        }
        if ($WIN) {
            $candidatos = @('py -3.13', 'py -3.12', 'py -3.11', 'py -3.10', 'py -3', 'python3', 'python')
        } else {
            $candidatos = @('python3.13', 'python3.12', 'python3.11', 'python3.10', 'python3', 'python')
        }
        $PY = $null
        foreach ($c in $candidatos) {
            $PY = python_ok ($c -split ' ')
            if ($PY) { break }
        }
        if (-not $PY) {
            if ($WIN) { die 'Python >= 3.10 não encontrado (instale de https://www.python.org ou: winget install Python.Python.3.13)' }
            die 'Python >= 3.10 não encontrado (instale python3)'
        }
        ok "Python: $(& $PY --version) ($PY)"

        # --- versão ---

        if (-not $Versao) {
            info 'Buscando a versão mais recente...'
            try {
                $Versao = [string](Invoke-RestMethod -UseBasicParsing "https://api.github.com/repos/$REPO/releases/latest").tag_name
            } catch { $Versao = '' }
            if (-not $Versao -and (Get-Command git -ErrorAction SilentlyContinue)) {
                $ErrorActionPreference = 'Continue'
                $tags = & git ls-remote --tags --sort=-v:refname "https://github.com/$REPO.git" 2>$null
                $ErrorActionPreference = 'Stop'
                foreach ($t in @($tags)) {
                    if ([string]$t -match 'refs/tags/(v\d+\.\d+\.\d+)$') { $Versao = $Matches[1]; break }
                }
            }
        }
        if (-not $Versao) { die "não foi possível determinar a versão (há release em ${REPO}?)" }
        ok "Versão: $Versao"

        # --- download + checksum ---

        $TMP = Join-Path ([IO.Path]::GetTempPath()) ('errei-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $TMP | Out-Null
        try {
            $PKGVER = $Versao -replace '^v', ''
            $WHEEL = "errei-$PKGVER-py3-none-any.whl"
            $BASE_URL = if ($env:ERREI_RELEASE_URL) { $env:ERREI_RELEASE_URL } else { "https://github.com/$REPO/releases/download/$Versao" }
            $WHEEL_FILE = Join-Path $TMP $WHEEL

            info "Baixando $WHEEL..."
            $SOURCE = $null
            try {
                Invoke-WebRequest -UseBasicParsing -Uri "$BASE_URL/$WHEEL" -OutFile $WHEEL_FILE
            } catch { $WHEEL_FILE = $null }
            if ($WHEEL_FILE) {
                $SUMS = Join-Path $TMP 'sha256sums.txt'
                try {
                    Invoke-WebRequest -UseBasicParsing -Uri "$BASE_URL/sha256sums.txt" -OutFile $SUMS
                } catch { $SUMS = $null }
                if ($SUMS) {
                    $expected = ''
                    foreach ($linha in Get-Content -LiteralPath $SUMS) {
                        $p = $linha.Trim() -split '\s+', 2
                        if ($p.Count -eq 2 -and $p[1].TrimStart('*') -eq $WHEEL) { $expected = $p[0].ToLower() }
                    }
                    $actual = (Get-FileHash -LiteralPath $WHEEL_FILE -Algorithm SHA256).Hash.ToLower()
                    if ($expected -and $expected -ne $actual) { die "checksum não confere para $WHEEL" }
                    if ($expected) { ok 'Checksum verificado' }
                    else { warn "sha256sums.txt sem linha para $WHEEL; checksum não verificado" }
                } else {
                    warn 'sha256sums.txt indisponível; checksum não verificado'
                }
                # [Uri]::new, e não o cast [Uri]: o cast aceita URI relativa, e no Linux e no
                # macOS /tmp/... vira relativa, com AbsoluteUri vazio
                $SOURCE = [Uri]::new($WHEEL_FILE).AbsoluteUri
            } else {
                warn "Download do wheel falhou; instalando a partir do código-fonte da tag $Versao"
                if (-not (Get-Command git -ErrorAction SilentlyContinue)) { die "'git' é necessário e não foi encontrado no PATH" }
                $SOURCE = "git+https://github.com/$REPO.git@$Versao"
            }

            # --- instalação ---

            $EXTRAS = if ($Modelo) { 'all,modelo' } else { 'all' }

            info "Criando ambiente isolado em $VENV..."
            if (Test-Path -LiteralPath $VENV) { Remove-Item -LiteralPath $VENV -Recurse -Force }
            New-Item -ItemType Directory -Force -Path $DATA_DIR, $BIN_DIR | Out-Null
            if (Get-Command uv -ErrorAction SilentlyContinue) {
                run uv venv --quiet --python $PY $VENV
                $PIP = @('uv', 'pip', 'install', '--quiet', '--python', $VENV_PY)
                $TORCH_ARGS = @('--extra-index-url', $TORCH_INDEX, '--index-strategy', 'unsafe-best-match')
            } else {
                run $PY -m venv $VENV
                run $VENV_PY -m pip install --quiet --upgrade pip
                $PIP = @($VENV_PY, '-m', 'pip', 'install', '--quiet')
                $TORCH_ARGS = @('--extra-index-url', $TORCH_INDEX)
            }

            if ($Modelo) {
                info "Instalando errei[$EXTRAS] (inclui torch CPU; pode levar alguns minutos)..."
                run @PIP @TORCH_ARGS "errei[$EXTRAS] @ $SOURCE"
            } else {
                info "Instalando errei[$EXTRAS]..."
                run @PIP "errei[$EXTRAS] @ $SOURCE"
            }
        } finally {
            Remove-Item -LiteralPath $TMP -Recurse -Force -ErrorAction SilentlyContinue
        }

        # no Windows, link simbólico pede administrador: o .exe do venv é copiado (ele aponta
        # para o Python do venv pelo caminho completo, então funciona de qualquer pasta)
        Remove-Item -LiteralPath $BIN_ERREI -Force -ErrorAction SilentlyContinue
        if ($WIN) { Copy-Item -LiteralPath $VENV_ERREI -Destination $BIN_ERREI -Force }
        else { New-Item -ItemType SymbolicLink -Path $BIN_ERREI -Target $VENV_ERREI | Out-Null }
        ok "Comando: $BIN_ERREI"

        if ($Modelo) {
            info 'Baixando os modelos locais (errei-cita, errei-resumo)...'
            $repoAntes = $env:ERREI_REPO
            $env:ERREI_REPO = $REPO
            try {
                $ErrorActionPreference = 'Continue'
                & $VENV_ERREI modelo baixar --versao $Versao
                if ($LASTEXITCODE -eq 0) { ok 'Modelos instalados' }
                else { warn "Algum modelo não foi baixado; o errei funciona sem eles (veja 'errei modelo info')" }
            } finally {
                $ErrorActionPreference = 'Stop'
                $env:ERREI_REPO = $repoAntes
            }
        }

        # --- verificação ---

        $versaoInstalada = & $BIN_ERREI --version
        if ($LASTEXITCODE -ne 0) { die "$BIN_ERREI não executou" }
        ok "Versão: $versaoInstalada"
        $sep = [IO.Path]::PathSeparator
        $jaNoPath = @($env:PATH -split [regex]::Escape($sep)) -contains $BIN_DIR
        if ($WIN -and -not $env:ERREI_NO_MODIFY_PATH) {
            if (add_path $BIN_DIR) { ok "$BIN_DIR adicionado ao PATH do usuário (vale para terminais novos)" }
        } elseif (-not $jaNoPath) {
            warn "$BIN_DIR não está no PATH. Adicione-o ao PATH (ou ao seu perfil do PowerShell):"
            Write-Host ('    $env:PATH = "{0}{1}" + $env:PATH' -f $BIN_DIR, $sep)
        }
        if (-not $jaNoPath) { $env:PATH = "$BIN_DIR$sep$env:PATH" }  # já vale nesta sessão

        Write-Host ''
        info 'Próximos passos:'
        Write-Host '    errei doctor --download     # Java/LanguageTool (gramática), hunspell, modelo'
        Write-Host ('    cd {0}' -f $(if ($WIN) { 'C:\caminho\do\artigo' } else { '~/caminho/do/artigo' }))
        Write-Host '    errei .                     # auditoria offline'
        Write-Host '    errei . --online --pdf relatorio.pdf'
        Write-Host ''
    }
} catch {
    Write-Host 'erro: ' -ForegroundColor Red -NoNewline
    Write-Host $_.Exception.Message
    if ($PSCommandPath) { exit 1 }  # rodando como arquivo; com irm | iex, não fecha a sessão
}
