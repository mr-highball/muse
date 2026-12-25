<#
Copyright (c) 2026 mr-highball
SPDX-License-Identifier: LicenseRef-Muse-NC-1.0
Muse - noncommercial research and use with attribution.
Commercial use requires written permission. See LICENSE and NOTICE.md.
#>
[CmdletBinding()]
param(
  [string] $Compiler = '',
  [string] $Config = $(if ($env:PAS2JS_CFG) { $env:PAS2JS_CFG } else { '' }),
  [string] $OutputDir = 'build/browser',
  [switch] $Clean,
  [switch] $SkipSyntaxCheck
)

$ErrorActionPreference = 'Stop'

function Resolve-Pas2JsCompiler([string] $Requested) {
  $candidates = @()
  if ($Requested) {
    $candidates += $Requested
  }
  if ($env:PAS2JS) {
    $candidates += $env:PAS2JS
  }
  $onPath = Get-Command -Name 'pas2js' -CommandType Application -ErrorAction SilentlyContinue |
    Select-Object -First 1
  if ($onPath) {
    $candidates += $onPath.Source
  }
  $fpcup = 'D:\ProgramsAndSuch\fpcupdeluxe\lazarus-trunk\fpc\bin\i386-win32\pas2js.exe'
  $candidates += $fpcup

  foreach ($candidate in $candidates) {
    if (-not $candidate) {
      continue
    }
    if (Test-Path -LiteralPath $candidate -PathType Leaf) {
      return (Resolve-Path -LiteralPath $candidate).Path
    }
    $resolved = Get-Command -Name $candidate -CommandType Application `
      -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($resolved) {
      return $resolved.Source
    }
  }
  throw 'pas2js was not found. Set PAS2JS, add pas2js to PATH, or pass -Compiler <path>.'
}

function Resolve-Pas2JsConfig([string] $CompilerPath, [string] $RequestedConfig) {
  if ($RequestedConfig) {
    if (-not (Test-Path -LiteralPath $RequestedConfig -PathType Leaf)) {
      throw "Specified pas2js config '$RequestedConfig' was not found."
    }
    return (Resolve-Path -LiteralPath $RequestedConfig).Path
  }

  $binDir = Split-Path -Parent $CompilerPath
  $localCfg = Join-Path $binDir 'pas2js.cfg'
  if (Test-Path -LiteralPath $localCfg -PathType Leaf) {
    return ''
  }

  $archDir = Split-Path -Leaf $binDir
  $probe = $binDir
  for ($depth = 0; $depth -lt 4; $depth++) {
    $parent = Split-Path -Parent $probe
    if (-not $parent -or $parent -eq $probe) {
      break
    }
    $probe = $parent
    $ccrArchCfg = Join-Path $probe "ccr\pas2js-rtl\bin\$archDir\pas2js.cfg"
    if (Test-Path -LiteralPath $ccrArchCfg -PathType Leaf) {
      return (Resolve-Path -LiteralPath $ccrArchCfg).Path
    }
    $ccrBinRoot = Join-Path $probe 'ccr\pas2js-rtl\bin'
    if (Test-Path -LiteralPath $ccrBinRoot -PathType Container) {
      $found = Get-ChildItem -LiteralPath $ccrBinRoot -Filter 'pas2js.cfg' -Recurse -File `
        -ErrorAction SilentlyContinue | Select-Object -First 1
      if ($found) {
        return $found.FullName
      }
    }
    $srcCfg = Join-Path $probe 'fpcsrc\utils\pas2js\pas2js.cfg'
    if (Test-Path -LiteralPath $srcCfg -PathType Leaf) {
      return (Resolve-Path -LiteralPath $srcCfg).Path
    }
  }
  return ''
}

