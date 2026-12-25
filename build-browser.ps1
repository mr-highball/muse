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
  [switch] $TestState,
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

  New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
  $OutputDir = (Resolve-Path -LiteralPath $OutputDir).Path
  if ($OutputDir -eq (Resolve-Path -LiteralPath 'browser').Path) {
    throw 'The browser source directory cannot be used for build output.'
  }
  $assets = @('index.html', 'style.css', 'muse.harness.js')
  # Build and check a private bundle before replacing any served assets.
  # -Clean requests a compiler rebuild. OutputDir may contain unrelated files.
  $compatDir = Join-Path $OutputDir ('.nyx-compat-' + [guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Path $compatDir | Out-Null
  try {
    $outJs = Join-Path $compatDir 'muse.harness.js'
    $autorunSnippet = Join-Path $compatDir '.muse-autorun.js'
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

    # pas2js resolves sibling units before -Fu paths, so stage the flat unit set.
    Get-ChildItem -LiteralPath 'vendor/nyx/src' -File | Copy-Item -Destination $compatDir
    $nyxElementPath = 'vendor/nyx/src/nyx.element.pas'
    $nyxElementText = [System.IO.File]::ReadAllText($nyxElementPath)
    $strictSizePattern =
      '(?ms)(^  strict private\r?\n(?:(?!^  \S).)*?)' +
      '(^    function GetSize: INyxSize;\r?\n' +
      '    procedure SetSize\(const AValue: INyxSize\);\r?\n)' +
      '(.*?^  protected\r?\n)'
    if ($nyxElementText -match $strictSizePattern) {
      # Pinned vendor/nyx (7b84cbf) declares GetSize/SetSize under strict private,
      # which pas2js 3.3.1 rejects in derived INyxElement interface classes.
      $patched = $nyxElementText -creplace $strictSizePattern, '$1$3$2'
      [System.IO.File]::WriteAllText(
        (Join-Path $compatDir 'nyx.element.pas'), $patched, $utf8NoBom
      )
    }
    # Nyx emits a style attribute even for unchanged CSS. Use individual DOM
    # properties for the checkbox and skip redundant initialization under CSP.
    $element = [System.IO.File]::ReadAllText('vendor/nyx/src/nyx.element.browser.pas')
    $element = $element.Replace("    FElement.setAttribute('style', LCSS.CSS);",
      "    if LStyle <> LCSS.CSS then`n      TJSHTMLElement(FElement).style.cssText := LCSS.CSS;")
    $checkbox = [System.IO.File]::ReadAllText('vendor/nyx/src/nyx.element.checkbox.browser.pas')
    $checkbox = $checkbox.Replace("  Lbl.setAttribute('style', 'height:100%;width:100%;');",
      "  Lbl.style.setProperty('height', '100%');`n  Lbl.style.setProperty('width', '100%');")
    [System.IO.File]::WriteAllText((Join-Path $compatDir 'nyx.element.browser.pas'),
      $element, $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $compatDir 'nyx.element.checkbox.browser.pas'),
      $checkbox, $utf8NoBom)

    $args = @()
    if ($Clean) {
      $args += '-B'
    }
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
      "-Fu$compatDir",
      "-FE$compatDir",
      "-o$outJs",
      'browser/muse.harness.lpr'
    )

    & $pas2js @args
    if ($LASTEXITCODE -ne 0) {
      throw "Browser compilation failed with exit code $LASTEXITCODE."
    }

    $node = Get-Command -Name 'node' -CommandType Application -ErrorAction SilentlyContinue |
      Select-Object -First 1
    if (-not $SkipSyntaxCheck) {
      if ($node) {
        & $node.Source --check $outJs
        if ($LASTEXITCODE -ne 0) {
          throw "JavaScript syntax check failed for $outJs."
        }
        Write-Host "Syntax verified with node $(& $node.Source --version)"
      }
    }

    if ($TestState) {
      if (-not $node) {
        throw 'Browser state tests require Node on PATH.'
      }
      $stateJs = Join-Path $compatDir 'muse.browserstate.js'
      $stateArgs = @()
      if ($cfgPath) {
        $stateArgs += "@$cfgPath"
      }
      $stateArgs += @(
        '-Tnodejs', '-Mdelphi', '-Jeutf-8', '-Jc', '-Fubrowser',
        "-FE$compatDir", "-o$stateJs", 'tests/browser/muse.browserstate.lpr'
      )
      & $pas2js @stateArgs
      if ($LASTEXITCODE -ne 0) {
        throw "Browser state test compilation failed with exit code $LASTEXITCODE."
      }
      & $node.Source $stateJs
      if ($LASTEXITCODE -ne 0) {
        throw "Browser state tests failed with exit code $LASTEXITCODE."
      }
    }

    Copy-Item -LiteralPath 'browser/index.html', 'browser/style.css', $outJs `
      -Destination $OutputDir -Force
  }
  finally {
    Get-ChildItem -LiteralPath $compatDir -File -Force | Remove-Item
    [System.IO.Directory]::Delete($compatDir)
  }

  foreach ($asset in $assets) {
    $path = Join-Path $OutputDir $asset
    $item = Get-Item -LiteralPath $path
    Write-Host ("Built {0} ({1} bytes)" -f $path, $item.Length)
  }
}
finally {
  Pop-Location
}
