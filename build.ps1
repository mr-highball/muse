<#
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
#>
[CmdletBinding()]
param(
  [string] $Compiler = $(if ($env:FPC) { $env:FPC } else { 'fpc' }),
  [switch] $Rebuild,
  [switch] $Win64,
  [switch] $CompileScaleProbes,
  [switch] $CompareStopping,
  [string[]] $Tests = @(
    'boundary', 'smoke', 'replay', 'benchmark', 'evidence', 'adaptive',
    'cloud', 'ranking', 'graphrank', 'rankfeedback', 'themischeck', 'themisgraph', 'themislinks',
    'argo', 'routing', 'collapse',
    'sessions', 'pipeline',
    'lifecycle', 'remote', 'nextbyte', 'propagation', 'learnedpaths',
    'edit', 'editcompare', 'accounts', 'harness',
    'grounding', 'biapower', 'stopproviders', 'stopcontext',
    'feedback', 'trustfeed', 'trustcollapse', 'trusthistory', 'truststore',
    'stopstack', 'stopcounts', 'stopvotes', 'stopframes', 'stopdefaults',
    'boundaryvotes', 'twinrebase', 'trustbalance',
    'mirrorlinks', 'mirrorreplay', 'reflectwfc', 'katoptroncheck',
    'mirrorenergy', 'lynceuscheck', 'worklimits'
  )
)

$ErrorActionPreference = 'Stop'
$fpc = Get-Command -Name $Compiler -CommandType Application -ErrorAction SilentlyContinue |
  Select-Object -First 1
if (-not $fpc) {
  throw "Free Pascal compiler '$Compiler' was not found. Set FPC or pass -Compiler <path>."
}

$target = @()
if ($Win64) {
  $target = @('-Px86_64', '-Twin64')
}

function Get-MuseCompilerInfo([string] $Option) {
  $value = & $fpc.Source @target $Option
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
    $pin = @(git submodule status -- vendor/wfc)
    if ($LASTEXITCODE -ne 0 -or $pin.Count -ne 1 -or -not $pin[0].StartsWith(' ')) {
      throw 'Check vendor/wfc against the pinned gitlink using git submodule status -- vendor/wfc'
    }
    Write-Host "WFC$pin"
  }

  $version = Get-MuseCompilerInfo '-iV'
  $cpu = Get-MuseCompilerInfo '-iTP'
  $os = Get-MuseCompilerInfo '-iTO'
  Write-Host "FPC $($fpc.Source) ($version, $cpu-$os)"
  $output = "build/native/$version/$cpu-$os"
  $bin = "$output/bin"
  $run = "$output/checks/$([guid]::NewGuid().ToString('N').Substring(0,12))"
  $units = if ($Rebuild) { "$run/units" } else { "$output/units" }
  New-Item -ItemType Directory -Force -Path $units, $bin | Out-Null
  $options = $target + @(
    '-Mdelphi', '-Sa', '-Cr', '-Co', '-Ci', '-gl',
    '-Fusrc', '-Fusrc/internal', '-Futests/fixtures', '-Fuvendor/wfc/src', '-Futools',
    "-FU$units", "-FE$bin"
  )
  $suffix = if ($os -in 'win32', 'win64') { '.exe' } else { '' }
  New-Item -ItemType Directory -Force -Path $run | Out-Null
  foreach ($test in $Tests) {
    if ($test -cnotmatch '^[a-z]+$' -or -not (Test-Path -LiteralPath "tests/muse.$test.lpr")) {
      throw "Invalid test name '$test'."
    }
  }
  Write-Host "Checks $run"
  if ($CompareStopping -and $Tests -notcontains 'historystop') {
    $Tests += 'historystop'
  }
  foreach ($test in $Tests) {
    & $fpc.Source @options "tests/muse.$test.lpr"
    if ($LASTEXITCODE -ne 0) {
      throw "Native compilation of $test failed with exit code $LASTEXITCODE."
    }
    $executable = "./$bin/muse.$test$suffix"
    switch ($test) {
      { $_ -eq 'historystop' -and $CompareStopping } {
        & $executable "$run/$test" --providers
        break
      }
      'replay' {
        & $executable emit "$run/replay.txt"
        if ($LASTEXITCODE -ne 0) {
          throw "Failed to produce replay receipt."
        }
        & $executable verify "$run/replay.txt"
      }
      { $_ -in 'argo', 'routing', 'collapse', 'benchmark', 'learnedpaths', 'rankfeedback', 'themischeck', 'themisgraph', 'themislinks',
          'mirrorlinks', 'katoptroncheck',
          'transforms', 'edit', 'editcompare', 'editdiscover', 'historystop',
          'trusthistory', 'truststore', 'stopstack', 'stopdefaults' } {
        & $executable "$run/$test"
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
        foreach ($tool in 'argo.peer', 'argo.export-peer') {
          & $fpc.Source @options "tools/$tool.lpr"
          if ($LASTEXITCODE -ne 0) {
            throw "Compilation of $tool failed."
          }
        }
        & $executable "$run/remote" "./$bin/argo.peer$suffix"
      }
      { $_ -in 'accounts', 'harness' } {
        & $fpc.Source @options 'tools/muse.serviced.lpr'
        if ($LASTEXITCODE -ne 0) {
          throw 'Compilation of muse.serviced failed.'
        }
        & $executable "$run/$test" "./$bin/muse.serviced$suffix"
      }
      default {
        & $executable
      }
    }
    if ($LASTEXITCODE -ne 0) {
      throw "Native $test test failed with exit code $LASTEXITCODE."
    }
  }
  $tools = @()
  if (Test-Path -LiteralPath 'tools/muse.atlas.lpr' -PathType Leaf) {
    $tools += 'muse.atlas'
  }
  if (Test-Path -LiteralPath 'tools/muse.serviced.lpr' -PathType Leaf) {
    $tools += 'muse.serviced'
  }
  $tools += 'muse.stoptrial', 'muse.boundarytrial'
  $tools += 'muse.katoptronbench'
  $tools += 'muse.ranktrial'
  $tools += 'muse.rankpairs'
  $tools += 'muse.themisadmin', 'muse.themisreview', 'muse.themisnovel', 'muse.themiscopy', 'muse.themisrelevance', 'muse.themisbench'
  if ($CompileScaleProbes) {
    $tools += 'muse.scale', 'muse.stage-scale', 'argo.scale', 'muse.predict'
  }
  foreach ($tool in $tools) {
    & $fpc.Source @options "tools/$tool.lpr"
    if ($LASTEXITCODE -ne 0) {
      throw "Compilation of $tool failed."
    }
  }
}
finally {
  Pop-Location
}