Push-Location -LiteralPath $PSScriptRoot
try {
  if (-not (Test-Path -LiteralPath 'vendor/nyx/src/nyx.types.pas' -PathType Leaf)) {
    throw 'Missing Nyx source. Run git submodule update --init --recursive -- vendor/nyx'
  }
  if (Test-Path -LiteralPath '.git') {
    $pin = @(git submodule status -- vendor/nyx)
    if ($LASTEXITCODE -ne 0 -or $pin.Count -ne 1 -or -not $pin[0].StartsWith(' ')) {
      throw 'Check vendor/nyx against the pinned gitlink using git submodule status -- vendor/nyx'
    }
    Write-Host "Nyx$pin"
  }

  $pas2js = Resolve-Pas2JsCompiler $Compiler
  $cfgPath = Resolve-Pas2JsConfig $pas2js $Config
  $version = (& $pas2js -iV)
  if ($LASTEXITCODE -ne 0 -or -not $version) {
    throw "pas2js version probe failed with exit code $LASTEXITCODE."
  }
  $version = $version.Trim()
  Write-Host "pas2js $pas2js ($version)"
  if ($cfgPath) {
    Write-Host "Config $cfgPath"
  }

  if ($Clean -and (Test-Path -LiteralPath $OutputDir)) {
    Remove-Item -LiteralPath $OutputDir -Recurse -Force
  }
  New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null

  $outJs = Join-Path $OutputDir 'muse.harness.js'
  $autorunSnippet = Join-Path $OutputDir '.muse-autorun.js'
  $compatDir = Join-Path $OutputDir '.nyx-compat'
  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  $autorunCode = @(
    'if (typeof document !== "undefined") {'
    '  if (document.readyState === "loading") {'
    '    document.addEventListener("DOMContentLoaded", function () { rtl.run(); });'
    '  } else {'
    '    rtl.run();'
    '  }'
    '}'
  ) -join "`n"
  [System.IO.File]::WriteAllText($autorunSnippet, $autorunCode + "`n", $utf8NoBom)

  $nyxUnitPath = '-Fuvendor/nyx/src'
  $nyxElementPath = 'vendor/nyx/src/nyx.element.pas'
  $nyxElementText = [System.IO.File]::ReadAllText($nyxElementPath)
  $strictSizePattern =
    '(?m)^    function GetSize: INyxSize;\r?\n' +
    '    procedure SetSize\(const AValue: INyxSize\);\r?\n'
  if ($nyxElementText -match $strictSizePattern) {
    # Pinned vendor/nyx (7b84cbf) declares GetSize/SetSize under strict private,
    # which pas2js 3.3.1 rejects in derived INyxElement interface classes.
    # Stage a temporary build-time copy under build/browser without touching vendor/nyx.
    if (Test-Path -LiteralPath $compatDir) {
      Remove-Item -LiteralPath $compatDir -Recurse -Force
    }
    Copy-Item -LiteralPath 'vendor/nyx/src' -Destination $compatDir -Recurse -Force
    $patched = [System.Text.RegularExpressions.Regex]::Replace(
      $nyxElementText, $strictSizePattern, ''
    )
    $protDecl =
      "  protected`n" +
      "    function GetSize: INyxSize;`n" +
      "    procedure SetSize(const AValue: INyxSize);`n"
    $patched = [System.Text.RegularExpressions.Regex]::Replace(
      $patched, '(?m)^  protected\r?\n', $protDecl, 1
    )
    [System.IO.File]::WriteAllText(
      (Join-Path $compatDir 'nyx.element.pas'), $patched, $utf8NoBom
    )
    $nyxUnitPath = "-Fu$compatDir"
  }

  $args = @()
  if ($cfgPath) {
    $args += "@$cfgPath"
  }
  $args += @(
    '-Tbrowser',
    '-Mdelphi',
    '-dBROWSER',
    '-Jeutf-8',
    '-Jirtl.js',
    '-Jc',
    "-Ja$autorunSnippet",
    '-Fubrowser',
    $nyxUnitPath,
    "-FE$OutputDir",
    "-o$outJs",
    'browser/muse.harness.lpr'
  )

  try {
    & $pas2js @args
    if ($LASTEXITCODE -ne 0) {
      throw "Browser compilation failed with exit code $LASTEXITCODE."
    }
  }
  finally {
    if (Test-Path -LiteralPath $autorunSnippet -PathType Leaf) {
      Remove-Item -LiteralPath $autorunSnippet -Force
    }
    if (Test-Path -LiteralPath $compatDir -PathType Container) {
      Remove-Item -LiteralPath $compatDir -Recurse -Force
    }
  }

  $indexDest = Join-Path $OutputDir 'index.html'
  $cssDest = Join-Path $OutputDir 'style.css'
  Copy-Item -LiteralPath 'browser/index.html' -Destination $indexDest -Force
  Copy-Item -LiteralPath 'browser/style.css' -Destination $cssDest -Force

  if (-not $SkipSyntaxCheck) {
    $node = Get-Command -Name 'node' -CommandType Application -ErrorAction SilentlyContinue |
      Select-Object -First 1
    if ($node) {
      & $node.Source --check $outJs
      if ($LASTEXITCODE -ne 0) {
        throw "JavaScript syntax check failed for $outJs."
      }
      Write-Host "Syntax verified with node $(& $node.Source --version)"
    }
  }

  foreach ($asset in 'index.html', 'style.css', 'muse.harness.js') {
    $path = Join-Path $OutputDir $asset
    $item = Get-Item -LiteralPath $path
    Write-Host ("Built {0} ({1} bytes)" -f $path, $item.Length)
  }
}
finally {
  Pop-Location
}
