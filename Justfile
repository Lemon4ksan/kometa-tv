# Task runner recipes for kometa-tv
#
# Offloaded laptop build (alternative to local `just build` on Windows):
#   laptop-run -- goose build -O2 -o bin/kometa-tv.exe app/main.goose
#   laptop-run --pull bin/kometa-tv.exe

set windows-shell := ["powershell.exe", "-NoLogo", "-ExecutionPolicy", "Bypass", "-Command"]

default:
    @just --list

assets:
    python tools/gen_win32_assets.py --version 0.1.0

stamp version="0.1.0":
    python tools/stamp_win32_exe.py bin/kometa-tv.exe --version "{{ version }}" --verify

[windows]
assoc *args:
    powershell.exe -NoLogo -ExecutionPolicy Bypass -File tools/register_windows_assoc.ps1 {{ args }}

check target=".":
    goose-lit check "{{ target }}"

check-entry entry="app/main.goose":
    goose check "{{ entry }}"

[unix]
test pattern="tests" *args:
    #!/usr/bin/env sh
    set -eu
    if [ -z "${CLUTCH_DISABLE:-}" ] || [ "${CLUTCH_DISABLE:-}" = "0" ]; then
        if command -v clutch >/dev/null 2>&1; then
            export GOOSE_CC="$(command -v clutch)"
        fi
    fi
    goose-lit "{{ pattern }}" {{ args }}

[windows]
test pattern="tests" *args:
    $env:GOOSE_CC = (Resolve-Path tools/gcc_noavx.cmd).Path; goose-lit "{{ pattern }}" {{ args }}

gate target="." max="25":
    goose-lit gate "{{ target }}" {{ max }}

crap target="." threshold="25.0":
    goose-lit crap "{{ target }}" --threshold {{ threshold }}

sloc target=".":
    goose-lit sloc "{{ target }}" --smells --no-baseline

profile target="benches/codec_bench.goose" *args:
    goose-lit profile "{{ target }}" {{ args }}

fmt:
    goose format .

fmt-check:
    goose format --check .

lint:
    ruff check tools/

logbook:
    python tools/logbook.py

logbook-check:
    python tools/logbook.py --check

oracle *args:
    python tools/diff_oracle.py {{ args }}

[unix]
build:
    #!/usr/bin/env sh
    set -eu
    mkdir -p bin
    if [ -z "${CLUTCH_DISABLE:-}" ] || [ "${CLUTCH_DISABLE:-}" = "0" ]; then
        if command -v clutch >/dev/null 2>&1; then
            export GOOSE_CC="$(command -v clutch)"
        fi
    fi
    goose build -O2 -o bin/kometa-tv app/main.goose

[windows]
build:
    New-Item -ItemType Directory -Force -Path bin | Out-Null
    $env:GOOSE_CC = (Resolve-Path tools/gcc_noavx.cmd).Path; goose build -O2 -o bin/kometa-tv.exe app/main.goose; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    if (-not (Test-Path bin/raven.dll) -and $env:RAVEN_LIB_PATH -and (Test-Path $env:RAVEN_LIB_PATH)) { Copy-Item -Force $env:RAVEN_LIB_PATH bin/raven.dll }
    python tools/stamp_win32_exe.py bin/kometa-tv.exe --version 0.1.0 --verify; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

[unix]
bloat target="--last" top="10" sort="text":
    clutch bloat "{{ target }}" --top "{{ top }}" --sort "{{ sort }}"

[windows]
bloat target="--last" top="10" sort="text":
    $clutch = (Get-Command clutch.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source); if (-not $clutch -and (Test-Path 'C:\dev\tools\bin\clutch.exe')) { $clutch = 'C:\dev\tools\bin\clutch.exe' }; if (-not $clutch) { throw 'clutch.exe not found on PATH or C:\dev\tools\bin\clutch.exe' }; & $clutch bloat "{{ target }}" --top "{{ top }}" --sort "{{ sort }}"

[unix]
clutch-doctor:
    clutch doctor

[windows]
clutch-doctor:
    $clutch = (Get-Command clutch.exe -ErrorAction SilentlyContinue | Select-Object -First 1 -ExpandProperty Source); if (-not $clutch -and (Test-Path 'C:\dev\tools\bin\clutch.exe')) { $clutch = 'C:\dev\tools\bin\clutch.exe' }; if (-not $clutch) { throw 'clutch.exe not found on PATH or C:\dev\tools\bin\clutch.exe' }; & $clutch doctor

package *args:
    python tools/package_dist.py --version 0.1.0 {{ args }}

dist *args:
    python tools/package_dist.py --version 0.1.0 {{ args }}
