<#
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
#>
[CmdletBinding()]
param(
  [string] $Compiler = $(if ($env:FPC) { $env:FPC } else { 'fpc' }),
  [string[]] $Tests = @(
    'smoke', 'replay', 'evidence', 'ranking', 'argo', 'routing', 'collapse',
    'sessions', 'pipeline', 'lifecycle', 'remote'
  )
)

$ErrorActionPreference = 'Stop'
$fpc = Get-Command -Name $Compiler -CommandType Application -ErrorAction SilentlyContinue |
  Select-Object -First 1
if (-not $fpc) {
  throw "Free Pascal compiler '$Compiler' was not found. Set FPC or pass -Compiler <path>."
}

function Get-MuseCompilerInfo([string] $Option) {
  $value = & $fpc.Source $Option
  if ($LASTEXITCODE -ne 0 -or -not $value) {
    throw "Compiler probe $Option failed with exit code $LASTEXITCODE."
  }
  return $value.Trim()
}

Push-Location -LiteralPath $PSScriptRoot
try {
  if (-not (Test-Path -LiteralPath 'vendor/wfc/src/wfc.pas' -PathType Leaf)) {
    throw 'Missing WFC source. Run git submodule update --init --recursive -- vendor/wfc'
  }
  if (Test-Path -LiteralPath '.git') {
    $pin = git submodule status -- vendor/wfc
    if ($LASTEXITCODE -ne 0 -or -not $pin -or $pin[0] -ne ' ') {
      throw 'Check vendor/wfc against the pinned gitlink using git submodule status -- vendor/wfc'
    }
    Write-Host "WFC$pin"
  }

  $version = Get-MuseCompilerInfo '-iV'
  $cpu = Get-MuseCompilerInfo '-iTP'
  $os = Get-MuseCompilerInfo '-iTO'
  Write-Host "FPC $($fpc.Source) ($version, $cpu-$os)"
  $output = "build/native/$version/$cpu-$os"
  $units = "$output/units"
  $bin = "$output/bin"
  New-Item -ItemType Directory -Force -Path $units, $bin | Out-Null
  $options = @(
    '-Mdelphi', '-Sa', '-Cr', '-Co', '-Ci', '-gl',
    '-Fusrc', '-Fusrc/internal', '-Futests/fixtures', '-Fuvendor/wfc/src',
    "-FU$units", "-FE$bin"
  )
  $suffix = if ($os -in 'win32', 'win64') { '.exe' } else { '' }
  $rebuild = @('-B')
  $run = "$output/checks/$([guid]::NewGuid().ToString('N'))"
  New-Item -ItemType Directory -Force -Path $run | Out-Null
  foreach ($test in $Tests) {
    if ($test -notmatch '^[a-z]+$') {
      throw "Invalid test name '$test'."
    }
    & $fpc.Source @options @rebuild "tests/muse.$test.lpr"
    if ($LASTEXITCODE -ne 0) {
      throw "Native compilation of $test failed with exit code $LASTEXITCODE."
    }
    $rebuild = @()
    $executable = "./$bin/muse.$test$suffix"
    switch ($test) {
      'replay' {
        & $executable emit "$output/replay.txt" > "$output/replay-run.txt"
        if ($LASTEXITCODE -ne 0) {
          throw "Failed to produce replay receipt."
        }
        & $executable verify "$output/replay.txt"
      }
      'sessions' {
        & $executable
        if ($LASTEXITCODE -ne 0) {
          throw "Session tests failed."
        }
        & $executable emit "$run/turn.ctx"
        if ($LASTEXITCODE -ne 0) {
          throw "Saving the context failed."
        }
        & $executable verify "$run/turn.ctx"
      }
      'pipeline' {
        & $executable emit "$run/model"
        if ($LASTEXITCODE -ne 0) {
          throw "Pipeline training failed."
        }
        & $executable verify "$run/model"
      }
      'lifecycle' {
        & $executable "$run/revisions"
      }
      'remote' {
        & $fpc.Source @options 'tools/argo.peer.lpr'
        if ($LASTEXITCODE -ne 0) {
          throw "Peer compilation failed."
        }
        & $executable "$run/remote" "./$bin/argo.peer$suffix"
      }
      default {
        & $executable
      }
    }
    if ($LASTEXITCODE -ne 0) {
      throw "Native $test test failed with exit code $LASTEXITCODE."
    }
  }
}
finally {
  Pop-Location
}
